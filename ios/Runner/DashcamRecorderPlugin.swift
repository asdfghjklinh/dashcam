// File: Runner/DashcamRecorderPlugin.swift
// Chỉ dịch giữa Flutter channel và CameraNativeManager, không xử lý camera.
import AVFoundation
import Flutter
import UIKit

final class DashcamRecorderPlugin: NSObject, FlutterPlugin {
    private let textures: FlutterTextureRegistry
    private let channel: FlutterMethodChannel
    private var manager: CameraNativeManager?   // Tạo khi initializeCam, huỷ khi dispose

    private init(textures: FlutterTextureRegistry, channel: FlutterMethodChannel) {
        self.textures = textures
        self.channel = channel
        super.init()
    }

    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: DashcamContract.channel,
                                           binaryMessenger: registrar.messenger())
        let instance = DashcamRecorderPlugin(textures: registrar.textures(), channel: channel)
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard let method = DashcamContract.Method(rawValue: call.method) else {
            result(FlutterMethodNotImplemented)
            return
        }
        let args = call.arguments as? [String: Any]

        switch method {
        case .getMicrophonePermission:
            result(MicrophonePermission.current)

        case .requestMicrophonePermission:
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { result(MicrophonePermission.current) }
            }

        case .openAppSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
            result(nil)

        case .initializeCam:
            guard let args = args else { return fail(result, .badArguments, "initializeCam cần settings") }
            let manager = self.manager ?? makeManager()
            self.manager = manager
            manager.applySettings(args)
            manager.openCam { [weak self] outcome in self?.reply(result, outcome) }

        case .applySettings:
            guard let args = args else { return fail(result, .badArguments, "applySettings cần settings") }
            guard let manager = manager else { return failNotInitialized(result) }
            manager.applySettings(args)
            result(nil)

        case .startRecording:
            guard let manager = manager else { return failNotInitialized(result) }
            guard let path = args?["path"] as? String, !path.isEmpty else {
                return fail(result, .badArguments, "startRecording cần path")
            }
            manager.startRecording(filePath: path) { [weak self] outcome in
                self?.reply(result, outcome)
            }

        case .stopRecording:
            guard let manager = manager else { return failNotInitialized(result) }
            manager.stopRecording { [weak self] outcome in
                self?.reply(result, outcome.map { ["path": $0 as Any] })
            }

        case .dispose:
            manager?.dispose()
            manager = nil
            result(nil)
        }
    }

    // MARK: - Helpers

    private func makeManager() -> CameraNativeManager {
        let manager = CameraNativeManager(textureRegistry: textures)
        // Native chỉ báo SỰ KIỆN; Dart quyết định phát âm thanh gì.
        manager.onSafetyAlert = { [weak self] in self?.send(.onSafetyAlert, $0) }
        manager.onLaneStatus = { [weak self] in self?.send(.onLaneStatus, $0) }
        manager.onPreviewChanged = { [weak self] in self?.send(.onPreviewChanged, $0) }
        manager.onRecordingStopped = { [weak self] in self?.send(.onRecordingStateChanged, $0) }
        manager.onError = { [weak self] in self?.send(.onError, $0.payload) }
        manager.onViewOrientation = { [weak self] in self?.send(.onViewOrientationChanged, $0) }
        return manager
    }

    private func send(_ event: DashcamContract.Event, _ payload: [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            self?.channel.invokeMethod(event.rawValue, arguments: payload)
        }
    }

    private func reply(_ result: FlutterResult, _ outcome: Result<[String: Any], DashcamError>) {
        switch outcome {
        case .success(let value): result(value)
        case .failure(let error): result(error.flutterError)
        }
    }

    private func fail(_ result: FlutterResult, _ code: DashcamError.Code, _ message: String) {
        result(DashcamError(code, message).flutterError)
    }

    private func failNotInitialized(_ result: FlutterResult) {
        fail(result, .notInitialized, "Chưa gọi initializeCam")
    }
}
