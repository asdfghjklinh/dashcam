// File: Runner/aiDetectLane/LaneScene.swift
import AVFoundation
import CoreGraphics
import Foundation
import QuartzCore

// MARK: - LaneCorridor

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

/// Dựng lại đa giác làn theo tần suất vẽ; giữa hai lần dùng lại hình cũ (renderer cache ảnh theo `version`)
final class LaneOverlayShapeCache {
    private var shape: LaneOverlayShape?
    private var version = -1
    private var lastTime: CFTimeInterval = 0

    /// `visible` = có cần vẽ làn không (bật hiển thị làn + làn đủ tin cậy); false thì xoá cache
    func shape(for corridor: LaneCorridor?, visible: Bool, refreshHz: Double, now: CFTimeInterval) -> LaneOverlayShape? {
        guard visible, let c = corridor else {
            shape = nil
            return nil
        }
        let interval = 1.0 / max(0.5, refreshHz)
        if shape == nil || (c.version != version && now - lastTime >= interval) {
            shape = c.overlayShape()
            version = c.version
            lastTime = now
        }
        return shape
    }
}

// MARK: - LaneRunPattern

extension SamplingLevel {
    // MARK: Mẫu xen kẽ CV : model (CHỈ cho nhận diện làn)

    /// Trong số frame làn được phép xử lý ở mức này (theo % của mức), chạy xen kẽ `cv` frame CV rồi `model` frame model.
    /// Giá trị mặc định xấp xỉ 10 / 25 / 40 / 60 / 75% frame CV. Sửa tuỳ ý để thử nghiệm, hoặc Dart ghi đè bằng khoá `laneRunPattern`.
    var laneRunPattern: LaneRunPattern {
        switch self {
        case .turnOff:  return LaneRunPattern(cv: 0, model: 0)
        case .veryLow:  return LaneRunPattern(cv: 1, model: 9)
        case .low:      return LaneRunPattern(cv: 1, model: 3)
        case .medium:   return LaneRunPattern(cv: 2, model: 3)
        case .high:     return LaneRunPattern(cv: 3, model: 2)
        case .veryHigh: return LaneRunPattern(cv: 3, model: 1)
        }
    }
}

enum LaneFrameKind { case cv, model }

/// Mẫu (numRunCv : numRunModel). 0:1 = chỉ model, 1:0 = chỉ CV, 5:5 = 5 frame CV rồi 5 frame model, lặp lại.
struct LaneRunPattern: Equatable {
    var cv: Int
    var model: Int

    init(cv: Int, model: Int) {
        self.cv = max(0, min(99, cv))
        self.model = max(0, min(99, model))
    }

    /// Đọc chuỗi dạng "8:4". Trả nil nếu sai cú pháp. "0:0" -> 1:0 (CV).
    init?(string: String?) {
        guard let s = string?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let a = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let b = Int(parts[1].trimmingCharacters(in: .whitespaces)),
              a >= 0, b >= 0 else { return nil }
        self.init(cv: a, model: b)
        if self.cv == 0 && self.model == 0 { self.cv = 1 }
    }

    var description: String { "\(cv):\(model)" }
}

/// Con trỏ chạy theo mẫu: `cv` frame đầu là CV, `model` frame sau là model, rồi quay lại.
struct PatternCursor {
    private var pos = 0

    mutating func next(cv: Int, model: Int) -> LaneFrameKind {
        if model <= 0 { return .cv }
        if cv <= 0 { return .model }
        let total = cv + model
        if pos >= total { pos = 0 }
        let kind: LaneFrameKind = pos < cv ? .cv : .model
        pos += 1
        return kind
    }
}

// MARK: - LaneTuning

/// Tham số nhận diện làn (đổi lúc chạy / biên dịch tuỳ ý)
enum LaneTuning {
    /// Chân trời từ độ nghiêng điện thoại (gia tốc kế/con quay) khi chưa học xong chân trời của cảnh.
    static var useIMUHorizon = true

