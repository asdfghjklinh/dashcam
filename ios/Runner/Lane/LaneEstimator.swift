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
        case learned         // Không thấy vạch: dùng hai điểm bắt đầu làn + điểm hội tụ đã học
    }

    let srcW: CGFloat
    let srcH: CGFloat
    let yBottom: CGFloat         // Đáy vùng làn (trên mép táp lô)
    let dashY0: CGFloat?         // y mép táp lô (pixel) tại mép trái khung hình; nil = chưa học / không thấy
    let dashY1: CGFloat?         // ... tại mép phải khung hình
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

        func edgeX(_ y: CGFloat, left: Bool) -> CGFloat? {
            guard let b = bounds(atNormalizedY: y / srcH) else { return nil }
            return (left ? b.left : b.right) * srcW
        }
        func dashY(atX x: CGFloat) -> CGFloat? {
            guard let d0 = dashY0, let d1 = dashY1 else { return nil }
            return d0 + (d1 - d0) * min(max(x / srcW, 0), 1)
        }
        /// Đáy của một mép: điểm mép làn cắt đường mép táp lô (không vẽ lên táp lô), tối đa là yBottom
        func edgeBottom(left: Bool) -> CGFloat {
            var y = yBottom
            for _ in 0..<4 {
                guard let x = edgeX(y, left: left), let yd = dashY(atX: x) else { break }
                y = min(yBottom, yd - 0.006 * srcH)
            }
            return max(y, yLimit + 1)
        }
        let yBL = edgeBottom(left: true)
        let yBR = edgeBottom(left: false)
        let yCommon = min(yBL, yBR)
        guard yCommon - yLimit > 0.03 * srcH else { return nil }

        var ys: [CGFloat] = [yCommon]
        for z: CGFloat in [3, 4.5, 6.5, 9, 13, 18, 25, 35, 50, 70, 100, 140, 200] {
            let y = horizonY + f * h / z
            if y < yCommon - 2 && y > yLimit { ys.append(y) }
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

        // Hai điểm bắt đầu làn phía gần: mỗi mép kéo xuống tới mép táp lô của chính nó
        if let xl = edgeX(yBL, left: true), let xr = edgeX(yBR, left: false) {
            left[left.count - 1] = CGPoint(x: xl / srcW, y: yBL / srcH)
            right[right.count - 1] = CGPoint(x: xr / srcW, y: yBR / srcH)
        }
        return LaneOverlayShape(left: left, right: right, version: version)
    }
}

// MARK: - Bộ ước lượng lai

