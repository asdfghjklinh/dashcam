//
//  ZDebugLogger.swift
//  Runner
//
//

#if DEBUG_LOG_FILE
import Foundation

final class ZDebugLogger {
    static let shared = ZDebugLogger()
    private let fileName = "z_debug_ios.dart"
    private let separator = "・"
    private let queue = DispatchQueue(label: "com.example.app.zdebug.ios.file", qos: .utility)

    private let vnLogTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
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
        let displayLine = "\(fileNameOnly):\(line) => \(message)"
        print(displayLine)

        let nowIso = vnLogTimeFormatter.string(from: Date())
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
#else
@inline(__always) func zLog(_ message: Any, file: String = "", line: Int = 0) {}
#endif
