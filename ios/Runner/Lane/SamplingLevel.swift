// File: ios/Runner/Lane/SamplingLevel.swift
import Foundation
import CoreGraphics
import CoreML

/// Tham số thử nghiệm nhận diện làn (đổi lúc chạy / biên dịch tuỳ ý)
enum LaneTuning {
    /// Làn ổn định lâu thì tự giảm số frame model trong mẫu (cv:model) để rẻ hơn. Chỉ áp dụng khi cả cv > 0 và model > 0.
    static var adaptiveStability = true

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

    /// In dòng [LaneDbg] cho mỗi lần xử lý (hướng, vùng đưa vào model, tỉ lệ pixel dương, số điểm, có thấy vạch trái/phải ...). Tắt khi phát hành.
    static var debugLog = true

    /// Nhân phần cứng cho model làn (CoreML). Mặc định Neural Engine (+CPU): thường tiết kiệm điện / ít nóng nhất cho mạng tích chập fp16
    /// và không tranh GPU với overlay Metal, bộ mã hoá video và detector xe (TFLite Metal delegate). Đổi để A/B trên máy thật.
    static var modelCompute: LaneComputeChoice = .neuralEngine

    /// Lưu dữ liệu học chân trời / táp lô vào UserDefaults để lần sau không phải học lại
    static var persistCalibration = true
}

/// Lựa chọn nhân chạy model làn. `.neuralEngine` cần iOS 16 (thấp hơn tự dùng `.all`).
enum LaneComputeChoice {
    case neuralEngine       // CPU + Neural Engine, không GPU
    case all                // CPU + GPU + Neural Engine: Core ML tự chia theo lớp
    case cpuAndGPU
    case cpuOnly

    var units: MLComputeUnits {
        switch self {
        case .neuralEngine:
            if #available(iOS 16.0, *) { return .cpuAndNeuralEngine }
            return .all
        case .all:      return .all
        case .cpuAndGPU: return .cpuAndGPU
        case .cpuOnly:  return .cpuOnly
        }
    }
}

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

    /// Giá trị giữa vùng: 14 / 32 / 50 / 68 / 86
    var defaultPercent: Double {
        (percentBand.lowerBound + percentBand.upperBound) / 2
    }

    /// Dart có thể gửi % cụ thể để nâng / hạ tải, nhưng luôn bị giữ trong vùng của mức đã chọn.
    func clampedPercent(_ requested: Double?) -> Double {
        guard self != .turnOff else { return 0 }
        guard let r = requested, r.isFinite else { return defaultPercent }
        return min(max(r, percentBand.lowerBound), percentBand.upperBound)
    }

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

/// Lấy mẫu đúng tỉ lệ % số frame (thuật toán tích luỹ kiểu Bresenham, không dồn cục)
struct FractionSampler {
    private var acc = 0.0

    mutating func next(percent: Double) -> Bool {
        guard percent > 0 else { return false }
        acc += min(percent, 100) / 100
        if acc >= 1 {
            acc -= 1
            return true
        }
        return false
    }
}

/// Hạ mức khi máy nóng / Low Power Mode để chuyến đi dài không làm máy quá tải. Đọc trạng thái hệ thống mỗi 5 giây.
/// Có thể tắt (`nativeAutoThrottle = false`) khi tầng Dart đã tự điều phối tải.
final class PowerGovernor {
    private var cachedAt: TimeInterval = 0
    private var thermal: ProcessInfo.ThermalState = .nominal
    private var lowPower = false

    private func refresh(now: TimeInterval) {
        guard now - cachedAt > 5 else { return }
        cachedAt = now
        thermal = ProcessInfo.processInfo.thermalState
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func isCritical(now: TimeInterval) -> Bool {
        refresh(now: now)
        return thermal == .critical
    }

    func isLowPower(now: TimeInterval) -> Bool {
        refresh(now: now)
        return lowPower
    }

    func effective(_ level: SamplingLevel, now: TimeInterval) -> SamplingLevel {
        refresh(now: now)
        guard level != .turnOff else { return .turnOff }
        var l = level
        switch thermal {
        case .serious:  l = l.lowered(by: 1)
        case .critical: l = .veryLow
        default: break
        }
        if lowPower { l = l.lowered(by: 1) }
        return l
    }

    /// % frame được xử lý: giá trị Dart yêu cầu (kẹp trong vùng của mức), hoặc giữa vùng của mức đã hạ do nhiệt / pin.
    func effectivePercent(level: SamplingLevel,
                          requested: Double?,
                          autoThrottle: Bool,
                          now: TimeInterval) -> Double {
        guard level != .turnOff else { return 0 }
        let eff = autoThrottle ? effective(level, now: now) : level
        return eff == level ? level.clampedPercent(requested) : eff.defaultPercent
    }
}
