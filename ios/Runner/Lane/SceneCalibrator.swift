// File: ios/Runner/Lane/SceneCalibrator.swift
import Foundation
import CoreGraphics
import QuartzCore

/// Trạng thái học cảnh (gửi cho Dart để hiển thị / gỡ lỗi)
struct CalibrationStatus {
    var horizonReady = false
    var dashboardReady = false
    var slopeMode = false
    var horizonFraction: Double?
    var dashboardFraction: Double?
}

/// Học đơn giản (histogram có suy giảm) hai đại lượng của cảnh, riêng cho từng nhóm hướng (đứng / ngang):
///  - Điểm triệt tiêu của làn (tỉ lệ chiều cao ảnh) -> đường chân trời của MẶT ĐƯỜNG.
///  - Mép trên táp lô (tỉ lệ chiều cao ảnh) từ mặt nạ "mặt đường" của model.
///
/// Lên / xuống dốc: camera gắn trên xe nên khi dốc ổn định, điểm triệt tiêu của làn trong ảnh gần như đứng yên trong khi
/// góc ngẩng IMU đổi. Đổi chỗ gắn điện thoại thì điểm triệt tiêu dịch theo f*(tanθ - tanθ0). Bộ học so hai giả thuyết bằng
/// phiếu bầu: A (đứng yên = dốc -> đóng băng học), B (dịch theo IMU = gắn lại -> học lại từ đầu).
/// Pitch nhất thời (phanh, ổ gà) được tách bằng θ_slow (EMA ~5 s): chân trời = vp*H + f*(tanθ - tanθ_slow).
///
/// Chỉ dùng trên queue của LaneEstimator (không khoá). Lưu UserDefaults tối đa mỗi 60 s.
final class SceneCalibrator {
    private let key: String
    private let vpBins = 180
    private let vpMin = 0.0
    private let vpStep = 0.005
    private let dashBins = 110
    private let dashMin = 0.45
    private let dashStep = 0.005
    private let decay = 0.995
    private let vpReadyWeight = 12.0
    private let dashReadyWeight = 6.0
    private let slopeAngle = 0.0175          // 1 độ
    private let voteNeeded = 12

    private var vpHist: [Double]
    private var dashHist: [Double]
    private var vpTotal = 0.0
    private var dashTotal = 0.0

    private var thetaSlow: Double?
    private var theta0: Double?
    private var lastThetaTime: CFTimeInterval = 0
    private(set) var slopeMode = false
    private var votesA = 0
    private var votesB = 0

    private var dirty = false
    private var lastSave: CFTimeInterval = 0

    init(orientationClass: String) {
        key = "dashcam.lane.calib.v1." + orientationClass
        vpHist = [Double](repeating: 0, count: vpBins)
        dashHist = [Double](repeating: 0, count: dashBins)
        load()
    }

    // MARK: Trạng thái

    var status: CalibrationStatus {
        CalibrationStatus(
            horizonReady: vpTotal >= vpReadyWeight,
            dashboardReady: dashTotal >= dashReadyWeight,
            slopeMode: slopeMode,
            horizonFraction: vpTotal >= vpReadyWeight ? mode(vpHist, min: vpMin, step: vpStep) : nil,
            dashboardFraction: dashTotal >= dashReadyWeight ? mode(dashHist, min: dashMin, step: dashStep) : nil
        )
    }

    var dashboardReady: Bool { dashTotal >= dashReadyWeight }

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

    // MARK: Chân trời

    /// Chân trời (tỉ lệ chiều cao ảnh) khi đã học xong; nil nếu chưa (dùng IMU / hằng số).
    func horizonFraction(elevation: Double?, f: Double, srcH: Double) -> Double? {
        guard vpTotal >= vpReadyWeight, let v = mode(vpHist, min: vpMin, step: vpStep) else { return nil }
        var h = v
        if let e = elevation, let ts = thetaSlow {
            h += f * (tan(e) - tan(ts)) / srcH
        }
        return h
    }

