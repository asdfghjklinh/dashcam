// File: ios/Runner/Lane/LaneEstimator.swift
import Foundation
import CoreImage
import CoreGraphics
import AVFoundation
import QuartzCore

private let laneGridW = 256
private let laneGridH = 128
private let modelThreshold: UInt8 = 110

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
        case vision          // Thấy cả hai vạch (CV, hoặc model không khả dụng)
        case visionOneLine   // Thấy một vạch, suy ra vạch còn lại
        case trajectory      // Không thấy vạch: chỉ dự đoán từ hình học + cảm biến
    }

    let srcW: CGFloat
    let srcH: CGFloat
    let yBottom: CGFloat
    let horizonY: CGFloat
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

    /// Đa giác làn kéo dài từ đáy ROI tới sát đường chân trời (đến ~200 m).
    /// Lấy mẫu đều theo KHOẢNG CÁCH THỰC (dy = f * h / Z) chứ không theo pixel, nên phần xa (cao tốc) vẫn đủ điểm
    /// và đa giác không bị cắt ở một chiều cao cố định.
    func overlayShape() -> LaneOverlayShape? {
        let f = CameraCalibration.focalLengthFactor * max(srcW, srcH)
        let h = CameraCalibration.cameraHeightMeters
        let dyBottom = yBottom - horizonY
        guard dyBottom > 20 else { return nil }

        let minFarDy = max(6, 0.004 * srcH)
        var ys: [CGFloat] = [yBottom]
        for z: CGFloat in [3, 4.5, 6.5, 9, 13, 18, 25, 35, 50, 70, 100, 140, 200] {
            let dy = f * h / z
            if dy < dyBottom - 2 && dy >= minFarDy { ys.append(horizonY + dy) }
        }

        // Gần -> xa  ==>  xa -> gần (y tăng dần) cho đa giác
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        for y in ys.reversed() {
            let yn = y / srcH
            guard let b = bounds(atNormalizedY: yn) else { continue }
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
/// 1. Model CoreML (LaneModelDetector, Neural Engine): mặt nạ xác suất vạch kẻ. Chạy THƯA (0.5 - 8 Hz).
///    Mạnh ở vạch mờ, bóng cây, mặt đường nhiều vết nứt / mép lề mà CV cổ điển hay nhầm.
/// 2. CV cổ điển (ridge + Hough có ràng buộc điểm triệt tiêu): chạy dày hơn (2 - 15 Hz). Khi có mặt nạ model
///    còn "tươi", điểm ridge không được model xác nhận bị giảm trọng số (còn 20%), và các vạch do model thấy
///    được thêm vào làm điểm bỏ phiếu. Điều này loại phần lớn ứng viên nhiễu mà không phải chạy model mỗi lượt.
/// 3. Quỹ đạo từ cảm biến (yaw rate / tốc độ): bù độ cong cho hành lang, và là phương án cuối khi không thấy vạch.
///
/// Độ tin cậy 0-100 có thêm thừa số "đồng thuận": CV và model cùng thấy vạch thì cao; chỉ CV thấy (model khoẻ
/// nhưng không thấy) thì bị trừ mạnh; model thấy một mình thì trừ nhẹ.
///
/// Tần suất do `frequency` quyết định (xem SamplingLevel.swift), tự hạ khi máy nóng / Low Power Mode /
/// xe đứng yên, và model chạy thưa hơn khi làn đã ổn định lâu. Các con số chi phí chưa được đo trên máy thật.
final class LaneEstimator {
    private let roiTopBelowHorizon: CGFloat = 0.05
    private let roiBottomFraction: CGFloat = 0.88
    private let nominalLaneWidthMeters: CGFloat = 3.5
    private let fallbackHalfWidthMeters: CGFloat = 1.75
    private let maxPoints = 4000

    private let queue = DispatchQueue(label: "com.dashcam.lane", qos: .utility)
    private let lock = NSLock()

    // Trạng thái dùng chung giữa luồng camera và queue (bảo vệ bằng `lock`)
    private var busy = false
    private var latest: LaneCorridor?
    private var version = 0
    private var _frequency: SamplingLevel = .medium
    private var _overlayHz: Double = 6
    private var _freshWindow: CFTimeInterval = 1.5
    private var _modelIntervalScale: Double = 1
    private var _modelUsable = true
    private var _lastModelUse: CFTimeInterval = 0

    // Chỉ dùng ở luồng camera (hàm process)
    private var lastRun: CFTimeInterval = 0
    private var lastModelRun: CFTimeInterval = 0

    private let scheduler = LaneScheduler()
    private let modelDetector = LaneModelDetector()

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

    private struct LineFit {
        var xb: CGFloat
        var k: CGFloat
        var quality: CGFloat
        var cvCoverage: CGFloat = 0      // Tỉ lệ hàng (trong vùng model phủ) có ridge CV sát đường
        var modelCoverage: CGFloat = 0   // Tỉ lệ hàng (trong vùng model phủ) mà mặt nạ model sát đường
        var coveredRows: Int = 0
    }

    private struct Measurement {
        var left: LineFit?
        var right: LineFit?
        var contrastStd: CGFloat = 0
        var meanLuma: CGFloat = 0
        var modelUsed = false
    }

    private struct Smoothed {
        var xbL: CGFloat
        var kL: CGFloat
        var xbR: CGFloat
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
        get {
            lock.lock(); defer { lock.unlock() }
            return _frequency
        }
        set {
            lock.lock()
            let old = _frequency
            _frequency = newValue
            lock.unlock()
            guard old != newValue else { return }

            if newValue == .turnOff {
                reset()
                queue.async { [weak self] in self?.modelDetector.unload() }
            } else if old == .turnOff {
                lock.lock(); _modelUsable = true; lock.unlock()
                queue.async { [weak self] in _ = self?.modelDetector.prepare() }   // nạp trước, tránh giật ở lượt đầu
            }
        }
    }

    /// Tần suất dựng lại đa giác làn để vẽ (Hz), đã tính cả việc hạ do nhiệt / pin.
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
        _modelIntervalScale = 1
        lock.unlock()
        queue.async { [weak self] in
            self?.state = nil
            self?.pendingJumps = 0
            self?.modelOutput = nil
            self?.stableRuns = 0
        }
    }

    /// Gọi mỗi frame từ queue camera; tự giới hạn theo lịch và bỏ qua nếu lượt trước chưa xong.
    func process(
        pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        egoSpeedMps: Double,
        curvature: Double
    ) {
        let now = CACurrentMediaTime()

        lock.lock()
        let level = _frequency
        let scale = _modelIntervalScale
        let usable = _modelUsable
        lock.unlock()

        let schedule = scheduler.schedule(level: level, now: now, egoSpeedMps: egoSpeedMps, modelIntervalScale: scale)
        guard schedule.cvHz > 0 else { return }
        guard now - lastRun >= 0.85 / schedule.cvHz else { return }

        lock.lock()
        if busy { lock.unlock(); return }
        busy = true
        _overlayHz = schedule.overlayHz
        _freshWindow = max(1.5, 3.0 / schedule.cvHz)
        lock.unlock()
        lastRun = now

        let runModel = usable && schedule.modelHz > 0 && now - lastModelRun >= 0.85 / schedule.modelHz
        if runModel { lastModelRun = now }
        let hold = max(1.2, 3.0 / schedule.cvHz)

        queue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.lock.lock()
                self.busy = false
                self.lock.unlock()
            }
            self.run(pixelBuffer: pixelBuffer, orientation: orientation,
                     egoSpeedMps: egoSpeedMps, curvature: curvature,
                     now: now, runModel: runModel, holdSeconds: hold)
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
        now: CFTimeInterval,
        runModel: Bool,
        holdSeconds: CFTimeInterval
    ) {
        guard let buf = smallBuffer else { return }

        if stateOrientation != orientation {
            state = nil
            pendingJumps = 0
            modelOutput = nil
            stableRuns = 0
            stateOrientation = orientation
        }

        let upright = FrameGeometry.uprightImage(from: pixelBuffer, orientation: orientation)
        let srcW = max(1, upright.extent.width)
        let srcH = max(1, upright.extent.height)
        let landscape = FrameGeometry.isLandscape(orientation)
        let camH = CameraCalibration.cameraHeightMeters

        let horizonY = CameraCalibration.vanishingY(landscape: landscape) * srcH
        let yTop = horizonY + roiTopBelowHorizon * srcH
        let yBot = roiBottomFraction * srcH
        guard yBot - yTop > 40 else { return }
        let roiH = yBot - yTop

        let sx = CGFloat(laneGridW) / srcW
        let sy = CGFloat(laneGridH) / roiH

        // 1. Model (thưa): chạy trên Neural Engine, trên chính queue này
        if runModel {
            if modelDetector.prepare() {
                let band = modelDetector.band(srcW: srcW, srcH: srcH, horizonY: horizonY, landscape: landscape)
                if let out = modelDetector.infer(upright: upright, srcH: srcH, band: band,
                                                 orientation: orientation, now: now),
                   out.looksSane {
                    modelOutput = out
                }
            } else {
                lock.lock(); _modelUsable = false; lock.unlock()   // Không có model trong bundle: chỉ CV + quỹ đạo
            }
        }

        // 2. Chiếu mặt nạ model gần nhất lên lưới CV nếu còn đủ "tươi"
        //    Đường thẳng thì hình học vạch gần như không đổi theo thời gian; vào cua thì trôi nhanh -> hạn dùng ngắn.
        let maxAge: CFTimeInterval = abs(curvature) < 1.0 / 400 ? 2.5 : 0.8
        var modelHealthy = false
        if let mo = modelOutput, mo.orientation == orientation, now - mo.timestamp <= maxAge {
            modelHealthy = projectModel(mo, yTop: yTop, sx: sx, sy: sy)
        }
        if modelHealthy {
            lock.lock(); _lastModelUse = now; lock.unlock()
        }

        // 3. CV: crop ROI -> ảnh 256x128
        let scaled = upright
            .cropped(to: CGRect(x: 0, y: srcH - yBot, width: srcW, height: roiH))
            .transformed(by: CGAffineTransform(translationX: 0, y: -(srcH - yBot)))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        ciContext.render(scaled, to: buf,
                         bounds: CGRect(x: 0, y: 0, width: laneGridW, height: laneGridH),
                         colorSpace: rgb)

        let vxS = CameraCalibration.vanishingX * CGFloat(laneGridW)
        let vyS = (horizonY - yTop) * sy                       // âm: nằm phía trên ROI
        let ybS = CGFloat(laneGridH - 1)
        let denom = ybS - vyS

        let m = measure(buffer: buf, vx: Float(vxS), vy: Float(vyS), useModel: modelHealthy)

        // Bề rộng làn kỳ vọng tại hàng đáy (pixel ảnh nhỏ)
        let expectedW = nominalLaneWidthMeters * (yBot - horizonY) / camH * sx

        var left = m.left
        var right = m.right
        var widthScore: CGFloat = 1
        if let l = left, let r = right {
            let ratio = (r.xb - l.xb) / expectedW
            if ratio < 0.45 || ratio > 2.3 {
                if l.quality >= r.quality { right = nil } else { left = nil }   // Cặp vạch vô lý -> giữ vạch mạnh hơn
            } else if ratio < 0.65 {
                widthScore = (ratio - 0.45) / 0.20
            } else if ratio > 1.5 {
                widthScore = (2.3 - ratio) / 0.8
            }
        }

        // Đồng thuận CV - model (1.0 nếu không có model để so)
        let agree = agreement(left: left, right: right, modelUsed: m.modelUsed)

        let width0 = state?.width ?? expectedW
        var measured: (xbL: CGFloat, kL: CGFloat, xbR: CGFloat, kR: CGFloat, base: CGFloat, both: Bool)?
        if let l = left, let r = right {
            measured = (l.xb, l.k, r.xb, r.k, (l.quality + r.quality) / 2, true)
        } else if let l = left {
            let xr = l.xb + width0
            measured = (l.xb, l.k, xr, (xr - vxS) / denom, 0.65 * l.quality, false)
        } else if let r = right {
            let xl = r.xb - width0
            measured = (xl, (xl - vxS) / denom, r.xb, r.k, 0.65 * r.quality, false)
        }

        var accepted = false
        if let me = measured {
            if var s = state {
                let w = max(10, s.width)
                let jump = (abs(me.xbL - s.xbL) + abs(me.xbR - s.xbR)) / (2 * w)
                if jump > 0.5 && pendingJumps < 3 {
                    pendingJumps += 1           // Nhảy bất thường: chờ xác nhận thêm vài lượt (đổi làn / nhiễu)
                } else {
                    let snap = jump > 0.5
                    pendingJumps = 0
                    let a: CGFloat = snap ? 1.0 : 0.4
                    s.xbL += (me.xbL - s.xbL) * a
                    s.kL += (me.kL - s.kL) * a
                    s.xbR += (me.xbR - s.xbR) * a
                    s.kR += (me.kR - s.kR) * a
                    if me.both { s.width += ((me.xbR - me.xbL) - s.width) * a }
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
                let w = me.both ? (me.xbR - me.xbL) : width0
                state = Smoothed(
                    xbL: me.xbL, kL: me.kL, xbR: me.xbR, kR: me.kR,
                    width: w, quality: me.base, widthScore: widthScore, agree: agree,
                    jitter: 0, samples: 1, lastVisionTime: now, bothLines: me.both
                )
                accepted = true
            }
        }

        if let s = state, !accepted, now - s.lastVisionTime > holdSeconds {
            state = nil
        }

        // Số hạng bù độ cong từ cảm biến: shift(y) = C * (1/dy - 1/dyBottom), C = -f² κ h / 2 (κ>0: cua trái)
        let f = CameraCalibration.focalLengthFactor * max(srcW, srcH)
        let curveC: CGFloat = egoSpeedMps >= 3.0 ? -(f * f * CGFloat(curvature) * camH / 2) : 0
        let absKappa = abs(curvature)

        var xbL: CGFloat, kL: CGFloat, xbR: CGFloat, kR: CGFloat
        var confidence: Int
        var source: LaneCorridor.Source

        if let s = state {
            xbL = s.xbL; kL = s.kL; xbR = s.xbR; kR = s.kR

            let hybridOK = modelHealthy && s.bothLines && s.agree >= 0.9
            source = hybridOK ? .hybrid : (s.bothLines ? .vision : .visionOneLine)

            let age = now - s.lastVisionTime
            let stability = exp(-s.jitter / 0.12)
            let egoInside: CGFloat = (vxS >= s.xbL && vxS <= s.xbR) ? 1.0 : 0.5
            var contrast: CGFloat = m.contrastStd < 8 ? 0.5 : (m.contrastStd < 14 ? 0.8 : 1.0)
            var light: CGFloat = m.meanLuma < 30 ? 0.7 : 1.0
            if hybridOK {                      // Model thấy đồng thuận: ít phụ thuộc tương phản / ánh sáng của CV
                contrast = max(contrast, 0.85)
                light = max(light, 0.85)
            }
            let turn: CGFloat = absKappa > 1.0 / 60 ? 0.55 : (absKappa > 1.0 / 120 ? 0.75 : 1.0)
            let decay: CGFloat = max(0, 1 - CGFloat(age / holdSeconds) * 0.7)
            let ramp = min(1, CGFloat(s.samples) / 3)

            let core = s.quality * (0.4 + 0.3 * s.widthScore + 0.2 * stability + 0.1 * egoInside)
            let score = core * contrast * light * turn * decay * ramp * s.agree
            confidence = max(1, min(100, Int((score * 100).rounded())))

            // Làn ổn định lâu -> cho model chạy thưa hơn (phần tốn pin nhất)
            if hybridOK && confidence >= 75 && s.jitter < 0.05 { stableRuns += 1 } else { stableRuns = 0 }
        } else {
            // Không có vạch: hành lang suy ra từ hình học (nửa làn / độ cao camera) + cảm biến
            let half = fallbackHalfWidthMeters * (yBot - horizonY) / camH * sx
            xbL = vxS - half
            xbR = vxS + half
            kL = (xbL - vxS) / denom
            kR = (xbR - vxS) / denom
            source = .trajectory
            // Chỉ ở mức "rất thấp" (<= 20) để người dùng chọn Thấp trở lên sẽ không tin phép đoán này
            if egoSpeedMps >= 13.9 && absKappa < 1.0 / 800 {
                confidence = 20
            } else if egoSpeedMps >= 8 {
                confidence = 12
            } else {
                confidence = 5
            }
            stableRuns = 0
        }

        let newScale: Double = stableRuns >= 20 ? 3 : (stableRuns >= 8 ? 2 : 1)

        let corridorVersion: Int
        lock.lock()
        version += 1
        corridorVersion = version
        _modelIntervalScale = newScale
        lock.unlock()

        let corridor = LaneCorridor(
            srcW: srcW, srcH: srcH,
            yBottom: yTop + (CGFloat(laneGridH) - 0.5) / sy,
            horizonY: horizonY,
            xLeft: xbL / sx, xRight: xbR / sx,
            kLeft: kL * sy / sx, kRight: kR * sy / sx,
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
    private func agreement(left: LineFit?, right: LineFit?, modelUsed: Bool) -> CGFloat {
        guard modelUsed else { return 1 }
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

    private func measure(buffer: CVPixelBuffer, vx: Float, vy: Float, useModel: Bool) -> Measurement {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        var result = Measurement()
        result.modelUsed = useModel
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return result }
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        let src = base.assumingMemoryBound(to: UInt8.self)
        let gw = laneGridW, gh = laneGridH

        // 1. Độ sáng, cờ vàng, thống kê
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
        let ridgeThreshold = max(16, Int(0.55 * std))

        // 2. Điểm ứng viên
        //    - ridge CV: sọc sáng hẹp hơn nền nhựa đường của hàng đó, hoặc sọc vàng
        //      (nếu model khoẻ và hàng được model phủ: trọng số nhân (0.2 + 0.8 * xác suất model tại điểm đó))
        //    - model: tâm mỗi đoạn liên tiếp vượt ngưỡng trên từng hàng
        ptX.removeAll(keepingCapacity: true)
        ptY.removeAll(keepingCapacity: true)
        ptW.removeAll(keepingCapacity: true)
        ptSrc.removeAll(keepingCapacity: true)

        scan: for y in 0..<gh {
            let frac = Float(y + 1) / Float(gh)
            let hw = max(1, Int(frac * 4 + 0.5))          // Vạch gần camera rộng hơn
            let brightLimit = rowMean[y] + 18
            let covered = useModel && rowCovered[y]
            let rowBase = y * gw

            for x in hw..<(gw - hw) {
                let i = rowBase + x
                let c = Int(luma[i])
                let resp = 2 * c - Int(luma[i - hw]) - Int(luma[i + hw])
                let isYellow = yellow[i]
                if resp >= (isYellow ? ridgeThreshold / 2 : ridgeThreshold) && (c > brightLimit || isYellow) {
                    var w = Float(min(resp, 80)) / 80
                    if covered { w *= 0.2 + 0.8 * Float(modelGrid[i]) / 255 }
                    ptX.append(Float(x))
                    ptY.append(Float(y))
                    ptW.append(w)
                    ptSrc.append(0)
                    if ptX.count >= maxPoints { break scan }
                }
            }

            if covered {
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

        // 3. Hough 2 tham số: x = xb + k * (y - yb), mỗi điểm bỏ phiếu cho mọi k
        let nK = 81
        let kMin: Float = -2.0
        let kStep: Float = 0.05
        let xStep: Float = 4
        let xOff = Float(gw)
        let nX = Int((3 * Float(gw)) / xStep) + 1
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
            var k = kMin
            for ki in 0..<nK {
                let xb = px + k * dy
                let idx = Int((xb + xOff) / xStep)
                if idx >= 0 && idx < nX { acc[ki * nX + idx] += pw }
                k += kStep
            }
        }

        // 4. Tìm đỉnh mỗi bên, ràng buộc gần hướng hội tụ về điểm triệt tiêu
        let denom = yb - vy
        let minVotes: Float = 10
        var bestL: (v: Float, xb: Float, k: Float)?
        var bestR: (v: Float, xb: Float, k: Float)?
        let centerMargin = 0.03 * Float(gw)

        for ki in 0..<nK {
            let k = kMin + Float(ki) * kStep
            let rowBase = ki * nX
            for xi in 1..<(nX - 1) {
                let raw = acc[rowBase + xi]
                if raw < 4 { continue }
                let v = raw + 0.5 * (acc[rowBase + xi - 1] + acc[rowBase + xi + 1])
                if v < minVotes { continue }
                let xb = Float(xi) * xStep - xOff
                let kExp = (xb - vx) / denom
                if abs(k - kExp) > 0.30 + 0.35 * abs(kExp) { continue }
                if xb < vx - centerMargin {
                    if bestL == nil || v > bestL!.v { bestL = (v, xb, k) }
                } else if xb > vx + centerMargin {
                    if bestR == nil || v > bestR!.v { bestR = (v, xb, k) }
                }
            }
        }

        if let b = bestL { result.left = makeFit(xb: b.xb, k: b.k, yb: yb, useModel: useModel) }
        if let b = bestR { result.right = makeFit(xb: b.xb, k: b.k, yb: yb, useModel: useModel) }
        return result
    }

    /// Chất lượng đường thẳng (tỉ lệ hàng có điểm ứng viên sát đường: vạch liền ~0.9, vạch đứt ~0.4-0.6)
    /// và độ phủ riêng của CV / model trong vùng model phủ.
    private func makeFit(xb: Float, k: Float, yb: Float, useModel: Bool) -> LineFit {
        for i in rowHit.indices { rowHit[i] = false; rowHitCV[i] = false }
        for p in 0..<ptX.count {
            let expected = xb + k * (ptY[p] - yb)
            if abs(ptX[p] - expected) <= 3.0 {
                let r = Int(ptY[p])
                rowHit[r] = true
                if ptSrc[p] == 0 { rowHitCV[r] = true }
            }
        }
        var hits = 0
        for h in rowHit where h { hits += 1 }
        let coverage = CGFloat(hits) / CGFloat(laneGridH)
        var fit = LineFit(xb: CGFloat(xb), k: CGFloat(k), quality: min(1, coverage / 0.55))

        if useModel {
            var covered = 0, cvRows = 0, modelRows = 0
            let gw = laneGridW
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
