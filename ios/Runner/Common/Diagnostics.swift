// File: Runner/Common/Diagnostics.swift
import Foundation
import QuartzCore

// MARK: - DebugFlags

/// Cờ ghi log / chẩn đoán (đổi lúc chạy hoặc biên dịch). Mặc định tắt hết khi phát hành.
enum DebugFlags {
    /// In dòng [LaneDbg] (print, không ghi file) cho mỗi lần xử lý làn: hướng, vùng đưa vào model, tỉ lệ pixel dương, số điểm, có thấy vạch ... Rất nhiều dòng.
    static var laneDebugLog = false

    /// Ghi (zLog) mỗi 5 giây: [DetectMng] frame/s xe/làn, [Thermal] nhiệt + pin + fps. Dùng để theo dõi khi chạy Release.
    static var statsLog = false

    /// Ghi (zLog) mỗi 5 giây thời gian các bước nặng ([Timing]): car.invoke, lane.predict ... (xem DebugTiming)
    static var timingLog = false

}

// MARK: - DebugTiming

/// Đo thời gian các bước nặng. Mỗi 5 giây ghi 1 dòng (zLog -> file + console): số lần, trung bình, lớn nhất (ms) của từng mục.
/// Trần tần suất của một bước = 1000 / trung bình (lần/giây). Tắt bằng DebugFlags.timingLog = false (khi đó hàm gần như rỗng).
enum DebugTiming {
    private static let lock = NSLock()
    private static var stats: [String: (n: Int, sum: Double, max: Double)] = [:]
    private static var lastPrint = CACurrentMediaTime()

    static func record(_ name: String, _ ms: Double) {
        guard DebugFlags.timingLog else { return }
        lock.lock()
        var s = stats[name] ?? (0, 0, 0)
        s.n += 1
        s.sum += ms
        s.max = Swift.max(s.max, ms)
        stats[name] = s
        let now = CACurrentMediaTime()
        var out: String?
        if now - lastPrint >= 5 {
            lastPrint = now
            out = stats.keys.sorted().map { k -> String in
                let v = stats[k]!
                return String(format: "%@: n=%d avg=%.0fms max=%.0fms", k, v.n, v.sum / Double(v.n), v.max)
            }.joined(separator: " | ")
            stats.removeAll()
        }
        lock.unlock()
        if let o = out { zLog("[Timing] " + o) }
    }
}

// MARK: - StatusLogger

/// Mỗi 5 giây ghi 1 dòng [Thermal] (nhiệt, Low Power Mode, pin + thông tin do nơi dùng thêm vào) để so sánh các bài thử dài.
/// Chỉ chạy khi `DebugFlags.statsLog`.
final class StatusLogger {
    private var timer: DispatchSourceTimer?

    /// - Parameter extra: phần thêm vào cuối dòng (fps, chế độ, đang ghi hình ...), gọi trên main
    func start(extra: @escaping () -> String) {
        guard DebugFlags.statsLog, timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 5, repeating: 5)
        t.setEventHandler {
            zLog("[Thermal] state=\(SystemStatus.thermalName) lowPower=\(SystemStatus.isLowPowerMode) battery=\(SystemStatus.batteryText()) \(extra())")
        }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }
}
