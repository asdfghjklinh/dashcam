// File: ios/Runner/DetectMng.swift
import Foundation
import QuartzCore

/// Bộ điều phối tải cho hai tác vụ nhận diện (xe, làn) chạy trên cùng luồng frame camera.
///
/// Mỗi frame camera, `plan(...)` trả lời: frame này chạy nhận diện xe? nhận diện làn? Tỉ lệ (tần số lấy mẫu) của mỗi tác vụ do
/// người dùng cài và có thể đổi bất cứ lúc nào (kể cả do hạ mức theo nhiệt độ / pin): DetectMng đọc lại mỗi frame, không giữ
/// trạng thái nào phụ thuộc vào giá trị tỉ lệ cũ ngoài "tín dụng" tích luỹ.
///
/// Thuật toán: mỗi tác vụ có bộ tích luỹ (Bresenham): mỗi frame cộng `rate` (0...1); đủ 1 thì có quyền chạy và trừ 1.
/// Nhờ vậy mỗi tác vụ chạy đúng tỉ lệ dài hạn và các lần chạy cách đều nhau (mắt thấy mượt, không dồn cục).
///
///  - `.staggered` (mặc định): lệch pha hai tác vụ (xe tại pha 0, làn tại pha nửa chu kỳ) và mỗi frame chỉ cho MỘT tác vụ chạy
///    khi tổng tỉ lệ <= 1. Hai tác vụ cùng đến hạn thì tác vụ đến hạn lâu hơn chạy trước, tác vụ kia dời sang frame kế
///    (tín dụng vẫn giữ nên tỉ lệ dài hạn không đổi). Tổng tỉ lệ > 1 thì buộc phải cho tối đa hai tác vụ chạy chung frame
///    (không thì không đạt tỉ lệ yêu cầu).
///  - `.natural`: KHÔNG điều phối. Mỗi tác vụ tự lấy mẫu độc lập đúng tỉ lệ của mình (Bresenham riêng), có thể trùng frame hoặc
///    lệch nhau tuỳ ngẫu nhiên; không dời pha, không kiểm tra bận (mỗi detector tự bỏ lượt khi còn bận).
///  - `.synchronized`: hai tác vụ cùng pha, chạy chung frame rồi nghỉ. Dùng để so sánh A/B năng lượng / nhiệt với `.staggered`.
///
/// Chỉ dùng khi CẢ HAI tác vụ đang bật. Nếu một trong hai (hoặc cả hai) tắt thì nơi gọi không gọi DetectMng
/// (xem CameraNativeManager.scheduleDetection): tác vụ còn lại tự lấy mẫu theo tỉ lệ của nó.
///
/// Tác vụ đang chạy dở (`busy`) thì không được cấp thêm; tín dụng bị kẹp ở `maxCredit` để sau khi kẹt không "bù" dồn cục.
final class DetectMng {
    enum Mode: String {
        case staggered, synchronized, natural

        /// Khoá Dart `detectScheduleMode`; thiếu / sai = staggered
        init(dartKey: String?) {
            self = Mode(rawValue: dartKey ?? "") ?? .staggered
        }
    }

    struct Plan {
        var runCar = false
        var runLane = false
    }

    /// Cách bố trí tải. Có thể đổi lúc chạy.
    var mode: Mode = .staggered

    /// Tín dụng tối đa mỗi tác vụ (frame). > 1 cho phép bù một lượt bị dời / bận; không quá lớn để không dồn cục.
    var maxCredit: Double = 1.75

    private enum Job: Int { case car = 0, lane = 1 }

    private var credit: [Double] = [0, 0]
    private var carNatural = FractionSampler()
    private var laneNatural = FractionSampler()
    private var active: [Bool] = [false, false]

    // Thống kê gỡ lỗi
    private var statStart: CFTimeInterval = 0
    private var runs: [Int] = [0, 0]
    private var both = 0
    private var frames = 0

    /// Gọi MỘT lần mỗi frame camera.
    /// - Parameters:
    ///   - carRate / laneRate: tỉ lệ frame mong muốn (0...1; 0 = tắt), tức % / 100 đã qua hạ mức nhiệt / pin
    ///   - carBusy / laneBusy: lượt trước của tác vụ chưa xong
    func plan(carRate: Double, laneRate: Double, carBusy: Bool, laneBusy: Bool, now: CFTimeInterval) -> Plan {
        if mode == .natural {
            var p = Plan()
            p.runCar = carNatural.next(percent: clamp01(carRate) * 100)
            p.runLane = laneNatural.next(percent: clamp01(laneRate) * 100)
            return p
        }

        let rates = [clamp01(carRate), clamp01(laneRate)]
        let busy = [carBusy, laneBusy]

        // Bật / tắt tác vụ: đặt pha ban đầu
        for j in 0..<2 {
            let on = rates[j] > 0
            if on && !active[j] {
                let other = 1 - j
                // Pha mục tiêu (sau khi cộng rate của frame này): xe = 1 (chạy ngay), làn = 0.5 (lệch nửa chu kỳ so với xe).
                // Nếu tác vụ kia đang chạy rồi thì cũng lệch nửa chu kỳ. Chế độ đồng bộ: cùng pha 1.
                let target: Double
                if mode == .synchronized { target = 1 }
                else if active[other] { target = 0.5 }
                else { target = 1.0 }
                credit[j] = target - rates[j]
            }
            if !on { credit[j] = 0 }
            active[j] = on
        }

        // Tích luỹ
        for j in 0..<2 where active[j] {
            credit[j] = min(credit[j] + rates[j], maxCredit)
        }

        // Đến hạn: đủ tín dụng và không bận
        var due: [Int] = []
        for j in 0..<2 where active[j] && credit[j] >= 1 && !busy[j] { due.append(j) }
        due.sort { credit[$0] > credit[$1] }                  // đến hạn lâu hơn chạy trước

        let sum = rates[0] + rates[1]
        let budget: Int
        switch mode {
        case .synchronized: budget = 2
        case .staggered:    budget = sum > 1.0 ? 2 : 1
        case .natural:      budget = 2                    // Không tới đây (plan() đã thoát sớm ở mode này)
        }

        var p = Plan()
        for j in due.prefix(budget) {
            credit[j] -= 1
            if j == Job.car.rawValue { p.runCar = true } else { p.runLane = true }
        }

        record(p, now: now)
        return p
    }

    /// Xoá trạng thái (khi bắt đầu phiên mới / đổi cấu hình lớn)
    func reset() {
        credit = [0, 0]
        active = [false, false]
        carNatural = FractionSampler()
        laneNatural = FractionSampler()
    }

    // MARK: Nội bộ

    private func clamp01(_ v: Double) -> Double { v.isFinite ? min(1, max(0, v)) : 0 }

    private func record(_ p: Plan, now: CFTimeInterval) {
        guard LaneTuning.debugLog else { return }
        if statStart == 0 { statStart = now }
        frames += 1
        if p.runCar { runs[0] += 1 }
        if p.runLane { runs[1] += 1 }
        if p.runCar && p.runLane { both += 1 }
        let dt = now - statStart
        if dt >= 5 {
            zLog(String(format: "[DetectMng] %@ frames/s=%.1f car/s=%.1f lane/s=%.1f chung-frame=%d",
                         mode == .staggered ? "staggered" : "synchronized",
                         Double(frames) / dt, Double(runs[0]) / dt, Double(runs[1]) / dt, both))
            statStart = now
            frames = 0
            runs = [0, 0]
            both = 0
        }
    }
}
