// File: ios/Runner/Lane/LaneEstimator.swift
import Foundation
import CoreImage
import CoreGraphics
import AVFoundation
import QuartzCore

private let laneGridW = 256
private let laneGridH = 128
private let modelThreshold: UInt8 = 110

private func clampValue<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }

// MARK: - Kết quả

/// Hình dạng làn để vẽ overlay (toạ độ ảnh đứng chuẩn hoá, gốc trên-trái)
struct LaneOverlayShape {
    let left: [CGPoint]
    let right: [CGPoint]
    let version: Int
}

/// Hành lang làn đường của xe mình, trong hệ pixel của ảnh đứng thẳng.
/// x(y) = xBottom + k * (y - yBottom) + curveC * (1/dy - 1/dyBottom),  dy = y - horizonY
/// (hai số hạng đầu: đường thẳng từ thị giác / dự đoán; số hạng cuối: bù độ cong từ cảm biến quay)
struct LaneCorridor {
    enum Source: String {
        case hybrid          // Thấy cả hai vạch, CV và model đồng thuận
        case model           // Thấy cả hai vạch chỉ bằng model (frame model thuần)
        case vision          // Thấy cả hai vạch bằng CV (model không khả dụng / không thấy)
        case visionOneLine   // Thấy một vạch, suy ra vạch còn lại
        case trajectory      // Không thấy vạch: chỉ dự đoán từ hình học + cảm biến
    }

    let srcW: CGFloat
    let srcH: CGFloat
    let yBottom: CGFloat         // Đáy vùng làn (trên mép táp lô)
    let horizonY: CGFloat
    let farY: CGFloat            // Giới hạn xa nhìn thấy được (>= horizonY)
    let xLeft: CGFloat
    let xRight: CGFloat
    let kLeft: CGFloat
    let kRight: CGFloat
    let curveC: CGFloat
    let confidence: Int          // 1...100
    let source: Source
    let orientation: AVCaptureVideoOrientation
    let version: Int
    let timestamp: CFTimeInterval

    /// Biên trái/phải (chuẩn hoá theo chiều rộng ảnh) của làn tại hàng y chuẩn hoá
    func bounds(atNormalizedY yn: CGFloat) -> (left: CGFloat, right: CGFloat)? {
        let y = yn * srcH
        let dy = y - horizonY
        guard dy > 4 else { return nil }
        let dyBottom = max(1, yBottom - horizonY)
        let rawShift = curveC * (1.0 / dy - 1.0 / dyBottom)
        let shift = max(-0.25 * srcW, min(0.25 * srcW, rawShift))
        let l = xLeft + kLeft * (y - yBottom) + shift
        let r = xRight + kRight * (y - yBottom) + shift
        return (l / srcW, r / srcW)
    }

    /// Đa giác làn từ đáy (trên táp lô) tới đầu xa nhìn thấy được.
    /// Đầu xa KHÔNG vượt quá: đường chân trời, điểm hai vạch giao nhau (tránh tam giác ngược lên trời khi camera
    /// hướng lên cao), và đoạn mặt đường model nhìn thấy. Lấy mẫu đều theo khoảng cách thực (dy = f * h / Z)
    /// nên phần xa (cao tốc, đến ~200 m) vẫn đủ điểm.
    func overlayShape() -> LaneOverlayShape? {
        let f = CameraCalibration.focalLengthFactor * max(srcW, srcH)
        let h = CameraCalibration.cameraHeightMeters
        guard yBottom - horizonY > 20 else { return nil }

        var yLimit = max(horizonY + max(6, 0.004 * srcH), farY)
        let dk = kRight - kLeft
        if dk > 1e-4 {
            let yCross = yBottom - (xRight - xLeft) / dk      // Nơi bề rộng làn về 0
            yLimit = max(yLimit, yCross + 0.01 * srcH)
        }
        guard yBottom - yLimit > 0.03 * srcH else { return nil }

        var ys: [CGFloat] = [yBottom]
        for z: CGFloat in [3, 4.5, 6.5, 9, 13, 18, 25, 35, 50, 70, 100, 140, 200] {
            let y = horizonY + f * h / z
            if y < yBottom - 2 && y > yLimit { ys.append(y) }
        }
        ys.append(yLimit)
        ys.sort(by: >)                                         // gần -> xa

        var spaced: [CGFloat] = []
        for y in ys {
            if let last = spaced.last, last - y < 1.5 { continue }
            spaced.append(y)
        }

        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for y in spaced.reversed() {                           // xa -> gần
            let yn = y / srcH
            guard let b = bounds(atNormalizedY: yn), b.right - b.left > 0.002 else { continue }
            left.append(CGPoint(x: b.left, y: yn))
            right.append(CGPoint(x: b.right, y: yn))
        }
        guard left.count >= 2 else { return nil }
        return LaneOverlayShape(left: left, right: right, version: version)
    }
}

// MARK: - Bộ ước lượng lai

