// File: ios/Runner/Lane/ComputePlanReport.swift
#if DEBUG
import Foundation
import CoreML

/// In ra (log) từng lớp (operation) của model chạy trên nhân nào: CPU / GPU / ANE (Neural Engine), dùng MLComputePlan (iOS 17.4+).
/// Mục đích: tìm các lớp Neural Engine KHÔNG hỗ trợ (bị đẩy xuống CPU/GPU, làm model chạy chậm vì phải chuyển qua lại).
/// Bật/tắt: LaneTuning.zLogComputePlan. Chỉ chạy 1 lần khi nạp model, ở luồng nền. Dòng log bắt đầu bằng "[ComputePlan]".
enum ComputePlanReport {

    static func run(modelURL: URL, units: MLComputeUnits) {
        guard #available(iOS 17.4, *) else {
            zLog("[ComputePlan] cần iOS 17.4 trở lên")
            return
        }
        Task.detached(priority: .utility) {
            await report(modelURL: modelURL, units: units)
        }
    }

    @available(iOS 17.4, *)
    private static func deviceName(_ d: MLComputeDevice) -> String {
        switch d {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .neuralEngine: return "ANE"
        @unknown default: return "?"
        }
    }

    /// Một dòng gọn cho mỗi lớp (chỉ gom lại để thống kê)
    private struct Row {
        let type: String
        let output: String
        let preferred: String
        let supported: String
        let cost: Double
    }

    @available(iOS 17.4, *)
    private static func report(modelURL: URL, units: MLComputeUnits) async {
        do {
            let cfg = MLModelConfiguration()
            cfg.computeUnits = units
            let plan = try await MLComputePlan.load(contentsOf: modelURL, configuration: cfg)

            var rows: [Row] = []

            func visit(_ ops: [MLModelStructure.Program.Operation]) {
                for op in ops {
                    if op.operatorName != "const" {
                        let usage = plan.deviceUsage(for: op)
                        let preferred = usage.map { deviceName($0.preferred) } ?? "?"
                        let supported = usage.map { $0.supported.map(deviceName).joined(separator: "/") } ?? "?"
                        let cost = plan.estimatedCost(of: op)?.weight ?? 0
                        rows.append(Row(type: op.operatorName,
                                        output: op.outputs.first?.name ?? "",
                                        preferred: preferred, supported: supported, cost: cost))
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
                                    supported: usage.map { $0.supported.map(deviceName).joined(separator: "/") } ?? "?",
                                    cost: 0))
                }
            default:
                zLog("[ComputePlan] cấu trúc model không hỗ trợ (pipeline/unsupported)")
                return
            }

            // Thống kê theo nhân: số lớp và tỉ lệ chi phí ước tính
            var count: [String: Int] = [:]
            var cost: [String: Double] = [:]
            for r in rows { count[r.preferred, default: 0] += 1; cost[r.preferred, default: 0] += r.cost }
            let totalCost = cost.values.reduce(0, +)
            let summary = count.keys.sorted().map { k -> String in
                let share = totalCost > 0 ? (cost[k] ?? 0) / totalCost * 100 : 0
                return String(format: "%@=%d lớp (%.0f%% chi phí)", k, count[k] ?? 0, share)
            }.joined(separator: ", ")

            // Số lần "chuyển nhân" giữa 2 lớp liên tiếp: nhiều = chậm (mỗi lần chuyển tốn bộ nhớ + đồng bộ)
            var switches = 0
            for i in 1..<max(rows.count, 1) where rows[i].preferred != rows[i - 1].preferred { switches += 1 }

            zLog("[ComputePlan] computeUnits=\(units.rawValue) tổng \(rows.count) lớp | \(summary) | số lần chuyển nhân=\(switches)")

            // Các lớp KHÔNG chạy trên ANE: liệt kê theo loại (kèm ví dụ) và 40 lớp tốn nhất
            let notANE = rows.filter { $0.preferred != "ANE" }
            var byType: [String: (n: Int, dev: String, sup: String, ex: String)] = [:]
            for r in notANE {
                var v = byType[r.type] ?? (0, r.preferred, r.supported, r.output)
                v.n += 1
                byType[r.type] = v
            }
            for (t, v) in byType.sorted(by: { $0.value.n > $1.value.n }) {
                zLog("[ComputePlan] KHÔNG-ANE loại '\(t)': \(v.n) lớp, chạy \(v.dev), hỗ trợ [\(v.sup)], ví dụ \(v.ex)")
            }
            for r in notANE.sorted(by: { $0.cost > $1.cost }).prefix(40) {
                zLog(String(format: "[ComputePlan] top-chi-phí-không-ANE: %@ %@ -> %@ (hỗ trợ [%@]) cost=%.4f",
                             r.type, r.output, r.preferred, r.supported, r.cost))
            }
            if notANE.isEmpty { zLog("[ComputePlan] mọi lớp đều chạy trên ANE") }
        } catch {
            zLog("[ComputePlan] lỗi: \(error)")
        }
    }
}
#endif
