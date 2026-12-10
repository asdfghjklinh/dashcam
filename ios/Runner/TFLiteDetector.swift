import Foundation
import AVFoundation
import UIKit
import CoreImage
import QuartzCore
import TensorFlowLite

struct DetectedObject {
    let rect: CGRect            // Chuẩn hoá [0..1] trong ảnh "đứng thẳng" (gốc trên-trái, y xuống)
    let label: String
    let confidence: Float
    let distanceMeters: Float
    var isDanger: Bool = false  // Do CameraNativeManager đánh dấu (theo tốc độ hiện tại)
}

// MARK: - Hằng số & kiểu nội bộ

private let detectorInputSize = 320

private struct AnchorBox {
    let cy: Float
    let cx: Float
    let h: Float
    let w: Float
}

private enum InferencePass {
    case roi        // Hình vuông cắt từ ảnh, giữ nguyên độ phân giải (tốt cho xe xa)
    case fullFrame  // Toàn khung hình letterbox (bắt xe gần / xe ở rìa)
}

/// Mô tả cách tensor 320x320 được lấy ra từ ảnh đứng thẳng, dùng để ánh xạ ngược box.
private struct InputMapping {
    let originX: CGFloat   // Toạ độ pixel (ảnh đứng, gốc trên-trái) của góc trên-trái vùng được lấy mẫu
    let originY: CGFloat
    let padX: CGFloat      // Viền đệm (pixel tensor) - chỉ có ở letterbox
    let padY: CGFloat
    let scale: CGFloat     // pixel tensor / pixel ảnh đứng
    let srcW: CGFloat      // Kích thước ảnh đứng thẳng (pixel)
    let srcH: CGFloat
    let coverage: CGRect   // Vùng ảnh đứng (chuẩn hoá) mà lượt này nhìn thấy
    // Cạnh tensor nào là "vết cắt" bên trong ảnh (không phải rìa ảnh thật)
    let clipLeft: Bool
    let clipRight: Bool
    let clipTop: Bool
    let clipBottom: Bool

    func touchesClippedEdge(xMin: CGFloat, yMin: CGFloat, xMax: CGFloat, yMax: CGFloat) -> Bool {
        let eps: CGFloat = 0.01
        return (clipLeft && xMin <= eps)
            || (clipRight && xMax >= 1 - eps)
            || (clipTop && yMin <= eps)
            || (clipBottom && yMax >= 1 - eps)
    }

    /// Tensor chuẩn hoá [0..1] -> ảnh đứng chuẩn hoá [0..1] (đã trừ pad, chia scale, cộng offset ROI)
    func uprightRect(xMin: CGFloat, yMin: CGFloat, xMax: CGFloat, yMax: CGFloat) -> CGRect {
        let t = CGFloat(detectorInputSize)
        func ux(_ v: CGFloat) -> CGFloat { ((originX + (v * t - padX) / scale) / srcW).clamped(to: 0...1) }
        func uy(_ v: CGFloat) -> CGFloat { ((originY + (v * t - padY) / scale) / srcH).clamped(to: 0...1) }
        let x0 = ux(xMin), x1 = ux(xMax)
        let y0 = uy(yMin), y1 = uy(yMax)
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
}

private struct DecodeResult {
    var objects: [DetectedObject] = []
    var clippedHints: [CGRect] = []   // Box bị cắt ở mép ROI: chỉ dùng để giữ track sống, không dùng đo khoảng cách
}

// MARK: - Toán học dùng chung

private enum DetectionMath {
    static func iou(_ a: CGRect, _ b: CGRect) -> Float {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0 }
        return Float(interArea / unionArea)
    }

    /// Tỉ lệ diện tích của `a` nằm trong `b`
    static func overlapRatio(_ a: CGRect, inside b: CGRect) -> Float {
        let inter = a.intersection(b)
        guard !inter.isNull, a.width > 0, a.height > 0 else { return 0 }
        return Float((inter.width * inter.height) / (a.width * a.height))
    }

