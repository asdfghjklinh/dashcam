//
//  ZDebugLogger.swift
//  Runner
//
//  Created by Tran Han Linh on 5/12/26.
//

import Foundation
import Flutter

final class ZDebugLogger {
    static let shared = ZDebugLogger()
    private let channelName = "com.example.app/zdebug"
    private var channel: FlutterMethodChannel?
    private var enabledAtRuntime = false

    private init() {}

    private var isCompileEnabled: Bool {
        if let val = Bundle.main.object(forInfoDictionaryKey: "DEBUG_LOG_FILE") as? String {
            return val == "1" || val.lowercased() == "true"
        }
        if let num = Bundle.main.object(forInfoDictionaryKey: "DEBUG_LOG_FILE") as? NSNumber {
            return num.boolValue
        }
        return false
    }

    func attach(messenger: FlutterBinaryMessenger) {
        let ch = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
        ch.setMethodCallHandler { [weak self] call, result in
            if call.method == "configure",
               let args = call.arguments as? [String: Any] {
                self?.enabledAtRuntime = (args["enabled"] as? Bool) ?? false
                result(nil)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
        self.channel = ch
    }

    func append(_ message: Any, file: String = #fileID, line: Int = #line) {
        guard isCompileEnabled, enabledAtRuntime else { return }
        // #fileID có dạng "ModuleName/FileName.swift" -> lấy "FileName.swift"
        let fileName = file.split(separator: "/").last.map(String.init) ?? file
        let formatted = "[iOS]\(fileName):\(line) => \(message)"
        print(formatted)

        DispatchQueue.main.async { [weak self] in
            self?.channel?.invokeMethod("appendNativeLog", arguments: ["line": formatted])
        }
    }
}

// Gọi 1 dòng ở bất kỳ đâu trong Swift: zLog("hehe: chuỗi là '\(str)'.")
func zLog(_ message: Any, file: String = #fileID, line: Int = #line) {
    ZDebugLogger.shared.append(message, file: file, line: line)
}
