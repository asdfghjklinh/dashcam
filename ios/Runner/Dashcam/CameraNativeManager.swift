// File: Runner/Dashcam/CameraNativeManager.swift
import AVFoundation
import Flutter
import Foundation
import QuartzCore
import UIKit

/// Điều phối trung tâm: nhận lệnh từ plugin Flutter, nối các module và xử lý MỖI FRAME camera
///   camera -> (lịch nhận diện) -> làn + xe + đánh giá nguy cơ -> overlay -> preview Flutter + file video.
/// Chỉ chứa phần nối / luồng dữ liệu; mỗi việc cụ thể do một module đảm nhiệm:
///   Common/      tiện ích dùng lại cho project khác: CommonUtils, Diagnostics, SensorsProvider (IMU + GPS), VideoRecorder
///   CameraMng/   CameraSessionController (phần cứng), OrientationController (hướng), OverlayRenderer
///   Dashcam/     DashcamSettings (cài đặt Dart + quy tắc khi nào chạy model)
///   Scheduling   (gốc) frame nào chạy model nào (DetectionScheduler), chế độ hiệu suất, fps / bitrate
///   aiDetectCar/ VehicleDetector, VehicleTracking (tracker + đánh giá nguy cơ + SafetyPolicy)
///   aiDetectLane/ LaneEstimator, LaneGridAnalyzer, LaneModelDetector, LaneScene
///   ComputeAutoTuner (gốc)  (chọn nhân CoreML cho model làn, do Dart bấm nút)
///   Dashcam/     DashcamBridge (contract, plugin Flutter, sự kiện gửi Dart)
final class CameraNativeManager: NSObject, FlutterTexture {

    // MARK: Sự kiện gửi lên plugin

    /// Xem DetectionEventPublisher: chỉ gửi khi cảnh báo hiệu lực VÀ có xe CÙNG LÀN vi phạm
    var onSafetyAlert: (([String: Any]) -> Void)? {
        get { events.onSafetyAlert }
        set { events.onSafetyAlert = newValue }
    }
    /// Xem DetectionEventPublisher
    var onLaneStatus: (([String: Any]) -> Void)? {
        get { events.onLaneStatus }
        set { events.onLaneStatus = newValue }
    }
    /// Xem DetectionEventPublisher.onSpeedAlert
    var onSpeedAlert: (([String: Any]) -> Void)? {
        get { events.onSpeedAlert }
        set { events.onSpeedAlert = newValue }
    }
    var onPreviewChanged: (([String: Any]) -> Void)?
    var onRecordingStopped: (([String: Any]) -> Void)?    // Native tự dừng ghi
    var onError: ((DashcamError) -> Void)?
    /// Hướng UI Dart cần xoay theo: {orientation}. Không gửi khi cài đặt Dọc hoặc đang quay.
    var onViewOrientation: (([String: Any]) -> Void)?

    // MARK: Module

    private let camera = CameraSessionController()
    private let sensors = MotionLocationProvider()
    private let orientation = OrientationController()
    private let vehicleDetector = VehicleDetector()
    private let laneEstimator = LaneEstimator()
    private let threatAnalyzer = VehicleThreatAnalyzer()
    private let scheduler = DetectionScheduler()
    private let overlayRenderer = TelemetryOverlayRenderer()
    private let recorder = VideoRecorder()
    private let events = DetectionEventPublisher()
    private let statusLogger = StatusLogger()
    private let detectionStore = DetectionStore()
    private let laneShapeCache = LaneOverlayShapeCache()
    private let speedMonitor = SpeedAlertMonitor()

    // MARK: Trạng thái

    private let textureRegistry: FlutterTextureRegistry
    private var textureId: Int64 = -1
    private let currentFrame = Locked<CVPixelBuffer?>(nil)            // Frame mới nhất cho Flutter (luồng raster đọc)

