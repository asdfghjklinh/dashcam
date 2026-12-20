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
    /// Mặt đường chạm tới đáy vùng đưa vào model: không thấy táp lô (trong vùng này)
    let reachesBandBottom: Bool
    /// Mỗi dải cột (trên toàn bề rộng nội dung) mà mặt đường KẾT THÚC bên trong vùng: điểm (x, y) pixel ảnh đứng = mép táp lô / capo
    let nearPoints: [CGPoint]
    /// Tỉ lệ dải cột có mặt đường mà mặt đường chạm tới đáy vùng (>= ~0.6: coi như không thấy táp lô)
    let bottomFraction: CGFloat
}

/// Mặt nạ xác suất vạch kẻ đường (0...255) do model trả về, kèm hình học để chiếu lại lên lưới CV.
struct LaneModelOutput {
    let mask: [UInt8]               // height * width, hàng 0 = trên cùng
    let width: Int
    let height: Int
    /// Hệ quy chiếu của mặt nạ trong ảnh đứng (pixel, gốc trên-trái): hình chữ nhật ẢO phủ toàn bộ đầu vào model
    /// (gồm cả phần bù letterbox, có thể nằm ngoài khung hình). Đổi: pixel_model = (pixel_ảnh - band.min) * (width / band.width)
    let band: CGRect
    /// Vùng ảnh đứng thật sự được đưa vào model (không gồm phần bù đen)
    let content: CGRect
    let orientation: AVCaptureVideoOrientation
    let timestamp: CFTimeInterval
    /// Tỉ lệ pixel > 50%: quá cao nghĩa là model đang "loá" (đầu ra rác) -> bỏ qua
    let positiveRatio: Float
    /// nil nếu model không có đầu ra "road_mask"
    let road: RoadExtent?

    var looksSane: Bool { positiveRatio > 0.0005 && positiveRatio < 0.20 }
}

/// Bọc model CoreML phân vùng (xem tools/convert_lane_model.py): MỘT model hướng ngang LaneNetLandscape.mlpackage
/// (vào 640x360, tỉ lệ 16:9). Hình chữ nhật đưa vào model do bộ ước lượng chọn (cắt bỏ trời / táp lô theo LaneTuning.crop,
/// ngang mặc định trọn khung), luôn cùng tỉ lệ 16:9, được co về kích thước đầu vào.
///
/// Đầu ra: `lane_mask` (bắt buộc) và `road_mask` (tuỳ chọn, dùng để tìm mép táp lô và giới hạn xa).
/// Nhân chạy theo LaneTuning.modelCompute (mặc định .all). Mọi hàm gọi từ một queue duy nhất (queue của LaneEstimator).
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

    /// Tỉ lệ rộng/cao của đầu vào model (16:9 nếu chưa nạp được)
    var aspect: CGFloat {
        loadIfNeeded()
        return CGFloat(inW) / CGFloat(max(1, inH))
    }

    /// Model có đầu ra mặt đường (để học mép táp lô)
    var hasRoadMask: Bool {
        loadIfNeeded()
        return roadOutputName != nil
    }

    // MARK: Suy luận

    /// Cắt `rect` (pixel ảnh đứng) rồi đặt vào đầu vào model theo kiểu LETTERBOX: co đều (giữ tỉ lệ) cho vừa khung,
    /// căn giữa, phần thừa tô đen. Khi `rect` cùng tỉ lệ model thì không có phần bù.
    func infer(upright: CIImage,
               srcH: CGFloat,
               rect: CGRect,
               orientation: AVCaptureVideoOrientation,
               now: CFTimeInterval) -> LaneModelOutput? {
        loadIfNeeded()
        guard isAvailable, let buf = inputBuffer, rect.width > 8, rect.height > 8 else { return nil }

        let s = min(CGFloat(inW) / rect.width, CGFloat(inH) / rect.height)
        let dw = rect.width * s
        let dh = rect.height * s
        let ox = (CGFloat(inW) - dw) / 2                  // Bù trái (gốc trên-trái)
        let oy = (CGFloat(inH) - dh) / 2

        // CIImage có gốc ở dưới-trái nên đổi y của vùng cắt
        let ciCrop = CGRect(x: rect.minX, y: srcH - rect.maxY, width: rect.width, height: rect.height)
        let placed = upright
            .cropped(to: ciCrop)
            .transformed(by: CGAffineTransform(translationX: -ciCrop.minX, y: -ciCrop.minY))
            .transformed(by: CGAffineTransform(scaleX: s, y: s))
            .transformed(by: CGAffineTransform(translationX: ox, y: CGFloat(inH) - oy - dh))
        let full = CGRect(x: 0, y: 0, width: inW, height: inH)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: full)
        ciContext.render(placed.composited(over: black), to: buf, bounds: full, colorSpace: rgb)

#if DEBUG
        let dbgP0 = CACurrentMediaTime()
#endif
        let predicted = try? predict(buffer: buf)
#if DEBUG
        DebugTiming.record("lane.predict(CoreML)", (CACurrentMediaTime() - dbgP0) * 1000)
