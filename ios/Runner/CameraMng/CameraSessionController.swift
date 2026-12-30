// File: Runner/CameraMng/CameraSessionController.swift
import AVFoundation
import Foundation

// MARK: - CameraSessionController

/// Sự cố của phiên camera (cuộc gọi, vào nền, lỗi camera...)
enum CameraSessionProblem {
    case interrupted(reason: String, audioOnly: Bool)   // audioOnly: chỉ micro bị app khác chiếm, camera vẫn chạy
    case interruptionEnded                              // Phiên camera chạy lại sau gián đoạn
    case runtimeError(String)
}

/// Mọi thứ về phần cứng camera / micro: AVCaptureSession, camera sau, preset (độ phân giải), fps, gắn / nhả micro, theo dõi sự cố.
/// Không biết gì về Flutter, nhận diện hay ghi file: chỉ phát frame (video / audio) và sự kiện qua closure.
final class CameraSessionController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {

    /// Mỗi frame video (32BGRA, luôn dọc), gọi trên frame queue
    var onVideoFrame: ((CMSampleBuffer) -> Void)?
    /// Mỗi mẫu âm thanh, gọi trên frame queue
    var onAudioSample: ((CMSampleBuffer) -> Void)?
    /// Định dạng camera đổi (đổi độ phân giải): Dart cần tỷ lệ preview mới (gọi trên main)
    var onFormatChanged: (() -> Void)?
    /// Phiên bị gián đoạn / lỗi (gọi trên main)
    var onProblem: ((CameraSessionProblem) -> Void)?

    /// fps mong muốn (VideoPolicy theo PerformanceMode); gọi `applyFrameRate()` để áp
    var desiredFps = 30.0
    private(set) var appliedFps = 0.0           // 0 = chưa đặt / cần đặt lại sau khi đổi preset

    private let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var audioInput: AVCaptureDeviceInput?          // Chỉ gắn trong lúc quay
    private var device: AVCaptureDevice?                    // Camera sau đang dùng
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")   // Cấu hình phiên + gắn / nhả micro
    private let frameQueue = DispatchQueue(label: "camera.frame.queue", qos: .userInitiated)
    private var observers: [NSObjectProtocol] = []
    private var formatObservation: NSKeyValueObservation?

    // MARK: Cấu hình

    /// Gọi nhiều lần vẫn an toàn (vào / ra nền): đầu vào và đầu ra chỉ gắn một lần.
    func configure(resolution: Resolution) -> DashcamError? {
        session.beginConfiguration()
        session.sessionPreset = resolution.preset(canSet: { session.canSetSessionPreset($0) })

        guard let back = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            session.commitConfiguration()
            return DashcamError(.cameraUnavailable, "Không tìm thấy camera sau")
        }

        if session.inputs.isEmpty {
            guard let input = try? AVCaptureDeviceInput(device: back), session.canAddInput(input) else {
                session.commitConfiguration()
                return DashcamError(.cameraUnavailable, "Không mở được camera sau")
            }
            session.addInput(input)
        }

        if session.outputs.isEmpty {
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            guard session.canAddOutput(videoOutput) else {
                session.commitConfiguration()
                return DashcamError(.cameraUnavailable, "Không thêm được video output")
            }
            session.addOutput(videoOutput)
        }
        videoOutput.setSampleBufferDelegate(self, queue: frameQueue)
        session.automaticallyConfiguresApplicationAudioSession = false
        lockPortrait()