    /// Bản gốc ở luồng main; bản sao cho luồng frame (đọc an toàn, luôn nhất quán)
    private var settings = DashcamRuntimeSettings() { didSet { frameSettings.set(settings) } }
    private let frameSettings = Locked(DashcamRuntimeSettings())
    private let telemetry = Locked(TelemetryData())

    private var isRecording = false
    private var interruptionTimeout: DispatchWorkItem?     // Hết hạn thì dừng quay (gián đoạn quá lâu)
    private var backgroundObserver: NSObjectProtocol?
    private var isPaused = false            // Tạm dừng preview + nhận diện + cảnh báo (chỉ khi KHÔNG ghi hình)
    private var isStartingRecording = false
    private var recordingURL: URL?

    private var timestampTimer: Timer?
    private lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        // Định dạng cố định, không phụ thuộc ngôn ngữ / lịch của máy (tránh năm Phật lịch, chữ số Ả Rập...)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return formatter
    }()

    // MARK: Khởi tạo

    init(textureRegistry: FlutterTextureRegistry) {
        self.textureRegistry = textureRegistry
        super.init()
        wireModules()

        // App vào nền (Home / chuyển app): camera không chạy nền được => đóng file kịp lúc. Kéo thông báo chỉ làm app "inactive", không vào đây.
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self = self, self.isRecording else { return }
            zLog("⚠️ [CameraNativeManager] App vào nền khi đang quay: đóng file")
            self.finishRecordingAfterProblem()
        }

        // Nhân CoreML cho model làn: dùng kết quả đã lưu (nếu iOS không đổi), nếu không thì ComputeAutoTuner sẽ đo khi cần
        ComputeAutoTuner.bootstrap()
        ComputeAutoTuner.onChoiceChanged = { [weak self] in self?.laneEstimator.reloadModel() }

        sensors.start()
        updateTimestampString()
        timestampTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateTimestampString()
        }
        refreshDerivedSettings()
        statusLogger.start { [weak self] in
            guard let self = self else { return "" }
            return "fps=\(self.camera.appliedFps) mode=\(self.settings.performanceMode.rawValue) recording=\(self.isRecording)"
        }
    }

    private func wireModules() {
        vehicleDetector.onObjectsDetected = { [weak self] objects, orientation in
            self?.detectionStore.store(objects, orientation: orientation)
            self?.scheduler.noteCars(count: objects.count)
        }
        sensors.onDeviceOrientationChanged = { [weak self] in self?.orientation.deviceOrientationChanged($0) }
        orientation.onViewOrientation = { [weak self] name in self?.onViewOrientation?(["orientation": name]) }

        camera.onVideoFrame = { [weak self] in self?.processVideoFrame($0) }
        camera.onAudioSample = { [weak self] in self?.recorder.appendAudio($0) }
        camera.onFormatChanged = { [weak self] in
            guard let self = self, self.textureId != -1 else { return }
            self.onPreviewChanged?(self.previewInfo())
        }
        camera.onProblem = { [weak self] in self?.handleSessionProblem($0) }
    }

    // MARK: - Cài đặt

    func applySettings(_ args: [String: Any]?) {
        guard let args = args else { return }
        let old = settings
        settings.apply(args)

        telemetry.update { $0.applyDisplay(from: settings) }
        refreshDerivedSettings()

        if old.orientation != settings.orientation { orientation.forceEmit() }
        if textureId != -1 && old.resolution != settings.resolution { camera.updatePreset(settings.resolution) }
    }

    /// Áp các cài đặt kéo theo thay đổi ở module khác
    private func refreshDerivedSettings() {
        let needsLane = settings.needsLaneDetection
        // Có nhận diện làn: cổng thô rộng để thấy cả xe làn bên cạnh. Không: chỉ xét quanh trục đường.
        vehicleDetector.corridorGateHalfWidthMeters = needsLane ? 6.5 : 3.0
        // `.turnOff` reset trạng thái và giải phóng model CoreML; mức khác nạp trước model
        laneEstimator.frequency = needsLane ? settings.aiDetectLane : .turnOff
        laneEstimator.patternOverride = settings.laneRunPattern
        orientation.mode = settings.orientation

        camera.desiredFps = settings.performanceMode.videoFps
        camera.applyFrameRate()

        startTuningIfNeeded()
    }

    // MARK: - Đo nhân CoreML

    /// Chỉ khi bật tự động (ComputeTuneConfig.autoRunEnabled, sau này từ Remote Config), model làn đang dùng và KHÔNG đang quay.
    /// Đo thủ công do Dart gọi startComputeTune (plugin), không đi qua đây.
    private func startTuningIfNeeded() {
        if ComputeTuneConfig.autoRunEnabled && !isRecording && settings.needsLaneDetection { ComputeAutoTuner.startIfNeeded() }
    }

    // MARK: - Đồng hồ overlay

    private func updateTimestampString() {
        dateFormatter.timeZone = TimeZone.autoupdatingCurrent     // Theo múi giờ hiện tại của máy (đi qua múi giờ khác vẫn đúng)
        let text = dateFormatter.string(from: Date())
        telemetry.update { $0.timestampString = text }
    }

    // MARK: - Camera

    /// Gọi nhiều lần vẫn an toàn: Dart gọi lại mỗi khi app trở về foreground.
    func openCam(completion: @escaping (Result<[String: Any], DashcamError>) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else {
                    return completion(.failure(DashcamError(.notInitialized, "Camera đã bị huỷ")))
                }
                guard granted else {
                    return completion(.failure(DashcamError(.permissionDenied, "Chưa cấp quyền camera")))
                }
                // Lần mở đầu: hỏi camera xong thì hỏi micro. Từ chối micro vẫn chạy tiếp.
                guard MicrophonePermission.current == "notDetermined" else {
                    return self.startSession(completion: completion)
                }
                AVCaptureDevice.requestAccess(for: .audio) { _ in
                    DispatchQueue.main.async { self.startSession(completion: completion) }
                }
            }
        }
    }

    private func startSession(completion: @escaping (Result<[String: Any], DashcamError>) -> Void) {
        if textureId == -1 {
            camera.desiredFps = settings.performanceMode.videoFps
            if let error = camera.configure(resolution: settings.resolution) {
                return completion(.failure(error))
            }
            textureId = textureRegistry.register(self)
        }
        let finish: () -> Void = { [weak self] in
            guard let self = self, self.textureId != -1 else {
                return completion(.failure(DashcamError(.notInitialized, "Camera đã bị huỷ")))
            }
            let current = self.orientation.resolve()
            self.orientation.markSent(current)
            var info = self.previewInfo()
            info["viewOrientation"] = OrientationController.name(of: current)
            info["microphonePermission"] = MicrophonePermission.current
            completion(.success(info))
        }
        // Đang tạm dừng (người dùng ở tab khác): chỉ trả thông tin, KHÔNG bật lại camera; resumePreview mới bật
        if isPaused { return finish() }
        camera.start(completion: finish)
    }

    // MARK: - Tạm dừng / tiếp tục (đổi tab)

    /// Rời tab Home mà chưa quay: tắt camera, nhận diện, cảnh báo, GPS để đỡ nóng / tốn pin. Đang quay thì bỏ qua (vẫn quay tiếp).
    func pausePreview() {
        guard textureId != -1, !isRecording, !isStartingRecording, !isPaused else { return }
        isPaused = true
        camera.pause()
        speedMonitor.reset()                 // Về lại Home thì cảnh báo tốc độ bắt đầu lại từ đầu
        sensors.setLocationActive(false)     // Tắt GPS (=> hết cảnh báo tốc độ); motion vẫn chạy để Dart xoay UI theo máy
    }

    /// Trở lại Home: bật lại camera + cảm biến; nhận diện / cảnh báo chạy lại theo từng frame
    func resumePreview(completion: @escaping () -> Void) {
        guard isPaused else { return completion() }
        isPaused = false
        sensors.setLocationActive(true)
        camera.start(completion: completion)
    }

    private func previewInfo() -> [String: Any] {
        let size = camera.previewSize
        return ["textureId": textureId, "previewWidth": size.width, "previewHeight": size.height]
    }

    /// App vào nền, có cuộc gọi, lỗi camera...: đóng file đang ghi và báo Dart.
    /// Quay vẫn tiếp tục khi chỉ bị gián đoạn ngắn (kéo Trung tâm thông báo / Control Center, micro bị chiếm...).
    /// Chỉ dừng khi: camera lỗi thật, app vào nền (camera không chạy nền được), hoặc gián đoạn kéo dài quá `interruptionGraceSeconds`.
    private static let interruptionGraceSeconds = 10.0

    private func handleSessionProblem(_ problem: CameraSessionProblem) {
        switch problem {
        case .runtimeError(let message):
            onError?(DashcamError(.cameraUnavailable, message))
            finishRecordingAfterProblem()

        case .interrupted(let reason, let audioOnly):
            guard isRecording, !audioOnly else { return }       // Mất tiếng tạm thời: vẫn quay hình
            zLog("⚠️ [CameraNativeManager] Gián đoạn khi đang quay: \(reason); chờ tối đa \(Self.interruptionGraceSeconds)s")
            interruptionTimeout?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.finishRecordingAfterProblem() }
            interruptionTimeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.interruptionGraceSeconds, execute: work)

        case .interruptionEnded:
            interruptionTimeout?.cancel()
            interruptionTimeout = nil
        }
    }

    /// Đóng file đang ghi (giữ phần đã quay) rồi báo Dart
    private func finishRecordingAfterProblem() {
        interruptionTimeout?.cancel()
        interruptionTimeout = nil
        guard isRecording else { return }

        let task = UIApplication.shared.beginBackgroundTask(withName: "finishRecording")
        stopRecording { [weak self] outcome in
            var payload: [String: Any] = ["isRecording": false]
            if case .success(let path) = outcome { payload["path"] = path }
            self?.onRecordingStopped?(payload)
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    // MARK: - Ghi hình

    /// Trả về có ghi âm hay không và hướng đã khoá. Công tắc tắt / không có quyền thì chỉ quay hình.
    func startRecording(filePath: String, completion: @escaping (Result<[String: Any], DashcamError>) -> Void) {
        guard textureId != -1 else {
            return completion(.failure(DashcamError(.notInitialized, "Camera chưa mở")))
        }
        guard !isRecording && !isStartingRecording else {
            return completion(.failure(DashcamError(.alreadyRecording, "Đang ghi hình")))
        }
        isStartingRecording = true
        if isPaused { resumePreview {} }          // Phòng khi Dart bấm quay lúc đang tạm dừng

        let wantsAudio = settings.recordAudio && MicrophonePermission.current == "granted"
        camera.prepareForRecording(wantsAudio: wantsAudio) { [weak self] hasAudio in
            guard let self = self else {
                return completion(.failure(DashcamError(.notInitialized, "Camera đã bị huỷ")))
            }
            self.isStartingRecording = false
            completion(self.beginWriting(filePath: filePath, includeAudio: hasAudio))
        }
    }

    private func beginWriting(filePath: String, includeAudio: Bool) -> Result<[String: Any], DashcamError> {
        guard textureId != -1 else {
            camera.detachMicrophone()
            return .failure(DashcamError(.notInitialized, "Camera đã bị huỷ"))
        }
        let fileURL = URL(fileURLWithPath: filePath)
        let output = settings.resolution.output
        let mode = settings.performanceMode
        let lockedOrientation = orientation.lock()

        let bitrate = Int(Double(output.bitrate) * mode.videoBitrateScale)
        let success = recorder.startRecording(
            outputURL: fileURL,
            orientation: lockedOrientation,
            width: output.width,
            height: output.height,
            bitrate: bitrate,
            frameRate: mode.videoFps,
            includeAudio: includeAudio,
            fragmentIntervalSeconds: mode.fragmentSeconds(bitrate: bitrate)
        )

        guard success else {
            orientation.unlock()
            camera.detachMicrophone()
            return .failure(DashcamError(.recordingFailed, "Bộ mã hoá không khởi động được"))
        }

        isRecording = true
        setScreenAwake(true)
        recordingURL = fileURL
        orientation.markSent(lockedOrientation)      // Dart nhận qua kết quả trả về
        zLog("🎬 [CameraNativeManager] Bắt đầu ghi hình: \(fileURL.path), âm thanh: \(includeAudio)")
        return .success(["hasAudio": includeAudio, "viewOrientation": OrientationController.name(of: lockedOrientation)])
    }

    /// Đang quay thì luôn chặn iOS tự khoá màn hình (bắt buộc cho quay dài); dừng quay thì trả lại như cũ
    private func setScreenAwake(_ on: Bool) {
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = on }
    }

    func stopRecording(completion: @escaping (Result<String, DashcamError>) -> Void) {
        guard isRecording, let fileURL = recordingURL else {
            return completion(.failure(DashcamError(.notRecording, "Không có video đang ghi")))
        }
        isRecording = false
        setScreenAwake(false)
        recordingURL = nil
        orientation.unlock()                   // UI theo lại hướng hiện tại

        recorder.stopRecording { [weak self] success in
            DispatchQueue.main.async {
                self?.camera.detachMicrophone()
                zLog(success ? "✅ [CameraNativeManager] Dừng ghi hình" : "❌ [CameraNativeManager] Dừng ghi hình thất bại")
                completion(success ? .success(fileURL.path)
                                   : .failure(DashcamError(.recordingFailed, "Không lưu được video")))
            }
        }
    }

    // MARK: - Mỗi frame (frame queue)

    private func processVideoFrame(_ sampleBuffer: CMSampleBuffer) {
        guard let rawPixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timeStamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        let s = frameSettings.get()
        let overlayOrientation = orientation.resolve()
        let now = CACurrentMediaTime()
        let egoSpeedMps = sensors.egoSpeedMps
        let laneOn = s.needsLaneDetection
        let carOn = s.needsCarDetection

        // 0. Điều phối: frame này chạy nhận diện xe, làn, cả hai, hay không cái nào (xen kẽ, lệch pha)
        let schedule = scheduler.plan(DetectionScheduler.Input(
            carOn: carOn, laneOn: laneOn,
            carLevel: s.aiDetectCar, laneLevel: s.aiDetectLane,
            mode: s.performanceMode, scheduleMode: s.detectScheduleMode,
            egoSpeedMps: egoSpeedMps,
            carBusy: vehicleDetector.isBusy, laneBusy: laneEstimator.isBusy,
            laneStable: laneOn && laneEstimator.isStable(now: now),
            now: now
        ))

        // 0b. Cảnh báo tốc độ (tự chống spam; mất GPS thì tạm dừng đánh giá)
        if let speedAlert = speedMonitor.evaluate(config: s.speedAlertConfig, speedKmh: sensors.speedKmh,
                                                  isValid: sensors.isSpeedFresh(now: now), now: now) {
            events.publishSpeedAlert(speedAlert, isMetric: s.isMetric)
        }

        // 1. Làn đường lai (model CoreML + CV + quỹ đạo)
        if laneOn && schedule.runLane {
            laneEstimator.process(
                pixelBuffer: rawPixelBuffer,
                orientation: overlayOrientation,
                egoSpeedMps: egoSpeedMps,
                curvature: sensors.curvature(speedMps: egoSpeedMps),
                cameraElevationRad: sensors.cameraElevationRad,
                samplingPercent: schedule.lanePercent
            )
        }
        let corridor = laneOn ? laneEstimator.latestCorridor(for: overlayOrientation) : nil
        let laneTrusted = laneOn && (corridor?.confidence ?? 0) >= SafetyPolicy.laneTrustMinConfidence

        // 2. Xe: detect theo aiDetectCar, rồi phân loại + quyết định vẽ / đỏ / cảnh báo
        var objectsToDraw: [DetectedObject] = []
        if carOn {
            if schedule.runCar {
                vehicleDetector.processFrame(pixelBuffer: rawPixelBuffer, orientation: overlayOrientation)
            }
            let result = threatAnalyzer.analyze(
                tracks: detectionStore.objects(for: overlayOrientation),
                corridor: corridor,
                settings: ThreatSettings(
                    safetyAlertEnabled: s.isSafetyAlertOn,
                    laneDetectionEnabled: laneOn,
                    minLaneConfidence: SafetyPolicy.laneTrustMinConfidence
                ),
                egoSpeedMps: egoSpeedMps,
                thresholdMeters: SafetyPolicy.requiredDistanceMeters(speedKmh: sensors.speedKmh, roadType: s.roadType),
                now: now
            )
            objectsToDraw = result.visibleObjects

            // Cảnh báo (píp + khung đỏ) chỉ có khi isSafetyAlertOn: cần cài đặt bật + cả hai nhận diện xe, làn không "turnOff"
            if s.isSafetyAlertOn {
                events.publishAlert(result.alert, laneConfidence: corridor?.confidence ?? 0, isMetric: s.isMetric)
            }
        } else {
            detectionStore.store([], orientation: overlayOrientation)
            threatAnalyzer.reset()
        }

        events.publishLaneStatus(enabled: laneOn, corridor: corridor, trusted: laneTrusted, frequency: s.aiDetectLane) {
            DetectionEventPublisher.LaneStatusDetails(
                calibration: laneEstimator.calibrationStatus,
                modelActive: laneEstimator.isModelActive,
                runPattern: s.laneRunPattern ?? s.aiDetectLane.laneRunPattern
            )
        }

        // 3. Đa giác làn: dựng lại theo tần suất vẽ; giữa hai lần dùng lại hình cũ
        let laneShape = laneShapeCache.shape(for: corridor, visible: s.showLaneBounding && laneTrusted,
                                             refreshHz: laneEstimator.overlayRefreshHz, now: now)

        // 4. Số liệu overlay: cài đặt hiển thị (đã có sẵn) + cảm biến + thời gian dừng ước lượng (nhãn trên khung xe)
        var overlayData = telemetry.get()
        overlayData.speedKmh = sensors.speedKmh
        overlayData.latitude = sensors.latitude
        overlayData.longitude = sensors.longitude
        overlayData.stopTimeSeconds = SafetyPolicy.stopTimeSeconds(egoSpeedMps: egoSpeedMps)

        let renderedPixelBuffer = overlayRenderer.renderOverlay(
            on: rawPixelBuffer,
            detectedObjects: objectsToDraw,
            telemetry: overlayData,
            orientation: overlayOrientation,
            laneOverlay: laneShape
        ) ?? rawPixelBuffer

        currentFrame.set(renderedPixelBuffer)
        recorder.encodeFrame(pixelBuffer: renderedPixelBuffer, timeStamp: timeStamp)      // Tự bỏ qua khi không ghi
        textureRegistry.textureFrameAvailable(textureId)
    }

    // MARK: - FlutterTexture

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        guard let pixelBuffer = currentFrame.get() else { return nil }
        return Unmanaged.passRetained(pixelBuffer)
    }

    // MARK: - Huỷ

    func dispose() {
        if let o = backgroundObserver { NotificationCenter.default.removeObserver(o); backgroundObserver = nil }
        interruptionTimeout?.cancel()
        if isRecording { stopRecording { _ in } }
        statusLogger.stop()
        timestampTimer?.invalidate()
        sensors.stop()
        camera.shutdown()
        if textureId != -1 {
            textureRegistry.unregisterTexture(textureId)
            textureId = -1
        }
    }
}
