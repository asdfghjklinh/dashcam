// File: Runner/Scheduling.swift
import Foundation
import QuartzCore

// MARK: - SamplingLevel

/// Mức tần suất lấy mẫu do Dart gửi xuống (AiDetectCar / AiDetectLane). Giá trị thô khớp `key` của enum Dart.
enum SamplingLevel: String, CaseIterable {
    case turnOff                    // Không chạy model
    case veryLow
    case low
    case medium
    case high
    case veryHigh

    init(dartKey: String?) {
        self = SamplingLevel(rawValue: dartKey ?? "") ?? .veryLow
    }

    var rank: Int {
        switch self {
        case .turnOff: return 0
        case .veryLow: return 1
        case .low: return 2
        case .medium: return 3
        case .high: return 4
        case .veryHigh: return 5
        }
    }

    /// Hạ `steps` mức nhưng không bao giờ tự tắt hẳn (chỉ hạ tới veryLow)
    func lowered(by steps: Int) -> SamplingLevel {
        guard self != .turnOff else { return .turnOff }
        let target = max(1, rank - steps)
        return SamplingLevel.allCases.first { $0.rank == target } ?? .veryLow
    }

    // MARK: Ngưỡng lấy mẫu (% số frame quay được đem ra xử lý)

    /// 5-95% chia 5 vùng rộng 18: veryLow 5-23, low 23-41, medium 41-59, high 59-77, veryHigh 77-95
    var percentBand: ClosedRange<Double> {
        switch self {
        case .turnOff:  return 0...0
        case .veryLow:  return 5...23
        case .low:      return 23...41
        case .medium:   return 41...59
        case .high:     return 59...77
        case .veryHigh: return 77...95
        }
    }

    /// Điểm dưới / giữa / trên của vùng: 5/23/41/59/77, 14/32/50/68/86, 23/41/59/77/95
    var lowPercent: Double { percentBand.lowerBound }
    var midPercent: Double { (percentBand.lowerBound + percentBand.upperBound) / 2 }
    var highPercent: Double { percentBand.upperBound }
}

// MARK: - LoadPolicy

/// Chế độ hiệu suất do tầng Dart gửi xuống (khoá `performanceMode`). Thiếu / sai = `.normal`.
enum PerformanceMode: String {
    case powerSaving        // Tiết kiệm pin: điểm DƯỚI của vùng (5/23/41/59/77), hạ tải mạnh nhất
    case normal             // Bình thường: điểm GIỮA vùng (14/32/50/68/86), hạ tải về điểm dưới của chính mức
    case performance        // Tăng cường hiệu suất: điểm TRÊN của vùng (23/41/59/77/95), không hạ tải

    init(dartKey: String?) {
        self = PerformanceMode(rawValue: dartKey ?? "") ?? .normal
    }
}

/// Hằng số chính sách tải (gom về một chỗ)
enum LoadPolicy {
    /// Dưới tốc độ này (m/s) coi là xe đứng yên
    static let stationarySpeedMps = 1.0
    /// Tiết kiệm pin + (làn ổn định lâu | ít xe): model tương ứng chạy thưa hơn chừng này lần (1.5 - 2)
    static let sparseDivisor = 1.75
    /// Tỉ lệ thấp nhất (%) sau mọi lần hạ tải
    static let minPercent = 2.0
    /// Làn phải "ổn định" liên tục chừng này giây mới coi là ổn định lâu
    static let laneStableSeconds = 8.0
    /// "Ít xe": số xe đang theo dõi tối đa. Mặc định 0 (không thấy xe nào) để không làm thưa khi đang bám xe phía trước.
    static let fewCarsMaxCount = 0
    /// Phải ít xe liên tục chừng này giây
    static let fewCarsSeconds = 5.0
    /// Low Power Mode của iOS cũng coi là "quá nóng / cần hạ tải"
    static let lowPowerModeCountsAsHot = true

    /// % số frame camera dành cho một model.
    /// - hot: máy quá nóng (hoặc Low Power Mode); stationary: xe đứng yên; sparse: làn ổn định lâu (model làn) / ít xe (model xe)
    static func percent(level: SamplingLevel, mode: PerformanceMode, hot: Bool, stationary: Bool, sparse: Bool) -> Double {
        guard level != .turnOff else { return 0 }
        let p: Double
        switch mode {
        case .performance:
            p = level.highPercent                                     // Không hạ tải
        case .normal:
            p = (hot || stationary || sparse) ? level.lowPercent : level.midPercent
        case .powerSaving:
            let l = (hot || stationary) ? level.lowered(by: 1) : level   // Hạ MỘT mức (veryLow giữ nguyên)
            let base = l.lowPercent
            p = sparse ? base / sparseDivisor : base
        }
        return max(minPercent, p)
    }
}

