// File: ios/Runner/Lane/LaneModelDetector.swift
import Foundation
import CoreML
import CoreImage
import CoreGraphics
import AVFoundation

/// Đoạn đường nhìn thấy theo mặt nạ "mặt đường" (drivable area) của model, toạ độ pixel ảnh đứng.
struct RoadExtent {
    /// Hàng thấp nhất (gần xe nhất) còn là mặt đường = mép trên táp lô / capo
    let nearY: CGFloat
    /// Hàng cao nhất còn liên tục là mặt đường = giới hạn xa nhìn thấy được
    let farY: CGFloat
    /// Mặt đường chạm tới đáy vùng đưa vào model: không thấy táp lô
    let reachesBandBottom: Bool
}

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
    /// nil nếu model không có đầu ra "road_mask"
    let road: RoadExtent?

    var looksSane: Bool { positiveRatio > 0.0005 && positiveRatio < 0.20 }
}

/// Bọc model CoreML phân vùng (xem tools/convert_lane_model.py). Có hai file vì ảnh đứng và ảnh ngang khác tỉ lệ:
///   LaneNetLandscape.mlpackage  (vào 640x360)  và  LaneNetPortrait.mlpackage (vào 360x640)
/// Mạng tích chập hoàn toàn nên cả hai dùng chung trọng số, chỉ khác kích thước đầu vào. Cả khung hình được đưa vào
/// model (không cắt), nên nhìn thấy cả mặt đường gần xe lẫn táp lô.
///
/// Đầu ra: `lane_mask` (bắt buộc) và `road_mask` (tuỳ chọn, dùng để tìm mép táp lô và giới hạn xa).
/// Chạy trên CPU + Neural Engine (không dùng GPU). Mọi hàm gọi từ một queue duy nhất (queue của LaneEstimator).
final class LaneModelDetector {
    private let modelName: String
    private var model: MLModel?
    private var loadAttempted = false
    private var inputName = ""
    private var laneOutputName = ""
    private var roadOutputName: String?
    private var inW = 640
    private var inH = 360
    private var inputBuffer: CVPixelBuffer?

    private var laneStorage: [UInt8] = []
    private var roadStorage: [UInt8] = []

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let rgb = CGColorSpaceCreateDeviceRGB()

    /// Chỉ dùng khi vùng đưa vào model nhỏ hơn khung hình (khác tỉ lệ): vị trí chân trời trong vùng cắt
    private let horizonInBandLandscape: CGFloat = 0.38
    private let horizonInBandPortrait: CGFloat = 0.18

    private(set) var isAvailable = false

    init(modelName: String) {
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

    // MARK: Hình học vùng đưa vào model

    /// Vùng lớn nhất cùng tỉ lệ với đầu vào model. Khung hình cùng tỉ lệ (ngang 16:9 / đứng 9:16) thì là cả khung.
    func band(srcW: CGFloat, srcH: CGFloat, horizonY: CGFloat, landscape: Bool) -> CGRect {
        loadIfNeeded()
        let aspect = CGFloat(inW) / CGFloat(inH)
        var bw = srcW
        var bh = srcW / aspect
        if bh > srcH {
            bh = srcH
            bw = srcH * aspect
        }
        let x0 = (srcW - bw) / 2
        let horizonInBand = landscape ? horizonInBandLandscape : horizonInBandPortrait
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

        guard let out = try? predict(buffer: buf),
              let lane = readMask(out.featureValue(for: laneOutputName), into: &laneStorage) else { return nil }

        var road: RoadExtent?
        if let name = roadOutputName,
           let r = readMask(out.featureValue(for: name), into: &roadStorage) {
            road = computeRoadExtent(width: r.w, height: r.h, band: band)
        }

        return LaneModelOutput(
            mask: laneStorage,
            width: lane.w, height: lane.h,
            band: band,
            orientation: orientation,
            timestamp: now,
            positiveRatio: lane.positive,
            road: road
        )
    }

    // MARK: Nội bộ

    private func loadIfNeeded() {
        guard !loadAttempted else { return }
        loadAttempted = true

        guard let url = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") else {
            print("⚠️ [LaneModel] Không thấy \(modelName).mlmodelc trong bundle")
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
                print("⚠️ [LaneModel] \(modelName): không có đầu vào dạng ảnh")
                return
            }

            let outputs = m.modelDescription.outputDescriptionsByName.values.filter {
                $0.type == .image || $0.type == .multiArray
            }
            guard let laneDesc = outputs.first(where: { $0.name.lowercased().contains("lane") }) ?? outputs.first else {
                print("⚠️ [LaneModel] \(modelName): không có đầu ra ảnh/multiarray")
                return
            }

            inputName = inDesc.name
            laneOutputName = laneDesc.name
            roadOutputName = outputs.first(where: { $0.name.lowercased().contains("road") })?.name
            inW = imageC.pixelsWide
            inH = imageC.pixelsHigh

            var buf: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, inW, inH, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &buf)
            guard let created = buf else { return }

