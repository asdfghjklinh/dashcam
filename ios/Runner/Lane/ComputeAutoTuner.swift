// File: ios/Runner/Lane/ComputeAutoTuner.swift
import Foundation
import CoreML
import UIKit
import QuartzCore
import Darwin

/// Hằng số của bộ tự chọn nhân CoreML (gom về một chỗ)
enum ComputeTuneConfig {
    /// Chờ chừng này giây sau khi cần đo rồi mới bắt đầu (để app khởi động xong)
    static let startDelaySeconds = 3.0
    /// Số lần predict đầu BỎ QUA (nạp / biên dịch / làm nóng nhân)
    static let warmupRuns = 6
    /// Số lần predict được tính mẫu cho mỗi nhân trong mỗi vòng
    static let sampleRuns = 30
    /// Số vòng (mỗi vòng thử lần lượt mọi nhân) - nhiều vòng để giảm lệch do thứ tự thử và nhiệt tăng dần
    static let rounds = 2
    /// Nghỉ giữa hai lần thử để máy nguội bớt
    static let cooldownSeconds = 3.0
    /// Tối đa số giây cho vòng lấy mẫu của một nhân (nhân quá chậm thì dừng sớm nhưng phải có >= 10 mẫu)
    static let maxSecondsPerTrial = 25.0
    /// Nhân có thời gian predict (trung vị) không quá `tieRatio` x nhân nhanh nhất được coi là "ngang tốc độ", rồi xét CPU / tiết kiệm điện
    static let tieRatio = 1.10
    /// CPU (ms/lần) chênh dưới tỉ lệ này coi là bằng nhau
    static let cpuTieRatio = 0.05
    /// Không đo khi đang bật Low Power Mode (xung nhịp bị hạ, số đo sai)
    static let skipIfLowPowerMode = true
}

/// Tự chọn `LaneComputeChoice` tốt nhất cho phiên bản iOS hiện tại, lưu vào UserDefaults, các lần mở app sau dùng luôn.
///
/// Khi nào đo: (1) chưa có kết quả đã lưu (chưa đo xong mọi nhân), hoặc (2) kết quả đã lưu ứng với bản iOS cũ (iOS vừa được nâng cấp).
/// Cách đo: chạy riêng (không cần camera) từng nhân `.all`, `.neuralEngine`, `.cpuAndGPU`, `.cpuOnly`: nạp model, đưa ảnh giả 640x360,
/// bỏ vài mẫu đầu rồi lấy mẫu thời gian predict; ghi thêm CPU/lần, RAM, nhiệt, pin, và số lớp chạy ở từng nhân (ComputePlanReport).
/// Chọn: nhân predict nhanh nhất; nếu nhiều nhân ngang tốc độ (trong `tieRatio`) thì chọn nhân ít tốn CPU hơn, rồi nhân tiết kiệm điện hơn (energyRank).
///
/// Giới hạn: không đo được điện năng của GPU / Neural Engine từ trong app (pin chỉ có độ phân giải 1%, không đủ trong 1-2 phút) nên pin chỉ được ghi
/// để tham khảo; không đo cả việc tranh GPU với detector xe khi chạy đồng thời.
/// Trong lúc đo, model làn tạm không chạy (CV vẫn chạy). Huỷ (không lưu, thử lại lần sau) nếu máy nóng, Low Power Mode hoặc bắt đầu ghi hình.
enum ComputeAutoTuner {

    // MARK: Trạng thái

    private static let lock = NSLock()
    private static var _running = false
    private static var _started = false          // Đã lên lịch / đang đo trong lần chạy app này
    private static var _needsTune = false
    private static let queue = DispatchQueue(label: "com.dashcam.computetune", qos: .utility)

    private static let keyChoice = "dashcam.lane.compute.v1.choice"
    private static let keyOS = "dashcam.lane.compute.v1.os"

