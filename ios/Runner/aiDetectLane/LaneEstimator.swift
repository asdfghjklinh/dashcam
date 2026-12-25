// File: Runner/aiDetectLane/LaneEstimator.swift
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import QuartzCore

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
    private let refYFraction: CGFloat = 0.88               // Hàng tham chiếu để lưu x của hai vạch

    private let queue = DispatchQueue(label: "com.dashcam.lane", qos: .utility)
    private let lock = NSLock()

    // Trạng thái dùng chung giữa luồng camera và queue (bảo vệ bằng `lock`)
    private var busy = false
    private var latest: LaneCorridor?
    private var version = 0
    private var _level: SamplingLevel = .medium
    private var _patternOverride: LaneRunPattern?
    private var _overlayHz: Double = 6
    private var _freshWindow: CFTimeInterval = 1.5
    private var _steadySince: CFTimeInterval?        // Làn "ổn định" liên tục từ lúc này (bảo vệ bằng lock)
    private var _modelUsable = true
    private var _lastModelUse: CFTimeInterval = 0
    private var _calibStatus = CalibrationStatus()

    // Chỉ dùng ở luồng camera (hàm process)
    private var cursor = PatternCursor()

    private let detector = LaneModelDetector(modelName: LaneTuning.modelName)
    private let grid = LaneGridAnalyzer()
    private let calibPortrait = SceneCalibrator(orientationClass: "portrait")
    private let calibLandscape = SceneCalibrator(orientationClass: "landscape")

    private let ciContext = CIContext.dashcamGPU()
    private let rgb = CGColorSpaceCreateDeviceRGB()
    private var smallBuffer: CVPixelBuffer?

    // Trạng thái ước lượng (chỉ dùng trên `queue`)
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

    private struct FramePlan {
        var runModel: Bool
        var useSensor: Bool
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
        smallBuffer = PixelBuffers.makeBGRA(width: LaneGrid.width, height: LaneGrid.height)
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

    /// Giải phóng model để lần dùng kế tiếp nạp lại theo `LaneTuning.modelCompute` (gọi khi ComputeAutoTuner đổi nhân)
    func reloadModel() {
        queue.async { [weak self] in self?.detector.unload() }
    }

    /// Ghi đè `SamplingLevel.laneRunPattern` lúc chạy (vd "8:4"); nil = dùng mẫu của mức.
    var patternOverride: LaneRunPattern? {
        get { lock.lock(); defer { lock.unlock() }; return _patternOverride }
        set { lock.lock(); _patternOverride = newValue; lock.unlock() }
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
        _steadySince = nil
        lock.unlock()
        queue.async { [weak self] in
            guard let self = self else { return }
            self.state = nil
            self.anchor = nil
            self.pendingJumps = 0
            self.roadFarY = nil
            self.modelFrameCount = 0
            self.probeCount = 0
            self.calibPortrait.resetVolatile()
            self.calibLandscape.resetVolatile()
            self.calibPortrait.saveIfNeeded(now: CACurrentMediaTime(), force: true)
            self.calibLandscape.saveIfNeeded(now: CACurrentMediaTime(), force: true)
        }
    }

    /// Làn đã ổn định liên tục >= LoadPolicy.laneStableSeconds (dùng để hạ tải model làn)
    func isStable(now: CFTimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let t = _steadySince else { return false }
        return now - t >= LoadPolicy.laneStableSeconds
    }

    private func setSteady(_ on: Bool, now: CFTimeInterval) {
        lock.lock()
        if !on { _steadySince = nil } else if _steadySince == nil { _steadySince = now }
        lock.unlock()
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
        cameraElevationRad: Double?,
        samplingPercent: Double
    ) {
        let now = CACurrentMediaTime()

        lock.lock()
        let level = _level
        let patternOverride = _patternOverride
        let usable = _modelUsable
        lock.unlock()

        guard level != .turnOff else { return }

        // 1. Việc có xử lý frame này hay không do DetectMng / bộ lấy mẫu quyết (theo samplingPercent); ở đây chỉ chống chồng lượt
        let pct = samplingPercent

        lock.lock()
        if busy { lock.unlock(); return }
        busy = true
        _overlayHz = max(1.0, pct / 100.0 * 30.0)
        _freshWindow = max(1.5, 3.0 / _overlayHz)
        let overlayHz = _overlayHz
        lock.unlock()

        // 2. Frame này là CV hay model (theo mẫu cv:model)
        var pattern = patternOverride ?? level.laneRunPattern
        if !usable {
            pattern = LaneRunPattern(cv: 1, model: 0)                          // Chưa có file model: chỉ CV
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
        let dbgT0 = CACurrentMediaTime()
        defer { DebugTiming.record(plan.runModel ? "lane.MODEL.total" : "lane.CV.total", (CACurrentMediaTime() - dbgT0) * 1000) }
        if stateOrientation != orientation {
            state = nil
            anchor = nil
            pendingJumps = 0
            setSteady(false, now: now)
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

        let elev = elevation.map { $0.clamped(to: -1.2...1.2) }
        cal.observeElevation(elev, now: now)

        // 1. Đường chân trời: đã học (vp + pitch nhất thời) -> nếu chưa thì từ IMU / hằng số
        var horizonY = CameraCalibration.defaultHorizonFraction * srcH
        if LaneTuning.useIMUHorizon, let e = elev {
            horizonY = srcH / 2 + f * CGFloat(tan(e))
        }
        if let hf = cal.horizonFraction(elevation: elev, f: Double(f), srcH: Double(srcH)) {
            horizonY = CGFloat(hf) * srcH
        }
        horizonY = horizonY.clamped(to: 0.02 * srcH...0.85 * srcH)
        if let d = cal.dashboardLine() {
            dashEdgeL = (CGFloat(d.left)).clamped(to: 0.45...1.0)
            dashEdgeR = (CGFloat(d.right)).clamped(to: 0.45...1.0)
        }
        dashTopFrac = min(dashEdgeL, dashEdgeR)

        // 2. Frame model: CV đề xuất hình chữ nhật -> model
        var modelOut: LaneModelOutput?
        if plan.runModel && ComputeAutoTuner.isRunning {
            // Đang đo chọn nhân CoreML: tạm không chạy model (frame này không có kết quả model, CV tiếp tục)
        } else if plan.runModel {
            if detector.prepare() {
                modelFrameCount += 1
                let mayMissBottom = LaneTuning.crop(landscape: landscape).bottom > 0.001     // ảnh bị cắt mất phần đáy
                let probe = mayMissBottom && !cal.dashboardReady && detector.hasRoadMask
                    && probeCount < LaneTuning.maxDashProbes && modelFrameCount % 5 == 0
                if probe { probeCount += 1 }
                let rect = proposeRect(srcW: srcW, srcH: srcH, landscape: landscape, probe: probe)
                let dbgI0 = CACurrentMediaTime()
                let inferred = detector.infer(upright: upright, srcH: srcH, rect: rect, orientation: orientation, now: now)
                DebugTiming.record("lane.infer(render+predict+read)", (CACurrentMediaTime() - dbgI0) * 1000)
                if let out = inferred {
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
        let sx = CGFloat(LaneGrid.width) / srcW
        let sy = CGFloat(LaneGrid.height) / roiH
        let geom = LaneGridGeometry(yTop: yTop, sx: sx, sy: sy, horizonY: horizonY, camH: camH)
        let refY = refYFraction * srcH
        let yBottomGrid = yTop + (CGFloat(LaneGrid.height) - 0.5) / sy
        let vxPx = CGFloat(cal.vanishingXFraction() ?? Double(CameraCalibration.vanishingX)) * srcW     // đã học, nếu chưa thì hằng số
        let vxG = Float(vxPx * sx)
        let vyG = Float((horizonY - yTop) * sy)

        // 4. Nguồn điểm: frame model -> mặt nạ model; frame CV -> ridge (có cổng quanh mỏ neo nếu còn tươi)
        var modelHealthy = false
        var gate: LaneGate?
        var anchoredCV = false
        var smallBufferToUse: CVPixelBuffer?
        grid.resetFitBounds()

        if plan.runModel {
            if let mo = modelOut {
                modelHealthy = grid.projectModel(mo, yTop: yTop, sx: sx, sy: sy)
                if modelHealthy {
                    grid.restrictFit(xMin: max(3, Float(mo.content.minX * sx) + 2),
                                     xMax: min(Float(LaneGrid.width - 4), Float(mo.content.maxX * sx) - 2))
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
                                 bounds: CGRect(x: 0, y: 0, width: LaneGrid.width, height: LaneGrid.height),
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
                    gate = LaneGate(lxb: lxb, lkn: Float(a.kL), rxb: rxb, rkn: Float(a.kR),
                                tolX: tol * (rxb - lxb), tolK: 0.3)
                    anchoredCV = true
                }
            }
        }

        let m: LaneMeasurement
        if plan.runModel {
            m = modelHealthy
                ? grid.measure(buffer: nil, geom: geom, vx: vxG, vy: vyG, modelFrame: true, gate: nil)
                : LaneMeasurement()
        } else {
            m = grid.measure(buffer: smallBufferToUse, geom: geom, vx: vxG, vy: vyG, modelFrame: false, gate: gate)
        }

        // 5. Đổi sang pixel ảnh đứng tại hàng tham chiếu (độc lập với ROI)
        func toPx(_ l: LaneLineFit) -> (x: CGFloat, k: CGFloat) {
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
            setSteady(steady, now: now)
        } else if plan.useSensor, let ns = cal.nearStart(), cal.horizonReady, let vpxFrac = cal.vanishingXFraction() {
            // Không thấy vạch: dựng làn từ hai điểm bắt đầu làn + điểm hội tụ đã học (độ tin cậy thấp: không đủ để vẽ / cảnh báo)
            xL = CGFloat(ns.left) * srcW
            xR = CGFloat(ns.right) * srcW
            let vpx = CGFloat(vpxFrac) * srcW
            kL = (xL - vpx) / denomPx
            kR = (xR - vpx) / denomPx
            source = .learned
            confidence = egoSpeedMps >= 8 ? 30 : 10
            setSteady(false, now: now)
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
            setSteady(false, now: now)
        } else {
            // Model thuần: không thấy vạch thì không có làn (không đoán bằng quỹ đạo)
            setSteady(false, now: now)
            if DebugFlags.laneDebugLog {
                print(String(format: "[LaneDbg] %@ %@ H=%.0f hor=%.0f dash=%.2f %@ healthy=%d pts=%d L=%d R=%d wScale=%.2f => NO LANE",
                             landscape ? "LAND" : "PORT", plan.runModel ? "MODEL" : "CV", Double(srcH), Double(horizonY),
                             Double(dashTopFrac), plan.runModel ? dbgModelNote : "-", modelHealthy ? 1 : 0, grid.candidatePointCount,
                             m.left != nil ? 1 : 0, m.right != nil ? 1 : 0, Double(widthScale)))
            }
            lock.lock()
            latest = nil
            lock.unlock()
            return
        }

        let corridorVersion: Int
        lock.lock()
        version += 1
        corridorVersion = version
        lock.unlock()

        let farY: CGFloat = LaneTuning.clipOverlayToRoadExtent
            ? max(horizonY, min(roadFarY ?? horizonY, yBottomGrid - 0.05 * srcH))
            : horizonY

        if DebugFlags.laneDebugLog {
            print(String(format: "[LaneDbg] %@ %@ H=%.0f hor=%.0f dash=%.2f %@ healthy=%d pts=%d L=%d R=%d wScale=%.2f acc=%d anch=%d conf=%d src=%@",
                         landscape ? "LAND" : "PORT", plan.runModel ? "MODEL" : "CV", Double(srcH), Double(horizonY), Double(dashTopFrac),
                         plan.runModel ? dbgModelNote : "-", modelHealthy ? 1 : 0, grid.candidatePointCount,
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
        let top = (c.top).clamped(to: 0...0.5) * srcH
        let bottom = (c.bottom).clamped(to: 0...0.5) * srcH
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
            let v = (r.nearY / srcH).clamped(to: 0.45...1.0)
            sample = (v, v)
        }

        if let sm = sample {
            cal.addDashboard(left: Double(sm.l), right: Double(sm.r))
            dashEdgeL += (sm.l - dashEdgeL) * 0.15
            dashEdgeR += (sm.r - dashEdgeR) * 0.15
            dashEdgeL = dashEdgeL.clamped(to: 0.45...1.0)
            dashEdgeR = dashEdgeR.clamped(to: 0.45...1.0)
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
            slope = slope.clamped(to: -0.25...0.25)
            return (mx, my, slope)
        }
        var f = fit(pts)
        let inl = pts.filter { abs($0.y - (f.my + f.slope * ($0.x - f.mx))) <= 0.06 * srcH }
        if inl.count >= 3 && inl.count < pts.count { f = fit(inl) }
        let yl = ((f.my + f.slope * (0 - f.mx)) / srcH).clamped(to: 0.45...1.0)
        let yr = ((f.my + f.slope * (srcW - f.mx)) / srcH).clamped(to: 0.45...1.0)
        return (yl, yr)
    }

}
