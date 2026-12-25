// File: Runner/aiDetectCar/VehicleDetector.swift
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import QuartzCore
import TensorFlowLite

// MARK: - VehicleDetector

private struct DecodeResult {
    var objects: [DetectedObject] = []
    var clippedHints: [CGRect] = []
}

/// Nhận diện xe (Car / Motorcycle / Bus / Truck) bằng EfficientDet-Lite0 (TFLite, 320x320): ROI vuông xen full-frame,
/// giải mã, lọc hình học, ước lượng khoảng cách (pinhole), rồi giao `DetectionTracker` gộp theo thời gian.
final class VehicleDetector {
    private var interpreter: Interpreter?

    /// Danh sách track (toạ độ ảnh đứng chuẩn hoá) kèm hướng đã dùng để detect.
    var onObjectsDetected: (([DetectedObject], AVCaptureVideoOrientation) -> Void)?

    /// Nửa bề rộng "cổng thô" quanh trục đường (mét). Chỉ để loại vật thể vô lý (xa hai bên, trên trời).
    /// Việc xác định cùng làn / khác làn do LaneEstimator + VehicleThreatAnalyzer đảm nhiệm.
    /// Khi có nhận diện làn: ~6.5 (thấy cả làn bên cạnh). Khi tắt: ~3.0.
    var corridorGateHalfWidthMeters: CGFloat = 3.0

    private let processingQueue = DispatchQueue(label: "com.dashcam.tflite.processing", qos: .userInitiated)
    private let stateLock = NSLock()
    private var isProcessing = false

    // Model
    private let numAnchors = EfficientDet.numAnchors
    private let numClasses = EfficientDet.numClasses
    private let confidenceThreshold: Float = 0.32
    private let iouThreshold: Float = 0.40
    private static let vehicleClasses: [(id: Int, label: String)] = [
        (2, "Car"), (3, "Motorcycle"), (5, "Bus"), (7, "Truck")
    ]
    private let isVehicleClass: [Bool] = (0..<90).map { [2, 3, 5, 7].contains($0) }

    // Chống nhầm biển báo / cổng vòm
    private let largeBoxWidthFraction: CGFloat = 0.40
    private let largeBoxMinScore: Float = 0.50
    private let minPixelAspect: CGFloat = 0.30
    private let maxPixelAspect: CGFloat = 3.2

    // ROI vuông + full-frame xen kẽ
    private let roiCenterX: CGFloat = 0.5
    private let roiCenterY: CGFloat = 0.58
    private let fullFrameEvery = 4
    private var inferenceCount = 0
    private var lastOrientation: AVCaptureVideoOrientation?

    // Khoảng cách
    private let distanceStepMeters: Float = 0.5
    private let realVehicleHeightMeters: CGFloat = 1.55
    private let maxTrackingDistanceMeters: Float = 115.0

    // Cổng hình học
    private let minHalfWidthFraction: CGFloat = 0.06
    private let minDyBelowHorizonFraction: CGFloat = 0.03

    private let tracker: DetectionTracker

    private var rgbFloatBuffer = [Float32](repeating: 0, count: EfficientDet.inputSize * EfficientDet.inputSize * 3)
    private var inputPixelBuffer: CVPixelBuffer?
    private let blackBackground = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
        .cropped(to: CGRect(x: 0, y: 0, width: EfficientDet.inputSize, height: EfficientDet.inputSize))
    private let rgbColorSpace = CGColorSpaceCreateDeviceRGB()

    private lazy var anchors: [EfficientDetAnchors.Box] = EfficientDetAnchors.generate()

    private let ciContext = CIContext.dashcamGPU()

    init() {
        tracker = DetectionTracker(distanceStep: distanceStepMeters)
        inputPixelBuffer = PixelBuffers.makeBGRA(width: EfficientDet.inputSize, height: EfficientDet.inputSize)
        setupTFLiteDynamic()
        _ = anchors
    }

