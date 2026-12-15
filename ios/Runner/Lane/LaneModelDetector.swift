// File: ios/Runner/Lane/LaneModelDetector.swift
import Foundation
import CoreML
import CoreImage
import CoreGraphics
import AVFoundation

/// Mặt nạ xác suất vạch kẻ đường (0...255) do model trả về, kèm hình học để chiếu lại lên lưới CV.
struct LaneModelOutput {
    let mask: [UInt8]               // height * width, hàng 0 = trên cùng
    let width: Int
    let height: Int
    /// Vùng ảnh đứng (pixel, gốc trên-trái) đã đưa vào model
    let band: CGRect
    let orientation: AVCaptureVideoOrientation
    let timestamp: CFTimeInterval
    /// Tỉ lệ pixel > 50%: quá cao nghĩa là model đang "loá" (đầu ra rác) -> bỏ qua
    let positiveRatio: Float

    var looksSane: Bool { positiveRatio > 0.0005 && positiveRatio < 0.20 }
}

/// Bọc model CoreML phân vùng vạch kẻ đường (file `LaneNet.mlpackage`, xem tools/convert_lane_model.py).
///
/// Không phụ thuộc kiến trúc: chỉ cần model nhận 1 ảnh và trả 1 mặt nạ xác suất vạch kẻ
/// (ảnh xám 8-bit, hoặc MLMultiArray [.., H, W] giá trị 0...1). Đổi trọng số/kiến trúc sau này không cần sửa Swift.
///
/// Chạy trên CPU + Neural Engine (không dùng GPU) để không tranh GPU với Metal overlay/encoder và TFLite.
/// Mọi hàm gọi từ một queue duy nhất (queue của LaneEstimator).
final class LaneModelDetector {
    private let modelName: String
    private var model: MLModel?
    private var loadAttempted = false
    private var inputName = ""
    private var outputName = ""
    private var inW = 640
    private var inH = 360
    private var inputBuffer: CVPixelBuffer?
    private var maskStorage: [UInt8] = []

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let rgb = CGColorSpaceCreateDeviceRGB()

    /// Vị trí đường chân trời trong vùng cắt (tính từ trên). Ngang: ~38% (gần ảnh huấn luyện kiểu BDD100K).
    /// Dọc: vùng cắt 16:9 của ảnh đứng thấp nên đặt chân trời cao (18%) để phủ nhiều mặt đường gần hơn.
    private let horizonInBandLandscape: CGFloat = 0.38
    private let horizonInBandPortrait: CGFloat = 0.18

    private(set) var isAvailable = false

    init(modelName: String = "LaneNet") {
        self.modelName = modelName
    }

    /// Nạp trước (compile cho Neural Engine lần đầu có thể mất vài trăm ms đến vài giây) - gọi ở queue nền.
    func warmUp() {
        loadIfNeeded()
        guard isAvailable, let buf = inputBuffer else { return }
        _ = try? predict(buffer: buf)
    }

    /// Nạp model nếu chưa; trả về true nếu dùng được.
    func prepare() -> Bool {
        loadIfNeeded()
        return isAvailable
    }

    func unload() {
        model = nil
        inputBuffer = nil
        isAvailable = false
        loadAttempted = false
    }

    // MARK: Hình học vùng cắt

    /// Vùng cắt cùng tỉ lệ khung hình với đầu vào model, rộng tối đa, đặt sao cho đường chân trời ở vị trí cố định từ trên.
    func band(srcW: CGFloat, srcH: CGFloat, horizonY: CGFloat, landscape: Bool) -> CGRect {
        loadIfNeeded()
        let horizonInBand = landscape ? horizonInBandLandscape : horizonInBandPortrait
        let aspect = CGFloat(inW) / CGFloat(inH)
        var bw = srcW
        var bh = srcW / aspect
        if bh > srcH {
            bh = srcH
            bw = srcH * aspect
        }
        let x0 = (srcW - bw) / 2
        let y0 = min(max(0, horizonY - horizonInBand * bh), srcH - bh)
        return CGRect(x: x0, y: y0, width: bw, height: bh)
    }

    // MARK: Suy luận

    func infer(upright: CIImage,
               srcH: CGFloat,
               band: CGRect,
               orientation: AVCaptureVideoOrientation,
               now: CFTimeInterval) -> LaneModelOutput? {
        loadIfNeeded()
        guard isAvailable, let buf = inputBuffer else { return nil }

        // CIImage có gốc ở dưới-trái nên đổi y của vùng cắt
        let ciCrop = CGRect(x: band.minX, y: srcH - band.maxY, width: band.width, height: band.height)
        let scaled = upright
            .cropped(to: ciCrop)
            .transformed(by: CGAffineTransform(translationX: -ciCrop.minX, y: -ciCrop.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(inW) / band.width, y: CGFloat(inH) / band.height))
        ciContext.render(scaled, to: buf,
                         bounds: CGRect(x: 0, y: 0, width: inW, height: inH),
                         colorSpace: rgb)

        guard let out = try? predict(buffer: buf) else { return nil }
        guard let positive = copyMask(from: out) else { return nil }

        return LaneModelOutput(
            mask: maskStorage,
            width: maskW, height: maskH,
            band: band,
            orientation: orientation,
            timestamp: now,
            positiveRatio: positive
        )
    }

    // MARK: Nội bộ

    private var maskW = 0
    private var maskH = 0

