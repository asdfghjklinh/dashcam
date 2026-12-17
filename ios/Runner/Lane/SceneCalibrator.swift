// File: ios/Runner/Lane/SceneCalibrator.swift
import Foundation
import CoreGraphics
import QuartzCore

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
        print("♻️ [LaneCalib] Phát hiện gắn lại điện thoại: học lại chân trời / táp lô / điểm bắt đầu làn")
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