/// Nhận diện làn đường lai (Hybrid), ba nguồn bổ trợ nhau:
///
/// 1. Model CoreML (LaneModelDetector, Neural Engine): mặt nạ vạch kẻ (+ mặt nạ mặt đường).
/// 2. CV cổ điển (ridge + Hough có ràng buộc điểm triệt tiêu), có thể dùng mặt nạ model còn "tươi" để lọc nhiễu.
/// 3. Quỹ đạo từ cảm biến (yaw rate / tốc độ): bù độ cong hành lang, phương án cuối khi không thấy vạch.
///
/// Mỗi mức lấy mẫu (SamplingLevel) cho phép xử lý X% số frame; trong số đó `cvSupportPercent`% là frame CV + quỹ đạo,
/// phần còn lại là frame model (0 = model thuần, 100 = CV + quỹ đạo thuần).
///
/// Hình học tự thích nghi, không dựa hằng số cố định:
///  - Đường chân trời: từ độ nghiêng điện thoại (con quay/gia tốc kế), tinh chỉnh chậm bằng giao điểm hai vạch.
///  - Mép táp lô: từ mặt nạ "mặt đường" của model (hàng thấp nhất còn là đường).
///  - Trạng thái làn lưu theo pixel ảnh đứng tại hàng tham chiếu cố định nên ROI đổi không làm hỏng trạng thái.
final class LaneEstimator {
    private let roiTopBelowHorizon: CGFloat = 0.05
    private let nominalLaneWidthMeters: CGFloat = 3.5
    private let fallbackHalfWidthMeters: CGFloat = 1.75
    private let lineWidthMeters: CGFloat = 0.15
    private let refYFraction: CGFloat = 0.88               // Hàng tham chiếu để lưu x của hai vạch
    private let maxPoints = 4000

    private let queue = DispatchQueue(label: "com.dashcam.lane", qos: .utility)
    private let lock = NSLock()

    // Trạng thái dùng chung giữa luồng camera và queue (bảo vệ bằng `lock`)
    private var busy = false
    private var latest: LaneCorridor?
    private var version = 0
    private var _level: SamplingLevel = .medium
    private var _requestedPercent: Double?
    private var _cvSupportOverride: Int?
    private var _autoThrottle = true
    private var _overlayHz: Double = 6
    private var _freshWindow: CFTimeInterval = 1.5
    private var _stableBoost: Double = 0
    private var _usableLandscape = true
    private var _usablePortrait = true
    private var _lastModelUse: CFTimeInterval = 0

    // Chỉ dùng ở luồng camera (hàm process)
    private var laneSampler = FractionSampler()
    private var mixSampler = FractionSampler()
    private let governor = PowerGovernor()

    private let modelLandscape = LaneModelDetector(modelName: "LaneNetLandscape")
    private let modelPortrait = LaneModelDetector(modelName: "LaneNetPortrait")

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let rgb = CGColorSpaceCreateDeviceRGB()
    private var smallBuffer: CVPixelBuffer?

    // Bộ nhớ đệm phân tích (chỉ dùng trên `queue`)
    private var luma = [UInt8](repeating: 0, count: laneGridW * laneGridH)
    private var yellow = [Bool](repeating: false, count: laneGridW * laneGridH)
    private var rowMean = [Int](repeating: 0, count: laneGridH)
    private var rowHit = [Bool](repeating: false, count: laneGridH)
    private var rowHitCV = [Bool](repeating: false, count: laneGridH)
    private var ptX: [Float] = []
    private var ptY: [Float] = []
    private var ptW: [Float] = []
    private var ptSrc: [UInt8] = []          // 0 = ridge CV, 1 = model
    private var acc: [Float] = []
    private var modelGrid = [UInt8](repeating: 0, count: laneGridW * laneGridH)
    private var rowCovered = [Bool](repeating: false, count: laneGridH)

    // Trạng thái ước lượng (chỉ dùng trên `queue`)
    private var modelOutput: LaneModelOutput?
    private var stableRuns = 0
    private var horizonBiasFrac: CGFloat = 0                                   // Hiệu chỉnh chân trời học từ giao điểm hai vạch
    private var dashTopFrac: CGFloat = LaneTuning.defaultDashboardTopFraction   // Mép táp lô (tỉ lệ chiều cao)
    private var roadFarY: CGFloat?

    /// Hình học lưới CV <-> pixel ảnh đứng
    private struct GridGeom {
        let yTop: CGFloat
        let sx: CGFloat
        let sy: CGFloat
        let horizonY: CGFloat
        let camH: CGFloat
        var slopeScale: CGFloat { sx / sy }       // dx_lưới/dy_lưới = độ dốc_pixel * slopeScale
    }

    private struct FramePlan {
        var runModel: Bool
        var useRidge: Bool
        var useModelPoints: Bool
        var useMaskWeight: Bool
        var useSensor: Bool
    }

    private struct LineFit {
        var xb: CGFloat                  // x lưới tại hàng đáy lưới
        var k: CGFloat                   // độ dốc lưới
        var quality: CGFloat
        var cvCoverage: CGFloat = 0
        var modelCoverage: CGFloat = 0
        var coveredRows: Int = 0
    }

    private struct Measurement {
        var left: LineFit?
        var right: LineFit?
        var contrastStd: CGFloat = 0
        var meanLuma: CGFloat = 0
    }

    private struct Smoothed {
        var xL: CGFloat                  // pixel ảnh đứng tại hàng tham chiếu
        var kL: CGFloat                  // dx/dy pixel
        var xR: CGFloat
        var kR: CGFloat
        var width: CGFloat
        var quality: CGFloat
        var widthScore: CGFloat
        var agree: CGFloat
        var jitter: CGFloat
        var samples: Int
        var lastVisionTime: CFTimeInterval
        var bothLines: Bool
    }

    private var state: Smoothed?
    private var pendingJumps = 0
    private var stateOrientation: AVCaptureVideoOrientation?

    init() {
        CVPixelBufferCreate(
            kCFAllocatorDefault, laneGridW, laneGridH, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &smallBuffer
        )
    }