    private func loadIfNeeded() {
        guard !loadAttempted else { return }
        loadAttempted = true

        guard let url = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") else {
            print("⚠️ [LaneModel] Không thấy \(modelName).mlmodelc trong bundle -> chạy CV + quỹ đạo (không model)")
            return
        }

        do {
            let cfg = MLModelConfiguration()
            if #available(iOS 16.0, *) {
                cfg.computeUnits = .cpuAndNeuralEngine
            } else {
                cfg.computeUnits = .all
            }
            let m = try MLModel(contentsOf: url, configuration: cfg)

            guard let inDesc = m.modelDescription.inputDescriptionsByName.values.first(where: { $0.type == .image }),
                  let imageC = inDesc.imageConstraint else {
                print("⚠️ [LaneModel] Model không có đầu vào dạng ảnh")
                return
            }
            guard let outDesc = m.modelDescription.outputDescriptionsByName.values.first(where: {
                $0.type == .image || $0.type == .multiArray
            }) else {
                print("⚠️ [LaneModel] Model không có đầu ra ảnh/multiarray")
                return
            }

            inputName = inDesc.name
            outputName = outDesc.name
            inW = imageC.pixelsWide
            inH = imageC.pixelsHigh

            var buf: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, inW, inH, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &buf)
            guard let created = buf else { return }

            model = m
            inputBuffer = created
            isAvailable = true
            print("✅ [LaneModel] Đã nạp \(modelName): vào \(inW)x\(inH), ra '\(outputName)'")
        } catch {
            print("⚠️ [LaneModel] Nạp model lỗi: \(error)")
        }
    }

    private func predict(buffer: CVPixelBuffer) throws -> MLFeatureValue? {
        guard let model = model else { return nil }
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            inputName: MLFeatureValue(pixelBuffer: buffer)
        ])
        let result = try model.prediction(from: provider)
        return result.featureValue(for: outputName)
    }

    /// Chép đầu ra vào `maskStorage` (0...255). Trả về tỉ lệ pixel dương, nil nếu đọc lỗi.
    private func copyMask(from value: MLFeatureValue?) -> Float? {
        guard let value = value else { return nil }

        if let pb = value.imageBufferValue {
            return copyFromPixelBuffer(pb)
        }
        if let arr = value.multiArrayValue {
            return copyFromMultiArray(arr)
        }
        return nil
    }

    private func copyFromPixelBuffer(_ pb: CVPixelBuffer) -> Float? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }

        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let format = CVPixelBufferGetPixelFormatType(pb)
        let step: Int
        let channelOffset: Int
        switch format {
        case kCVPixelFormatType_OneComponent8: step = 1; channelOffset = 0
        case kCVPixelFormatType_32BGRA:        step = 4; channelOffset = 1   // kênh G
        default:
            print("⚠️ [LaneModel] Định dạng ảnh đầu ra chưa hỗ trợ: \(format)")
            return nil
        }

        prepareStorage(w: w, h: h)
        let src = base.assumingMemoryBound(to: UInt8.self)
        var positive = 0
        for y in 0..<h {
            let row = src + y * bpr + channelOffset
            let dst = y * w
            for x in 0..<w {
                let v = row[x * step]
                maskStorage[dst + x] = v
                if v > 127 { positive += 1 }
            }
        }
        return Float(positive) / Float(w * h)
    }

    private func copyFromMultiArray(_ arr: MLMultiArray) -> Float? {
        let dims = arr.shape.map { $0.intValue }
        guard dims.count >= 2 else { return nil }
        let h = dims[dims.count - 2]
        let w = dims[dims.count - 1]
        let strideY = arr.strides[arr.strides.count - 2].intValue
        let strideX = arr.strides[arr.strides.count - 1].intValue
        guard h > 0, w > 0 else { return nil }

        prepareStorage(w: w, h: h)
        let ptr = arr.dataPointer
        var positive = 0

        func store(_ y: Int, _ x: Int, _ p: Float) {
            let v = UInt8(max(0, min(255, p * 255)))
            maskStorage[y * w + x] = v
            if v > 127 { positive += 1 }
        }

        switch arr.dataType {
        case .float32:
            let p = ptr.assumingMemoryBound(to: Float.self)
            for y in 0..<h { for x in 0..<w { store(y, x, p[y * strideY + x * strideX]) } }
        case .float16:
            let p = ptr.assumingMemoryBound(to: UInt16.self)
            for y in 0..<h { for x in 0..<w { store(y, x, LaneModelDetector.halfToFloat(p[y * strideY + x * strideX])) } }
        case .double:
            let p = ptr.assumingMemoryBound(to: Double.self)
            for y in 0..<h { for x in 0..<w { store(y, x, Float(p[y * strideY + x * strideX])) } }
        default:
            return nil
        }
        return Float(positive) / Float(w * h)
    }

    private func prepareStorage(w: Int, h: Int) {
        maskW = w
        maskH = h
        if maskStorage.count != w * h {
            maskStorage = [UInt8](repeating: 0, count: w * h)
        }
    }

    private static func halfToFloat(_ h: UInt16) -> Float {
        let sign = UInt32(h & 0x8000) << 16
        let exp = UInt32(h & 0x7C00) >> 10
        let man = UInt32(h & 0x03FF)
        if exp == 0 { return Float(bitPattern: sign) }                            // 0 / số rất nhỏ -> 0
        if exp == 31 { return Float(bitPattern: sign | 0x7F80_0000 | (man << 13)) }
        return Float(bitPattern: sign | ((exp + 112) << 23) | (man << 13))
    }
}