    /// Cắt đa giác vẽ làn theo đoạn đường mà model thấy được (mặt nạ "mặt đường")
    static var clipOverlayToRoadExtent = true

    /// Mép táp lô mặc định (tỉ lệ chiều cao ảnh) khi chưa học được
    static let defaultDashboardTopFraction: CGFloat = 0.90

    // ── KHÁC BIỆT DUY NHẤT giữa ảnh ngang và ảnh dọc: vùng đưa vào model ─────────────────────────────
    // Ảnh được cắt bỏ phía trên (trời) và phía dưới (táp lô) theo tỉ lệ chiều cao ảnh, phần còn lại LETTERBOX vào đầu vào 16:9.
    // Ảnh ngang đưa trọn khung (0 / 0). Ảnh dọc bỏ bớt rìa trên / dưới (thử 0.10 hoặc 0.20). Mọi xử lý khác (tốc độ, góc máy,
    // tiêu cự, chân trời, học cảnh ...) dùng CHUNG một đường code và cùng tham số.
    static var landscapeCropTop: CGFloat = 0.0
    static var landscapeCropBottom: CGFloat = 0.0
    static var portraitCropTop: CGFloat = 0.20
    static var portraitCropBottom: CGFloat = 0.10

    static func crop(landscape: Bool) -> (top: CGFloat, bottom: CGFloat) {
        landscape ? (landscapeCropTop, landscapeCropBottom) : (portraitCropTop, portraitCropBottom)
    }

    /// Tốc độ tối thiểu (m/s) để lấy mẫu học điểm hội tụ / điểm bắt đầu làn (tránh học lúc đứng yên / quẹo gắt).
    /// Đặt 0 khi thử nghiệm tại bàn bằng video.
    static var learnMinSpeedMps: Double = 5.0

    /// Số lần dò táp lô tối đa (frame model nhìn nửa dưới ảnh) khi ảnh bị crop mất phần đáy và chưa học được táp lô
    static var maxDashProbes = 12

    /// Dung sai (theo bề rộng làn) khi CV bám theo vị trí model gần nhất
    static let anchorToleranceLanes: CGFloat = 0.35

    /// Model làn có chạy để hỗ trợ phân loại xe hiển thị (ẩn xe ngược chiều / xe đỗ lề) khi KHÔNG hiện làn và KHÔNG bật cảnh báo không.
    /// false (mặc định): làn chỉ chạy để hiện làn hoặc cảnh báo; true: aiDetectLane bật + có xe hiển thị là chạy làn.
    static var laneAssistsCarClassification = false

    /// Tên model làn trong bundle (LaneNetLandscape.mlmodelc)
    static let modelName = "LaneNetLandscape"

    /// Nhân phần cứng cho model làn (CoreML). Mặc định `.cpuAndGPU` (khởi động); ComputeAutoTuner đo rồi thay bằng nhân tốt nhất cho phiên bản iOS.
    /// Đo trên iPhone 11 Pro Max (Release): predict .all ~86-97 ms, .neuralEngine ~198 ms (conv giãn nở 8/16 và khối attention không chạy được trên ANE
    /// nên rơi xuống CPU, 18 lần chuyển nhân). Đổi để A/B trên máy thật (đo cả pin / nhiệt).
    static var modelCompute: LaneComputeChoice = .cpuAndGPU


    /// Lưu dữ liệu học chân trời / táp lô vào UserDefaults để lần sau không phải học lại
    static var persistCalibration = true
}

// MARK: - SceneCalibrator

