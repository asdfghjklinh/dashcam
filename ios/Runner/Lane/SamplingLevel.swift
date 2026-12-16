// File: ios/Runner/Lane/SamplingLevel.swift
import Foundation

/// Tham số thử nghiệm nhận diện làn (có thể đổi lúc chạy qua khoá Dart tuỳ chọn, xem CameraNativeManager.applySettings)
enum LaneTuning {
    /// Trên frame CV: dùng mặt nạ model gần nhất để lọc ridge + thêm điểm bỏ phiếu (lai).
    /// Trên frame model: có chạy thêm ridge CV để trộn hay không (chỉ khi cvSupportPercent > 0).
    /// false = hai phương pháp chạy tách rời hoàn toàn (tiện so sánh A/B thuần).
    static var fuseModelIntoCV = true

    /// Làn ổn định lâu thì tự đẩy thêm frame sang CV (rẻ hơn). Không áp dụng khi cvSupportPercent == 0 (model thuần).
    static var adaptiveStability = true

    /// Chân trời từ độ nghiêng điện thoại (gia tốc kế/con quay) thay vì hằng số hiệu chuẩn; vẫn được tinh chỉnh bằng giao điểm hai vạch.
    static var useIMUHorizon = true

    /// Cắt đa giác vẽ làn theo đoạn đường mà model thấy được (mặt nạ "mặt đường")
    static var clipOverlayToRoadExtent = true

    /// Mép táp lô mặc định (tỉ lệ chiều cao ảnh) khi model không cho biết
    static let defaultDashboardTopFraction: CGFloat = 0.90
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

    // MARK: Tỉ lệ CV + quỹ đạo cảm biến (CHỈ cho nhận diện làn)

    /// Trong số frame làn được phép xử lý ở mức này, bao nhiêu % là frame CV + dự đoán quỹ đạo cảm biến chen vào,
    /// phần còn lại là frame model.
    ///   0   = 100% model thuần (không CV, không cảm biến)
    ///   100 = 100% CV + quỹ đạo (không dùng model)
    /// Các giá trị dưới đây để THỬ NGHIỆM, sửa tuỳ ý (0...100).
    var cvSupportPercent: Int {
        let onlyCV = 100
        let onlyModel = 0
        let halfCV = 50
        
        let retVal = onlyModel
        switch self {
        case .turnOff:  return retVal
        case .veryLow:  return retVal
        case .low:      return retVal
        case .medium:   return retVal
        case .high:     return retVal
        case .veryHigh: return retVal
        }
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
