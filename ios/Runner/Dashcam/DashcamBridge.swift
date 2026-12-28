// File: Runner/Dashcam/DashcamBridge.swift
import AVFoundation
import Flutter
import Foundation
import QuartzCore
import UIKit

// MARK: - DashcamContract

// Cùng tên với lib/dashcam/camera_bridge.dart. Xem NATIVE_CONTRACT.md.

enum DashcamContract {
    static let channel = "dashcam/camera"

    enum Method: String {
        case initializeCam, applySettings, startRecording, stopRecording, dispose
        /// Rời / quay lại tab Home: pause tắt camera + nhận diện + cảnh báo (bỏ qua nếu đang quay); resume bật lại
        case pausePreview, resumePreview
        case getMicrophonePermission, requestMicrophonePermission, openAppSettings
        /// Nút "Tự động thiết lập nhân CPU/GPU...": bắt đầu / huỷ đo; tiến trình về qua onComputeTuneProgress
        case startComputeTune, cancelComputeTune
    }

    enum Event: String {
        case onSafetyAlert, onLaneStatus, onPreviewChanged, onRecordingStateChanged, onError, onViewOrientationChanged, onComputeTuneProgress, onSpeedAlert
    }
}

// MARK: - DashcamError

struct DashcamError: Error {
    enum Code: String {
        case permissionDenied = "PERMISSION_DENIED"
        case cameraUnavailable = "CAMERA_UNAVAILABLE"
        case notInitialized = "NOT_INITIALIZED"
        case badArguments = "BAD_ARGUMENTS"
        case alreadyRecording = "ALREADY_RECORDING"
        case notRecording = "NOT_RECORDING"
        case recordingFailed = "RECORDING_FAILED"
    }

    let code: Code
    let message: String

    init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }

    var flutterError: FlutterError {
        FlutterError(code: code.rawValue, message: message, details: nil)
    }

    var payload: [String: Any] {
        ["code": code.rawValue, "message": message]
    }
}

// MARK: - DashcamRecorderPlugin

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

        case .startComputeTune:
            // Đo độc lập với camera; tiến trình {state, percent, choice, results?, reason?} gửi qua onComputeTuneProgress
            ComputeAutoTuner.onProgress = { [weak self] in self?.send(.onComputeTuneProgress, $0) }
            ComputeAutoTuner.start()
            result(nil)

        case .cancelComputeTune:
            ComputeAutoTuner.cancel()
            result(nil)

        case .pausePreview:
            manager?.pausePreview()
            result(nil)

        case .resumePreview:
            guard let manager = manager else { return failNotInitialized(result) }
            manager.resumePreview { result(nil) }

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
        manager.onSpeedAlert = { [weak self] in self?.send(.onSpeedAlert, $0) }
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

// MARK: - DetectionEventPublisher

/// Dựng payload + giới hạn tần suất cho 2 sự kiện nhận diện gửi sang Dart (CameraNativeManager chỉ việc gọi).
final class DetectionEventPublisher {
    /// Chỉ gửi khi cảnh báo hiệu lực (xem DashcamRuntimeSettings.isSafetyAlertOn) VÀ có xe CÙNG LÀN vi phạm.
    /// Payload: distance, unit ("m"|"ft"), reason ("distance"|"ttc"), laneConfidence (Int), soundAlert (luôn true).
    /// Dart phát tiếng píp. Khung / khoảng cách đỏ khi vi phạm do native tự vẽ, không có cờ gửi lên Dart.
    var onSafetyAlert: (([String: Any]) -> Void)?
    /// Payload: enabled, trusted, confidence, minConfidence, source, frequency, modelActive, runPattern, + trạng thái học cảnh
    var onLaneStatus: (([String: Any]) -> Void)?

    /// Thông tin chỉ lấy khi thật sự gửi (đọc khoá của LaneEstimator)
    struct LaneStatusDetails {
        let calibration: CalibrationStatus
        let modelActive: Bool
        let runPattern: LaneRunPattern
    }

