// File: ios/Runner/Lane/ComputeAutoTuner.swift
import Foundation
import CoreML
import UIKit
import QuartzCore
import Darwin

/// Cách đo (số mẫu, số vòng, thời gian nghỉ). Có 2 bộ: lúc rảnh (không ghi hình) và lúc đang ghi hình (nhanh hơn vì tài nguyên dành cho quay phim).
struct ComputeTuneProfile {
    /// Số lần predict đầu BỎ QUA (nạp / biên dịch / làm nóng nhân)
    let warmupRuns: Int
    /// Số lần predict được tính mẫu cho mỗi nhân trong mỗi vòng
    let sampleRuns: Int
    /// Số vòng (mỗi vòng thử lần lượt mọi nhân): nhiều vòng để giảm lệch do thứ tự thử và nhiệt tăng dần
    let rounds: Int
    /// Nghỉ giữa hai lần thử để máy nguội bớt
    let cooldownSeconds: Double
}

/// Hằng số của bộ tự chọn nhân CoreML (gom về một chỗ)
enum ComputeTuneConfig {
    /// Không ghi hình (vd người dùng đang xem giao diện / cài đặt): 6 bỏ + 30 mẫu, 2 vòng, nghỉ 3 giây
    static let idle = ComputeTuneProfile(warmupRuns: 6, sampleRuns: 30, rounds: 2, cooldownSeconds: 3.0)
    /// Đang ghi hình: 5 bỏ + 20 mẫu, 2 vòng, nghỉ 2 giây
    static let recording = ComputeTuneProfile(warmupRuns: 5, sampleRuns: 20, rounds: 2, cooldownSeconds: 2.0)

    /// Chờ chừng này giây sau khi cần đo rồi mới bắt đầu (để app khởi động xong / tránh khởi động lại liên tục)
    static let startDelaySeconds = 3.0
    /// Tối đa số giây cho vòng lấy mẫu của một nhân (nhân quá chậm thì dừng sớm nhưng phải có >= 10 mẫu)
    static let maxSecondsPerTrial = 25.0
    /// Nhân có "thời gian một chu kỳ" không quá `tieRatio` x nhân nhanh nhất được coi là "ngang tốc độ", rồi xét CPU / tiết kiệm điện
    static let tieRatio = 1.10
    /// CPU (ms/lần) chênh dưới tỉ lệ này coi là bằng nhau
    static let cpuTieRatio = 0.05
    /// Cần tối thiểu chừng này lần chạy detector xe thật trong lúc đo thì mới tính ảnh hưởng của nhân lên detector xe
    static let minLiveCarSamples = 5
    /// Không đo khi đang bật Low Power Mode (xung nhịp bị hạ, số đo sai)
    static let skipIfLowPowerMode = true
    /// Số lần tự đo lại tối đa (do điều kiện đổi: bắt đầu / dừng ghi hình, đổi tần suất lấy mẫu) trong một lần chạy app
    static let maxRestarts = 8
}

/// Đo tải THẬT của pipeline camera trong lúc ComputeAutoTuner chạy: số frame, số lần xe / làn được lên lịch, thời gian chạy detector xe.
/// Chỉ ghi nhận khi `active` (bộ đo đang chạy) nên gần như không tốn gì lúc bình thường.
enum LiveLoadMeter {
    private static let lock = NSLock()
    private static var _active = false
    private static var frames = 0
    private static var carRuns = 0
    private static var carMsSum = 0.0
    private static var carMsCount = 0
    private static var start = CACurrentMediaTime()

    struct Snapshot {
        let framesPerSec: Double
        let carPerSec: Double
        let carMs: Double          // Trung bình thời gian một lần chạy detector xe (gồm tiền xử lý), 0 nếu không có mẫu
        let carSamples: Int
    }