/// Nhận diện làn đường lai (Hybrid): CV tìm nhanh vùng có làn, model hiệu chỉnh chính xác.
///
///  - Frame CV (ridge + Hough): nếu có "mỏ neo" từ model còn tươi thì chỉ nhận đường gần vị trí model (không trôi sang
///    làn bên cạnh, không kéo lên trời); chưa có neo thì chạy tự do với độ tin cậy thấp hơn.
///  - Frame model: cắt bỏ trời / táp lô theo LaneTuning.crop(landscape:) (ngang 0/0, dọc portraitCropTop/Bottom) rồi LETTERBOX
///    vào đầu vào 16:9, chạy model, đổi ngược mặt nạ về toạ độ ảnh đứng để dựng làn. Kết quả model thành "mỏ neo" cho frame CV kế tiếp.
///  - Mẫu xen kẽ (cv:model) theo từng mức lấy mẫu (SamplingLevel.laneRunPattern) hoặc Dart ghi đè.
///  - Quỹ đạo cảm biến (yaw rate / tốc độ): bù độ cong, phương án cuối khi không thấy vạch (chỉ khi mẫu có CV).
///  - SceneCalibrator: học dần chân trời và mép táp lô của cảnh (lưu lại), học lại khi gắn lại máy; lên/xuống dốc thì đóng băng.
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
    private var _patternOverride: LaneRunPattern?
    private var _autoThrottle = true
    private var _overlayHz: Double = 6
    private var _freshWindow: CFTimeInterval = 1.5
    private var _stableBoost: Double = 0
    private var _modelUsable = true
    private var _lastModelUse: CFTimeInterval = 0
    private var _calibStatus = CalibrationStatus()

    // Chỉ dùng ở luồng camera (hàm process)
    private var cursor = PatternCursor()
    private let governor = PowerGovernor()

    private let detector = LaneModelDetector(modelName: "LaneNetLandscape")
    private let calibPortrait = SceneCalibrator(orientationClass: "portrait")
    private let calibLandscape = SceneCalibrator(orientationClass: "landscape")

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let rgb = CGColorSpaceCreateDeviceRGB()
    private var smallBuffer: CVPixelBuffer?

    // Bộ nhớ đệm phân tích (chỉ dùng trên `queue`)
    private var luma = [UInt8](repeating: 0, count: laneGridW * laneGridH)
    private var yellow = [Bool](repeating: false, count: laneGridW * laneGridH)
    private var rowMean = [Int](repeating: 0, count: laneGridH)
    private var rowHit = [Bool](repeating: false, count: laneGridH)
    private var ptX: [Float] = []
    private var ptY: [Float] = []
    private var ptW: [Float] = []
    private var acc: [Float] = []
    private var modelGrid = [UInt8](repeating: 0, count: laneGridW * laneGridH)
    private var rowCovered = [Bool](repeating: false, count: laneGridH)
    private var fitRequireCovered = false
    private var fitXMin: Float = 3
    private var fitXMax: Float = Float(laneGridW - 4)

    // Trạng thái ước lượng (chỉ dùng trên `queue`)
    private var stableRuns = 0
    private var dashTopFrac: CGFloat = LaneTuning.defaultDashboardTopFraction     // = min(dashEdgeL, dashEdgeR), dùng cho ROI
    private var dashEdgeL: CGFloat = LaneTuning.defaultDashboardTopFraction       // y mép táp lô tại mép trái / chiều cao ảnh
    private var dashEdgeR: CGFloat = LaneTuning.defaultDashboardTopFraction
    private var roadFarY: CGFloat?
    private var modelFrameCount = 0
    private var probeCount = 0
    /// Tỉ lệ bề rộng làn đo được / bề rộng kỳ vọng từ (f = 0.85 * cạnh dài, cao camera 1.4 m). Học từ model: video/ống kính
    /// khác giả định (vd video dọc cắt từ video ngang, camera cao thấp khác) thì bề rộng làn kỳ vọng sai và bị loại nhầm.
    private var widthScale: CGFloat = 1
    private var widthLearned = false
    private var dbgModelNote = ""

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
        var useSensor: Bool
    }

    /// Vùng chấp nhận quanh mỏ neo (đơn vị lưới; độ dốc theo đơn vị pixel ảnh đứng)
    private struct Gate {
        var lxb: Float, lkn: Float
        var rxb: Float, rkn: Float
        var tolX: Float
        var tolK: Float
    }

    private struct LineFit {
        var xb: CGFloat                  // x lưới tại hàng đáy lưới
        var k: CGFloat                   // độ dốc lưới
        var quality: CGFloat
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
        var jitter: CGFloat
        var samples: Int
        var lastVisionTime: CFTimeInterval
        var bothLines: Bool
    }

    /// Vị trí làn do model xác nhận gần nhất (pixel ảnh đứng tại hàng tham chiếu)
    private struct Anchor {
        var xL: CGFloat, kL: CGFloat, xR: CGFloat, kR: CGFloat
        var time: CFTimeInterval
    }

    private var state: Smoothed?
    private var anchor: Anchor?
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
            if old == .turnOff { _modelUsable = true }
            lock.unlock()
            guard old != newValue else { return }
            if newValue == .turnOff {
                reset()
                queue.async { [weak self] in
                    self?.detector.unload()
                    self?.calibPortrait.saveIfNeeded(now: CACurrentMediaTime(), force: true)
                    self?.calibLandscape.saveIfNeeded(now: CACurrentMediaTime(), force: true)
                }
            }
        }
    }

    /// % frame được xử lý do Dart yêu cầu (nil = giữa vùng của mức). Luôn bị kẹp trong vùng của mức đã chọn.
    var requestedPercent: Double? {
        get { lock.lock(); defer { lock.unlock() }; return _requestedPercent }
        set { lock.lock(); _requestedPercent = newValue; lock.unlock() }
    }

    /// Ghi đè `SamplingLevel.laneRunPattern` lúc chạy (vd "8:4"); nil = dùng mẫu của mức.
    var patternOverride: LaneRunPattern? {
        get { lock.lock(); defer { lock.unlock() }; return _patternOverride }
        set { lock.lock(); _patternOverride = newValue; lock.unlock() }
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

    /// true nếu model đã chạy trong vài giây gần đây
    var isModelActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return CACurrentMediaTime() - _lastModelUse < 4.0
    }

    /// Trạng thái học chân trời / táp lô / dốc
    var calibrationStatus: CalibrationStatus {
        lock.lock(); defer { lock.unlock() }
        return _calibStatus
    }

    /// Xoá trạng thái tạm; GIỮ dữ liệu đã học.
    func reset() {
        lock.lock()
        latest = nil
        _stableBoost = 0
        lock.unlock()
        queue.async { [weak self] in
            guard let self = self else { return }
            self.state = nil
            self.anchor = nil
            self.pendingJumps = 0
            self.stableRuns = 0
            self.roadFarY = nil
            self.modelFrameCount = 0
            self.probeCount = 0
            self.calibPortrait.resetVolatile()
            self.calibLandscape.resetVolatile()
            self.calibPortrait.saveIfNeeded(now: CACurrentMediaTime(), force: true)
            self.calibLandscape.saveIfNeeded(now: CACurrentMediaTime(), force: true)
        }
    }

    /// % số frame camera dành cho nhận diện làn (0...100) sau khi hạ mức theo nhiệt / pin và giảm khi xe đứng yên.
    /// DetectMng dùng giá trị này làm tỉ lệ mong muốn.
    func effectivePercent(egoSpeedMps: Double, now: CFTimeInterval) -> Double {
        lock.lock()
        let level = _level
        let requested = _requestedPercent
        let throttle = _autoThrottle
        lock.unlock()
        guard level != .turnOff else { return 0 }
        var pct = governor.effectivePercent(level: level, requested: requested, autoThrottle: throttle, now: now)
        if egoSpeedMps < 1.0 { pct *= 0.34 }
        return pct
    }

    /// Lượt xử lý trước chưa xong
    var isBusy: Bool {
        lock.lock(); defer { lock.unlock() }
        return busy
    }

    /// Gọi từ queue camera ĐÚNG những frame DetectMng cho phép chạy làn; bỏ qua nếu lượt trước chưa xong.
    /// - Parameter cameraElevationRad: góc ngẩng của trục camera so với phương ngang (dương = ngẩng lên), nil nếu chưa biết
    func process(
        pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        egoSpeedMps: Double,
        curvature: Double,
        cameraElevationRad: Double?
    ) {
        let now = CACurrentMediaTime()

        lock.lock()
        let level = _level
        let patternOverride = _patternOverride
        let throttle = _autoThrottle
        let boost = _stableBoost
        let usable = _modelUsable
        lock.unlock()

        guard level != .turnOff else { return }

        // 1. Việc có xử lý frame này hay không do DetectMng quyết (theo effectivePercent); ở đây chỉ chống chồng lượt
        let pct = effectivePercent(egoSpeedMps: egoSpeedMps, now: now)

        lock.lock()
        if busy { lock.unlock(); return }
        busy = true
        _overlayHz = max(1.0, pct / 100.0 * 30.0)
        _freshWindow = max(1.5, 3.0 / _overlayHz)
        let overlayHz = _overlayHz
        lock.unlock()

        // 2. Frame này là CV hay model (theo mẫu cv:model)
        var pattern = patternOverride ?? level.laneRunPattern
        if !usable || (throttle && pattern.model > 0 && governor.isCritical(now: now)) {
            pattern = LaneRunPattern(cv: 1, model: 0)                          // Chưa có file model / quá nóng: chỉ CV
        } else if LaneTuning.adaptiveStability && pattern.cv > 0 && pattern.model > 0 && boost > 0 {
            let m = Int(ceil(Double(pattern.model) * (1 - boost)))             // Làn ổn định: bớt frame model
            pattern = LaneRunPattern(cv: pattern.cv, model: max(1, m))
        }
        let kind = cursor.next(cv: pattern.cv, model: pattern.model)

        let plan = FramePlan(runModel: kind == .model, useSensor: pattern.cv > 0)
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
            anchor = nil
            pendingJumps = 0
            stableRuns = 0
            roadFarY = nil
            modelFrameCount = 0
            probeCount = 0
            widthScale = 1
            widthLearned = false
            dashTopFrac = LaneTuning.defaultDashboardTopFraction
            dashEdgeL = LaneTuning.defaultDashboardTopFraction
            dashEdgeR = LaneTuning.defaultDashboardTopFraction
            stateOrientation = orientation
        }

        let upright = FrameGeometry.uprightImage(from: pixelBuffer, orientation: orientation)
        let srcW = max(1, upright.extent.width)
        let srcH = max(1, upright.extent.height)
        let landscape = FrameGeometry.isLandscape(orientation)
        let camH = CameraCalibration.cameraHeightMeters
        let f = CameraCalibration.focalLengthFactor * max(srcW, srcH)
        let cal = landscape ? calibLandscape : calibPortrait

        let elev = elevation.map { clampValue($0, -1.2, 1.2) }
        cal.observeElevation(elev, now: now)

        // 1. Đường chân trời: đã học (vp + pitch nhất thời) -> nếu chưa thì từ IMU / hằng số
        var horizonY = CameraCalibration.vanishingY(landscape: landscape) * srcH
        if LaneTuning.useIMUHorizon, let e = elev {
            horizonY = srcH / 2 + f * CGFloat(tan(e))
        }
        if let hf = cal.horizonFraction(elevation: elev, f: Double(f), srcH: Double(srcH)) {
            horizonY = CGFloat(hf) * srcH
        }
        horizonY = clampValue(horizonY, 0.02 * srcH, 0.85 * srcH)
        if let d = cal.dashboardLine() {
            dashEdgeL = clampValue(CGFloat(d.left), 0.45, 1.0)
            dashEdgeR = clampValue(CGFloat(d.right), 0.45, 1.0)
        }
        dashTopFrac = min(dashEdgeL, dashEdgeR)

        // 2. Frame model: CV đề xuất hình chữ nhật -> model
        var modelOut: LaneModelOutput?
        if plan.runModel {
            if detector.prepare() {
                modelFrameCount += 1
                let mayMissBottom = LaneTuning.crop(landscape: landscape).bottom > 0.001     // ảnh bị cắt mất phần đáy
                let probe = mayMissBottom && !cal.dashboardReady && detector.hasRoadMask
                    && probeCount < LaneTuning.maxDashProbes && modelFrameCount % 5 == 0
                if probe { probeCount += 1 }
                let rect = proposeRect(srcW: srcW, srcH: srcH, landscape: landscape, probe: probe)
                if let out = detector.infer(upright: upright, srcH: srcH, rect: rect,
                                            orientation: orientation, now: now) {
                    dbgModelNote = String(format: "rect=%.0f,%.0f,%.0f,%.0f pos=%.4f%@", rect.minX, rect.minY, rect.width, rect.height,
                                          out.positiveRatio, probe ? " PROBE" : "")
                    if out.looksSane {
                        absorbRoadExtent(out, srcW: srcW, srcH: srcH, cal: cal)
                        if !probe { modelOut = out }      // Frame dò táp lô không dùng để dựng làn
                    } else {
                        dbgModelNote += " INSANE"
                    }
                } else {
                    dbgModelNote = "infer=nil"
                }
            } else {
                lock.lock(); _modelUsable = false; lock.unlock()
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
        let refY = refYFraction * srcH
        let yBottomGrid = yTop + (CGFloat(laneGridH) - 0.5) / sy
        let vxPx = CGFloat(cal.vanishingXFraction() ?? Double(CameraCalibration.vanishingX)) * srcW     // đã học, nếu chưa thì hằng số
        let vxG = Float(vxPx * sx)
        let vyG = Float((horizonY - yTop) * sy)

        // 4. Nguồn điểm: frame model -> mặt nạ model; frame CV -> ridge (có cổng quanh mỏ neo nếu còn tươi)
        var modelHealthy = false
        var gate: Gate?
        var anchoredCV = false
        var smallBufferToUse: CVPixelBuffer?
        fitRequireCovered = false
        fitXMin = 3
        fitXMax = Float(laneGridW - 4)

        if plan.runModel {
            if let mo = modelOut {
                modelHealthy = projectModel(mo, yTop: yTop, sx: sx, sy: sy)
                if modelHealthy {
                    fitRequireCovered = true
                    fitXMin = max(3, Float(mo.content.minX * sx) + 2)
                    fitXMax = min(Float(laneGridW - 4), Float(mo.content.maxX * sx) - 2)
                    lock.lock(); _lastModelUse = now; lock.unlock()
                }
            }
        } else {
            if let buf = smallBuffer {
                let scaled = upright
                    .cropped(to: CGRect(x: 0, y: srcH - yBot, width: srcW, height: roiH))
                    .transformed(by: CGAffineTransform(translationX: 0, y: -(srcH - yBot)))
                    .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                ciContext.render(scaled, to: buf,
                                 bounds: CGRect(x: 0, y: 0, width: laneGridW, height: laneGridH),
                                 colorSpace: rgb)
                smallBufferToUse = buf
            }
            let maxAge: CFTimeInterval = abs(curvature) < 1.0 / 400 ? 4.0 : 1.2
            if let a = anchor, now - a.time <= maxAge {
                let age = Float(now - a.time)
                let lxb = Float((a.xL + a.kL * (yBottomGrid - refY)) * sx)
                let rxb = Float((a.xR + a.kR * (yBottomGrid - refY)) * sx)
                if rxb - lxb > 8 {
                    let tol = min(0.7, Float(LaneTuning.anchorToleranceLanes) + 0.1 * age)
                    gate = Gate(lxb: lxb, lkn: Float(a.kL), rxb: rxb, rkn: Float(a.kR),
                                tolX: tol * (rxb - lxb), tolK: 0.3)
                    anchoredCV = true
                }
            }
        }

        let m: Measurement
        if plan.runModel {
            m = modelHealthy
                ? measure(buffer: nil, geom: geom, vx: vxG, vy: vyG, modelFrame: true, gate: nil)
                : Measurement()
        } else {
            m = measure(buffer: smallBufferToUse, geom: geom, vx: vxG, vy: vyG, modelFrame: false, gate: gate)
        }

        // 5. Đổi sang pixel ảnh đứng tại hàng tham chiếu (độc lập với ROI)
        func toPx(_ l: LineFit) -> (x: CGFloat, k: CGFloat) {
            let kPx = l.k * sy / sx
            let xb = l.xb / sx
            return (xb + kPx * (refY - yBottomGrid), kPx)
        }

        let denomPx = max(10, refY - horizonY)
        let expectedW0 = nominalLaneWidthMeters * denomPx / camH
        let expectedW = expectedW0 * widthScale

        var left = m.left.map(toPx)
        var right = m.right.map(toPx)
        var leftQ = m.left?.quality ?? 0
        var rightQ = m.right?.quality ?? 0

        var widthScore: CGFloat = 1
        if let l = left, let r = right {
            var ratio = (r.x - l.x) / expectedW
            // Chưa học: tin hai vạch do model thấy (nếu bề rộng nằm trong khoảng rất rộng) để đặt thước đo bề rộng
            if plan.runModel && !widthLearned && leftQ > 0.5 && rightQ > 0.5 {
                let raw = (r.x - l.x) / expectedW0
                if raw > 0.12 && raw < 4 {
                    widthScale = raw
                    widthLearned = true
                    ratio = 1
                }
            } else if plan.runModel && widthLearned && ratio > 0.6 && ratio < 1.7 && leftQ > 0.5 && rightQ > 0.5 {
                widthScale += ((r.x - l.x) / expectedW0 - widthScale) * 0.1
            }
            if ratio < 0.45 || ratio > 2.3 {
                if leftQ >= rightQ { right = nil } else { left = nil }
            } else if ratio < 0.65 {
                widthScore = (ratio - 0.45) / 0.20
            } else if ratio > 1.5 {
                widthScore = (2.3 - ratio) / 0.8
            }
        }
        if right == nil { rightQ = 0 }
        if left == nil { leftQ = 0 }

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

        // Frame model tin hơn (a lớn); CV có neo tin hơn CV tự do
        let blend: CGFloat = plan.runModel ? 0.7 : (anchoredCV ? 0.4 : 0.3)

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
                    let a: CGFloat = snap ? 1.0 : blend
                    s.xL += (me.xL - s.xL) * a
                    s.kL += (me.kL - s.kL) * a
                    s.xR += (me.xR - s.xR) * a
                    s.kR += (me.kR - s.kR) * a
                    if me.both { s.width += ((me.xR - me.xL) - s.width) * a }
                    s.quality += (me.base - s.quality) * a
                    s.widthScore += (widthScore - s.widthScore) * 0.4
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
                    width: w, quality: me.base, widthScore: widthScore,
                    jitter: 0, samples: 1, lastVisionTime: now, bothLines: me.both
                )
                accepted = true
            }

            // Mỏ neo: kết quả model đã làm mịn, nhìn thấy cả hai vạch, đủ chất lượng
            if accepted, plan.runModel, let s = state, s.bothLines, s.quality >= 0.4 {
                anchor = Anchor(xL: s.xL, kL: s.kL, xR: s.xR, kR: s.kR, time: now)
            }

            // Học điểm hội tụ (x, y) và hai điểm bắt đầu làn: hai vạch thẳng, xe chạy thẳng, đủ độ phân kỳ
            if accepted, me.both, me.base > 0.55, egoSpeedMps >= LaneTuning.learnMinSpeedMps,
               abs(curvature) < 1.0 / 600, me.kR - me.kL > 0.3 {
                let yVP = refY - (me.xR - me.xL) / (me.kR - me.kL)
                let xVP = me.xL + me.kL * (yVP - refY)
                if yVP > 0.05 * srcH && yVP < 0.85 * srcH && xVP > 0 && xVP < srcW {
                    let wgt = plan.runModel ? 1.0 : (anchoredCV ? 0.6 : 0.25)
                    cal.addVanishingY(Double(yVP / srcH), weight: wgt, elevation: elev, f: Double(f), srcH: Double(srcH))
                    cal.addLaneGeometry(vpX: Double(xVP / srcW), nearLeft: Double(me.xL / srcW),
                                        nearRight: Double(me.xR / srcW), weight: wgt)
                }
            }
        }

        if let s = state, !accepted, now - s.lastVisionTime > holdSeconds {
            state = nil
        }

        cal.saveIfNeeded(now: now)
        lock.lock()
        _calibStatus = cal.status
        lock.unlock()

        // Số hạng bù độ cong từ cảm biến: shift(y) = C * (1/dy - 1/dyBottom), C = -f² κ h / 2 (κ>0: cua trái)
        let curveC: CGFloat = (plan.useSensor && egoSpeedMps >= 3.0) ? -(f * f * CGFloat(curvature) * camH / 2) : 0
        let absKappa = abs(curvature)

        var xL: CGFloat, kL: CGFloat, xR: CGFloat, kR: CGFloat
        var confidence: Int
        var source: LaneCorridor.Source

        if let s = state {
            xL = s.xL; kL = s.kL; xR = s.xR; kR = s.kR

            var anchorFactor: CGFloat = 1
            if plan.runModel {
                source = s.bothLines ? .model : .visionOneLine
                anchorFactor = s.bothLines ? 1.0 : 0.65
            } else if anchoredCV, let a = anchor {
                let ageFrac = CGFloat(min(1, (now - a.time) / 4.0))
                source = s.bothLines ? .hybrid : .visionOneLine
                anchorFactor = max(0.6, 0.95 - 0.35 * ageFrac)
            } else {
                source = s.bothLines ? .vision : .visionOneLine
                anchorFactor = s.bothLines ? 0.7 : 0.5
            }

            let age = now - s.lastVisionTime
            let stability = exp(-s.jitter / 0.12)
            let egoInside: CGFloat = (vxPx >= s.xL && vxPx <= s.xR) ? 1.0 : 0.5
            var contrast: CGFloat = 1
            var light: CGFloat = 1
            if !plan.runModel {                          // Tương phản / ánh sáng chỉ ảnh hưởng frame CV
                contrast = m.contrastStd < 8 ? 0.5 : (m.contrastStd < 14 ? 0.8 : 1.0)
                light = m.meanLuma < 30 ? 0.7 : 1.0
                if anchoredCV {
                    contrast = max(contrast, 0.85)
                    light = max(light, 0.85)
                }
            }
            let turn: CGFloat = absKappa > 1.0 / 60 ? 0.55 : (absKappa > 1.0 / 120 ? 0.75 : 1.0)
            let decay: CGFloat = max(0, 1 - CGFloat(age / holdSeconds) * 0.7)
            let ramp = min(1, CGFloat(s.samples) / 3)

            let core = s.quality * (0.4 + 0.3 * s.widthScore + 0.2 * stability + 0.1 * egoInside)
            let score = core * anchorFactor * contrast * light * turn * decay * ramp
            confidence = max(1, min(100, Int((score * 100).rounded())))

            let steady = (source == .hybrid || source == .model) && confidence >= 75 && s.jitter < 0.05
            if steady { stableRuns += 1 } else { stableRuns = 0 }
        } else if plan.useSensor, let ns = cal.nearStart(), cal.horizonReady, let vpxFrac = cal.vanishingXFraction() {
            // Không thấy vạch: dựng làn từ hai điểm bắt đầu làn + điểm hội tụ đã học (độ tin cậy thấp: không đủ để vẽ / cảnh báo)
            xL = CGFloat(ns.left) * srcW
            xR = CGFloat(ns.right) * srcW
            let vpx = CGFloat(vpxFrac) * srcW
            kL = (xL - vpx) / denomPx
            kR = (xR - vpx) / denomPx
            source = .learned
            confidence = egoSpeedMps >= 8 ? 30 : 10
            stableRuns = 0
        } else if plan.useSensor {
            // Không có vạch: hành lang suy ra từ hình học (nửa làn / độ cao camera) + cảm biến
            let half = fallbackHalfWidthMeters * denomPx / camH * widthScale
            xL = vxPx - half
            xR = vxPx + half
            kL = (xL - vxPx) / denomPx
            kR = (xR - vxPx) / denomPx
            source = .trajectory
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
            if LaneTuning.debugLog {
                print(String(format: "[LaneDbg] %@ %@ H=%.0f hor=%.0f dash=%.2f %@ healthy=%d pts=%d L=%d R=%d wScale=%.2f => NO LANE",
                             landscape ? "LAND" : "PORT", plan.runModel ? "MODEL" : "CV", Double(srcH), Double(horizonY),
                             Double(dashTopFrac), plan.runModel ? dbgModelNote : "-", modelHealthy ? 1 : 0, ptX.count,
                             m.left != nil ? 1 : 0, m.right != nil ? 1 : 0, Double(widthScale)))
            }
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

        if LaneTuning.debugLog {
            print(String(format: "[LaneDbg] %@ %@ H=%.0f hor=%.0f dash=%.2f %@ healthy=%d pts=%d L=%d R=%d wScale=%.2f acc=%d anch=%d conf=%d src=%@",
                         landscape ? "LAND" : "PORT", plan.runModel ? "MODEL" : "CV", Double(srcH), Double(horizonY), Double(dashTopFrac),
                         plan.runModel ? dbgModelNote : "-", modelHealthy ? 1 : 0, ptX.count,
                         m.left != nil ? 1 : 0, m.right != nil ? 1 : 0, Double(widthScale),
                         accepted ? 1 : 0, anchoredCV ? 1 : 0, confidence, source.rawValue))
        }

        let corridor = LaneCorridor(
            srcW: srcW, srcH: srcH,
            yBottom: yBottomGrid,
            dashY0: cal.dashboardReady && dashEdgeL < 0.995 ? dashEdgeL * srcH : nil,
            dashY1: cal.dashboardReady && dashEdgeR < 0.995 ? dashEdgeR * srcH : nil,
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

    // MARK: Hình chữ nhật đưa vào model

    /// Vùng ảnh đứng đưa vào model (model tự letterbox về 16:9). MỘT đường code cho cả ngang và dọc:
    /// cả chiều ngang, bỏ `top` phía trên (trời) và `bottom` phía dưới (táp lô) theo `LaneTuning.crop(landscape:)`.
    /// Ảnh ngang mặc định 0 / 0 (trọn khung). `probe`: nửa dưới khung hình để model thấy mép táp lô khi vùng crop che mất đáy
    /// và chưa học xong táp lô.
    private func proposeRect(srcW: CGFloat, srcH: CGFloat, landscape: Bool, probe: Bool) -> CGRect {
        if probe {
            return CGRect(x: 0, y: 0.5 * srcH, width: srcW, height: 0.5 * srcH)
        }
        let c = LaneTuning.crop(landscape: landscape)
        let top = clampValue(c.top, 0, 0.5) * srcH
        let bottom = clampValue(c.bottom, 0, 0.5) * srcH
        return CGRect(x: 0, y: top, width: srcW, height: srcH - top - bottom)
    }

    // MARK: Táp lô & đoạn đường nhìn thấy

    /// Học mép táp lô từ mặt nạ mặt đường: khớp đường thẳng qua các điểm mặt đường kết thúc rồi lấy hai giao điểm với mép trái / phải khung.
    /// Mặt đường chạm đáy vùng ở hầu hết các cột: nếu vùng chạm tới đáy KHUNG HÌNH thì không có táp lô trong ảnh (1.0);
    /// nếu vùng bị crop mất đáy (ảnh dọc) thì chưa biết, bỏ qua (frame dò nửa dưới sẽ trả lời).
    private func absorbRoadExtent(_ out: LaneModelOutput, srcW: CGFloat, srcH: CGFloat, cal: SceneCalibrator) {
        guard let r = out.road else { return }
        var sample: (l: CGFloat, r: CGFloat)?
        let bottomVisible = out.content.maxY >= srcH - 2

        if r.nearPoints.count >= 3 && r.bottomFraction < 0.6 {
            sample = fitDashLine(r.nearPoints, srcW: srcW, srcH: srcH)
        } else if bottomVisible && r.bottomFraction >= 0.6 {
            sample = (0.998, 0.998)
        } else if !r.reachesBandBottom {
            let v = clampValue(r.nearY / srcH, 0.45, 1.0)
            sample = (v, v)
        }

        if let sm = sample {
            cal.addDashboard(left: Double(sm.l), right: Double(sm.r))
            dashEdgeL += (sm.l - dashEdgeL) * 0.15
            dashEdgeR += (sm.r - dashEdgeR) * 0.15
            dashEdgeL = clampValue(dashEdgeL, 0.45, 1.0)
            dashEdgeR = clampValue(dashEdgeR, 0.45, 1.0)
        }
        if let old = roadFarY {
            roadFarY = old + (r.farY - old) * 0.3
        } else {
            roadFarY = r.farY
        }
    }

    /// Đường thẳng y = y0 + slope * x qua các điểm (loại điểm lệch, kẹp độ nghiêng); trả y/chiều cao tại x = 0 và x = srcW
    private func fitDashLine(_ pts: [CGPoint], srcW: CGFloat, srcH: CGFloat) -> (l: CGFloat, r: CGFloat) {
        func fit(_ p: [CGPoint]) -> (mx: CGFloat, my: CGFloat, slope: CGFloat) {
            let n = CGFloat(p.count)
            let mx = p.reduce(0) { $0 + $1.x } / n
            let my = p.reduce(0) { $0 + $1.y } / n
            var sxx: CGFloat = 0, sxy: CGFloat = 0
            for q in p { sxx += (q.x - mx) * (q.x - mx); sxy += (q.x - mx) * (q.y - my) }
            let xs = p.map { $0.x }
            let span = (xs.max() ?? 0) - (xs.min() ?? 0)
            var slope: CGFloat = (sxx > 1 && span > 0.3 * srcW) ? sxy / sxx : 0     // Dải điểm quá hẹp: coi là nằm ngang
            slope = clampValue(slope, -0.25, 0.25)
            return (mx, my, slope)
        }
        var f = fit(pts)
        let inl = pts.filter { abs($0.y - (f.my + f.slope * ($0.x - f.mx))) <= 0.06 * srcH }
        if inl.count >= 3 && inl.count < pts.count { f = fit(inl) }
        let yl = clampValue((f.my + f.slope * (0 - f.mx)) / srcH, 0.45, 1.0)
        let yr = clampValue((f.my + f.slope * (srcW - f.mx)) / srcH, 0.45, 1.0)
        return (yl, yr)
    }

    // MARK: Chiếu mặt nạ model

    /// Chiếu mặt nạ model (toạ độ model) lên lưới CV 256x128. Trả về true nếu model "khoẻ"
    /// (thấy vạch ở ít nhất ~12% số hàng nó phủ).
    private func projectModel(_ mo: LaneModelOutput, yTop: CGFloat, sx: CGFloat, sy: CGFloat) -> Bool {
        let gw = laneGridW, gh = laneGridH
        let mw = mo.width, mh = mo.height
        let kx = CGFloat(mw) / mo.band.width      // pixel model trên mỗi pixel ảnh đứng
        let ky = CGFloat(mh) / mo.band.height
        let hSpan = min(3, max(1, Int(ceil(kx / sx))))
        let vSpan = min(4, max(1, Int(ceil(ky / sy))))

        var colStart = [Int](repeating: -1, count: gw)
        for gx in 0..<gw {
            let xImg = CGFloat(gx) / sx
            let s = Int((xImg - mo.band.minX) * kx)
            colStart[gx] = (s >= 0 && s < mw && xImg >= mo.content.minX && xImg < mo.content.maxX) ? s : -1
        }

        var covered = 0
        var evidence = 0
        mo.mask.withUnsafeBufferPointer { mask in
            for gy in 0..<gh {
                let yImg = yTop + CGFloat(gy) / sy
                let ys = Int((yImg - mo.band.minY) * ky)
                guard ys >= 0 && ys < mh && yImg >= mo.content.minY && yImg < mo.content.maxY else {
                    rowCovered[gy] = false
                    let base = gy * gw
                    for gx in 0..<gw { modelGrid[base + gx] = 0 }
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

    // MARK: Phân tích ảnh nhỏ

    private func measure(buffer: CVPixelBuffer?,
                         geom: GridGeom,
                         vx: Float,
                         vy: Float,
                         modelFrame: Bool,
                         gate: Gate?) -> Measurement {
        var result = Measurement()
        let gw = laneGridW, gh = laneGridH

        ptX.removeAll(keepingCapacity: true)
        ptY.removeAll(keepingCapacity: true)
        ptW.removeAll(keepingCapacity: true)

        // 1. Độ sáng, cờ vàng, thống kê (chỉ frame CV)
        var ridgeThreshold = 16
        if !modelFrame {
            guard let buffer = buffer else { return result }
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
        scan: for y in 0..<gh {
            let rowBase = y * gw

            // Bề rộng vạch kỳ vọng (pixel lưới) theo khoảng cách tới chân trời -> nửa bề rộng bộ lọc.
            let dyImg = max(8, geom.yTop + (CGFloat(y) + 0.5) / geom.sy - geom.horizonY)
            let widthGrid = lineWidthMeters * dyImg / geom.camH * geom.sx
            let hw = max(1, min(6, Int(widthGrid * 0.6 + 0.5)))

            if !modelFrame {
                let brightLimit = rowMean[y] + 18
                for x in hw..<(gw - hw) {
                    let i = rowBase + x
                    let c = Int(luma[i])
                    let resp = 2 * c - Int(luma[i - hw]) - Int(luma[i + hw])
                    let isYellow = yellow[i]
                    if resp >= (isYellow ? ridgeThreshold / 2 : ridgeThreshold) && (c > brightLimit || isYellow) {
                        ptX.append(Float(x))
                        ptY.append(Float(y))
                        ptW.append(Float(min(resp, 80)) / 80)
                        if ptX.count >= maxPoints { break scan }
                    }
                }
            } else if rowCovered[y] {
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

        // 3. Hough 2 tham số: x = xb + k * (y - yb). Quét độ dốc theo đơn vị PIXEL ẢNH ĐỨNG (±2)
        //    rồi đổi sang độ dốc lưới bằng slopeScale, nên đúng cả khi ảnh đứng.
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

        // 4. Tìm đỉnh mỗi bên. Có cổng (mỏ neo model): chỉ nhận đường gần vị trí model. Không: ràng buộc hướng hội tụ về điểm triệt tiêu.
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
                let kg = kn * slopeScale

                if let g = gate {
                    if abs(xb - g.lxb) <= g.tolX && abs(kn - g.lkn) <= g.tolK {
                        if bestL == nil || v > bestL!.v { bestL = (v, xb, kg) }
                    }
                    if abs(xb - g.rxb) <= g.tolX && abs(kn - g.rkn) <= g.tolK {
                        if bestR == nil || v > bestR!.v { bestR = (v, xb, kg) }
                    }
                    continue
                }

                let kExpN = ((xb - vx) / denom) / slopeScale
                // Frame model: mặt nạ đã chính xác nên không ép hướng về điểm triệt tiêu giả định (video / camera khác giả định)
                if !modelFrame && abs(kn - kExpN) > 0.30 + 0.35 * abs(kExpN) { continue }
                if xb < vx - centerMargin {
                    if bestL == nil || v > bestL!.v { bestL = (v, xb, kg) }
                } else if xb > vx + centerMargin {
                    if bestR == nil || v > bestR!.v { bestR = (v, xb, kg) }
                }
            }
        }

        if let b = bestL { result.left = makeFit(xb: b.xb, k: b.k, yb: yb) }
        if let b = bestR { result.right = makeFit(xb: b.xb, k: b.k, yb: yb) }
        return result
    }

    /// Chất lượng đường thẳng: tỉ lệ hàng có điểm ứng viên sát đường trong phần NHÌN THẤY được
    /// (còn trong khung hình; frame model: chỉ các hàng và cột nằm trong hình chữ nhật đưa vào model),
    /// phạt nhẹ nếu đoạn nhìn thấy quá ngắn.
    private func makeFit(xb: Float, k: Float, yb: Float) -> LineFit {
        for i in rowHit.indices { rowHit[i] = false }
        for p in 0..<ptX.count {
            let expected = xb + k * (ptY[p] - yb)
            if abs(ptX[p] - expected) <= 3.0 {
                rowHit[Int(ptY[p])] = true
            }
        }

        var hits = 0
        var visible = 0
        for y in 0..<laneGridH {
            if fitRequireCovered && !rowCovered[y] { continue }
            let ex = xb + k * (Float(y) - yb)
            if ex >= fitXMin && ex <= fitXMax {
                visible += 1
                if rowHit[y] { hits += 1 }
            }
        }
        let coverage = CGFloat(hits) / CGFloat(max(visible, 20))
        let lengthFactor = min(1, CGFloat(visible) / 40)
        return LineFit(xb: CGFloat(xb), k: CGFloat(k),
                       quality: min(1, coverage / 0.55) * (0.5 + 0.5 * lengthFactor))
    }
}