            model = m
            inputBuffer = created
            isAvailable = true
            print("✅ [LaneModel] \(modelName): vào \(inW)x\(inH), lane '\(laneOutputName)', road '\(roadOutputName ?? "không có")'")
        } catch {
            print("⚠️ [LaneModel] Nạp \(modelName) lỗi: \(error)")
        }
    }

    private func predict(buffer: CVPixelBuffer) throws -> MLFeatureProvider {
        guard let model = model else { throw NSError(domain: "LaneModel", code: 1) }
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            inputName: MLFeatureValue(pixelBuffer: buffer)
        ])
        return try model.prediction(from: provider)
    }

    // MARK: Đọc đầu ra

    private func readMask(_ value: MLFeatureValue?, into storage: inout [UInt8]) -> (w: Int, h: Int, positive: Float)? {
        guard let value = value else { return nil }
        if let pb = value.imageBufferValue { return readPixelBuffer(pb, into: &storage) }
        if let arr = value.multiArrayValue { return readMultiArray(arr, into: &storage) }
        return nil
    }

    private func readPixelBuffer(_ pb: CVPixelBuffer, into storage: inout [UInt8]) -> (w: Int, h: Int, positive: Float)? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }

        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        let step: Int
        let channelOffset: Int
        switch CVPixelBufferGetPixelFormatType(pb) {
        case kCVPixelFormatType_OneComponent8: step = 1; channelOffset = 0
        case kCVPixelFormatType_32BGRA:        step = 4; channelOffset = 1   // kênh G
        default:
            print("⚠️ [LaneModel] Định dạng ảnh đầu ra chưa hỗ trợ")
            return nil
        }

        if storage.count != w * h { storage = [UInt8](repeating: 0, count: w * h) }
        let src = base.assumingMemoryBound(to: UInt8.self)
        var positive = 0
        for y in 0..<h {
            let row = src + y * bpr + channelOffset
            let dst = y * w
            for x in 0..<w {
                let v = row[x * step]
                storage[dst + x] = v
                if v > 127 { positive += 1 }
            }
        }
        return (w, h, Float(positive) / Float(w * h))
    }

    private func readMultiArray(_ arr: MLMultiArray, into storage: inout [UInt8]) -> (w: Int, h: Int, positive: Float)? {
        let dims = arr.shape.map { $0.intValue }
        guard dims.count >= 2 else { return nil }
        let h = dims[dims.count - 2]
        let w = dims[dims.count - 1]
        let strideY = arr.strides[arr.strides.count - 2].intValue
        let strideX = arr.strides[arr.strides.count - 1].intValue
        guard h > 0, w > 0 else { return nil }

        if storage.count != w * h { storage = [UInt8](repeating: 0, count: w * h) }
        let ptr = arr.dataPointer
        var positive = 0

        func fetch(_ y: Int, _ x: Int) -> Float {
            let idx = y * strideY + x * strideX
            switch arr.dataType {
            case .float32: return ptr.assumingMemoryBound(to: Float.self)[idx]
            case .float16: return LaneModelDetector.halfToFloat(ptr.assumingMemoryBound(to: UInt16.self)[idx])
            case .double:  return Float(ptr.assumingMemoryBound(to: Double.self)[idx])
            default:       return 0
            }
        }
//        guard arr.dataType == .float32 || arr.dataType == .float16 || arr.dataType == .double else { return nil }

        for y in 0..<h {
            for x in 0..<w {
                let v = UInt8(max(0, min(255, fetch(y, x) * 255)))
                storage[y * w + x] = v
                if v > 127 { positive += 1 }
            }
        }
        return (w, h, Float(positive) / Float(w * h))
    }

    /// Từ mặt nạ mặt đường (cột giữa 40% chiều ngang): hàng gần nhất còn là đường (mép táp lô) và hàng xa nhất còn liên tục.
    /// Cho phép đứt đoạn ngắn (xe phía trước cũng là "không phải mặt đường" nên tạo lỗ trong mặt nạ).
    private func computeRoadExtent(width w: Int, height h: Int, band: CGRect) -> RoadExtent? {
        guard w > 8, h > 8, roadStorage.count == w * h else { return nil }

        let x0 = Int(Double(w) * 0.30)
        let x1 = Int(Double(w) * 0.70)
        let span = max(1, x1 - x0)

        var isRoad = [Bool](repeating: false, count: h)
        for y in 0..<h {
            var c = 0
            let base = y * w
            for x in x0..<x1 where roadStorage[base + x] > 127 { c += 1 }
            isRoad[y] = Double(c) / Double(span) >= 0.5
        }

        var near = -1
        var y = h - 1
        while y >= 2 {
            if isRoad[y] && isRoad[y - 1] && isRoad[y - 2] { near = y; break }
            y -= 1
        }
        guard near >= 0 else { return nil }

        let maxGap = max(6, h / 9)
        var far = near
        var gap = 0
        var yy = near - 1
        while yy >= 0 {
            if isRoad[yy] { far = yy; gap = 0 } else { gap += 1; if gap > maxGap { break } }
            yy -= 1
        }

        let k = band.height / CGFloat(h)
        return RoadExtent(
            nearY: band.minY + CGFloat(near + 1) * k,
            farY: band.minY + CGFloat(far) * k,
            reachesBandBottom: near >= h - 3
        )
    }

    private static func halfToFloat(_ h: UInt16) -> Float {
        let sign = UInt32(h & 0x8000) << 16
        let exp = UInt32(h & 0x7C00) >> 10
        let man = UInt32(h & 0x03FF)
        if exp == 0 { return Float(bitPattern: sign) }
        if exp == 31 { return Float(bitPattern: sign | 0x7F80_0000 | (man << 13)) }
        return Float(bitPattern: sign | ((exp + 112) << 23) | (man << 13))
    }
}
