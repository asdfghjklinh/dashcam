// File: Runner/DashcamContract.swift
// Cùng tên với lib/dashcam/camera_bridge.dart. Xem NATIVE_CONTRACT.md.
import AVFoundation
import Flutter

enum DashcamContract {
    static let channel = "dashcam/camera"

    enum Method: String {
        case initializeCam, applySettings, startRecording, stopRecording, dispose
        case getMicrophonePermission, requestMicrophonePermission, openAppSettings
    }

    enum Event: String {
        case onSafetyAlert, onLaneStatus, onPreviewChanged, onRecordingStateChanged, onError, onViewOrientationChanged
    }
}

enum MicrophonePermission {
    /// "granted" | "notDetermined" | "denied"
    static var current: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "granted"
        case .notDetermined: return "notDetermined"
        default: return "denied"
        }
    }
}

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