/// Trạng thái học cảnh (gửi cho Dart để hiển thị / gỡ lỗi). Mọi giá trị là tỉ lệ so với ảnh đứng đầy đủ.
struct CalibrationStatus {
    var horizonReady = false
    var dashboardReady = false
    var slopeMode = false
    var horizonFraction: Double?          // y điểm hội tụ / chiều cao ảnh
    var vanishingXFraction: Double?       // x điểm hội tụ / chiều rộng ảnh
    var dashboardLeftY: Double?           // y mép táp lô tại mép TRÁI khung (1.0 = không thấy táp lô)
    var dashboardRightY: Double?          // y mép táp lô tại mép PHẢI khung
    var nearLeftX: Double?                // x điểm bắt đầu làn phía gần (vạch trái) / chiều rộng, tại hàng tham chiếu
    var nearRightX: Double?
    var laneStartReady = false
}

/// Histogram có suy giảm, ước lượng bằng "mode" (chịu được nhiễu / mẫu sai tốt hơn trung bình).
struct DecayHistogram {
    let bins: Int
    let lo: Double
    let step: Double
    var h: [Double]
    var total = 0.0

    init(bins: Int, lo: Double, step: Double) {
        self.bins = bins
        self.lo = lo
        self.step = step
        self.h = [Double](repeating: 0, count: bins)
    }

    var hi: Double { lo + Double(bins) * step }

    mutating func add(_ v: Double, weight: Double, decay: Double) {
        guard v.isFinite else { return }
        let c = min(max(v, lo + 1e-9), hi - 1e-9)
        for i in h.indices { h[i] *= decay }
        total = total * decay + weight
        h[Int((c - lo) / step)] += weight
    }

    mutating func clear() {
        for i in h.indices { h[i] = 0 }
        total = 0
    }

    /// Đỉnh (cửa sổ 3 ô) rồi lấy trọng tâm trong ±3 ô
    func mode() -> Double? {
        guard bins > 4 else { return nil }
        var best = -1
        var bestV = 0.0
        for i in 1..<(bins - 1) {
            let v = h[i - 1] + h[i] + h[i + 1]
            if v > bestV { bestV = v; best = i }
        }
        guard best >= 0, bestV > 0 else { return nil }
        var sw = 0.0
        var sx = 0.0
        for j in Swift.max(0, best - 3)...Swift.min(bins - 1, best + 3) {
            sw += h[j]
            sx += h[j] * (lo + (Double(j) + 0.5) * step)
        }
        return sw > 0 ? sx / sw : nil
    }
}

/// Học thống kê đơn giản về CẢNH từ kết quả tích luỹ của model và CV, riêng cho từng nhóm hướng (đứng / ngang), có lưu lại:
///  1. Điểm hội tụ của vạch kẻ đường (x, y) -> đường chân trời của mặt đường.
///  2. Hai điểm mép táp lô cắt hai mép TRÁI / PHẢI khung hình (1.0 = không thấy táp lô; ảnh đứng có thể nằm dưới vùng crop).
///  3. Hai điểm bắt đầu làn phía gần (vạch trái, vạch phải) tại hàng tham chiếu.
///
/// Lên / xuống dốc: camera gắn trên xe nên khi dốc ổn định, điểm hội tụ của làn trong ảnh gần như đứng yên trong khi góc ngẩng IMU
/// đổi. Đổi chỗ gắn điện thoại thì điểm hội tụ dịch theo f*(tanθ - tanθ0). Bộ học so hai giả thuyết bằng phiếu bầu:
/// A (đứng yên = dốc -> đóng băng học y), B (dịch theo IMU = gắn lại -> học lại từ đầu).
/// Pitch nhất thời (phanh, ổ gà) tách bằng θ_slow (EMA ~5 s): chân trời = vp*H + f*(tanθ - tanθ_slow).
///
/// Chỉ dùng trên queue của LaneEstimator (không khoá). Lưu UserDefaults tối đa mỗi 60 s.
final class SceneCalibrator {
    private let key: String
    private let decay = 0.995
    private let vpReadyWeight = 12.0
    private let dashReadyWeight = 6.0
    private let startReadyWeight = 12.0
    private let slopeAngle = 0.0175          // 1 độ
    private let voteNeeded = 12