    static var active: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _active }
        set { lock.lock(); _active = newValue; lock.unlock() }
    }

    /// Gọi mỗi frame camera, sau khi DetectMng quyết định
    static func noteFrame(runCar: Bool) {
        lock.lock()
        if _active {
            frames += 1
            if runCar { carRuns += 1 }
        }
        lock.unlock()
    }

    /// Gọi sau mỗi lần detector xe chạy xong (ms)
    static func noteCarMs(_ ms: Double) {
        lock.lock()
        if _active {
            carMsSum += ms
            carMsCount += 1
        }
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        frames = 0; carRuns = 0; carMsSum = 0; carMsCount = 0
        start = CACurrentMediaTime()
        lock.unlock()
    }

    static func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let dt = max(0.001, CACurrentMediaTime() - start)
        return Snapshot(framesPerSec: Double(frames) / dt, carPerSec: Double(carRuns) / dt,
                        carMs: carMsCount > 0 ? carMsSum / Double(carMsCount) : 0, carSamples: carMsCount)
    }
}

/// Tự chọn `LaneComputeChoice` tốt nhất cho phiên bản iOS hiện tại, lưu vào UserDefaults, các lần mở app sau dùng luôn.
///
/// Khi nào đo: (1) chưa có kết quả đã lưu (chưa đo xong mọi nhân), (2) kết quả đã lưu ứng với bản iOS cũ, hoặc (3) Dart yêu cầu (`measureCompute: true`).
/// Dart gửi `measureCompute: false` thì không tự đo (vẫn dùng kết quả đã lưu / `.all`); không gửi thì tự đo khi cần.
///
/// Cách đo: chạy riêng từng nhân `.cpuAndGPU` (mặc định), `.all`, `.neuralEngine`, `.cpuOnly`: nạp model, đưa ảnh giả 640x360, bỏ vài mẫu đầu rồi lấy mẫu
/// thời gian predict. Đồng thời (camera chạy thật, nếu có) ghi tải thật của pipeline: frame/s, xe/s, thời gian detector xe (xem LiveLoadMeter),
/// để thấy nhân nào làm detector xe chậm đi vì tranh GPU. Ghi thêm CPU/lần, RAM, nhiệt, pin, và số lớp chạy ở từng nhân (ComputePlanReport).
/// Chọn: nhỏ nhất theo "chu kỳ" = predict làn (trung vị) + thời gian detector xe (nếu có đủ mẫu). Ngang tốc độ (trong `tieRatio`) thì chọn nhân
/// ít tốn CPU hơn, rồi nhân tiết kiệm điện hơn (energyRank).
///
/// Điều kiện đo phải đồng nhất: nếu trong lúc đo người dùng bắt đầu / dừng ghi hình hoặc đổi tần suất lấy mẫu (aiDetectCar, aiDetectLane,
/// performanceMode, laneRunPattern, detectScheduleMode) hoặc độ phân giải, bỏ dữ liệu đã đo và đo lại từ đầu với điều kiện mới.
/// Đang ghi hình thì dùng bộ đo nhanh hơn (`ComputeTuneConfig.recording`).
/// Huỷ (không lưu, thử lại lần sau): máy nóng (serious trở lên), Low Power Mode.
///
/// Giới hạn: không đo được điện năng của GPU / Neural Engine từ trong app (pin chỉ có độ phân giải 1%) nên pin chỉ để tham khảo.
/// Model làn trong pipeline tạm dừng lúc đo (làn dùng CV) nên không có số "làn/s" thật; phần làn do vòng predict giả (liên tục, nặng hơn thực tế) thay thế.
enum ComputeAutoTuner {

    // MARK: Trạng thái

    private static let lock = NSLock()
    private static var _running = false
    private static var _started = false          // Đã lên lịch / đang đo trong lần chạy app này
    private static var _needsTune = false
    private static var _autoEnabled = true       // Dart: measureCompute == false -> false
    private static var _forced = false           // Dart yêu cầu đo (measureCompute == true), bỏ qua _autoEnabled
    private static var _restart = false          // Điều kiện đổi trong lúc đang đo
    private static var _restarts = 0
    private static var _recording = false
    private static var _sampling = ""
    private static let queue = DispatchQueue(label: "com.dashcam.computetune", qos: .utility)

    private static let keyChoice = "dashcam.lane.compute.v1.choice"
    private static let keyOS = "dashcam.lane.compute.v1.os"