    /// Một mẫu điểm triệt tiêu đo được (tỉ lệ chiều cao ảnh), `weight` theo độ tin cậy nguồn.
    func addVanishing(_ yFrac: Double, weight: Double, elevation: Double?, f: Double, srcH: Double, now: CFTimeInterval) {
        var norm = yFrac
        if let e = elevation, let ts = thetaSlow {
            norm -= f * (tan(e) - tan(ts)) / srcH
        }
        guard norm > vpMin, norm < vpMin + Double(vpBins) * vpStep else { return }

        if let ts = thetaSlow, let t0 = theta0 {
            if abs(ts - t0) > slopeAngle {
                if let m = mode(vpHist, min: vpMin, step: vpStep), vpTotal >= vpReadyWeight {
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

        for i in vpHist.indices { vpHist[i] *= decay }
        vpTotal = vpTotal * decay + weight
        let i = Int((norm - vpMin) / vpStep)
        if i >= 0 && i < vpBins { vpHist[i] += weight }
        dirty = true
    }

    // MARK: Táp lô

    func addDashboard(_ frac: Double) {
        guard frac >= dashMin, frac < dashMin + Double(dashBins) * dashStep else { return }
        for i in dashHist.indices { dashHist[i] *= decay }
        dashTotal = dashTotal * decay + 1
        let i = Int((frac - dashMin) / dashStep)
        if i >= 0 && i < dashBins { dashHist[i] += 1 }
        dirty = true
    }

    func dashboardFraction() -> Double? {
        guard dashTotal >= dashReadyWeight else { return nil }
        return mode(dashHist, min: dashMin, step: dashStep)
    }

    // MARK: Nội bộ

    private func relearn(newTheta0: Double) {
        for i in vpHist.indices { vpHist[i] = 0 }
        for i in dashHist.indices { dashHist[i] = 0 }
        vpTotal = 0
        dashTotal = 0
        theta0 = newTheta0
        votesA = 0
        votesB = 0
        slopeMode = false
        dirty = true
        print("♻️ [LaneCalib] Phát hiện gắn lại điện thoại: học lại chân trời / táp lô")
    }

    /// Đỉnh histogram (cửa sổ 3 ô) rồi lấy trọng tâm trong ±3 ô
    private func mode(_ h: [Double], min lo: Double, step: Double) -> Double? {
        guard h.count > 4 else { return nil }
        var best = -1
        var bestV = 0.0
        for i in 1..<(h.count - 1) {
            let v = h[i - 1] + h[i] + h[i + 1]
            if v > bestV { bestV = v; best = i }
        }
        guard best >= 0, bestV > 0 else { return nil }
        var sw = 0.0
        var sx = 0.0
        let a = Swift.max(0, best - 3)
        let b = Swift.min(h.count - 1, best + 3)
        for j in a...b {
            sw += h[j]
            sx += h[j] * (lo + (Double(j) + 0.5) * step)
        }
        return sw > 0 ? sx / sw : nil
    }

    // MARK: Lưu / nạp

    func saveIfNeeded(now: CFTimeInterval, force: Bool = false) {
        guard LaneTuning.persistCalibration, dirty else { return }
        guard force || now - lastSave > 60 else { return }
        lastSave = now
        dirty = false
        var d: [String: Any] = [
            "vp": vpHist, "dash": dashHist, "vpW": vpTotal, "dashW": dashTotal
        ]
        if let t = theta0 { d["theta0"] = t }
        UserDefaults.standard.set(d, forKey: key)
    }

    private func load() {
        guard LaneTuning.persistCalibration,
              let d = UserDefaults.standard.dictionary(forKey: key),
              let vp = d["vp"] as? [Double], vp.count == vpBins,
              let dash = d["dash"] as? [Double], dash.count == dashBins else { return }
        vpHist = vp
        dashHist = dash
        vpTotal = (d["vpW"] as? Double) ?? vp.reduce(0, +)
        dashTotal = (d["dashW"] as? Double) ?? dash.reduce(0, +)
        theta0 = d["theta0"] as? Double
    }
}