    /// NMS tổng quát (dùng cho cả DetectedObject lẫn Track)
    static func suppress<T>(
        _ items: [T],
        iouThreshold: Float,
        maxResults: Int,
        rect: (T) -> CGRect,
        score: (T) -> Float
    ) -> [T] {
        var selected: [T] = []
        for item in items.sorted(by: { score($0) > score($1) }) {
            if selected.contains(where: { iou(rect(item), rect($0)) > iouThreshold }) { continue }
            selected.append(item)
            if selected.count >= maxResults { break }
        }
        return selected
    }
}

// MARK: - Tracker chống chập chờn

/// Gộp kết quả của các lượt ROI / full-frame khác nhau theo thời gian, làm mượt box + khoảng cách,
/// và giữ box thêm một lúc khi model bị hụt vài lượt.
private final class DetectionTracker {
    private struct Track {
        var object: DetectedObject
        var lastSeen: CFTimeInterval
        var misses: Int
    }

    private var tracks: [Track] = []

    private let matchIoU: Float = 0.30
    private let dedupeIoU: Float = 0.60
    private let positionAlpha: CGFloat = 0.6      // 1.0 = tin hoàn toàn phép đo mới
    private let distanceAlpha: Float = 0.5
    private let holdSeconds: CFTimeInterval = 0.5 // Giữ box tối thiểu khi hụt
    private let maxMisses = 2
    private let maxAgeSeconds: CFTimeInterval = 3.0 // Track ngoài vùng nhìn của ROI chỉ được full-frame làm tươi
    private let maxTracks = 6
    private let distanceStep: Float

    init(distanceStep: Float) {
        self.distanceStep = distanceStep
    }

    func reset() {
        tracks.removeAll()
    }

    func update(
        detections: [DetectedObject],
        clippedHints: [CGRect],
        coverage: CGRect,
        now: CFTimeInterval
    ) -> [DetectedObject] {
        // 1. Ghép cặp track <-> detection theo IoU (tham lam, IoU cao trước)
        var pairs: [(track: Int, det: Int, iou: Float)] = []
        for (ti, t) in tracks.enumerated() {
            for (di, d) in detections.enumerated() {
                let v = DetectionMath.iou(t.object.rect, d.rect)
                if v >= matchIoU { pairs.append((ti, di, v)) }
            }
        }
        pairs.sort { $0.iou > $1.iou }

        var matchedTracks = Set<Int>()
        var matchedDets = Set<Int>()
        for p in pairs where !matchedTracks.contains(p.track) && !matchedDets.contains(p.det) {
            matchedTracks.insert(p.track)
            matchedDets.insert(p.det)
            tracks[p.track] = blend(tracks[p.track], with: detections[p.det], now: now)
        }

        // 2. Track không ghép được
        for ti in tracks.indices where !matchedTracks.contains(ti) {
            let rect = tracks[ti].object.rect
            if clippedHints.contains(where: { DetectionMath.overlapRatio($0, inside: rect) >= 0.5 }) {
                // Xe vẫn còn đó nhưng bị cắt mép ROI -> giữ sống, không đổi hình học
                tracks[ti].lastSeen = now
                tracks[ti].misses = 0
            } else if coverage.contains(CGPoint(x: rect.midX, y: rect.midY)) {
                // Lượt này nhìn thấy vùng đó mà không thấy xe -> tính là hụt
                tracks[ti].misses += 1
            }
            // Ngoài vùng nhìn của lượt này: không phạt, chờ lượt full-frame
        }

        // 3. Detection mới
        for (di, d) in detections.enumerated() where !matchedDets.contains(di) {
            tracks.append(Track(object: d, lastSeen: now, misses: 0))
        }

        // 4. Hết hạn
        tracks.removeAll { t in
            let age = now - t.lastSeen
            return (t.misses >= maxMisses && age > holdSeconds) || age > maxAgeSeconds
        }

        // 5. Loại track trùng nhau (ROI và full-frame có thể sinh 2 track cho cùng 1 xe)
        tracks = DetectionMath.suppress(
            tracks,
            iouThreshold: dedupeIoU,
            maxResults: maxTracks,
            rect: { $0.object.rect },
            score: { $0.object.confidence }
        )

        return tracks.map {
            DetectedObject(
                rect: $0.object.rect,
                label: $0.object.label,
                confidence: $0.object.confidence,
                distanceMeters: quantize($0.object.distanceMeters)
            )
        }
    }

