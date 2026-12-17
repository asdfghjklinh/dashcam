//
//  ZDebugLogger.swift
//  Runner
//
//  Created by Tran Han Linh on 5/12/26.
//

#if DEBUG_LOG_FILE
import Foundation

final class ZDebugLogger {
    static let shared = ZDebugLogger()
    private let fileName = "z_debug_ios.log"
    private let separator = "|||"
    private let queue = DispatchQueue(label: "com.example.app.zdebug.ios.file", qos: .utility)

    private let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private init() {}

    private var logFileURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(fileName)
    }

    func append(_ message: Any, file: String = #fileID, line: Int = #line) {
        let fileNameOnly = file.split(separator: "/").last.map(String.init) ?? file
        let displayLine = "[iOS]\(fileNameOnly):\(line) => \(message)"
        print(displayLine)

        let nowIso = isoFormatter.string(from: Date())
        let storedLine = "\(nowIso)\(separator)\(displayLine)\n"

        guard let url = logFileURL,
              let data = storedLine.data(using: .utf8) else { return }

        queue.async {
            if FileManager.default.fileExists(atPath: url.path) {
                if let handle = try? FileHandle(forWritingTo: url) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

func zLog(_ message: Any, file: String = #fileID, line: Int = #line) {
    ZDebugLogger.shared.append(message, file: file, line: line)
}
#endif