    private var vpY = DecayHistogram(bins: 180, lo: 0.0, step: 0.005)
    private var vpX = DecayHistogram(bins: 200, lo: 0.0, step: 0.005)
    private var nearL = DecayHistogram(bins: 200, lo: -0.5, step: 0.01)
    private var nearR = DecayHistogram(bins: 200, lo: -0.5, step: 0.01)
    private var dashL = DecayHistogram(bins: 110, lo: 0.45, step: 0.005)
    private var dashR = DecayHistogram(bins: 110, lo: 0.45, step: 0.005)

    private var thetaSlow: Double?
    private var theta0: Double?
    private var lastThetaTime: CFTimeInterval = 0
    private(set) var slopeMode = false
    private var votesA = 0
    private var votesB = 0

    private var dirty = false
    private var lastSave: CFTimeInterval = 0

    init(orientationClass: String) {
        key = "dashcam.lane.calib.v2." + orientationClass
        load()
    }

    // MARK: Trạng thái

    var dashboardReady: Bool { dashL.total >= dashReadyWeight && dashR.total >= dashReadyWeight }
    var horizonReady: Bool { vpY.total >= vpReadyWeight }
    var laneStartReady: Bool { nearL.total >= startReadyWeight && nearR.total >= startReadyWeight && vpX.total >= startReadyWeight }

    var status: CalibrationStatus {
        var s = CalibrationStatus()
        s.horizonReady = horizonReady
        s.dashboardReady = dashboardReady
        s.slopeMode = slopeMode
        s.laneStartReady = laneStartReady
        if horizonReady { s.horizonFraction = vpY.mode() }
        if vpX.total >= startReadyWeight { s.vanishingXFraction = vpX.mode() }
        if let d = dashboardLine() { s.dashboardLeftY = d.left; s.dashboardRightY = d.right }
        if laneStartReady { s.nearLeftX = nearL.mode(); s.nearRightX = nearR.mode() }
        return s
    }

    /// Bắt đầu phiên mới: xoá phần tạm thời (θ_slow, phiếu), giữ histogram đã học.
    func resetVolatile() {
        thetaSlow = nil
        votesA = 0
        votesB = 0
        slopeMode = false
    }

    // MARK: Góc ngẩng

    func observeElevation(_ theta: Double?, now: CFTimeInterval) {
        guard let t = theta else { return }
        if let s = thetaSlow {
            let dt = max(0, min(5, now - lastThetaTime))
            let a = 1 - exp(-dt / 5.0)
            thetaSlow = s + (t - s) * a
        } else {
            thetaSlow = t
            if theta0 == nil { theta0 = t }
        }
        lastThetaTime = now
    }

    // MARK: Điểm hội tụ / chân trời

    /// Chân trời (tỉ lệ chiều cao ảnh) khi đã học xong; nil nếu chưa (dùng IMU / hằng số).
    func horizonFraction(elevation: Double?, f: Double, srcH: Double) -> Double? {
        guard horizonReady, let v = vpY.mode() else { return nil }
        var h = v
        if let e = elevation, let ts = thetaSlow {
            h += f * (tan(e) - tan(ts)) / srcH
        }
        return h
    }

    /// x điểm hội tụ (tỉ lệ chiều rộng) khi đã học; nil nếu chưa.
    func vanishingXFraction() -> Double? {
        vpX.total >= startReadyWeight ? vpX.mode() : nil
    }

