// File: ios/Runner/Lane/LoadPolicy.swift
import Foundation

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