    private func setupTFLiteDynamic() {
        guard let modelPath = Bundle.main.path(forResource: "efficientdet_lite0", ofType: "tflite") else {
            zLog("⚠️ [TFLite] Không tìm thấy file efficientdet_lite0.tflite")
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
            zLog("❌ [TFLite] Lỗi khởi tạo Interpreter: \(error)")
        }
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

    /// Lượt nhận diện trước chưa xong (để bộ điều phối không cấp thêm frame)
    var isBusy: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isProcessing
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
        let dbgT0 = CACurrentMediaTime()
        defer {
            let ms = (CACurrentMediaTime() - dbgT0) * 1000
            DebugTiming.record("car.total", ms)
        }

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
            let dbgV0 = CACurrentMediaTime()
            try interpreter.invoke()
            DebugTiming.record("car.invoke(TFLite)", (CACurrentMediaTime() - dbgV0) * 1000)
            guard interpreter.outputTensorCount >= 2 else { return }

            let scores = try interpreter.output(at: 0).data
            let boxes = try interpreter.output(at: 1).data

            let decoded = decode(scores: scores, boxes: boxes, mapping: prepared.mapping)
            let tracked = tracker.update(
                detections: decoded.objects,
                clippedHints: decoded.clippedHints,
                coverage: prepared.mapping.coverage,
                now: CACurrentMediaTime()
            )
            onObjectsDetected?(tracked, orientation)
        } catch {
            zLog("❌ [TFLite] Lỗi Invoke: \(error)")
        }
    }

    // MARK: Tiền xử lý ảnh

    private func prepareInput(
        from pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        pass: InferencePass
    ) -> (data: Data, mapping: InputMapping)? {
        guard let inputBuffer = inputPixelBuffer else { return nil }

        let oriented = FrameGeometry.uprightImage(from: pixelBuffer, orientation: orientation)
        let srcW = max(1.0, oriented.extent.width)
        let srcH = max(1.0, oriented.extent.height)
        let target = CGFloat(EfficientDet.inputSize)

        let finalImage: CIImage
        let mapping: InputMapping

        switch pass {
        case .roi:
            let side = min(srcW, srcH)
            let x0 = ((srcW - side) * roiCenterX).rounded().clamped(to: 0...(srcW - side))
            let yTop = ((srcH - side) * roiCenterY).rounded().clamped(to: 0...(srcH - side))
            let ciY = srcH - yTop - side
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

        ciContext.render(
            finalImage,
            to: inputBuffer,
            bounds: CGRect(x: 0, y: 0, width: EfficientDet.inputSize, height: EfficientDet.inputSize),
            colorSpace: rgbColorSpace
        )

        guard let data = rgbFloatData(from: inputBuffer) else { return nil }
        return (data, mapping)
    }

    private func rgbFloatData(from buffer: CVPixelBuffer) -> Data? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let src = base.assumingMemoryBound(to: UInt8.self)
        let size = EfficientDet.inputSize
        let inv255: Float32 = 1.0 / 255.0

        rgbFloatBuffer.withUnsafeMutableBufferPointer { out in
            for y in 0..<size {
                let row = src + y * bytesPerRow
                var o = y * size * 3
                for x in 0..<size {
                    let p = row + x * 4
                    out[o + 0] = Float32(p[2]) * inv255
                    out[o + 1] = Float32(p[1]) * inv255
                    out[o + 2] = Float32(p[0]) * inv255
                    o += 3
                }
            }
        }

        return rgbFloatBuffer.withUnsafeBufferPointer { Data(buffer: $0) }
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

    private func decode(scores: Data, boxes: Data, mapping: InputMapping) -> DecodeResult {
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

                    // Bước rẻ: chỉ 4 lớp phương tiện
                    for v in Self.vehicleClasses {
                        let sc = normalizeScore(s[sBase + v.id])
                        if sc > bestScore {
                            bestScore = sc
                            bestLabel = v.label
                        }
                    }
                    guard bestScore >= confidenceThreshold, let label = bestLabel else { continue }

                    // Cạnh tranh lớp: chỉ với số rất ít anchor vượt ngưỡng mới quét 86 lớp còn lại.
                    // Nếu biển báo / đèn giao thông / người... có điểm cao hơn thì đây không phải xe.
                    var lostToOtherClass = false
                    for cls in 0..<numClasses where !isVehicleClass[cls] {
                        if normalizeScore(s[sBase + cls]) > bestScore {
                            lostToOtherClass = true
                            break
                        }
                    }
                    if lostToOtherClass { continue }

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

                    if mapping.touchesClippedEdge(xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax) {
                        if rect.width > 0.02, rect.height > 0.02 { result.clippedHints.append(rect) }
                        continue
                    }

                    guard rect.width > 0.025, rect.height > 0.025,
                          !(rect.width > 0.90 && rect.height > 0.90) else { continue }

                    // Hình dạng: đuôi xe không quá bẹt/quá cao (cổng vòm, biển cổng chữ H)
                    let pixelAspect = (rect.width * mapping.srcW) / max(1, rect.height * mapping.srcH)
                    guard pixelAspect >= minPixelAspect, pixelAspect <= maxPixelAspect else { continue }

                    // Box rộng bất thường (biển vuông to, miệng hầm) phải có điểm cao hơn
                    if rect.width > largeBoxWidthFraction, bestScore < largeBoxMinScore { continue }

                    guard !isOwnDashboardOrHood(rect),
                          isInsideCorridorGate(rect, srcW: mapping.srcW, srcH: mapping.srcH)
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

    private func isOwnDashboardOrHood(_ rect: CGRect) -> Bool {
        (rect.maxY > 0.90 && rect.width > 0.65) || rect.minY > 0.86
    }

    /// Cổng thô hình phễu theo pixel quanh điểm triệt tiêu (độc lập tỉ lệ khung hình).
    private func isInsideCorridorGate(_ rect: CGRect, srcW: CGFloat, srcH: CGFloat) -> Bool {
        guard rect.maxY <= 0.95 else { return false }

        let horizonY = CameraCalibration.defaultHorizonFraction * srcH
        let dy = rect.maxY * srcH - horizonY
        guard dy >= minDyBelowHorizonFraction * srcH else { return false }

        let slope = corridorGateHalfWidthMeters / CameraCalibration.cameraHeightMeters
        let halfWidth = minHalfWidthFraction * srcW + dy * slope
        return abs(rect.midX * srcW - CameraCalibration.vanishingX * srcW) <= halfWidth
    }

    /// Pinhole, chuẩn hoá theo cạnh dài của ảnh nên không phụ thuộc hướng dọc/ngang.
    private func estimateDistanceMeters(rect: CGRect, label: String, srcW: CGFloat, srcH: CGFloat) -> Float {
        let heightNormLong = max(0.015, rect.height * srcH / max(srcW, srcH))
        let objectHeight: CGFloat = (label == "Bus" || label == "Truck") ? 2.8 : realVehicleHeightMeters
        let raw = (CameraCalibration.focalLengthFactor * objectHeight) / heightNormLong
        guard raw.isFinite else { return 50.0 }
        return Float(max(1.0, min(raw, 150.0)))
    }
}

// MARK: - EfficientDetAnchors

/// Hằng số của model EfficientDet-Lite0 (TFLite)
enum EfficientDet {
    static let inputSize = 320
    static let numAnchors = 19206
    static let numClasses = 90
}

/// Hộp neo (anchor) của EfficientDet-Lite0 320x320, sinh một lần khi khởi tạo detector
enum EfficientDetAnchors {
    struct Box {
        let cy: Float
        let cx: Float
        let h: Float
        let w: Float
    }

    static func generate() -> [Box] {
        let gridSizes: [Int] = [40, 20, 10, 5, 3]
        let strides: [Float] = [8.0, 16.0, 32.0, 64.0, 128.0]
        let inputSize = Float(EfficientDet.inputSize)
        let anchorScale: Float = 4.0

        let scaleMultipliers: [Float] = [1.0, pow(2.0, 1.0 / 3.0), pow(2.0, 2.0 / 3.0)]
        let aspectRatios: [(wRatio: Float, hRatio: Float)] = [
            (1.0, 1.0),
            (sqrt(2.0), 1.0 / sqrt(2.0)),
            (1.0 / sqrt(2.0), sqrt(2.0))
        ]

        var result: [Box] = []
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
                            result.append(Box(cy: cy, cx: cx, h: h, w: w))
                        }
                    }
                }
            }
        }
        return result
    }
}