    /// Một mẫu y của điểm hội tụ (tỉ lệ chiều cao ảnh), `weight` theo độ tin cậy nguồn.
    func addVanishingY(_ yFrac: Double, weight: Double, elevation: Double?, f: Double, srcH: Double) {
        var norm = yFrac
        if let e = elevation, let ts = thetaSlow {
            norm -= f * (tan(e) - tan(ts)) / srcH
        }
        guard norm > vpY.lo, norm < vpY.hi else { return }

        if let ts = thetaSlow, let t0 = theta0 {
            if abs(ts - t0) > slopeAngle {
                if let m = vpY.mode(), horizonReady {
                    let shift = f * (tan(ts) - tan(t0)) / srcH
                    if abs(shift) > 0.012 {
                        let dA = abs(norm - m)
                        let dB = abs(norm - (m + shift))
                        if dA + 0.004 < dB { votesA += 1 } else if dB + 0.004 < dA { votesB += 1 }
                        if votesB >= voteNeeded && votesB > 2 * votesA {
                            relearn(newTheta0: ts)
                        } else if votesA >= voteNeeded && votesA > 2 * votesB {
                            slopeMode = true
                        }
                    }
                }
            } else {
                votesA = 0
                votesB = 0
                slopeMode = false
                theta0 = t0 + (ts - t0) * 0.002        // Theo dõi trôi chậm
            }
        }

        if slopeMode { return }                        // Đang trên dốc ổn định: đóng băng, không làm bẩn histogram
        vpY.add(norm, weight: weight, decay: decay)
        dirty = true
    }

    // MARK: Hình học làn phía gần

    /// x điểm hội tụ và x hai vạch tại hàng tham chiếu (đều chia cho chiều rộng ảnh)
    func addLaneGeometry(vpX x: Double, nearLeft: Double, nearRight: Double, weight: Double) {
        vpX.add(x, weight: weight, decay: decay)
        nearL.add(nearLeft, weight: weight, decay: decay)
        nearR.add(nearRight, weight: weight, decay: decay)
        dirty = true
    }

    func nearStart() -> (left: Double, right: Double)? {
        guard laneStartReady, let l = nearL.mode(), let r = nearR.mode(), r > l else { return nil }
        return (l, r)
    }

    // MARK: Táp lô

    /// y mép táp lô (tỉ lệ chiều cao ảnh) tại mép trái và mép phải khung hình. 1.0 trở lên = không thấy.
    func addDashboard(left: Double, right: Double) {
        dashL.add(left, weight: 1, decay: decay)
        dashR.add(right, weight: 1, decay: decay)
        dirty = true
    }

    func dashboardLine() -> (left: Double, right: Double)? {
        guard dashboardReady, let l = dashL.mode(), let r = dashR.mode() else { return nil }
        return (l, r)
    }

    // MARK: Nội bộ

    private func relearn(newTheta0: Double) {
        vpY.clear(); vpX.clear(); nearL.clear(); nearR.clear(); dashL.clear(); dashR.clear()
        theta0 = newTheta0
        votesA = 0
        votesB = 0
        slopeMode = false
        dirty = true
        zLog("♻️ [LaneCalib] Phát hiện gắn lại điện thoại: học lại chân trời / táp lô / điểm bắt đầu làn")
    }

    // MARK: Lưu / nạp

    func saveIfNeeded(now: CFTimeInterval, force: Bool = false) {
        guard LaneTuning.persistCalibration, dirty else { return }
        guard force || now - lastSave > 60 else { return }
        lastSave = now
        dirty = false
        var d: [String: Any] = [:]
        func put(_ name: String, _ hist: DecayHistogram) {
            d[name] = hist.h
            d[name + "W"] = hist.total
        }
        put("vpY", vpY); put("vpX", vpX); put("nearL", nearL); put("nearR", nearR); put("dashL", dashL); put("dashR", dashR)
        if let t = theta0 { d["theta0"] = t }
        UserDefaults.standard.set(d, forKey: key)
    }

    private func load() {
        guard LaneTuning.persistCalibration, let d = UserDefaults.standard.dictionary(forKey: key) else { return }
        func get(_ name: String, _ hist: inout DecayHistogram) {
            if let a = d[name] as? [Double], a.count == hist.bins {
                hist.h = a
                hist.total = (d[name + "W"] as? Double) ?? a.reduce(0, +)
            }
        }
        get("vpY", &vpY); get("vpX", &vpX); get("nearL", &nearL); get("nearR", &nearR); get("dashL", &dashL); get("dashR", &dashR)
        theta0 = d["theta0"] as? Double
    }
}