#endif
        guard let out = predicted,
              let lane = readMask(out.featureValue(for: laneOutputName), into: &laneStorage) else { return nil }

        // Hệ quy chiếu ảo phủ cả đầu vào model
        let band = CGRect(x: rect.minX - ox / s, y: rect.minY - oy / s,
                          width: CGFloat(inW) / s, height: CGFloat(inH) / s)

        var road: RoadExtent?
        if let name = roadOutputName,
           let r = readMask(out.featureValue(for: name), into: &roadStorage) {
            road = computeRoadExtent(width: r.w, height: r.h, band: band, content: rect)
        }

        return LaneModelOutput(
            mask: laneStorage,
            width: lane.w, height: lane.h,
            band: band,
            content: rect,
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
            cfg.computeUnits = LaneTuning.modelCompute.units       // Chọn nhân chạy model: xem LaneComputeChoice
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
            if LaneTuning.printComputePlan {
                ComputePlanReport.run(modelURL: url, units: cfg.computeUnits)
            }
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

        // `MLMultiArrayDataType.float16` chỉ có từ iOS 16 (iOS 15 không bao giờ trả float16)
        let isHalf: Bool
        if #available(iOS 16.0, *) {
            isHalf = arr.dataType == .float16
        } else {
            isHalf = false
        }
        let isFloat = arr.dataType == .float32
        let isDouble = arr.dataType == .double
        guard isHalf || isFloat || isDouble else { return nil }

        func fetch(_ y: Int, _ x: Int) -> Float {
            let idx = y * strideY + x * strideX
            if isFloat { return ptr.assumingMemoryBound(to: Float.self)[idx] }
            if isHalf { return LaneModelDetector.halfToFloat(ptr.assumingMemoryBound(to: UInt16.self)[idx]) }
            return Float(ptr.assumingMemoryBound(to: Double.self)[idx])
        }

        for y in 0..<h {
            for x in 0..<w {
                let v = UInt8(max(0, min(255, fetch(y, x) * 255)))
                storage[y * w + x] = v
                if v > 127 { positive += 1 }
            }
        }
        return (w, h, Float(positive) / Float(w * h))
    }

    /// Từ mặt nạ mặt đường: (1) cột giữa 40% của vùng nội dung -> hàng gần nhất còn là đường (mép táp lô) và hàng xa nhất còn liên tục;
    /// (2) từng dải cột trên toàn bề rộng -> điểm mà mặt đường kết thúc (để khớp đường mép táp lô, có thể nghiêng).
    /// Cho phép đứt đoạn ngắn (xe phía trước cũng là "không phải mặt đường" nên tạo lỗ trong mặt nạ).
    private func computeRoadExtent(width w: Int, height h: Int, band: CGRect, content: CGRect) -> RoadExtent? {
        guard w > 8, h > 8, roadStorage.count == w * h else { return nil }

        let k0 = CGFloat(h) / band.height                         // pixel model / pixel ảnh
        let cMid = (content.midX - band.minX) * k0
        let cHalf = content.width * k0 * 0.2
        let x0 = max(0, Int(cMid - cHalf))
        let x1 = min(w, Int(cMid + cHalf))
        guard x1 > x0 else { return nil }
        let span = x1 - x0
        let rowLo = max(0, Int((content.minY - band.minY) * k0))
        let rowHi = min(h - 1, Int((content.maxY - band.minY) * k0) - 1)
        guard rowHi - rowLo > 8 else { return nil }

        /// Hàng gần nhất (thấp nhất) có >= 50% pixel đường trong cột từ xa tới trước xb, 3 hàng liên tiếp; -1 nếu không có
        func nearestRoadRow(_ xa: Int, _ xb: Int) -> Int {
            let sp = max(1, xb - xa)
            var rows = [Bool](repeating: false, count: h)
            for y in rowLo...rowHi {
                var c = 0
                let base = y * w
                for x in xa..<xb where roadStorage[base + x] > 127 { c += 1 }
                rows[y] = Double(c) / Double(sp) >= 0.5
            }
            var y = rowHi
            while y >= rowLo + 2 {
                if rows[y] && rows[y - 1] && rows[y - 2] { return y }
                y -= 1
            }
            return -1
        }

        // (1) Cột giữa
        var isRoad = [Bool](repeating: false, count: h)
        for y in rowLo...rowHi {
            var c = 0
            let base = y * w
            for x in x0..<x1 where roadStorage[base + x] > 127 { c += 1 }
            isRoad[y] = Double(c) / Double(span) >= 0.5
        }

        var near = -1
        var y = rowHi
        while y >= rowLo + 2 {
            if isRoad[y] && isRoad[y - 1] && isRoad[y - 2] { near = y; break }
            y -= 1
        }
        guard near >= 0 else { return nil }

        let maxGap = max(6, h / 9)
        var far = near
        var gap = 0
        var yy = near - 1
        while yy >= rowLo {
            if isRoad[yy] { far = yy; gap = 0 } else { gap += 1; if gap > maxGap { break } }
            yy -= 1
        }

        // (2) Các dải cột trên toàn bề rộng nội dung (24 dải)
        let k = band.height / CGFloat(h)
        let cx0 = max(0, Int((content.minX - band.minX) * k0))
        let cx1 = min(w, Int((content.maxX - band.minX) * k0))
        let nb = 24
        var pts: [CGPoint] = []
        var roadBands = 0
        var bottomBands = 0
        if cx1 - cx0 >= nb {
            let bw = (cx1 - cx0) / nb
            for i in 0..<nb {
                let xa = cx0 + i * bw
                let xb = xa + bw
                let r = nearestRoadRow(xa, xb)
                guard r >= 0 else { continue }
                roadBands += 1
                if r >= rowHi - 2 {
                    bottomBands += 1
                } else {
                    let xImg = band.minX + CGFloat(xa + xb) / 2 / k0
                    pts.append(CGPoint(x: xImg, y: band.minY + CGFloat(r + 1) * k))
                }
            }
        }

        return RoadExtent(
            nearY: band.minY + CGFloat(near + 1) * k,
            farY: band.minY + CGFloat(far) * k,
            reachesBandBottom: near >= rowHi - 2,
            nearPoints: pts,
            bottomFraction: roadBands > 0 ? CGFloat(bottomBands) / CGFloat(roadBands) : 0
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
