// File: ios/Runner/Lane/DebugTiming.swift
import Foundation
import QuartzCore

/// Đo thời gian các bước nặng (chỉ bản DEBUG; Release là hàm rỗng, không tốn gì).
/// Mỗi 5 giây in: số lần, trung bình, lớn nhất (ms) của từng mục. Từ đó suy ra trần tần suất: 1000 / trung bình (lần/giây).
enum DebugTiming {
#if DEBUG
    private static let lock = NSLock()
    private static var stats: [String: (n: Int, sum: Double, max: Double)] = [:]
    private static var lastPrint = CACurrentMediaTime()

    static func record(_ name: String, _ ms: Double) {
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
//        if let o = out { print("[Timing] " + o) }
        if let o = out { zLog("[Timing] " + o) }
    }
#else
    @inline(__always) static func record(_ name: String, _ ms: Double) {}
#endif
}