// MARK: - InputMapping

enum InferencePass {
    case roi        // Hình vuông cắt từ ảnh, giữ nguyên độ phân giải (tốt cho xe xa)
    case fullFrame  // Toàn khung hình letterbox (bắt xe gần / xe ở rìa)
}

/// Mô tả cách tensor 320x320 được lấy ra từ ảnh đứng thẳng, dùng để ánh xạ ngược box.
struct InputMapping {
    let originX: CGFloat
    let originY: CGFloat
    let padX: CGFloat
    let padY: CGFloat
    let scale: CGFloat
    let srcW: CGFloat
    let srcH: CGFloat
    let coverage: CGRect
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

    func uprightRect(xMin: CGFloat, yMin: CGFloat, xMax: CGFloat, yMax: CGFloat) -> CGRect {
        let t = CGFloat(EfficientDet.inputSize)
        func ux(_ v: CGFloat) -> CGFloat { ((originX + (v * t - padX) / scale) / srcW).clamped(to: 0...1) }
        func uy(_ v: CGFloat) -> CGFloat { ((originY + (v * t - padY) / scale) / srcH).clamped(to: 0...1) }
        let x0 = ux(xMin), x1 = ux(xMax)
        let y0 = uy(yMin), y1 = uy(yMax)
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
}