    private func blend(_ track: Track, with det: DetectedObject, now: CFTimeInterval) -> Track {
        let a = positionAlpha
        let o = track.object.rect
        let n = det.rect
        let rect = CGRect(
            x: o.minX + (n.minX - o.minX) * a,
            y: o.minY + (n.minY - o.minY) * a,
            width: o.width + (n.width - o.width) * a,
            height: o.height + (n.height - o.height) * a
        )
        let dist = track.object.distanceMeters + (det.distanceMeters - track.object.distanceMeters) * distanceAlpha
        return Track(
            object: DetectedObject(rect: rect, label: det.label, confidence: det.confidence, distanceMeters: dist),
            lastSeen: now,
            misses: 0
        )
    }

    private func quantize(_ meters: Float) -> Float {
        guard distanceStep > 0, meters.isFinite else { return meters }
        return (meters / distanceStep).rounded() * distanceStep
    }
}

// MARK: - Detector

class TFLiteDetector {
    private var interpreter: Interpreter?

    /// Trả về danh sách xe (toạ độ ảnh đứng chuẩn hoá) kèm hướng đã dùng để detect.
    /// Người nhận phải so khớp hướng này với hướng hiện tại trước khi vẽ.
    var onObjectsDetected: (([DetectedObject], AVCaptureVideoOrientation) -> Void)?

    private let processingQueue = DispatchQueue(label: "com.dashcam.tflite.processing", qos: .userInitiated)
    private let stateLock = NSLock()
    private var isProcessing = false

    // Model
    private let numAnchors = 19206
    private let numClasses = 90
    private let confidenceThreshold: Float = 0.32
    private let iouThreshold: Float = 0.40
    private static let vehicleClasses: [(id: Int, label: String)] = [
        (2, "Car"), (3, "Motorcycle"), (5, "Bus"), (7, "Truck")
    ]

    // ROI vuông + full-frame xen kẽ
    private let roiCenterX: CGFloat = 0.5
    private let roiCenterY: CGFloat = 0.58   // >0.5: dịch ROI xuống thấp (bỏ bớt trời)
    private let fullFrameEvery = 4           // Cứ 4 lượt inference thì 1 lượt full-frame (lượt đầu luôn là full-frame)
    private var inferenceCount = 0
    private var lastOrientation: AVCaptureVideoOrientation?

    // Khoảng cách
    private let distanceStepMeters: Float = 0.5   // 1.0 / 2.0 / 5.0 nếu muốn thô hơn
    private let focalLengthFactor: CGFloat = 0.85 // Hiệu chuẩn theo CẠNH DÀI của ảnh (không đổi theo hướng)
    private let realVehicleHeightMeters: CGFloat = 1.55
    private let maxTrackingDistanceMeters: Float = 115.0

    // Bộ lọc làn đường (toạ độ pixel, độc lập tỉ lệ khung hình)
    private let vanishingX: CGFloat = 0.52               // Lái xe bên phải: lệch nhẹ sang phải
    private let vanishingYPortrait: CGFloat = 0.32       // Đường chân trời (chuẩn hoá theo chiều cao ảnh đứng)
    private let vanishingYLandscape: CGFloat = 0.45      // Cần hiệu chuẩn theo vị trí gắn máy thực tế
    private let laneHalfWidthMeters: CGFloat = 1.9
    private let cameraHeightMeters: CGFloat = 1.4
    private let minHalfWidthFraction: CGFloat = 0.06     // Nửa bề rộng tối thiểu (theo chiều rộng ảnh) tại đường chân trời
    private let minDyBelowHorizonFraction: CGFloat = 0.03
    private var laneSlope: CGFloat { laneHalfWidthMeters / cameraHeightMeters }

    private let tracker: DetectionTracker

    // Buffer dùng lại giữa các lượt
    private var rgbFloatBuffer = [Float32](repeating: 0, count: detectorInputSize * detectorInputSize * 3)
    private var inputPixelBuffer: CVPixelBuffer?
    private let blackBackground = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
        .cropped(to: CGRect(x: 0, y: 0, width: detectorInputSize, height: detectorInputSize))
    private let rgbColorSpace = CGColorSpaceCreateDeviceRGB()

