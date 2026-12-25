// File: Runner/ComputeAuto/ComputeAutoTuner.swift
import CoreML
import Darwin
import Foundation
import QuartzCore

/// Lựa chọn nhân chạy model làn. `.neuralEngine` cần iOS 16 (thấp hơn tự dùng `.all`).
/// Thứ tự khai báo = thứ tự ComputeAutoTuner thử (.cpuAndGPU đầu tiên). `rawValue` được lưu vào UserDefaults.
enum LaneComputeChoice: String, CaseIterable {
    case cpuAndGPU          // CPU + GPU (mặc định lúc khởi động, thử đầu tiên)
    case all                // CPU + GPU + Neural Engine: Core ML tự chia theo lớp
    case neuralEngine       // CPU + Neural Engine, không GPU
    case cpuOnly

    /// Xếp hạng tiết kiệm điện theo kinh nghiệm (nhỏ = tốt hơn): dùng làm tiêu chí phụ khi tốc độ + CPU gần như bằng nhau
    var energyRank: Int {
        switch self {
        case .neuralEngine: return 0
        case .all:          return 1
        case .cpuAndGPU:    return 2
        case .cpuOnly:      return 3
        }
    }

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

/// Hằng số của bộ tự chọn nhân CoreML
enum ComputeTuneConfig {
    /// TỰ ĐỘNG đo (khi chưa có kết quả đã lưu / iOS đổi) hay không. Mặc định TẮT: sau này gán từ Firebase Remote Config
    /// (vd `ComputeTuneConfig.autoRunEnabled = remoteConfig["auto_tune_compute"].boolValue` ngay khi app khởi động).
    /// Dù tắt, Dart vẫn gọi `startComputeTune` để đo thủ công.
    static var autoRunEnabled = false

    /// Số lần predict đầu BỎ QUA (nạp / biên dịch / làm nóng nhân)
    static let warmupRuns = 2
    /// Số lần predict được tính mẫu cho mỗi nhân (ít nhất vẫn đủ lấy trung vị)
    static let sampleRuns = 7
    /// Nghỉ giữa hai nhân để máy nguội bớt
    static let cooldownSeconds = 1.0
    /// Tối đa số giây lấy mẫu của một nhân (nhân quá chậm thì dừng sớm nhưng phải có >= 3 mẫu)
    static let maxSecondsPerChoice = 12.0
    /// Nhân có thời gian trung vị không quá `tieRatio` x nhân nhanh nhất được coi là "ngang tốc độ", rồi xét CPU / tiết kiệm điện
    static let tieRatio = 1.10
    /// CPU (ms/lần) chênh dưới tỉ lệ này coi là bằng nhau
    static let cpuTieRatio = 0.05
    /// Không đo khi đang bật Low Power Mode (xung nhịp bị hạ, số đo sai)
    static let skipIfLowPowerMode = true
}

/// Chọn `LaneComputeChoice` tốt nhất cho phiên bản iOS hiện tại, lưu vào UserDefaults, các lần mở app sau dùng luôn.
///
/// Đo ĐỘC LẬP với pipeline camera: nạp model từng nhân, đưa ảnh giả 640x360 vào, bỏ vài lần đầu rồi lấy mẫu thời gian predict
/// (trung vị). Trong lúc đo, LaneEstimator tạm không chạy model (`isRunning`) để số đo sạch. Chọn nhân có trung vị nhỏ nhất; ngang tốc độ
/// (trong `tieRatio`) thì chọn nhân ít tốn CPU hơn, rồi nhân tiết kiệm điện hơn (energyRank).
///
/// Khi nào chạy:
///  - Thủ công: Dart gọi `startComputeTune` (nút "Tự động thiết lập nhân CPU/GPU..."), `cancel()` để dừng. Tiến trình qua `onProgress`.
///  - Tự động: chỉ khi `ComputeTuneConfig.autoRunEnabled` VÀ chưa có kết quả đã lưu / iOS đã đổi (xem `startIfNeeded`).
/// Huỷ (không lưu): máy nóng (serious trở lên), Low Power Mode, người dùng huỷ.
enum ComputeAutoTuner {

    // MARK: Trạng thái

    private static let lock = NSLock()
    private static var _running = false
    private static var _cancel = false
    private static var _needsTune = true
    private static let queue = DispatchQueue(label: "com.dashcam.computetune", qos: .utility)

    private static let keyChoice = "dashcam.lane.compute.v1.choice"
    private static let keyOS = "dashcam.lane.compute.v1.os"
    private static var osStamp: String { ProcessInfo.processInfo.operatingSystemVersionString }

    /// true khi đang đo: LaneEstimator tạm không chạy model
    static var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return _running }

    /// Gọi khi đã chọn xong (để giải phóng model cũ, lần dùng sau nạp theo nhân mới). Manager gán.
    static var onChoiceChanged: (() -> Void)?