    // MARK: API

    /// Mức tần suất người dùng chọn (aiDetectLane). `.turnOff` tắt hẳn và giải phóng model.
    var frequency: SamplingLevel {
        get { lock.lock(); defer { lock.unlock() }; return _level }
        set {
            lock.lock()
            let old = _level
            _level = newValue
            if old == .turnOff { _usableLandscape = true; _usablePortrait = true }
            lock.unlock()
            guard old != newValue else { return }
            if newValue == .turnOff {
                reset()
                queue.async { [weak self] in
                    self?.modelLandscape.unload()
                    self?.modelPortrait.unload()
                }
            }
        }
    }

    /// % frame được xử lý do Dart yêu cầu (nil = giữa vùng của mức). Luôn bị kẹp trong vùng của mức đã chọn.
    var requestedPercent: Double? {
        get { lock.lock(); defer { lock.unlock() }; return _requestedPercent }
        set { lock.lock(); _requestedPercent = newValue; lock.unlock() }
    }

    /// Ghi đè `SamplingLevel.cvSupportPercent` lúc chạy (0...100) để thử nghiệm; nil = dùng giá trị của mức.
    var cvSupportOverride: Int? {
        get { lock.lock(); defer { lock.unlock() }; return _cvSupportOverride }
        set { lock.lock(); _cvSupportOverride = newValue; lock.unlock() }
    }

