// File: ios/Runner/Lane/SamplingLevel.swift
import Foundation

/// Mức tần suất lấy mẫu do Dart gửi xuống (AiDetectCar / AiDetectLane). Giá trị thô khớp `key` của enum Dart.
enum SamplingLevel: String, CaseIterable {
    case turnOff                    // Không chạy model
    case veryLow                    // 5-10% số mẫu, tối ưu cho quay phim liên tục 3-5 giờ
    case low                        // 20-25%
    case medium                     // 45-55%
    case high                       // 75%
    case veryHigh                   // 95-100%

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

    /// Có chạy ở frame thứ `index` không (dùng cho nhận diện xe, theo tỉ lệ số frame):
    /// veryLow 1/12 (~8%), low 1/5 (20%), medium 1/2 (50%), high 3/4 (75%), veryHigh mọi frame.
    func samplesFrame(index: Int) -> Bool {
        switch self {
        case .turnOff:  return false
        case .veryLow:  return index % 12 == 0
        case .low:      return index % 5 == 0
        case .medium:   return index % 2 == 0
        case .high:     return index % 4 != 0
        case .veryHigh: return true
        }
    }
}

/// Hạ mức khi máy nóng / Low Power Mode để chuyến đi dài không làm máy quá tải. Đọc trạng thái hệ thống mỗi 5 giây.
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

    var isCritical: Bool { thermal == .critical }
    var isLowPower: Bool { lowPower }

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
}

// MARK: - Lịch chạy nhận diện làn đường (lai model + CV + quỹ đạo)

/// Số lần mỗi giây cho từng khâu. Tính từ tỉ lệ số frame của mức đã chọn ở 30 fps, làm theo thời gian thực
/// để không phụ thuộc camera 30 hay 60 fps. Các con số chi phí CHƯA đo trên máy thật: chỉnh ở `baseSchedule`.
struct LaneSchedule: Equatable {
    /// CV cổ điển (trộn với mặt nạ model gần nhất) + quỹ đạo. CPU, nhẹ.
    var cvHz: Double
    /// Suy luận model CoreML trên Neural Engine. Luôn <= cvHz vì chạy chung lượt với CV.
    var modelHz: Double
    /// Dựng lại đa giác làn để vẽ
    var overlayHz: Double

    static let off = LaneSchedule(cvHz: 0, modelHz: 0, overlayHz: 0)
}

final class LaneScheduler {
    private let governor = PowerGovernor()

    /// Ý tưởng lai:
    ///  - Mức thấp: mẫu thưa nên MỌI mẫu đều chạy model (chính xác nhất, chi phí tuyệt đối vẫn nhỏ vì ít mẫu); giữa hai mẫu giữ nguyên hình học làn.
    ///  - Mức cao: CV chạy dày để bám sát, model chỉ chạy ở một phần mẫu làm "mỏ neo" (mặt nạ model lọc nhiễu cho CV).
    static func baseSchedule(for level: SamplingLevel) -> LaneSchedule {
        switch level {
        case .turnOff:  return .off
        case .veryLow:  return LaneSchedule(cvHz: 2.5, modelHz: 2.5, overlayHz: 2.5)   //  ~8% frame
        case .low:      return LaneSchedule(cvHz: 6.6, modelHz: 3.3, overlayHz: 6.6)   //  ~22%
        case .medium:   return LaneSchedule(cvHz: 15,  modelHz: 5,   overlayHz: 15)    //  ~50%
        case .high:     return LaneSchedule(cvHz: 22,  modelHz: 7.5, overlayHz: 22)    //  ~75%
        case .veryHigh: return LaneSchedule(cvHz: 30,  modelHz: 10,  overlayHz: 30)    //  ~100%
        }
    }

    /// - Parameter modelIntervalScale: >= 1, estimator đặt khi làn đã ổn định lâu (model chạy thưa hơn)
    func schedule(level: SamplingLevel,
                  now: TimeInterval,
                  egoSpeedMps: Double,
                  modelIntervalScale: Double) -> LaneSchedule {
        guard level != .turnOff else { return .off }

        let effective = governor.effective(level, now: now)
        var s = LaneScheduler.baseSchedule(for: effective)

        // Xe đứng yên: hình học làn gần như không đổi
        if egoSpeedMps < 1.0 {
            s.cvHz = max(1, s.cvHz * 0.34)
            s.modelHz *= 0.34
            s.overlayHz = max(1, s.overlayHz * 0.34)
        }

        s.modelHz /= max(1, modelIntervalScale)
        if governor.isLowPower { s.modelHz *= 0.5 }
        if governor.isCritical { s.modelHz = 0 }
        s.modelHz = min(s.modelHz, s.cvHz)
        return s
    }
}