// MARK: - VideoPolicy

/// Chính sách video theo chế độ hiệu suất: fps camera + hệ số bitrate (so với bitrate gốc của độ phân giải).
/// powerSaving 24 fps x0.80 (bit trên mỗi frame như cũ: 0.80 x 30/24 = 1.00); normal 30 fps x0.90; performance 30 fps x1.00.
/// Lưu ý: fps nên là ước của tần số quét màn hình (60/120 Hz): 24 và 30 đều đặn; 27 / 28 có thể giật nhẹ khi xem lại.
/// fps áp ngay khi đổi chế độ; bitrate chỉ áp ở lần bắt đầu ghi kế tiếp (AVAssetWriter không đổi bitrate giữa chừng).
enum VideoPolicy {
    static let powerSavingFps = 24.0
    static let normalFps = 30.0
    static let performanceFps = 30.0

    static let powerSavingBitrateScale = 0.80
    static let normalBitrateScale = 0.90
    static let performanceBitrateScale = 1.0

    // Chu kỳ ghi "mảnh" của file .mov (giây) = tối đa phần video mất khi sập nguồn đột ngột.
    // Mỗi lần ghi mảnh chỉ tốn vài KB chỉ mục + một lượt ghi flash, nên 5 - 20 s gần như không tốn thêm pin / CPU;
    // dài hơn 20 s lợi rất ít mà mất nhiều hơn và giữ nhiều dữ liệu mã hoá trong RAM hơn.
    static let powerSavingFragmentSeconds = 20.0     // Ít lần đánh thức bộ nhớ nhất
    static let normalFragmentSeconds = 10.0
    static let performanceFragmentSeconds = 5.0      // Mất ít nhất
    /// Trần RAM cho dữ liệu của một mảnh (byte): mảnh dài nhất = trần / bitrate (4K 18 Mbps -> ~14 s)
    static let fragmentMemoryBudgetBytes = 32.0 * 1024 * 1024
    static let minFragmentSeconds = 2.0
}

extension PerformanceMode {
    var videoFps: Double {
        switch self {
        case .powerSaving: return VideoPolicy.powerSavingFps
        case .normal:      return VideoPolicy.normalFps
        case .performance: return VideoPolicy.performanceFps
        }
    }
    /// Chu kỳ ghi mảnh (fragment) của file .mov theo chế độ, đã hạ nếu bitrate cao khiến một mảnh vượt trần RAM
    func fragmentSeconds(bitrate: Int) -> Double {
        let base: Double
        switch self {
        case .powerSaving: base = VideoPolicy.powerSavingFragmentSeconds
        case .normal:      base = VideoPolicy.normalFragmentSeconds
        case .performance: base = VideoPolicy.performanceFragmentSeconds
        }
        let memoryCap = VideoPolicy.fragmentMemoryBudgetBytes * 8.0 / Double(max(1, bitrate))
        return max(VideoPolicy.minFragmentSeconds, min(base, memoryCap))
    }
    var videoBitrateScale: Double {
        switch self {
        case .powerSaving: return VideoPolicy.powerSavingBitrateScale
        case .normal:      return VideoPolicy.normalBitrateScale
        case .performance: return VideoPolicy.performanceBitrateScale
        }
    }
}

// MARK: - PowerGovernor

/// Đọc trạng thái nhiệt / Low Power Mode của hệ thống (làm tươi mỗi 5 giây) để quyết định có "quá nóng" không.
final class PowerGovernor {
    private var cachedAt: TimeInterval = 0
    private var thermal: ProcessInfo.ThermalState = .nominal
    private var lowPower = false

    private func refresh(now: TimeInterval) {
        guard now - cachedAt > 5 else { return }
        cachedAt = now
        thermal = ProcessInfo.processInfo.thermalState
        lowPower = SystemStatus.isLowPowerMode
    }

    /// Máy quá nóng (serious / critical), hoặc đang bật Low Power Mode (nếu `LoadPolicy.lowPowerModeCountsAsHot`)
    func isHot(now: TimeInterval) -> Bool {
        refresh(now: now)
        return SystemStatus.isSeriousOrWorse(thermal) || (LoadPolicy.lowPowerModeCountsAsHot && lowPower)
    }
}

// MARK: - DetectMng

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
        guard DebugFlags.statsLog else { return }
        if statStart == 0 { statStart = now }
        frames += 1
        if p.runCar { runs[0] += 1 }
        if p.runLane { runs[1] += 1 }
        if p.runCar && p.runLane { both += 1 }
        let dt = now - statStart
        if dt >= 5 {
            zLog(String(format: "[DetectMng] %@ frames/s=%.1f car/s=%.1f lane/s=%.1f chung-frame=%d",
                         mode.rawValue,
                         Double(frames) / dt, Double(runs[0]) / dt, Double(runs[1]) / dt, both))
            statStart = now
            frames = 0
            runs = [0, 0]
            both = 0
        }
    }
}