    /// true khi đang đo: LaneEstimator tạm không chạy model
    static var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return _running }

    /// Trả true nếu bộ đo phải nhường (vd đang ghi hình). Manager gán.
    static var shouldYield: () -> Bool = { false }

    /// Gọi khi đã chọn xong (để giải phóng model cũ, lần dùng sau nạp theo nhân mới). Manager gán.
    static var onChoiceChanged: (() -> Void)?

    private static var osStamp: String { ProcessInfo.processInfo.operatingSystemVersionString }

    // MARK: API

    /// Gọi sớm khi khởi động (trước khi nạp model làn): có kết quả hợp lệ thì áp ngay vào `LaneTuning.modelCompute`.
    static func bootstrap() {
        let d = UserDefaults.standard
        let savedRaw = d.string(forKey: keyChoice)
        let savedOS = d.string(forKey: keyOS)
        if let raw = savedRaw, let saved = LaneComputeChoice(rawValue: raw), savedOS == osStamp {
            LaneTuning.modelCompute = saved
            setNeeds(false)
            zLog("[AutoTune] dùng nhân đã lưu: \(saved.rawValue) (\(osStamp))")
        } else {
            setNeeds(true)
            let why = savedRaw == nil ? "chưa có kết quả" : "iOS đã đổi (\(savedOS ?? "?") -> \(osStamp))"
            zLog("[AutoTune] cần đo: \(why); tạm dùng \(LaneTuning.modelCompute.rawValue)")
        }
    }

    /// Bắt đầu đo (nền) nếu cần và chưa đo. Gọi nhiều lần được; chỉ nên gọi khi nhận diện làn được dùng.
    static func startIfNeeded() {
        lock.lock()
        let go = _needsTune && !_started
        if go { _started = true }
        lock.unlock()
        guard go else { return }
        queue.asyncAfter(deadline: .now() + ComputeTuneConfig.startDelaySeconds) { runAll() }
    }

    // MARK: Đo

    private static func setNeeds(_ v: Bool) { lock.lock(); _needsTune = v; lock.unlock() }
    private static func setRunning(_ v: Bool) { lock.lock(); _running = v; lock.unlock() }
    private static func allowRetry() { lock.lock(); _started = false; lock.unlock() }

    private enum TuneError: Error {
        case aborted(String)     // Huỷ cả lần đo (không lưu)
        case failed(String)      // Nhân này không chạy được (loại khỏi danh sách)
    }

    private struct Trial {
        let ms: [Double]
        let loadMs: Double
        let cpuMsPerRun: Double
        let ramMB: Double
        let thermal: String
    }

    private struct Acc {
        var ms: [Double] = []
        var cpu: [Double] = []
        var loadMs: [Double] = []
        var ramMB = 0.0
        var thermal = "nominal"
        var plan: ComputePlanReport.Summary?
        var failed = false
    }

    private static func isTooHot() -> Bool {
        let t = ProcessInfo.processInfo.thermalState
        return t == .serious || t == .critical
    }

    private static func runAll() {
        func abort(_ reason: String) {
            zLog("[AutoTune] hủy đo (\(reason)), sẽ thử lại sau")
            allowRetry()
        }

        guard let url = Bundle.main.url(forResource: LaneTuning.modelName, withExtension: "mlmodelc") else {
            zLog("⚠️ [AutoTune] không thấy \(LaneTuning.modelName).mlmodelc")
            return
        }
        if shouldYield() { abort("đang ghi hình"); return }
        if isTooHot() { abort("máy nóng: \(thermalName())"); return }
        if ComputeTuneConfig.skipIfLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled { abort("Low Power Mode"); return }

        setRunning(true)
        defer { setRunning(false) }

        // Mỗi cấu hình MLComputeUnits khác nhau chỉ thử một lần (iOS < 16: .neuralEngine trùng .all)
        var choices: [LaneComputeChoice] = []
        var seen = Set<Int>()
        for c in LaneComputeChoice.allCases where seen.insert(Int(c.units.rawValue)).inserted { choices.append(c) }

        zLog("[AutoTune] bắt đầu đo \(choices.map { $0.rawValue }.joined(separator: ", ")) trên \(osStamp), pin=\(batteryText()), nhiệt=\(thermalName())")
        let wallStart = CACurrentMediaTime()
        var acc: [LaneComputeChoice: Acc] = [:]

        for round in 0..<ComputeTuneConfig.rounds {
            for c in choices where acc[c]?.failed != true {
                if round > 0 || c != choices.first { Thread.sleep(forTimeInterval: ComputeTuneConfig.cooldownSeconds) }
                if shouldYield() { abort("đang ghi hình"); return }
                if isTooHot() { abort("máy nóng: \(thermalName())"); return }

                var a = acc[c] ?? Acc()
                switch measure(c, url: url) {
                case .success(let t):
                    a.ms += t.ms
                    a.cpu.append(t.cpuMsPerRun)
                    a.loadMs.append(t.loadMs)
                    a.ramMB = max(a.ramMB, t.ramMB)
                    a.thermal = t.thermal
                    if round == 0 { a.plan = planSummary(url: url, units: c.units) }
                case .failure(.aborted(let why)):
                    abort(why)
                    return
                case .failure(.failed(let why)):
                    zLog("⚠️ [AutoTune] \(c.rawValue) không chạy được: \(why)")
                    a.failed = true
                }
                acc[c] = a
            }
        }

        // Báo cáo từng nhân
        for c in choices {
            guard let a = acc[c] else { continue }
            if a.failed || a.ms.isEmpty { zLog("[AutoTune] \(c.rawValue): LỖI"); continue }
            let sorted = a.ms.sorted()
            zLog(String(format: "[AutoTune] %@: predict trung vị=%.1fms p90=%.1fms (%d mẫu) | nạp=%.0fms | cpu=%.1fms/lần | ram=%.0fMB | nhiệt=%@ | %@",
                        c.rawValue, median(sorted), sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))], sorted.count,
                        mean(a.loadMs), mean(a.cpu), a.ramMB, a.thermal, a.plan?.text ?? "plan=n/a"))
        }

        // Chọn
        let valid = choices.filter { c in
            if let a = acc[c], !a.failed, !a.ms.isEmpty { return true }
            return false
        }
        guard !valid.isEmpty else {
            zLog("⚠️ [AutoTune] không nhân nào chạy được, giữ \(LaneTuning.modelCompute.rawValue) và không lưu")
            return
        }
        let med: [LaneComputeChoice: Double] = Dictionary(uniqueKeysWithValues: valid.map { ($0, median(acc[$0]!.ms.sorted())) })
        let best = med.values.min() ?? 0
        let close = valid.filter { (med[$0] ?? .infinity) <= best * ComputeTuneConfig.tieRatio }

        func better(_ a: LaneComputeChoice, than b: LaneComputeChoice) -> Bool {
            let ca = mean(acc[a]!.cpu), cb = mean(acc[b]!.cpu)
            if abs(ca - cb) > ComputeTuneConfig.cpuTieRatio * max(ca, cb, 1e-6) { return ca < cb }
            if a.energyRank != b.energyRank { return a.energyRank < b.energyRank }
            return false
        }
        let pick = close.dropFirst().reduce(close[0]) { better($1, than: $0) ? $1 : $0 }

        UserDefaults.standard.set(pick.rawValue, forKey: keyChoice)
        UserDefaults.standard.set(osStamp, forKey: keyOS)
        setNeeds(false)
        let changed = LaneTuning.modelCompute != pick
        LaneTuning.modelCompute = pick
        zLog(String(format: "[AutoTune] XONG sau %.0fs: chọn %@ (nhanh nhất %.1fms, ngang tốc độ: %@) | pin=%@ nhiệt=%@ | đã lưu cho %@",
                    CACurrentMediaTime() - wallStart, pick.rawValue, best, close.map { $0.rawValue }.joined(separator: "/"),
                    batteryText(), thermalName(), osStamp))
        onChoiceChanged?()
        if changed { zLog("[AutoTune] model làn sẽ nạp lại với \(pick.rawValue)") }
    }

    /// Đo một nhân: nạp model, bỏ `warmupRuns` lần đầu, lấy `sampleRuns` mẫu
    private static func measure(_ c: LaneComputeChoice, url: URL) -> Result<Trial, TuneError> {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = c.units

        let t0 = CACurrentMediaTime()
        let model: MLModel
        do { model = try MLModel(contentsOf: url, configuration: cfg) } catch { return .failure(.failed("nạp model: \(error)")) }
        let loadMs = (CACurrentMediaTime() - t0) * 1000

        guard let inDesc = model.modelDescription.inputDescriptionsByName.values.first(where: { $0.type == .image }),
              let ic = inDesc.imageConstraint,
              let buf = makeInput(width: ic.pixelsWide, height: ic.pixelsHigh) else {
            return .failure(.failed("không có đầu vào ảnh"))
        }
        let provider: MLFeatureProvider
        do {
            provider = try MLDictionaryFeatureProvider(dictionary: [inDesc.name: MLFeatureValue(pixelBuffer: buf)])
        } catch {
            return .failure(.failed("tạo đầu vào: \(error)"))
        }

        for _ in 0..<ComputeTuneConfig.warmupRuns {
            if shouldYield() { return .failure(.aborted("đang ghi hình")) }
            do { _ = try model.prediction(from: provider) } catch { return .failure(.failed("predict: \(error)")) }
        }

        var ms: [Double] = []
        let cpu0 = cpuSeconds()
        let wall0 = CACurrentMediaTime()
        for _ in 0..<ComputeTuneConfig.sampleRuns {
            if shouldYield() { return .failure(.aborted("đang ghi hình")) }
            if isTooHot() { return .failure(.aborted("máy nóng: \(thermalName())")) }
            let s = CACurrentMediaTime()
            do { _ = try model.prediction(from: provider) } catch { return .failure(.failed("predict: \(error)")) }
            ms.append((CACurrentMediaTime() - s) * 1000)
            if CACurrentMediaTime() - wall0 > ComputeTuneConfig.maxSecondsPerTrial && ms.count >= 10 { break }
        }
        let cpuMs = (cpuSeconds() - cpu0) * 1000 / Double(max(1, ms.count))
        return .success(Trial(ms: ms, loadMs: loadMs, cpuMsPerRun: cpuMs, ramMB: residentMB(), thermal: thermalName()))
    }

    private static func planSummary(url: URL, units: MLComputeUnits) -> ComputePlanReport.Summary? {
        let sem = DispatchSemaphore(value: 0)
        var result: ComputePlanReport.Summary?
        ComputePlanReport.summarize(modelURL: url, units: units) { s in
            result = s
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 20)
        return result
    }

    // MARK: Tiện ích

    /// Ảnh BGRA giả (nhiễu giả ngẫu nhiên cố định): thời gian chạy của mạng tích chập không phụ thuộc nội dung ảnh
    private static func makeInput(width: Int, height: Int) -> CVPixelBuffer? {
        var buf: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &buf)
        guard let b = buf else { return nil }
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(b)
        var seed: UInt32 = 12345
        for y in 0..<height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
            for x in 0..<(width * 4) {
                seed = seed &* 1664525 &+ 1013904223
                row[x] = x % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: seed >> 24)
            }
        }
        return b
    }

    private static func median(_ sorted: [Double]) -> Double {
        guard !sorted.isEmpty else { return 0 }
        return sorted[sorted.count / 2]
    }

    private static func mean(_ v: [Double]) -> Double {
        v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count)
    }

    /// Tổng thời gian CPU (user + system) của cả tiến trình (giây). Gồm cả luồng khác nên chỉ là chỉ số tham khảo
    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let user = Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
        let sys = Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
        return user + sys
    }

    /// RAM đang dùng của tiến trình (MB; không gồm bộ nhớ GPU / ANE)
    private static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }

    private static func thermalName() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "?"
        }
    }

    /// % pin (độ phân giải 1%) + trạng thái sạc. Gọi từ luồng nền (đọc UIDevice trên main)
    private static func batteryText() -> String {
        DispatchQueue.main.sync {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let l = UIDevice.current.batteryLevel
            let st = UIDevice.current.batteryState
            return (l < 0 ? "?" : String(format: "%.0f%%", l * 100)) + ((st == .charging || st == .full) ? "(sạc)" : "")
        }
    }
}