    /// Tiến trình gửi Dart (luồng bất kỳ). Payload:
    ///   state: "running" | "done" | "aborted" | "failed";  percent: 0...100
    ///   running: choice (nhân đang đo);  done: choice (nhân đã chọn) + results [{choice, medianMs, cpuMs}];  aborted / failed: reason
    static var onProgress: (([String: Any]) -> Void)?

    // MARK: API

    /// Gọi sớm khi khởi động (trước khi nạp model làn): có kết quả hợp lệ thì áp ngay vào `LaneTuning.modelCompute`.
    static func bootstrap() {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: keyChoice), let saved = LaneComputeChoice(rawValue: raw), d.string(forKey: keyOS) == osStamp {
            LaneTuning.modelCompute = saved
            setNeeds(false)
            zLog("[AutoTune] dùng nhân đã lưu: \(saved.rawValue) (\(osStamp))")
        } else {
            setNeeds(true)
            zLog("[AutoTune] chưa có kết quả cho \(osStamp); tạm dùng \(LaneTuning.modelCompute.rawValue)")
        }
    }

    /// TỰ ĐỘNG: chỉ đo khi `autoRunEnabled`, cần đo (chưa có kết quả / iOS đổi) và chưa đang đo. Gọi nhiều lần được.
    static func startIfNeeded() {
        guard ComputeTuneConfig.autoRunEnabled else { return }
        lock.lock()
        let go = _needsTune && !_running
        lock.unlock()
        if go { start() }
    }

    /// THỦ CÔNG (Dart bấm nút): đo ngay, bất kể đã có kết quả. Đang đo thì bỏ qua.
    static func start() {
        lock.lock()
        if _running { lock.unlock(); return }
        _running = true
        _cancel = false
        lock.unlock()
        queue.async { runAll() }
    }

    static func cancel() {
        lock.lock(); _cancel = true; lock.unlock()
    }

    // MARK: Đo

    private static func setNeeds(_ v: Bool) { lock.lock(); _needsTune = v; lock.unlock() }
    private static var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancel }

    private static func emit(_ payload: [String: Any]) { onProgress?(payload) }

    private enum Stop: Error {
        case aborted(String)
        case failed(String)
    }

    private struct Sample {
        let medianMs: Double
        let cpuMs: Double
    }

    private static func runAll() {
        defer { lock.lock(); _running = false; lock.unlock() }

        func finish(_ error: Stop) {
            switch error {
            case .aborted(let why):
                zLog("[AutoTune] hủy đo: \(why)")
                emit(["state": "aborted", "percent": 0, "reason": why])
            case .failed(let why):
                zLog("⚠️ [AutoTune] lỗi: \(why)")
                emit(["state": "failed", "percent": 0, "reason": why])
            }
        }

        guard let url = Bundle.main.url(forResource: LaneTuning.modelName, withExtension: "mlmodelc") else {
            return finish(.failed("không thấy \(LaneTuning.modelName).mlmodelc"))
        }
        if SystemStatus.isTooHot { return finish(.aborted("máy nóng: \(SystemStatus.thermalName)")) }
        if ComputeTuneConfig.skipIfLowPowerMode && SystemStatus.isLowPowerMode { return finish(.aborted("Low Power Mode")) }

        // Mỗi cấu hình MLComputeUnits khác nhau chỉ thử một lần (iOS < 16: .neuralEngine trùng .all)
        var choices: [LaneComputeChoice] = []
        var seen = Set<Int>()
        for c in LaneComputeChoice.allCases where seen.insert(Int(c.units.rawValue)).inserted { choices.append(c) }

        let stepsPerChoice = ComputeTuneConfig.warmupRuns + ComputeTuneConfig.sampleRuns
        let totalSteps = choices.count * stepsPerChoice
        var doneSteps = 0
        var lastPercent = -1
        func report(_ choice: LaneComputeChoice) {
            let p = min(99, doneSteps * 100 / max(1, totalSteps))
            guard p != lastPercent else { return }
            lastPercent = p
            emit(["state": "running", "percent": p, "choice": choice.rawValue])
        }

        zLog("[AutoTune] bắt đầu đo \(choices.map { $0.rawValue }.joined(separator: ", ")) trên \(osStamp) | pin=\(SystemStatus.batteryText()) nhiệt=\(SystemStatus.thermalName)")
        let start = CACurrentMediaTime()
        emit(["state": "running", "percent": 0, "choice": choices[0].rawValue])

        var results: [LaneComputeChoice: Sample] = [:]
        for (index, c) in choices.enumerated() {
            if index > 0 { Thread.sleep(forTimeInterval: ComputeTuneConfig.cooldownSeconds) }
            let stepsBefore = doneSteps
            do {
                results[c] = try measure(c, url: url, tick: {
                    doneSteps += 1
                    report(c)
                })
            } catch let e as Stop {
                if case .failed(let why) = e {          // Nhân này không chạy được: bỏ qua, đo tiếp nhân khác
                    zLog("⚠️ [AutoTune] \(c.rawValue) không chạy được: \(why)")
                    doneSteps = stepsBefore + stepsPerChoice
                    report(c)
                    continue
                }
                return finish(e)
            } catch {
                return finish(.failed("\(error)"))
            }
            doneSteps = stepsBefore + stepsPerChoice
            if let r = results[c] {
                zLog(String(format: "[AutoTune] %@: predict trung vị=%.1fms cpu=%.1fms/lần", c.rawValue, r.medianMs, r.cpuMs))
            }
        }

        let valid = choices.filter { results[$0] != nil }
        guard !valid.isEmpty else { return finish(.failed("không nhân nào chạy được")) }

        let best = valid.map { results[$0]!.medianMs }.min() ?? 0
        let close = valid.filter { results[$0]!.medianMs <= best * ComputeTuneConfig.tieRatio }
        func better(_ a: LaneComputeChoice, than b: LaneComputeChoice) -> Bool {
            let ca = results[a]!.cpuMs, cb = results[b]!.cpuMs
            if abs(ca - cb) > ComputeTuneConfig.cpuTieRatio * max(ca, cb, 1e-6) { return ca < cb }
            return a.energyRank < b.energyRank
        }
        let pick = close.dropFirst().reduce(close[0]) { better($1, than: $0) ? $1 : $0 }

        UserDefaults.standard.set(pick.rawValue, forKey: keyChoice)
        UserDefaults.standard.set(osStamp, forKey: keyOS)
        setNeeds(false)
        LaneTuning.modelCompute = pick
        onChoiceChanged?()
        zLog(String(format: "[AutoTune] XONG sau %.0fs: chọn %@ (nhanh nhất %.1fms, ngang tốc độ: %@) | đã lưu cho %@",
                    CACurrentMediaTime() - start, pick.rawValue, best, close.map { $0.rawValue }.joined(separator: "/"), osStamp))
        emit([
            "state": "done", "percent": 100, "choice": pick.rawValue,
            "results": valid.map { ["choice": $0.rawValue, "medianMs": results[$0]!.medianMs, "cpuMs": results[$0]!.cpuMs] as [String: Any] }
        ])
    }

    /// Đo một nhân trên ảnh giả: nạp model, bỏ `warmupRuns` lần đầu, lấy `sampleRuns` mẫu. `tick` gọi sau MỖI lần predict.
    private static func measure(_ c: LaneComputeChoice, url: URL, tick: () -> Void) throws -> Sample {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = c.units

        let model: MLModel
        do { model = try MLModel(contentsOf: url, configuration: cfg) } catch { throw Stop.failed("nạp model: \(error)") }

        guard let inDesc = model.modelDescription.inputDescriptionsByName.values.first(where: { $0.type == .image }),
              let ic = inDesc.imageConstraint,
              let buf = makeInput(width: ic.pixelsWide, height: ic.pixelsHigh) else {
            throw Stop.failed("không có đầu vào ảnh")
        }
        let provider: MLFeatureProvider
        do { provider = try MLDictionaryFeatureProvider(dictionary: [inDesc.name: MLFeatureValue(pixelBuffer: buf)]) }
        catch { throw Stop.failed("tạo đầu vào: \(error)") }

        func guardState() throws {
            if cancelled { throw Stop.aborted("đã huỷ") }
            if SystemStatus.isTooHot { throw Stop.aborted("máy nóng: \(SystemStatus.thermalName)") }
        }

        for _ in 0..<ComputeTuneConfig.warmupRuns {
            try guardState()
            do { _ = try model.prediction(from: provider) } catch { throw Stop.failed("predict: \(error)") }
            tick()
        }

        var ms: [Double] = []
        let cpu0 = cpuSeconds()
        let wall0 = CACurrentMediaTime()
        for _ in 0..<ComputeTuneConfig.sampleRuns {
            try guardState()
            let s = CACurrentMediaTime()
            do { _ = try model.prediction(from: provider) } catch { throw Stop.failed("predict: \(error)") }
            ms.append((CACurrentMediaTime() - s) * 1000)
            tick()
            if CACurrentMediaTime() - wall0 > ComputeTuneConfig.maxSecondsPerChoice && ms.count >= 3 { break }
        }
        let cpuMs = (cpuSeconds() - cpu0) * 1000 / Double(max(1, ms.count))
        return Sample(medianMs: ms.sorted()[ms.count / 2], cpuMs: cpuMs)
    }

    // MARK: Tiện ích

    /// Ảnh BGRA giả (nhiễu giả ngẫu nhiên cố định): thời gian chạy của mạng tích chập không phụ thuộc nội dung ảnh
    private static func makeInput(width: Int, height: Int) -> CVPixelBuffer? {
        guard let b = PixelBuffers.makeBGRA(width: width, height: height) else { return nil }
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

    /// Tổng thời gian CPU (user + system) của cả tiến trình (giây). Gồm cả luồng khác nên chỉ là chỉ số tham khảo
    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let user = Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
        let sys = Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
        return user + sys
    }
}