        session.commitConfiguration()
        device = back
        applyFrameRate()
        observe(back)
        return nil
    }

    func start(completion: @escaping () -> Void) {
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
            DispatchQueue.main.async(execute: completion)
        }
    }

    /// Tạm dừng camera (khi người dùng rời tab Home mà chưa quay). `start` để chạy lại.
    func pause() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    /// Giải phóng khi Dart gọi dispose
    func shutdown() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        formatObservation = nil
        videoOutput.setSampleBufferDelegate(nil, queue: nil)
        sessionQueue.async { [session] in session.stopRunning() }
    }

    /// Đổi độ phân giải khi đang chạy
    func updatePreset(_ resolution: Resolution) {
        let preset = resolution.preset(canSet: { session.canSetSessionPreset($0) })
        guard session.canSetSessionPreset(preset) else { return }
        sessionQueue.async { [weak self] in          // Cùng hàng đợi với lúc gắn / nhả micro
            guard let self = self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = preset
            self.lockPortrait()
            self.session.commitConfiguration()
            self.appliedFps = 0          // Đổi preset đặt lại fps của camera: đặt lại theo chế độ hiệu suất
            self.applyFrameRate()
        }
    }

    /// Buffer camera luôn dọc: hướng hiển thị / ghi do overlay + transform của file quyết định
    private func lockPortrait() {
        if let connection = videoOutput.connection(with: .video), connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
    }

    /// Kích thước khung hình khi hiển thị dọc (cảm biến trả về ngang nên đảo w/h)
    var previewSize: (width: Int, height: Int) {
        guard let device = device else { return (720, 1280) }
        let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return (Int(size.height), Int(size.width))
    }

    // MARK: fps

    /// Đặt fps camera = `desiredFps`, kẹp vào khoảng fps định dạng hiện tại hỗ trợ. Gọi lại sau khi đổi preset.
    func applyFrameRate() {
        guard let device = device else { return }
        let target = desiredFps
        guard abs(target - appliedFps) > 0.01 else { return }

        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        let lo = ranges.map { $0.minFrameRate }.min() ?? 1
        let hi = ranges.map { $0.maxFrameRate }.max() ?? 30
        let fps = min(max(target, lo), hi)
        let duration = CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
            appliedFps = target
            zLog("[Video] fps camera = \(fps)")
        } catch {
            zLog("⚠️ [Video] Không đặt được fps \(fps): \(error)")
        }
    }

    // MARK: Micro

    /// Chuẩn bị bắt đầu quay: gắn micro nếu cần. `completion` (main) báo có micro hay không (từ chối / lỗi thì chỉ quay hình).
    func prepareForRecording(wantsAudio: Bool, completion: @escaping (Bool) -> Void) {
        sessionQueue.async { [weak self] in
            let hasAudio = wantsAudio && (self?.attachMicrophone() ?? false)
            DispatchQueue.main.async { completion(hasAudio) }
        }
    }

    // Chỉ gọi trên sessionQueue
    private func attachMicrophone() -> Bool {
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .videoRecording,
                                  options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try audio.setActive(true)
        } catch {
            zLog("⚠️ [CameraSession] Không bật được audio session: \(error)")
            return false
        }
        guard let mic = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: mic) else { return false }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        guard session.canAddOutput(audioOutput) else {
            session.removeInput(input)
            return false
        }
        session.addOutput(audioOutput)
        audioOutput.setSampleBufferDelegate(self, queue: frameQueue)
        audioInput = input
        return true
    }

    /// Nhả micro khi không quay: tắt chấm cam và đỡ tốn pin.
    func detachMicrophone() {
        sessionQueue.async { [weak self] in
            guard let self = self, let input = self.audioInput else { return }
            self.session.beginConfiguration()
            self.session.removeInput(input)
            self.session.removeOutput(self.audioOutput)
            self.session.commitConfiguration()
            self.audioInput = nil
        }
    }

    // MARK: Theo dõi

    private func observe(_ device: AVCaptureDevice) {
        // Đổi độ phân giải làm đổi activeFormat -> báo tỷ lệ preview mới
        formatObservation = device.observe(\.activeFormat) { [weak self] _, _ in
            DispatchQueue.main.async { self?.onFormatChanged?() }
        }

        observers.forEach { NotificationCenter.default.removeObserver($0) }
        let names: [Notification.Name] = [.AVCaptureSessionWasInterrupted, .AVCaptureSessionInterruptionEnded, .AVCaptureSessionRuntimeError]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] note in
                if note.name == .AVCaptureSessionRuntimeError {
                    let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
                    self?.onProblem?(.runtimeError(error?.localizedDescription ?? "Lỗi camera"))
                } else if note.name == .AVCaptureSessionInterruptionEnded {
                    self?.onProblem?(.interruptionEnded)
                } else {
                    var reason = "unknown"
                    var audioOnly = false
                    if let raw = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int,
                       let r = AVCaptureSession.InterruptionReason(rawValue: raw) {
                        reason = "\(r)(\(raw))"
                        audioOnly = (r == .audioDeviceInUseByAnotherClient)
                    }
                    self?.onProblem?(.interrupted(reason: reason, audioOnly: audioOnly))
                }
            }
        }
    }

    // MARK: Delegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            onAudioSample?(sampleBuffer)
        } else {
            onVideoFrame?(sampleBuffer)
        }
    }
}

// MARK: - Resolution

/// Độ phân giải do Dart chọn: quyết định preset camera, kích thước + bitrate file video (luôn ghi dọc, xem VideoRecorder).
enum Resolution: String {
    case p360 = "360p", p480 = "480p", p540 = "540p", p720 = "720p", p1080 = "1080p", p1440 = "1440p", k4 = "4k"

    init(dartKey: String?) {
        self = Resolution(rawValue: (dartKey ?? "").lowercased()) ?? .p720
    }

    /// Kích thước video ghi ra (dọc) + bitrate gốc (trước khi nhân hệ số của PerformanceMode)
    var output: (width: Int, height: Int, bitrate: Int) {
        switch self {
        case .p360:  return (360, 640, 1_200_000)
        case .p480:  return (480, 854, 2_000_000)
        case .p540:  return (540, 960, 2_500_000)
        case .p720:  return (720, 1280, 3_500_000)
        case .p1080: return (1080, 1920, 6_000_000)
        case .p1440: return (1440, 2560, 10_000_000)
        case .k4:    return (2160, 3840, 18_000_000)
        }
    }

    /// Các preset thử lần lượt (cái đầu ưu tiên nhất, cái cuối là phương án dự phòng không điều kiện)
    private var presetCandidates: [AVCaptureSession.Preset] {
        switch self {
        case .p360, .p480: return [.vga640x480, .hd1280x720]
        case .p540:        return [.iFrame960x540, .hd1280x720]
        case .p720:        return [.hd1280x720, .medium]
        case .p1080:       return [.hd1920x1080, .hd1280x720]
        case .p1440, .k4:  return [.hd4K3840x2160, .hd1920x1080, .hd1280x720]
        }
    }

    func preset(canSet: (AVCaptureSession.Preset) -> Bool) -> AVCaptureSession.Preset {
        let list = presetCandidates
        return list.first(where: canSet) ?? list[list.count - 1]
    }
}

// MARK: - MicrophonePermission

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