    /// true: tự hạ mức khi máy nóng / Low Power. false: Dart tự điều phối.
    var autoThrottle: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _autoThrottle }
        set { lock.lock(); _autoThrottle = newValue; lock.unlock() }
    }

    /// Tần suất dựng lại đa giác làn để vẽ (Hz, ước theo 30 fps)
    var overlayRefreshHz: Double {
        lock.lock(); defer { lock.unlock() }
        return _overlayHz
    }

    /// true nếu mặt nạ model đã được dùng trong vài giây gần đây
    var isModelActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return CACurrentMediaTime() - _lastModelUse < 4.0
    }

    func reset() {
        lock.lock()
        latest = nil
        _stableBoost = 0
        lock.unlock()
        queue.async { [weak self] in
            self?.state = nil
            self?.pendingJumps = 0
            self?.modelOutput = nil
            self?.stableRuns = 0
            self?.roadFarY = nil
        }
    }

    /// Gọi mỗi frame từ queue camera; tự lấy mẫu theo % frame và bỏ qua nếu lượt trước chưa xong.
    /// - Parameter cameraElevationRad: góc ngẩng của trục camera so với phương ngang (dương = ngẩng lên), nil nếu chưa biết
    func process(
        pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        egoSpeedMps: Double,
        curvature: Double,
        cameraElevationRad: Double?
    ) {
        let now = CACurrentMediaTime()
        let landscape = FrameGeometry.isLandscape(orientation)

        lock.lock()
        let level = _level
        let requested = _requestedPercent
        let cvOverride = _cvSupportOverride
        let throttle = _autoThrottle
        let boost = _stableBoost
        let usable = landscape ? _usableLandscape : _usablePortrait
        lock.unlock()

        guard level != .turnOff else { return }

        // 1. Có xử lý frame này không (đúng X% số frame; đứng yên thì thưa hơn)
        var pct = governor.effectivePercent(level: level, requested: requested, autoThrottle: throttle, now: now)
        if egoSpeedMps < 1.0 { pct *= 0.34 }
        guard laneSampler.next(percent: pct) else { return }

        lock.lock()
        if busy { lock.unlock(); return }
        busy = true
        _overlayHz = max(1.0, pct / 100.0 * 30.0)
        _freshWindow = max(1.5, 3.0 / _overlayHz)
        let overlayHz = _overlayHz
        lock.unlock()

        // 2. Frame này là model hay CV + quỹ đạo
        var cvSupport = Double(clampValue(cvOverride ?? level.cvSupportPercent, 0, 100))
        if !usable { cvSupport = 100 }                                           // Chưa có file model: chỉ CV
        if throttle && cvSupport < 100 && governor.isCritical(now: now) { cvSupport = 100 }   // Quá nóng: bỏ model

        let pureModel = cvSupport <= 0
        var effectiveCv = cvSupport
        if LaneTuning.adaptiveStability && cvSupport > 0 && cvSupport < 100 && boost > 0 {
            effectiveCv += (100 - effectiveCv) * boost                          // Làn ổn định: thêm frame CV (rẻ hơn)
        }
        let isCVFrame = cvSupport >= 100 ? true : (pureModel ? false : mixSampler.next(percent: effectiveCv))

        let fuse = LaneTuning.fuseModelIntoCV
        let plan = FramePlan(
            runModel: !isCVFrame,
            useRidge: isCVFrame || (!pureModel && fuse),
            useModelPoints: !isCVFrame || fuse,
            useMaskWeight: fuse && (isCVFrame || !pureModel),
            useSensor: !pureModel
        )
        let hold = max(1.2, 3.0 / overlayHz)

        queue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.lock.lock()
                self.busy = false
                self.lock.unlock()
            }
            self.run(pixelBuffer: pixelBuffer, orientation: orientation,
                     egoSpeedMps: egoSpeedMps, curvature: curvature, elevation: cameraElevationRad,
                     now: now, plan: plan, holdSeconds: hold)
        }
    }

    func latestCorridor(for orientation: AVCaptureVideoOrientation) -> LaneCorridor? {
        lock.lock()
        defer { lock.unlock() }
        guard let c = latest, c.orientation == orientation,
              CACurrentMediaTime() - c.timestamp < _freshWindow else { return nil }
        return c
    }

    // MARK: Xử lý

    private func run(
        pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        egoSpeedMps: Double,
        curvature: Double,
        elevation: Double?,
        now: CFTimeInterval,
        plan: FramePlan,
        holdSeconds: CFTimeInterval
    ) {
        if stateOrientation != orientation {
            state = nil
            pendingJumps = 0
            modelOutput = nil
            stableRuns = 0
            horizonBiasFrac = 0
            dashTopFrac = LaneTuning.defaultDashboardTopFraction
            roadFarY = nil
            stateOrientation = orientation
        }

        let upright = FrameGeometry.uprightImage(from: pixelBuffer, orientation: orientation)
        let srcW = max(1, upright.extent.width)
        let srcH = max(1, upright.extent.height)
        let landscape = FrameGeometry.isLandscape(orientation)
        let camH = CameraCalibration.cameraHeightMeters
        let f = CameraCalibration.focalLengthFactor * max(srcW, srcH)

        // 1. Đường chân trời: từ độ ngẩng camera (IMU), cộng hiệu chỉnh học từ giao điểm hai vạch
        var imuHorizon = CameraCalibration.vanishingY(landscape: landscape) * srcH
        if LaneTuning.useIMUHorizon, let e = elevation {
            let elev = clampValue(e, -1.2, 1.2)
            imuHorizon = srcH / 2 + f * CGFloat(tan(elev))
        }
        imuHorizon = clampValue(imuHorizon, 0.02 * srcH, 0.85 * srcH)
        let horizonY = clampValue(imuHorizon + horizonBiasFrac * srcH, 0.02 * srcH, 0.85 * srcH)

        // 2. Model (frame model): chạy trên Neural Engine, trên chính queue này
        let detector = landscape ? modelLandscape : modelPortrait
        if plan.runModel {
            if detector.prepare() {
                let band = detector.band(srcW: srcW, srcH: srcH, horizonY: horizonY, landscape: landscape)
                if let out = detector.infer(upright: upright, srcH: srcH, band: band,
                                            orientation: orientation, now: now),
                   out.looksSane {
                    modelOutput = out
                    absorbRoadExtent(out, srcH: srcH)
                }
            } else {
                lock.lock()
                if landscape { _usableLandscape = false } else { _usablePortrait = false }
                lock.unlock()
            }
        }

        // 3. Vùng quan tâm: từ chân trời tới mép táp lô
        let yTop = horizonY + roiTopBelowHorizon * srcH
        let yBot = min(0.97 * srcH, max(yTop + 60, dashTopFrac * srcH - 0.02 * srcH))
        guard yBot - yTop > 40 else { return }
        let roiH = yBot - yTop
        let sx = CGFloat(laneGridW) / srcW
        let sy = CGFloat(laneGridH) / roiH
        let geom = GridGeom(yTop: yTop, sx: sx, sy: sy, horizonY: horizonY, camH: camH)

        // 4. Chiếu mặt nạ model gần nhất lên lưới CV nếu còn đủ "tươi"
        //    Đường thẳng thì hình học vạch gần như không đổi theo thời gian; vào cua thì trôi nhanh -> hạn dùng ngắn.
        let maxAge: CFTimeInterval = abs(curvature) < 1.0 / 400 ? 2.5 : 0.8
        var modelHealthy = false
        if (plan.useModelPoints || plan.useMaskWeight),
           let mo = modelOutput, mo.orientation == orientation, now - mo.timestamp <= maxAge {
            modelHealthy = projectModel(mo, yTop: yTop, sx: sx, sy: sy)
        }
        if modelHealthy {
            lock.lock(); _lastModelUse = now; lock.unlock()
        }

        // 5. CV: crop ROI -> ảnh 256x128 (bỏ qua nếu frame này không dùng ridge)
        var smallBufferToUse: CVPixelBuffer?
        if plan.useRidge, let buf = smallBuffer {
            let scaled = upright
                .cropped(to: CGRect(x: 0, y: srcH - yBot, width: srcW, height: roiH))
                .transformed(by: CGAffineTransform(translationX: 0, y: -(srcH - yBot)))
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            ciContext.render(scaled, to: buf,
                             bounds: CGRect(x: 0, y: 0, width: laneGridW, height: laneGridH),
                             colorSpace: rgb)
            smallBufferToUse = buf
        }

        let vxPx = CameraCalibration.vanishingX * srcW
        let vxG = Float(vxPx * sx)
        let vyG = Float((horizonY - yTop) * sy)

        let m = measure(buffer: smallBufferToUse, geom: geom, vx: vxG, vy: vyG, plan: plan, maskHealthy: modelHealthy)

        // 6. Đổi sang pixel ảnh đứng tại hàng tham chiếu (độc lập với ROI)
        let refY = refYFraction * srcH
        let yBottomGrid = yTop + (CGFloat(laneGridH) - 0.5) / sy
        func toPx(_ l: LineFit) -> (x: CGFloat, k: CGFloat) {
            let kPx = l.k * sy / sx
            let xb = l.xb / sx
            return (xb + kPx * (refY - yBottomGrid), kPx)
        }

        let denomPx = max(10, refY - horizonY)
        let expectedW = nominalLaneWidthMeters * denomPx / camH

        var left = m.left.map(toPx)
        var right = m.right.map(toPx)
        var leftQ = m.left?.quality ?? 0
        var rightQ = m.right?.quality ?? 0
        var leftFit = m.left
        var rightFit = m.right

        var widthScore: CGFloat = 1
        if let l = left, let r = right {
            let ratio = (r.x - l.x) / expectedW
            if ratio < 0.45 || ratio > 2.3 {
                if leftQ >= rightQ { right = nil; rightFit = nil } else { left = nil; leftFit = nil }
            } else if ratio < 0.65 {
                widthScore = (ratio - 0.45) / 0.20
            } else if ratio > 1.5 {
                widthScore = (2.3 - ratio) / 0.8
            }
        }
        if right == nil { rightQ = 0 }
        if left == nil { leftQ = 0 }

        let agree = (modelHealthy && plan.useRidge) ? agreement(left: leftFit, right: rightFit) : 1

        let width0 = state?.width ?? expectedW
        var measured: (xL: CGFloat, kL: CGFloat, xR: CGFloat, kR: CGFloat, base: CGFloat, both: Bool)?
        if let l = left, let r = right {
            measured = (l.x, l.k, r.x, r.k, (leftQ + rightQ) / 2, true)
        } else if let l = left {
            let xr = l.x + width0
            measured = (l.x, l.k, xr, (xr - vxPx) / denomPx, 0.65 * leftQ, false)
        } else if let r = right {
            let xl = r.x - width0
            measured = (xl, (xl - vxPx) / denomPx, r.x, r.k, 0.65 * rightQ, false)
        }

        var accepted = false
        if let me = measured {
            if var s = state {
                let w = max(10, s.width)
                let jump = (abs(me.xL - s.xL) + abs(me.xR - s.xR)) / (2 * w)
                if jump > 0.5 && pendingJumps < 3 {
                    pendingJumps += 1           // Nhảy bất thường: chờ xác nhận thêm vài lượt (đổi làn / nhiễu)
                } else {
                    let snap = jump > 0.5
                    pendingJumps = 0
                    let a: CGFloat = snap ? 1.0 : 0.4
                    s.xL += (me.xL - s.xL) * a
                    s.kL += (me.kL - s.kL) * a
                    s.xR += (me.xR - s.xR) * a
                    s.kR += (me.kR - s.kR) * a
                    if me.both { s.width += ((me.xR - me.xL) - s.width) * a }
                    s.quality += (me.base - s.quality) * (snap ? 1.0 : 0.4)
                    s.widthScore += (widthScore - s.widthScore) * 0.4
                    s.agree += (agree - s.agree) * (snap ? 1.0 : 0.4)
                    s.jitter = snap ? 0.5 : (0.7 * s.jitter + 0.3 * min(jump, 1))
                    s.samples = snap ? 1 : s.samples + 1
                    s.lastVisionTime = now
                    s.bothLines = me.both
                    state = s
                    accepted = true
                }
            } else {
                let w = me.both ? (me.xR - me.xL) : width0
                state = Smoothed(
                    xL: me.xL, kL: me.kL, xR: me.xR, kR: me.kR,
                    width: w, quality: me.base, widthScore: widthScore, agree: agree,
                    jitter: 0, samples: 1, lastVisionTime: now, bothLines: me.both
                )
                accepted = true
            }

            // Học hiệu chỉnh chân trời: hai vạch thẳng, xe chạy thẳng, đủ độ phân kỳ -> giao điểm = đường chân trời
            if accepted, me.both, me.base > 0.6, egoSpeedMps > 3, abs(curvature) < 1.0 / 500, me.kR - me.kL > 0.3 {
                let yVP = refY - (me.xR - me.xL) / (me.kR - me.kL)
                if yVP > 0.05 * srcH && yVP < 0.85 * srcH {
                    let target = (yVP - imuHorizon) / srcH
                    horizonBiasFrac = clampValue(horizonBiasFrac + (target - horizonBiasFrac) * 0.03, -0.2, 0.2)
                }
            }
        }

        if let s = state, !accepted, now - s.lastVisionTime > holdSeconds {
            state = nil
        }

        // Số hạng bù độ cong từ cảm biến: shift(y) = C * (1/dy - 1/dyBottom), C = -f² κ h / 2 (κ>0: cua trái)
        let curveC: CGFloat = (plan.useSensor && egoSpeedMps >= 3.0) ? -(f * f * CGFloat(curvature) * camH / 2) : 0
        let absKappa = abs(curvature)

        var xL: CGFloat, kL: CGFloat, xR: CGFloat, kR: CGFloat
        var confidence: Int
        var source: LaneCorridor.Source

        if let s = state {
            xL = s.xL; kL = s.kL; xR = s.xR; kR = s.kR

            let hybridOK = modelHealthy && plan.useRidge && s.bothLines && s.agree >= 0.9
            if hybridOK {
                source = .hybrid
            } else if !plan.useRidge && s.bothLines {
                source = .model
            } else {
                source = s.bothLines ? .vision : .visionOneLine
            }

            let age = now - s.lastVisionTime
            let stability = exp(-s.jitter / 0.12)
            let egoInside: CGFloat = (vxPx >= s.xL && vxPx <= s.xR) ? 1.0 : 0.5
            var contrast: CGFloat = 1
            var light: CGFloat = 1
            if plan.useRidge {
                contrast = m.contrastStd < 8 ? 0.5 : (m.contrastStd < 14 ? 0.8 : 1.0)
                light = m.meanLuma < 30 ? 0.7 : 1.0
                if hybridOK {                      // Model thấy đồng thuận: ít phụ thuộc tương phản / ánh sáng của CV
                    contrast = max(contrast, 0.85)
                    light = max(light, 0.85)
                }
            }
            let turn: CGFloat = absKappa > 1.0 / 60 ? 0.55 : (absKappa > 1.0 / 120 ? 0.75 : 1.0)
            let decay: CGFloat = max(0, 1 - CGFloat(age / holdSeconds) * 0.7)
            let ramp = min(1, CGFloat(s.samples) / 3)

            let core = s.quality * (0.4 + 0.3 * s.widthScore + 0.2 * stability + 0.1 * egoInside)
            let score = core * contrast * light * turn * decay * ramp * s.agree
            confidence = max(1, min(100, Int((score * 100).rounded())))

            let steady = (source == .hybrid || source == .model) && confidence >= 75 && s.jitter < 0.05
            if steady { stableRuns += 1 } else { stableRuns = 0 }
        } else if plan.useSensor {
            // Không có vạch: hành lang suy ra từ hình học (nửa làn / độ cao camera) + cảm biến
            let half = fallbackHalfWidthMeters * denomPx / camH
            xL = vxPx - half
            xR = vxPx + half
            kL = (xL - vxPx) / denomPx
            kR = (xR - vxPx) / denomPx
            source = .trajectory
            // Chỉ ở mức "rất thấp" (<= 20) để ngưỡng tin cậy cao không tin phép đoán này
            if egoSpeedMps >= 13.9 && absKappa < 1.0 / 800 {
                confidence = 20
            } else if egoSpeedMps >= 8 {
                confidence = 12
            } else {
                confidence = 5
            }
            stableRuns = 0
        } else {
            // Model thuần: không thấy vạch thì không có làn (không đoán bằng quỹ đạo)
            stableRuns = 0
            lock.lock()
            latest = nil
            _stableBoost = 0
            lock.unlock()
            return
        }

        let boost: Double = stableRuns >= 20 ? 0.75 : (stableRuns >= 8 ? 0.5 : 0)

        let corridorVersion: Int
        lock.lock()
        version += 1
        corridorVersion = version
        _stableBoost = boost
        lock.unlock()

        let farY: CGFloat = LaneTuning.clipOverlayToRoadExtent
            ? max(horizonY, min(roadFarY ?? horizonY, yBottomGrid - 0.05 * srcH))
            : horizonY

        let corridor = LaneCorridor(
            srcW: srcW, srcH: srcH,
            yBottom: yBottomGrid,
            horizonY: horizonY,
            farY: farY,
            xLeft: xL + kL * (yBottomGrid - refY),
            xRight: xR + kR * (yBottomGrid - refY),
            kLeft: kL,
            kRight: kR,
            curveC: curveC,
            confidence: confidence,
            source: source,
            orientation: orientation,
            version: corridorVersion,
            timestamp: now
        )

        lock.lock()
        latest = corridor
        lock.unlock()
    }

    // MARK: Táp lô & đoạn đường nhìn thấy

    private func absorbRoadExtent(_ out: LaneModelOutput, srcH: CGFloat) {
        guard let r = out.road else { return }
        if !r.reachesBandBottom {
            dashTopFrac += (r.nearY / srcH - dashTopFrac) * 0.15
        } else if out.band.maxY >= srcH - 2 {
            dashTopFrac += (0.995 - dashTopFrac) * 0.15        // Mặt đường chạm đáy khung: không có táp lô trong ảnh
        }
        dashTopFrac = clampValue(dashTopFrac, 0.45, 1.0)
        if let old = roadFarY {
            roadFarY = old + (r.farY - old) * 0.3
        } else {
            roadFarY = r.farY
        }
    }

    // MARK: Trộn model

    /// Chiếu mặt nạ model (toạ độ model) lên lưới CV 256x128. Trả về true nếu model "khoẻ"
    /// (thấy vạch ở ít nhất ~12% số hàng nó phủ). Nếu không khoẻ, CV chạy với trọng số gốc.
    private func projectModel(_ mo: LaneModelOutput, yTop: CGFloat, sx: CGFloat, sy: CGFloat) -> Bool {
        let gw = laneGridW, gh = laneGridH
        let mw = mo.width, mh = mo.height
        let kx = CGFloat(mw) / mo.band.width      // pixel model trên mỗi pixel ảnh đứng
        let ky = CGFloat(mh) / mo.band.height
        let hSpan = min(3, max(1, Int(ceil(kx / sx))))
        let vSpan = min(4, max(1, Int(ceil(ky / sy))))

        var colStart = [Int](repeating: -1, count: gw)
        for gx in 0..<gw {
            let s = Int(((CGFloat(gx) / sx) - mo.band.minX) * kx)
            colStart[gx] = (s >= 0 && s < mw) ? s : -1
        }

        var covered = 0
        var evidence = 0
        mo.mask.withUnsafeBufferPointer { mask in
            for gy in 0..<gh {
                let ys = Int((yTop + CGFloat(gy) / sy - mo.band.minY) * ky)
                guard ys >= 0 && ys < mh else {
                    rowCovered[gy] = false
                    continue
                }
                rowCovered[gy] = true
                covered += 1
                let yEnd = min(ys + vSpan, mh)
                var rowHasLine = false
                let base = gy * gw
                for gx in 0..<gw {
                    let xs = colStart[gx]
                    if xs < 0 { modelGrid[base + gx] = 0; continue }
                    let xEnd = min(xs + hSpan, mw)
                    var best: UInt8 = 0
                    var yy = ys
                    while yy < yEnd {
                        let rb = yy * mw
                        var xx = xs
                        while xx < xEnd {
                            let v = mask[rb + xx]
                            if v > best { best = v }
                            xx += 1
                        }
                        yy += 1
                    }
                    modelGrid[base + gx] = best
                    if best >= modelThreshold { rowHasLine = true }
                }
                if rowHasLine { evidence += 1 }
            }
        }
        return covered >= 12 && Double(evidence) >= 0.12 * Double(covered)
    }

    /// Hệ số đồng thuận CV - model cho các vạch đã chọn (0.5...1.0)
    private func agreement(left: LineFit?, right: LineFit?) -> CGFloat {
        func factor(_ f: LineFit) -> CGFloat {
            if f.coveredRows < 10 { return 1 }                                  // Model phủ quá ít để phán xét
            if f.cvCoverage >= 0.25 && f.modelCoverage >= 0.25 { return 1.0 }   // Hai nguồn cùng thấy
            if f.modelCoverage >= 0.25 { return 0.9 }                           // Chỉ model thấy (vạch mờ)
            if f.cvCoverage >= 0.25 { return 0.6 }                              // Chỉ CV thấy: nghi mép lề / vết nứt
            return 0.5
        }
        let vals = [left, right].compactMap { $0 }.map(factor)
        guard !vals.isEmpty else { return 1 }
        return vals.reduce(0, +) / CGFloat(vals.count)
    }

    // MARK: Phân tích ảnh nhỏ

    private func measure(buffer: CVPixelBuffer?,
                         geom: GridGeom,
                         vx: Float,
                         vy: Float,
                         plan: FramePlan,
                         maskHealthy: Bool) -> Measurement {
        var result = Measurement()
        let gw = laneGridW, gh = laneGridH

        ptX.removeAll(keepingCapacity: true)
        ptY.removeAll(keepingCapacity: true)
        ptW.removeAll(keepingCapacity: true)
        ptSrc.removeAll(keepingCapacity: true)

        // 1. Độ sáng, cờ vàng, thống kê (chỉ khi dùng ridge)
        var ridgeThreshold = 16
        if plan.useRidge, let buffer = buffer {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return result }
            let bpr = CVPixelBufferGetBytesPerRow(buffer)
            let src = base.assumingMemoryBound(to: UInt8.self)

            var sum = 0
            var sumSq = 0
            for y in 0..<gh {
                let row = src + y * bpr
                var rs = 0
                for x in 0..<gw {
                    let p = row + x * 4
                    let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                    let l = (77 * r + 150 * g + 29 * b) >> 8
                    luma[y * gw + x] = UInt8(l)
                    yellow[y * gw + x] = (r > 140 && g > 110 && r - b > 60 && g - b > 35)
                    rs += l
                    sumSq += l * l
                }
                rowMean[y] = rs / gw
                sum += rs
            }
            let n = Float(gw * gh)
            let mean = Float(sum) / n
            let std = max(0, Float(sumSq) / n - mean * mean).squareRoot()
            result.contrastStd = CGFloat(std)
            result.meanLuma = CGFloat(mean)
            ridgeThreshold = max(16, Int(0.55 * std))
        }

        // 2. Điểm ứng viên
        let useMask = maskHealthy
        scan: for y in 0..<gh {
            let covered = useMask && rowCovered[y]
            let rowBase = y * gw

            // Bề rộng vạch kỳ vọng (pixel lưới) theo khoảng cách tới chân trời -> nửa bề rộng bộ lọc.
            // (Ảnh đứng bị nén ngang mạnh nên vạch gần có thể rộng hơn nhiều so với giả định cũ.)
            let dyImg = max(8, geom.yTop + (CGFloat(y) + 0.5) / geom.sy - geom.horizonY)
            let widthGrid = lineWidthMeters * dyImg / geom.camH * geom.sx
            let hw = max(1, min(6, Int(widthGrid * 0.6 + 0.5)))

            if plan.useRidge {
                let brightLimit = rowMean[y] + 18
                for x in hw..<(gw - hw) {
                    let i = rowBase + x
                    let c = Int(luma[i])
                    let resp = 2 * c - Int(luma[i - hw]) - Int(luma[i + hw])
                    let isYellow = yellow[i]
                    if resp >= (isYellow ? ridgeThreshold / 2 : ridgeThreshold) && (c > brightLimit || isYellow) {
                        var w = Float(min(resp, 80)) / 80
                        if covered && plan.useMaskWeight { w *= 0.2 + 0.8 * Float(modelGrid[i]) / 255 }
                        ptX.append(Float(x))
                        ptY.append(Float(y))
                        ptW.append(w)
                        ptSrc.append(0)
                        if ptX.count >= maxPoints { break scan }
                    }
                }
            }

            if covered && plan.useModelPoints {
                let maxRun = 8 + 3 * hw                       // Bỏ qua mảng rộng bất thường (vạch qua đường, vệt bóng)
                var x = 0
                while x < gw {
                    if modelGrid[rowBase + x] >= modelThreshold {
                        var e = x
                        var s = 0
                        while e < gw && modelGrid[rowBase + e] >= modelThreshold {
                            s += Int(modelGrid[rowBase + e])
                            e += 1
                        }
                        let runW = e - x
                        if runW <= maxRun {
                            ptX.append(Float(x + e - 1) / 2)
                            ptY.append(Float(y))
                            ptW.append(0.9 * Float(s) / Float(runW) / 255)
                            ptSrc.append(1)
                            if ptX.count >= maxPoints { break scan }
                        }
                        x = e
                    } else {
                        x += 1
                    }
                }
            }
        }
        guard ptX.count >= 30 else { return result }

        // 3. Hough 2 tham số: x = xb + k * (y - yb). Quét độ dốc theo đơn vị PIXEL ẢNH ĐỨNG (±2, vạch làn thật ~1.25)
        //    rồi đổi sang độ dốc lưới bằng slopeScale, nên đúng cả khi ảnh đứng (lưới nén ngang 1.8x so với dọc).
        let slopeScale = Float(geom.slopeScale)
        let nK = 101
        let knMin: Float = -2.0
        let knStep: Float = 0.04
        let xStep: Float = 4
        let xOff = Float(2 * gw)
        let nX = Int((5 * Float(gw)) / xStep) + 1
        if acc.count != nK * nX {
            acc = [Float](repeating: 0, count: nK * nX)
        } else {
            for i in acc.indices { acc[i] = 0 }
        }

        let yb = Float(gh - 1)
        for p in 0..<ptX.count {
            let px = ptX[p]
            let dy = yb - ptY[p]
            let pw = ptW[p]
            var kn = knMin
            for ki in 0..<nK {
                let xb = px + kn * slopeScale * dy
                let idx = Int((xb + xOff) / xStep)
                if idx >= 0 && idx < nX { acc[ki * nX + idx] += pw }
                kn += knStep
            }
        }

        // 4. Tìm đỉnh mỗi bên, ràng buộc gần hướng hội tụ về điểm triệt tiêu
        let denom = yb - vy
        let minVotes: Float = 10
        var bestL: (v: Float, xb: Float, k: Float)?
        var bestR: (v: Float, xb: Float, k: Float)?
        let centerMargin = 0.03 * Float(gw)

        for ki in 0..<nK {
            let kn = knMin + Float(ki) * knStep
            let rowBase = ki * nX
            for xi in 1..<(nX - 1) {
                let raw = acc[rowBase + xi]
                if raw < 4 { continue }
                let v = raw + 0.5 * (acc[rowBase + xi - 1] + acc[rowBase + xi + 1])
                if v < minVotes { continue }
                let xb = Float(xi) * xStep - xOff
                let kExpN = ((xb - vx) / denom) / slopeScale
                if abs(kn - kExpN) > 0.30 + 0.35 * abs(kExpN) { continue }
                let kg = kn * slopeScale
                if xb < vx - centerMargin {
                    if bestL == nil || v > bestL!.v { bestL = (v, xb, kg) }
                } else if xb > vx + centerMargin {
                    if bestR == nil || v > bestR!.v { bestR = (v, xb, kg) }
                }
            }
        }

        let checkAgreement = useMask && plan.useRidge
        if let b = bestL { result.left = makeFit(xb: b.xb, k: b.k, yb: yb, checkAgreement: checkAgreement) }
        if let b = bestR { result.right = makeFit(xb: b.xb, k: b.k, yb: yb, checkAgreement: checkAgreement) }
        return result
    }

    /// Chất lượng đường thẳng: tỉ lệ hàng có điểm ứng viên sát đường TRONG PHẦN CÒN NẰM TRONG KHUNG HÌNH
    /// (ảnh đứng: vạch ra khỏi khung ở nửa dưới, không thể tính các hàng đó là "thiếu vạch"),
    /// phạt nhẹ nếu đoạn nhìn thấy quá ngắn. Và độ phủ riêng của CV / model trong vùng model phủ.
    private func makeFit(xb: Float, k: Float, yb: Float, checkAgreement: Bool) -> LineFit {
        for i in rowHit.indices { rowHit[i] = false; rowHitCV[i] = false }
        for p in 0..<ptX.count {
            let expected = xb + k * (ptY[p] - yb)
            if abs(ptX[p] - expected) <= 3.0 {
                let r = Int(ptY[p])
                rowHit[r] = true
                if ptSrc[p] == 0 { rowHitCV[r] = true }
            }
        }

        let gw = laneGridW
        var hits = 0
        var visible = 0
        for y in 0..<laneGridH {
            let ex = xb + k * (Float(y) - yb)
            if ex >= 3 && ex <= Float(gw - 4) {
                visible += 1
                if rowHit[y] { hits += 1 }
            }
        }
        let coverage = CGFloat(hits) / CGFloat(max(visible, 20))
        let lengthFactor = min(1, CGFloat(visible) / 40)
        var fit = LineFit(xb: CGFloat(xb), k: CGFloat(k),
                          quality: min(1, coverage / 0.55) * (0.5 + 0.5 * lengthFactor))

        if checkAgreement {
            var covered = 0, cvRows = 0, modelRows = 0
            for y in 0..<laneGridH where rowCovered[y] {
                covered += 1
                if rowHitCV[y] { cvRows += 1 }
                let ex = Int((xb + k * (Float(y) - yb)).rounded())
                var found = false
                var x = max(0, ex - 3)
                let xEnd = min(gw - 1, ex + 3)
                while x <= xEnd {
                    if modelGrid[y * gw + x] >= modelThreshold { found = true; break }
                    x += 1
                }
                if found { modelRows += 1 }
            }
            fit.coveredRows = covered
            if covered > 0 {
                fit.cvCoverage = CGFloat(cvRows) / CGFloat(covered)
                fit.modelCoverage = CGFloat(modelRows) / CGFloat(covered)
            }
        }
        return fit
    }
}
