// File: ios/Runner/Lane/ComputePlanReport.swift
import Foundation
import CoreML

/// Cho biết từng lớp (operation) của model chạy trên nhân nào: CPU / GPU / ANE (Neural Engine), dùng MLComputePlan (iOS 17.4+).
/// - `summarize`: tóm tắt (số lớp mỗi nhân + số lần chuyển nhân) cho ComputeAutoTuner.
/// - `run`: ngoài tóm tắt (zLog) còn in chi tiết các lớp KHÔNG chạy trên ANE (print) để biết lớp nào cần sửa khi chuyển đổi model.
///   Bật bằng LaneTuning.printComputePlan (mặc định tắt vì ComputeAutoTuner đã ghi tóm tắt).
enum ComputePlanReport {

    struct Summary {
        let total: Int
        let ane: Int
        let gpu: Int
        let cpu: Int
        /// Số lần 2 lớp liên tiếp chạy ở 2 nhân khác nhau (nhiều = chậm vì mỗi lần chuyển tốn đồng bộ + chép bộ nhớ)
        let switches: Int
        var text: String { "ANE=\(ane) GPU=\(gpu) CPU=\(cpu) trên \(total) lớp, chuyển nhân=\(switches)" }
    }

    /// Một lớp của model
    private struct Row {
        let type: String
        let output: String
        let preferred: String
        let supported: String
    }

    // MARK: API

    static func run(modelURL: URL, units: MLComputeUnits) {
        guard #available(iOS 17.4, *) else {
            print("[ComputePlan] cần iOS 17.4 trở lên")
            return
        }
        Task.detached(priority: .utility) {
            await report(modelURL: modelURL, units: units)
        }
    }

    /// Gọi `completion` (luồng bất kỳ) với tóm tắt; nil nếu iOS < 17.4 hoặc lỗi.
    static func summarize(modelURL: URL, units: MLComputeUnits, completion: @escaping (Summary?) -> Void) {
        guard #available(iOS 17.4, *) else {
            completion(nil)
            return
        }
        Task.detached(priority: .utility) {
            let rows = try? await collect(modelURL: modelURL, units: units)
            completion(rows.map { summary(of: $0) })
        }
    }

    // MARK: Nội bộ

    @available(iOS 17.4, *)
    private static func deviceName(_ d: MLComputeDevice) -> String {
        switch d {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .neuralEngine: return "ANE"
        @unknown default: return "?"
        }
    }

    private static func summary(of rows: [Row]) -> Summary {
        var switches = 0
        for i in 1..<max(rows.count, 1) where rows[i].preferred != rows[i - 1].preferred { switches += 1 }
        return Summary(total: rows.count,
                       ane: rows.filter { $0.preferred == "ANE" }.count,
                       gpu: rows.filter { $0.preferred == "GPU" }.count,
                       cpu: rows.filter { $0.preferred == "CPU" }.count,
                       switches: switches)
    }

    @available(iOS 17.4, *)
    private static func collect(modelURL: URL, units: MLComputeUnits) async throws -> [Row]? {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = units
        let plan = try await MLComputePlan.load(contentsOf: modelURL, configuration: cfg)

        var rows: [Row] = []

        func visit(_ ops: [MLModelStructure.Program.Operation]) {
            for op in ops {
                if op.operatorName != "const" {
                    let usage = plan.deviceUsage(for: op)
                    rows.append(Row(type: op.operatorName,
                                    output: op.outputs.first?.name ?? "",
                                    preferred: usage.map { deviceName($0.preferred) } ?? "?",
                                    supported: usage.map { $0.supported.map(deviceName).joined(separator: "/") } ?? "?"))
                }
                for block in op.blocks { visit(block.operations) }
            }
        }

        switch plan.modelStructure {
        case .program(let program):
            for (_, fn) in program.functions { visit(fn.block.operations) }
        case .neuralNetwork(let nn):
            for layer in nn.layers {
                let usage = plan.deviceUsage(for: layer)
                rows.append(Row(type: layer.type, output: layer.name,
                                preferred: usage.map { deviceName($0.preferred) } ?? "?",
                                supported: usage.map { $0.supported.map(deviceName).joined(separator: "/") } ?? "?"))
            }
        default:
            return nil
        }
        return rows
    }

    @available(iOS 17.4, *)
    private static func report(modelURL: URL, units: MLComputeUnits) async {
        do {
            guard let rows = try await collect(modelURL: modelURL, units: units) else {
                print("[ComputePlan] cấu trúc model không hỗ trợ (pipeline/unsupported)")
                return
            }
            zLog("[ComputePlan] computeUnits=\(units.rawValue) \(summary(of: rows).text)")

            // Các lớp KHÔNG chạy trên ANE: gom theo loại (kèm ví dụ)
            let notANE = rows.filter { $0.preferred != "ANE" }
            var byType: [String: (n: Int, dev: String, sup: String, ex: String)] = [:]
            for r in notANE {
                var v = byType[r.type] ?? (0, r.preferred, r.supported, r.output)
                v.n += 1
                byType[r.type] = v
            }
            for (t, v) in byType.sorted(by: { $0.value.n > $1.value.n }) {
                print("[ComputePlan] KHÔNG-ANE loại '\(t)': \(v.n) lớp, chạy \(v.dev), hỗ trợ [\(v.sup)], ví dụ \(v.ex)")
            }
            if notANE.isEmpty { print("[ComputePlan] mọi lớp đều chạy trên ANE") }
        } catch {
            print("[ComputePlan] lỗi: \(error)")
        }
    }
}