    private lazy var anchors: [AnchorBox] = Self.generateEfficientDetAnchors()

    /// Bật để ghi ảnh 320x320 thực tế đưa vào model ra thư mục tmp (kiểm tra hướng/ROI).
    private static let debugDumpInput = false

    private let ciContext: CIContext = {
        if #available(iOS 16.0, *) {
            return CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
        } else {
            return CIContext(options: [.useSoftwareRenderer: false])
        }
    }()

    init() {
        tracker = DetectionTracker(distanceStep: distanceStepMeters)
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            detectorInputSize,
            detectorInputSize,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &inputPixelBuffer
        )
        setupTFLiteDynamic()
        _ = anchors
    }

    private func setupTFLiteDynamic() {
        guard let modelPath = Bundle.main.path(forResource: "efficientdet_lite0", ofType: "tflite") else {
            print("⚠️ [TFLite] Không tìm thấy file efficientdet_lite0.tflite")
            return
        }

        var options = Interpreter.Options()
        var delegates: [Delegate] = []

        if #available(iOS 16.0, *) {
            var metalOptions = MetalDelegate.Options()
            metalOptions.isPrecisionLossAllowed = true
            metalOptions.waitType = .passive
            delegates.append(MetalDelegate(options: metalOptions))
        } else {
            options.threadCount = min(4, ProcessInfo.processInfo.activeProcessorCount)
        }

        do {
            interpreter = try Interpreter(modelPath: modelPath, options: options, delegates: delegates)
            try interpreter?.allocateTensors()
        } catch {
            print("❌ [TFLite] Lỗi khởi tạo Interpreter: \(error)")
        }
    }

    private static func generateEfficientDetAnchors() -> [AnchorBox] {
        let gridSizes: [Int] = [40, 20, 10, 5, 3]
        let strides: [Float] = [8.0, 16.0, 32.0, 64.0, 128.0]
        let inputSize = Float(detectorInputSize)
        let anchorScale: Float = 4.0

        let scaleMultipliers: [Float] = [1.0, pow(2.0, 1.0 / 3.0), pow(2.0, 2.0 / 3.0)]
        let aspectRatios: [(wRatio: Float, hRatio: Float)] = [
            (1.0, 1.0),
            (sqrt(2.0), 1.0 / sqrt(2.0)),
            (1.0 / sqrt(2.0), sqrt(2.0))
        ]

        var result: [AnchorBox] = []
        result.reserveCapacity(19206)

        for levelIdx in 0..<gridSizes.count {
            let grid = gridSizes[levelIdx]
            let stride = strides[levelIdx]
            let baseSize = stride * anchorScale

            for gy in 0..<grid {
                for gx in 0..<grid {
                    let cy = ((Float(gy) + 0.5) * stride) / inputSize
                    let cx = ((Float(gx) + 0.5) * stride) / inputSize

                    for s in scaleMultipliers {
                        let scaled = baseSize * s
                        for ar in aspectRatios {
                            let h = min(1.0, (scaled * ar.hRatio) / inputSize)
                            let w = min(1.0, (scaled * ar.wRatio) / inputSize)
                            result.append(AnchorBox(cy: cy, cx: cx, h: h, w: w))
                        }
                    }
                }
            }
        }
        return result
    }

    // MARK: Điểm vào

    func processFrame(pixelBuffer: CVPixelBuffer, orientation: AVCaptureVideoOrientation = .portrait) {
        guard interpreter != nil, beginProcessing() else { return }

        processingQueue.async { [weak self] in
            guard let self = self else { return }
            defer { self.endProcessing() }
            self.runInference(on: pixelBuffer, orientation: orientation)
        }
    }

    private func beginProcessing() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        if isProcessing { return false }
        isProcessing = true
        return true
    }

    private func endProcessing() {
        stateLock.lock()
        isProcessing = false
        stateLock.unlock()
    }

    private func runInference(on pixelBuffer: CVPixelBuffer, orientation: AVCaptureVideoOrientation) {
        guard let interpreter = interpreter else { return }

        // Đổi hướng: kết quả cũ không còn ý nghĩa -> xoá track, lượt tiếp theo là full-frame
        if orientation != lastOrientation {
            tracker.reset()
            inferenceCount = 0
            lastOrientation = orientation
        }

        let pass: InferencePass = (inferenceCount % fullFrameEvery == 0) ? .fullFrame : .roi
        inferenceCount += 1

        guard let prepared = prepareInput(from: pixelBuffer, orientation: orientation, pass: pass) else { return }

        do {
            try interpreter.copy(prepared.data, toInputAt: 0)
            try interpreter.invoke()
            guard interpreter.outputTensorCount >= 2 else { return }

            let scores = try interpreter.output(at: 0).data
            let boxes = try interpreter.output(at: 1).data
            let isLandscape = (orientation == .landscapeLeft || orientation == .landscapeRight)

            let decoded = decode(scores: scores, boxes: boxes, mapping: prepared.mapping, isLandscape: isLandscape)
            let tracked = tracker.update(
                detections: decoded.objects,
                clippedHints: decoded.clippedHints,
                coverage: prepared.mapping.coverage,
                now: CACurrentMediaTime()
            )
            onObjectsDetected?(tracked, orientation)
        } catch {
            print("❌ [TFLite] Lỗi Invoke: \(error)")
        }
    }

    // MARK: Tiền xử lý ảnh

    /// Xoay buffer (luôn ở hướng portrait) về ảnh "đứng thẳng" đúng với hướng người dùng đang cầm máy.
    private func orientedCIImage(from pixelBuffer: CVPixelBuffer, orientation: AVCaptureVideoOrientation) -> CIImage {
        let base = CIImage(cvPixelBuffer: pixelBuffer)
        let rotated: CIImage

        switch orientation {
        case .landscapeRight:
            rotated = base.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2))
        case .landscapeLeft:
            rotated = base.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
        default:
            rotated = base
        }

        let origin = rotated.extent.origin
        return rotated.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }

    private func prepareInput(
        from pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        pass: InferencePass
    ) -> (data: Data, mapping: InputMapping)? {
        guard let inputBuffer = inputPixelBuffer else { return nil }

        let oriented = orientedCIImage(from: pixelBuffer, orientation: orientation)
        let srcW = max(1.0, oriented.extent.width)
        let srcH = max(1.0, oriented.extent.height)
        let target = CGFloat(detectorInputSize)

        let finalImage: CIImage
        let mapping: InputMapping

        switch pass {
        case .roi:
            // Hình vuông cạnh = cạnh ngắn, cắt quanh (roiCenterX, roiCenterY), co đều về 320x320 (không méo, không viền)
            let side = min(srcW, srcH)
            let x0 = ((srcW - side) * roiCenterX).rounded().clamped(to: 0...(srcW - side))
            let yTop = ((srcH - side) * roiCenterY).rounded().clamped(to: 0...(srcH - side))
            let ciY = srcH - yTop - side                  // CIImage gốc dưới-trái
            let s = target / side

            finalImage = oriented
                .cropped(to: CGRect(x: x0, y: ciY, width: side, height: side))
                .transformed(by: CGAffineTransform(translationX: -x0, y: -ciY))
                .transformed(by: CGAffineTransform(scaleX: s, y: s))

            mapping = InputMapping(
                originX: x0, originY: yTop,
                padX: 0, padY: 0,
                scale: s,
                srcW: srcW, srcH: srcH,
                coverage: CGRect(x: x0 / srcW, y: yTop / srcH, width: side / srcW, height: side / srcH),
                clipLeft: x0 > 0.5,
                clipRight: x0 + side < srcW - 0.5,
                clipTop: yTop > 0.5,
                clipBottom: yTop + side < srcH - 0.5
            )

        case .fullFrame:
            // Letterbox: giữ tỉ lệ, nền đen
            let s = min(target / srcW, target / srcH)
            let offsetX = (target - srcW * s) * 0.5
            let offsetY = (target - srcH * s) * 0.5

            finalImage = oriented
                .transformed(by: CGAffineTransform(scaleX: s, y: s))
                .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))
                .composited(over: blackBackground)

            mapping = InputMapping(
                originX: 0, originY: 0,
                padX: offsetX, padY: offsetY,
                scale: s,
                srcW: srcW, srcH: srcH,
                coverage: CGRect(x: 0, y: 0, width: 1, height: 1),
                clipLeft: false, clipRight: false, clipTop: false, clipBottom: false
            )
        }

        // Render thẳng vào buffer 320x320 BGRA dùng lại (không qua CGImage/CGContext)
        ciContext.render(
            finalImage,
            to: inputBuffer,
            bounds: CGRect(x: 0, y: 0, width: detectorInputSize, height: detectorInputSize),
            colorSpace: rgbColorSpace
        )

        guard let data = rgbFloatData(from: inputBuffer) else { return nil }
        dumpDebugInputIfNeeded(pass: pass, orientation: orientation, buffer: inputBuffer)
        return (data, mapping)
    }

    /// BGRA 8-bit -> RGB Float32 [0..1]
    private func rgbFloatData(from buffer: CVPixelBuffer) -> Data? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let src = base.assumingMemoryBound(to: UInt8.self)
        let size = detectorInputSize
        let inv255: Float32 = 1.0 / 255.0

        rgbFloatBuffer.withUnsafeMutableBufferPointer { out in
            for y in 0..<size {
                let row = src + y * bytesPerRow
                var o = y * size * 3
                for x in 0..<size {
                    let p = row + x * 4
                    out[o + 0] = Float32(p[2]) * inv255  // R
                    out[o + 1] = Float32(p[1]) * inv255  // G
                    out[o + 2] = Float32(p[0]) * inv255  // B
                    o += 3
                }
            }
        }

        return rgbFloatBuffer.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private func dumpDebugInputIfNeeded(pass: InferencePass, orientation: AVCaptureVideoOrientation, buffer: CVPixelBuffer) {
        guard Self.debugDumpInput, inferenceCount % 30 == 1 else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        guard let png = ciContext.pngRepresentation(of: image, format: .RGBA8, colorSpace: rgbColorSpace) else { return }
        let name = "det_\(pass == .roi ? "roi" : "full")_\(orientation.rawValue).png"
        try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(name))
    }

    // MARK: Giải mã đầu ra

    private func sigmoid(_ x: Float) -> Float {
        if x >= 0 {
            return 1.0 / (1.0 + exp(-x))
        } else {
            let z = exp(x)
            return z / (1.0 + z)
        }
    }

    private func normalizeScore(_ raw: Float) -> Float {
        (raw < 0.0 || raw > 1.0) ? sigmoid(raw) : raw
    }

    private func decode(scores: Data, boxes: Data, mapping: InputMapping, isLandscape: Bool) -> DecodeResult {
        var result = DecodeResult()
        var candidates: [DetectedObject] = []

        scores.withUnsafeBytes { (sRaw: UnsafeRawBufferPointer) in
            boxes.withUnsafeBytes { (bRaw: UnsafeRawBufferPointer) in
                let s = sRaw.bindMemory(to: Float32.self)
                let b = bRaw.bindMemory(to: Float32.self)
                let total = min(numAnchors, anchors.count, s.count / numClasses, b.count / 4)

                for a in 0..<total {
                    let sBase = a * numClasses
                    var bestScore: Float = 0
                    var bestLabel: String?

                    // Chỉ xét các lớp phương tiện (nhanh hơn ~20 lần so với duyệt cả 90 lớp)
                    for v in Self.vehicleClasses {
                        let sc = normalizeScore(s[sBase + v.id])
                        if sc > bestScore {
                            bestScore = sc
                            bestLabel = v.label
                        }
                    }
                    guard bestScore >= confidenceThreshold, let label = bestLabel else { continue }

                    let bBase = a * 4
                    let ty = b[bBase + 0].clamped(to: -4.0...4.0)
                    let tx = b[bBase + 1].clamped(to: -4.0...4.0)
                    let th = b[bBase + 2].clamped(to: -4.0...2.0)
                    let tw = b[bBase + 3].clamped(to: -4.0...2.0)

                    let anchor = anchors[a]
                    let cy = ty * anchor.h + anchor.cy
                    let cx = tx * anchor.w + anchor.cx
                    let h = exp(th) * anchor.h
                    let w = exp(tw) * anchor.w

                    let xMin = CGFloat(cx - w * 0.5)
                    let yMin = CGFloat(cy - h * 0.5)
                    let xMax = CGFloat(cx + w * 0.5)
                    let yMax = CGFloat(cy + h * 0.5)

                    let rect = mapping.uprightRect(xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax)

                    // Box chạm mép bị cắt của ROI: chiều cao không đáng tin -> không đo khoảng cách
                    if mapping.touchesClippedEdge(xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax) {
                        if rect.width > 0.02, rect.height > 0.02 { result.clippedHints.append(rect) }
                        continue
                    }

                    // Lọc box nhiễu quá nhỏ hoặc tràn khung
                    guard rect.width > 0.025, rect.height > 0.025,
                          !(rect.width > 0.90 && rect.height > 0.90) else { continue }

                    guard !isOwnDashboardOrHood(rect),
                          isInSameDirectionLane(rect, srcW: mapping.srcW, srcH: mapping.srcH, isLandscape: isLandscape)
                    else { continue }

                    let distance = estimateDistanceMeters(rect: rect, label: label, srcW: mapping.srcW, srcH: mapping.srcH)
                    guard distance <= maxTrackingDistanceMeters else { continue }

                    candidates.append(DetectedObject(
                        rect: rect,
                        label: label,
                        confidence: bestScore,
                        distanceMeters: distance
                    ))
                }
            }
        }

        result.objects = DetectionMath.suppress(
            candidates,
            iouThreshold: iouThreshold,
            maxResults: 6,
            rect: { $0.rect },
            score: { $0.confidence }
        )
        return result
    }

    // MARK: Bộ lọc hình học

    /// Loại taplo / capô xe của chính mình (sát đáy khung hình đứng)
    private func isOwnDashboardOrHood(_ rect: CGRect) -> Bool {
        (rect.maxY > 0.90 && rect.width > 0.65) || rect.minY > 0.86
    }

    /// Hành lang làn đường hình phễu tính bằng pixel quanh điểm triệt tiêu:
    /// nửa bề rộng = minHalf + (khoảng cách dưới đường chân trời) * (nửa làn / độ cao camera).
    /// Không phụ thuộc tỉ lệ khung hình nên dùng chung cho dọc và ngang.
    private func isInSameDirectionLane(_ rect: CGRect, srcW: CGFloat, srcH: CGFloat, isLandscape: Bool) -> Bool {
        guard rect.maxY <= 0.95 else { return false }

        let horizonY = (isLandscape ? vanishingYLandscape : vanishingYPortrait) * srcH
        let dy = rect.maxY * srcH - horizonY            // Điểm chạm mặt đường phải nằm dưới đường chân trời
        guard dy >= minDyBelowHorizonFraction * srcH else { return false }

        let px = rect.midX * srcW
        let halfWidth = minHalfWidthFraction * srcW + dy * laneSlope
        return abs(px - vanishingX * srcW) <= halfWidth
    }

    /// Pinhole: d = (H_thực * f) / h_px. Chuẩn hoá chiều cao box theo CẠNH DÀI của ảnh
    /// nên cùng một xe cho cùng một khoảng cách dù cầm dọc hay ngang.
    private func estimateDistanceMeters(rect: CGRect, label: String, srcW: CGFloat, srcH: CGFloat) -> Float {
        let heightNormLong = max(0.015, rect.height * srcH / max(srcW, srcH))
        let objectHeight: CGFloat = (label == "Bus" || label == "Truck") ? 2.8 : realVehicleHeightMeters
        let raw = (focalLengthFactor * objectHeight) / heightNormLong
        guard raw.isFinite else { return 50.0 }
        return Float(max(1.0, min(raw, 150.0)))
    }
}

private extension Comparable {
    func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}

extension Data {
    func toArray<T>(type: T.Type) -> [T] {
        return self.withUnsafeBytes {
            guard let baseAddress = $0.baseAddress else { return [] }
            let pointer = baseAddress.assumingMemoryBound(to: T.self)
            return Array(UnsafeBufferPointer(start: pointer, count: self.count / MemoryLayout<T>.size))
        }
    }
}