// MARK: - DetectionScheduler

/// Quyết định MỖI FRAME camera: chạy nhận diện xe, làn, cả hai hay không cái nào.
///
/// Gom mọi thứ liên quan tới tần suất: % frame của từng model theo chế độ hiệu suất (`LoadPolicy.percent`: nhiệt, xe đứng yên,
/// làn ổn định, ít xe) và việc phân phối frame (`DetectMng` khi cả hai bật; bộ lấy mẫu riêng khi chỉ một bật).
/// Không biết gì về camera, model hay cài đặt Dart: nhận mọi thứ qua tham số `plan(...)`.
final class DetectionScheduler {
    struct Input {
        var carOn: Bool
        var laneOn: Bool
        var carLevel: SamplingLevel
        var laneLevel: SamplingLevel
        var mode: PerformanceMode
        var scheduleMode: DetectMng.Mode
        var egoSpeedMps: Double
        var carBusy: Bool
        var laneBusy: Bool
        var laneStable: Bool
        var now: CFTimeInterval
    }

    struct Decision {
        var runCar = false
        var runLane = false
        /// % frame làn của frame này (LaneEstimator dùng để suy ra tần suất vẽ lại làn)
        var lanePercent = 0.0
    }

    private let detectMng = DetectMng()
    private let powerGovernor = PowerGovernor()
    private var soloCarSampler = FractionSampler()     // Khi chỉ một trong hai nhận diện bật: không dùng DetectMng
    private var soloLaneSampler = FractionSampler()
    private var detectMngWasUsed = false

    private let trafficLock = NSLock()
    private var lastTrafficTime: CFTimeInterval = CACurrentMediaTime()

    /// Gọi mỗi khi detector xe có kết quả mới (luồng bất kỳ): thấy nhiều xe hơn `LoadPolicy.fewCarsMaxCount` thì chưa phải "ít xe"
    func noteCars(count: Int) {
        guard count > LoadPolicy.fewCarsMaxCount else { return }
        trafficLock.lock()
        lastTrafficTime = CACurrentMediaTime()
        trafficLock.unlock()
    }

    /// Ít xe: không có (quá fewCarsMaxCount) xe nào trong LoadPolicy.fewCarsSeconds gần nhất
    private func hasFewCars(now: CFTimeInterval) -> Bool {
        trafficLock.lock()
        defer { trafficLock.unlock() }
        return now - lastTrafficTime >= LoadPolicy.fewCarsSeconds
    }

    /// Gọi MỘT lần mỗi frame. Cả hai bật: DetectMng (mode `.natural` = không can thiệp).
    /// Một trong hai (hoặc cả hai) tắt: KHÔNG gọi DetectMng, tác vụ còn bật tự lấy mẫu theo tỉ lệ của nó.
    func plan(_ i: Input) -> Decision {
        // hot / stationary áp cho cả hai model; sparse riêng từng model (xe: ít xe; làn: làn ổn định lâu)
        var carPct = 0.0
        var lanePct = 0.0
        if i.carOn || i.laneOn {
            let hot = i.mode == .performance ? false : powerGovernor.isHot(now: i.now)
            let stationary = i.egoSpeedMps < LoadPolicy.stationarySpeedMps
            if i.carOn {
                carPct = LoadPolicy.percent(level: i.carLevel, mode: i.mode, hot: hot,
                                            stationary: stationary, sparse: hasFewCars(now: i.now))
            }
            if i.laneOn {
                lanePct = LoadPolicy.percent(level: i.laneLevel, mode: i.mode, hot: hot,
                                             stationary: stationary, sparse: i.laneStable)
            }
        }

        var decision = Decision(lanePercent: lanePct)

        if i.carOn && i.laneOn {
            detectMngWasUsed = true
            detectMng.mode = i.scheduleMode
            let p = detectMng.plan(carRate: carPct / 100, laneRate: lanePct / 100,
                                   carBusy: i.carBusy, laneBusy: i.laneBusy, now: i.now)
            decision.runCar = p.runCar
            decision.runLane = p.runLane
            return decision
        }

        if detectMngWasUsed {              // Vừa chuyển từ hai tác vụ sang một: xoá pha / tín dụng cũ
            detectMngWasUsed = false
            detectMng.reset()
        }
        if i.carOn { decision.runCar = soloCarSampler.next(percent: carPct) }
        if i.laneOn { decision.runLane = soloLaneSampler.next(percent: lanePct) }
        return decision
    }
}