    /// Cảnh báo tốc độ (xem SpeedAlertMonitor; native đã chống spam). Payload: type ("max" vượt tối đa | "min" dưới tối thiểu),
    /// speed + limit (theo đơn vị đang chọn), unit ("kmh"|"mph"), soundAlert (luôn true). Dart phát âm cảnh báo tương ứng.
    var onSpeedAlert: (([String: Any]) -> Void)?

    private var lastAlertTime: Date = .distantPast
    private var lastLaneStatus: (trusted: Bool, confidence: Int, time: CFTimeInterval)?

    // MARK: Cảnh báo khoảng cách

    func publishAlert(_ alert: ThreatAlert?, laneConfidence: Int, isMetric: Bool) {
        guard let alert = alert else { return }

        let now = Date()
        guard now.timeIntervalSince(lastAlertTime) >= SafetyPolicy.alertThrottleSeconds else { return }
        lastAlertTime = now

        let displayDistance = isMetric ? alert.distanceMeters : alert.distanceMeters * 3.28084
        onSafetyAlert?([
            "distance": displayDistance,
            "unit": isMetric ? "m" : "ft",
            "reason": alert.reason,                // 'distance' hoặc 'ttc'
            "laneConfidence": laneConfidence,      // điểm tin cậy làn đường, 0..100
            "soundAlert": true
        ])
    }

    // MARK: Cảnh báo tốc độ

    func publishSpeedAlert(_ alert: SpeedAlert, isMetric: Bool) {
        let k = isMetric ? 1.0 : 1.0 / 1.609344
        onSpeedAlert?([
            "type": alert.kind.rawValue,
            "speed": (alert.speedKmh * k).rounded(),
            "limit": (alert.limitKmh * k).rounded(),
            "unit": isMetric ? "kmh" : "mph",
            "soundAlert": true
        ])
    }

    // MARK: Trạng thái làn

    /// Gửi khi trạng thái đổi (tối đa 1 lần/giây) hoặc mỗi 5 giây; tắt làn thì gửi "enabled: false" đúng một lần.
    func publishLaneStatus(enabled: Bool,
                           corridor: LaneCorridor?,
                           trusted: Bool,
                           frequency: SamplingLevel,
                           details: () -> LaneStatusDetails) {
        let now = CACurrentMediaTime()
        let confidence = corridor?.confidence ?? 0

        guard enabled else {
            if lastLaneStatus != nil {
                lastLaneStatus = nil
                onLaneStatus?(["enabled": false, "trusted": false, "confidence": 0,
                               "minConfidence": 0, "source": "none",
                               "frequency": frequency.rawValue, "modelActive": false])
            }
            return
        }

        if let last = lastLaneStatus {
            let changed = last.trusted != trusted || abs(last.confidence - confidence) >= 10
            guard now - last.time >= 1.0, changed || now - last.time >= 5.0 else { return }
        }

        lastLaneStatus = (trusted, confidence, now)
        let d = details()
        let calib = d.calibration
        onLaneStatus?([
            "enabled": true,
            "trusted": trusted,
            "confidence": confidence,
            "minConfidence": SafetyPolicy.laneTrustMinConfidence,
            "source": corridor?.source.rawValue ?? "none",
            "frequency": frequency.rawValue,
            "modelActive": d.modelActive,
            "runPattern": d.runPattern.description,
            "horizonCalibrated": calib.horizonReady,
            "dashboardCalibrated": calib.dashboardReady,
            "slopeMode": calib.slopeMode,
            "laneStartLearned": calib.laneStartReady,
            "horizonY": calib.horizonFraction as Any,
            "vanishingX": calib.vanishingXFraction as Any,
            "dashboardLeftY": calib.dashboardLeftY as Any,
            "dashboardRightY": calib.dashboardRightY as Any,
            "nearLeftX": calib.nearLeftX as Any,
            "nearRightX": calib.nearRightX as Any
        ])
    }
}