    /// true khi đang đo: LaneEstimator tạm không chạy model
    static var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return _running }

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

    /// Dart: `measureCompute`. true = đo lại ngay (kết quả đã lưu giữ nguyên cho tới khi đo xong); false = không tự đo; nil = mặc định (tự đo khi cần)
    static func applyDartRequest(_ value: Bool?, previous: Bool?) {
        lock.lock()
        _autoEnabled = value != false
        let trigger = value == true && previous != true     // Chỉ khi đổi sang true (tránh đo lặp nếu Dart gửi true mỗi lần)
        if trigger {
            _needsTune = true
            _forced = true
            if !_running { _started = false }
        }
        lock.unlock()
        if trigger { zLog("[AutoTune] Dart yêu cầu đo") }
    }

    /// Điều kiện đo hiện tại (manager gọi mỗi khi đổi): đang ghi hình + chuỗi tóm tắt cài đặt tần suất lấy mẫu / độ phân giải.
    /// Đang đo mà điều kiện đổi thì bộ đo bỏ dữ liệu và đo lại.
    static func updateConditions(recording: Bool, sampling: String) {
        lock.lock()
        let changed = recording != _recording || sampling != _sampling
        _recording = recording
        _sampling = sampling
        if changed && _running { _restart = true }
        lock.unlock()
    }

    /// Bắt đầu đo (nền) nếu cần và chưa đo. Gọi nhiều lần được. Mặc định chỉ nên gọi khi nhận diện làn được dùng (trừ khi Dart yêu cầu).
    static func startIfNeeded() {
        lock.lock()
        let go = _needsTune && !_started && (_autoEnabled || _forced)
        if go { _started = true }
        lock.unlock()
        guard go else { return }
        queue.asyncAfter(deadline: .now() + ComputeTuneConfig.startDelaySeconds) { runAll() }
    }

    /// Có đang bị Dart ép đo không (để manager bỏ điều kiện "đang dùng làn")
    static var isForced: Bool { lock.lock(); defer { lock.unlock() }; return _forced && _needsTune }

    // MARK: Đo

    private static func setNeeds(_ v: Bool) { lock.lock(); _needsTune = v; lock.unlock() }
    private static func setRunning(_ v: Bool) {
        lock.lock(); _running = v; lock.unlock()
        LiveLoadMeter.active = v
    }
    private static func allowRetry() { lock.lock(); _started = false; lock.unlock() }
    private static func restartRequested() -> Bool { lock.lock(); defer { lock.unlock() }; return _restart }

    private enum TuneError: Error {
        case aborted(String)     // Huỷ cả lần đo (không lưu, chờ sự kiện sau)
        case restart             // Điều kiện đổi: đo lại từ đầu
        case failed(String)      // Nhân này không chạy được (loại khỏi danh sách)
    }

    private struct Trial {
        let ms: [Double]
        let loadMs: Double
        let cpuMsPerRun: Double
        let ramMB: Double
        let thermal: String
        let live: LiveLoadMeter.Snapshot
    }

    private struct Acc {
        var ms: [Double] = []
        var cpu: [Double] = []
        var loadMs: [Double] = []
        var ramMB = 0.0
        var thermal = "nominal"
        var plan: ComputePlanReport.Summary?
        var liveFps: [Double] = []
        var liveCarPerSec: [Double] = []
        var liveCarMs: [Double] = []
        var liveCarSamples = 0
        var failed = false
    }

    private static func isTooHot() -> Bool {
        let t = ProcessInfo.processInfo.thermalState
        return t == .serious || t == .critical
    }

    private static func runAll() {
        // Lấy điều kiện + bộ đo ở thời điểm bắt đầu; mọi thay đổi sau đó -> đo lại
        lock.lock()
        _restart = false
        let recordingAtStart = _recording
        lock.unlock()
        let profile = recordingAtStart ? ComputeTuneConfig.recording : ComputeTuneConfig.idle

        func abort(_ reason: String) {
            zLog("[AutoTune] hủy đo (\(reason)), sẽ thử lại sau")
            allowRetry()
        }
        func restart() {
            lock.lock()
            _restarts += 1
            let n = _restarts
            lock.unlock()
            allowRetry()
            if n > ComputeTuneConfig.maxRestarts {
                zLog("[AutoTune] điều kiện đổi quá nhiều lần (\(n)), dừng tự đo lại; chờ lần kích hoạt sau")
                return
            }
            zLog("[AutoTune] điều kiện đo đổi (ghi hình / tần suất lấy mẫu), bỏ dữ liệu và đo lại từ đầu")
            startIfNeeded()
        }

        guard let url = Bundle.main.url(forResource: LaneTuning.modelName, withExtension: "mlmodelc") else {
            zLog("⚠️ [AutoTune] không thấy \(LaneTuning.modelName).mlmodelc")
            return
        }
        if isTooHot() { abort("máy nóng: \(thermalName())"); return }
        if ComputeTuneConfig.skipIfLowPowerMode && ProcessInfo.processInfo.isLowPowerModeEnabled { abort("Low Power Mode"); return }

        setRunning(true)
        defer { setRunning(false) }

        // Mỗi cấu hình MLComputeUnits khác nhau chỉ thử một lần (iOS < 16: .neuralEngine trùng .all)
        var choices: [LaneComputeChoice] = []
        var seen = Set<Int>()
        for c in LaneComputeChoice.allCases where seen.insert(Int(c.units.rawValue)).inserted { choices.append(c) }

        zLog("[AutoTune] bắt đầu đo \(choices.map { $0.rawValue }.joined(separator: ", ")) trên \(osStamp) | \(recordingAtStart ? "ĐANG GHI HÌNH" : "không ghi hình") bỏ \(profile.warmupRuns) + \(profile.sampleRuns) mẫu x \(profile.rounds) vòng, nghỉ \(profile.cooldownSeconds)s | pin=\(batteryText()) nhiệt=\(thermalName())")
        let wallStart = CACurrentMediaTime()
        var acc: [LaneComputeChoice: Acc] = [:]

        for round in 0..<profile.rounds {
            for c in choices where acc[c]?.failed != true {
                if round > 0 || c != choices.first { Thread.sleep(forTimeInterval: profile.cooldownSeconds) }
                if restartRequested() { restart(); return }
                if isTooHot() { abort("máy nóng: \(thermalName())"); return }

                var a = acc[c] ?? Acc()
                switch measure(c, url: url, profile: profile) {
                case .success(let t):
                    a.ms += t.ms
                    a.cpu.append(t.cpuMsPerRun)
                    a.loadMs.append(t.loadMs)
                    a.ramMB = max(a.ramMB, t.ramMB)
                    a.thermal = t.thermal
                    a.liveFps.append(t.live.framesPerSec)
                    a.liveCarPerSec.append(t.live.carPerSec)
                    if t.live.carSamples > 0 { a.liveCarMs.append(t.live.carMs) }
                    a.liveCarSamples += t.live.carSamples
                    if round == 0 { a.plan = planSummary(url: url, units: c.units) }
                case .failure(.restart):
                    restart()
                    return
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
        if restartRequested() { restart(); return }

        // Báo cáo từng nhân
        for c in choices {
            guard let a = acc[c] else { continue }
            if a.failed || a.ms.isEmpty { zLog("[AutoTune] \(c.rawValue): LỖI"); continue }
            let sorted = a.ms.sorted()
            zLog(String(format: "[AutoTune] %@: predict trung vị=%.1fms p90=%.1fms (%d mẫu) | nạp=%.0fms | cpu=%.1fms/lần | ram=%.0fMB | nhiệt=%@ | live: frame/s=%.1f xe/s=%.1f xe=%.0fms (%d mẫu) | %@",
                        c.rawValue, median(sorted), sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))], sorted.count,
                        mean(a.loadMs), mean(a.cpu), a.ramMB, a.thermal,
                        mean(a.liveFps), mean(a.liveCarPerSec), mean(a.liveCarMs), a.liveCarSamples,
                        a.plan?.text ?? "plan=n/a"))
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
        // Chu kỳ = predict làn + thời gian detector xe thật (nếu mọi nhân đều có đủ mẫu xe): tổng thời gian phần cứng bận cho 1 lần xe + 1 lần làn
        let useCar = valid.allSatisfy { (acc[$0]?.liveCarSamples ?? 0) >= ComputeTuneConfig.minLiveCarSamples }
        let cycle: [LaneComputeChoice: Double] = Dictionary(uniqueKeysWithValues: valid.map { c -> (LaneComputeChoice, Double) in
            let a = acc[c]!
            return (c, median(a.ms.sorted()) + (useCar ? mean(a.liveCarMs) : 0))
        })
        let best = cycle.values.min() ?? 0
        let close = valid.filter { (cycle[$0] ?? .infinity) <= best * ComputeTuneConfig.tieRatio }

        func better(_ a: LaneComputeChoice, than b: LaneComputeChoice) -> Bool {
            let ca = mean(acc[a]!.cpu), cb = mean(acc[b]!.cpu)
            if abs(ca - cb) > ComputeTuneConfig.cpuTieRatio * max(ca, cb, 1e-6) { return ca < cb }
            if a.energyRank != b.energyRank { return a.energyRank < b.energyRank }
            return false
        }
        let pick = close.dropFirst().reduce(close[0]) { better($1, than: $0) ? $1 : $0 }

        UserDefaults.standard.set(pick.rawValue, forKey: keyChoice)
        UserDefaults.standard.set(osStamp, forKey: keyOS)
        lock.lock()
        _needsTune = false
        _forced = false
        _restarts = 0
        lock.unlock()
        let changed = LaneTuning.modelCompute != pick
        LaneTuning.modelCompute = pick
        zLog(String(format: "[AutoTune] XONG sau %.0fs: chọn %@ (chu kỳ nhanh nhất %.1fms%@, ngang tốc độ: %@) | pin=%@ nhiệt=%@ | đã lưu cho %@",
                    CACurrentMediaTime() - wallStart, pick.rawValue, best, useCar ? " gồm xe" : " chỉ làn",
                    close.map { $0.rawValue }.joined(separator: "/"), batteryText(), thermalName(), osStamp))
        onChoiceChanged?()
        if changed { zLog("[AutoTune] model làn sẽ nạp lại với \(pick.rawValue)") }
    }

    /// Đo một nhân: nạp model, bỏ `warmupRuns` lần đầu, lấy `sampleRuns` mẫu (đồng thời ghi tải thật của pipeline)
    private static func measure(_ c: LaneComputeChoice, url: URL, profile: ComputeTuneProfile) -> Result<Trial, TuneError> {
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

        for _ in 0..<profile.warmupRuns {
            if restartRequested() { return .failure(.restart) }
            do { _ = try model.prediction(from: provider) } catch { return .failure(.failed("predict: \(error)")) }
        }

        var ms: [Double] = []
        LiveLoadMeter.reset()                       // Tải thật của pipeline chỉ tính trong vòng lấy mẫu (sau khi bỏ mẫu đầu)
        let cpu0 = cpuSeconds()
        let wall0 = CACurrentMediaTime()
        for _ in 0..<profile.sampleRuns {
            if restartRequested() { return .failure(.restart) }
            if isTooHot() { return .failure(.aborted("máy nóng: \(thermalName())")) }
            let s = CACurrentMediaTime()
            do { _ = try model.prediction(from: provider) } catch { return .failure(.failed("predict: \(error)")) }
            ms.append((CACurrentMediaTime() - s) * 1000)
            if CACurrentMediaTime() - wall0 > ComputeTuneConfig.maxSecondsPerTrial && ms.count >= 10 { break }
        }
        let live = LiveLoadMeter.snapshot()
        let cpuMs = (cpuSeconds() - cpu0) * 1000 / Double(max(1, ms.count))
        return .success(Trial(ms: ms, loadMs: loadMs, cpuMsPerRun: cpuMs, ramMB: residentMB(), thermal: thermalName(), live: live))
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
