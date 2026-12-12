import Foundation
import AVFoundation
import Flutter
import CoreMotion
import CoreLocation
import QuartzCore

// resolution: "360p", "480p", "540p", "720p", "1080p", "1440p", "4k"
// speedUnit: "kmh", "mph"
// laneConfidenceLevel: "very_high" (>=81) | "high" (>=61) | "medium" (>=41) | "low" (>=21) | "very_low" (>=1) | "off"
struct DashcamRuntimeSettings {
    var resolution: String = "720p"
    var screenOrientation: String = "auto"
    var appName: String = "Dashcam"
    var speedUnit: String = "kmh"
    var frontVehicleDetection: Bool = true
    var distanceMeasurement: Bool = true
    var safetyDistanceAlert: Bool = true
    var alertDistanceMeters: Double = 35.0
    var screenAlert: Bool = true
    var soundAlert: Bool = true
    var aiDetectionFrequency: String = "very_low"
    var roadType: String = "street" // "street" (mặc định) | "highway"
    var laneConfidenceLevel: String = "medium" // medium, very_high
}

class CameraNativeManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, CLLocationManagerDelegate, FlutterTexture {
    private let captureSession = AVCaptureSession()
    private var videoOutput = AVCaptureVideoDataOutput()
    private var textureRegistry: FlutterTextureRegistry
    private var textureId: Int64 = -1

    private var currentPixelBuffer: CVPixelBuffer?
    private let visionDetector = TFLiteDetector()
    private let laneEstimator = LaneEstimator()
    private let threatAnalyzer = VehicleThreatAnalyzer()
    private let videoEncoder = MetalVideoEncoder()
    private let overlayRenderer = TelemetryOverlayRenderer()

    private let detectionLock = NSLock()
    private var storedDetections: [DetectedObject] = []
    private var storedDetectionsOrientation: AVCaptureVideoOrientation = .portrait

    private var settings = DashcamRuntimeSettings()

    // Cảm biến & Telemetry Data
    private let motionManager = CMMotionManager()
    private let locationManager = CLLocationManager()
    private var currentDeviceOrientation: AVCaptureVideoOrientation = .portrait
    private var lockedRecordingOverlayOrientation: AVCaptureVideoOrientation?
    private var currentTelemetry = TelemetryData()
    private var yawRateUp: Double = 0   // rad/s quanh trục thẳng đứng, dương = đang rẽ trái (đã làm mượt)

    private var timestampTimer: Timer?
    private var isRecording = false
    private var lastAlertTime: Date = .distantPast
    private var frameCounter: Int = 0
    private var lastLaneStatus: (trusted: Bool, confidence: Int, time: CFTimeInterval)?

    private lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter
    }()

    /// Payload: distance, unit, screenAlert, soundAlert, reason ("distance"|"ttc"), laneConfidence (Int, 0 nếu không dùng làn)
    var onSafetyAlert: (([String: Any]) -> Void)?
    /// Payload: enabled, trusted, confidence, minConfidence, source
    var onLaneStatus: (([String: Any]) -> Void)?

    init(textureRegistry: FlutterTextureRegistry) {
        self.textureRegistry = textureRegistry
        super.init()

        visionDetector.onObjectsDetected = { [weak self] objects, orientation in
            self?.storeDetections(objects, orientation: orientation)
        }

        setupSensorsAndGPS()
        refreshDerivedSettings()
    }

    // MARK: - Detections (thread-safe)

    private func storeDetections(_ objects: [DetectedObject], orientation: AVCaptureVideoOrientation) {
        detectionLock.lock()
        storedDetections = objects
        storedDetectionsOrientation = orientation
        detectionLock.unlock()
    }

    private func detections(for orientation: AVCaptureVideoOrientation) -> [DetectedObject] {
        detectionLock.lock()
        defer { detectionLock.unlock() }
        return storedDetectionsOrientation == orientation ? storedDetections : []
    }

    // MARK: - Settings

    private var isAIEnabled: Bool {
        settings.frontVehicleDetection || settings.distanceMeasurement
    }

    private var isLaneDetectionEnabled: Bool {
        settings.safetyDistanceAlert && settings.laneConfidenceLevel != "off" && isAIEnabled
    }

    private var minLaneConfidence: Int {
        switch settings.laneConfidenceLevel {
        case "very_high": return 81
        case "high":      return 61
        case "low":       return 21
        case "very_low":  return 1
        default:          return 41 // "medium"
        }
    }

    private func refreshDerivedSettings() {
        // Có nhận diện làn: cổng thô rộng để thấy cả xe làn bên cạnh (vẽ khung xanh). Tắt: chỉ xét quanh trục đường.
        visionDetector.corridorGateHalfWidthMeters = isLaneDetectionEnabled ? 6.5 : 3.0
        if !isLaneDetectionEnabled {
            laneEstimator.reset()
        }
    }

    func applySettings(_ args: [String: Any]?) {
        guard let args = args else { return }

        let oldResolution = settings.resolution
        let oldOrientation = settings.screenOrientation

        if let res = args["videoResolution"] as? String {
            settings.resolution = res.lowercased()
        }
        if let ori = args["screenOrientation"] as? String {
            settings.screenOrientation = ori.lowercased()
        }
        if let appName = args["appName"] as? String, !appName.isEmpty {
            settings.appName = appName
        }
        if let speedUnit = args["speedUnit"] as? String {
            settings.speedUnit = speedUnit.lowercased()
        }
        if let fvd = args["frontVehicleDetection"] as? Bool {
            settings.frontVehicleDetection = fvd
        }
        if let dm = args["distanceMeasurement"] as? Bool {
            settings.distanceMeasurement = dm
        }
        if let sda = args["safetyDistanceAlert"] as? Bool {
            settings.safetyDistanceAlert = sda
        }
        if let alertDist = args["alertDistanceMeters"] as? Double {
            settings.alertDistanceMeters = alertDist
        } else if let alertDistInt = args["alertDistanceMeters"] as? Int {
            settings.alertDistanceMeters = Double(alertDistInt)
        }
        if let scrAlert = args["screenAlert"] as? Bool {
            settings.screenAlert = scrAlert
        }
        if let sndAlert = args["soundAlert"] as? Bool {
            settings.soundAlert = sndAlert
        }
        if let freq = args["aiDetectionFrequency"] as? String {
            settings.aiDetectionFrequency = freq.lowercased()
        }
        if let road = args["roadType"] as? String {
            settings.roadType = road.lowercased()
        }
        if let lane = args["laneConfidenceLevel"] as? String {
            settings.laneConfidenceLevel = lane.lowercased()
        }

        currentTelemetry.appName = settings.appName
        currentTelemetry.speedUnit = settings.speedUnit
        currentTelemetry.showBoundingBox = settings.frontVehicleDetection
        currentTelemetry.showDistance = settings.distanceMeasurement

        refreshDerivedSettings()

        if !isRecording && oldOrientation != settings.screenOrientation {
            lockedRecordingOverlayOrientation = nil
        }

        if textureId != -1 && oldResolution != settings.resolution {
            updateSessionPreset(presetForResolution(settings.resolution))
        }
    }

    private func presetForResolution(_ resolution: String) -> AVCaptureSession.Preset {
        switch resolution {
        case "360p", "480p":
            return captureSession.canSetSessionPreset(.vga640x480) ? .vga640x480 : .hd1280x720
        case "540p":
            return captureSession.canSetSessionPreset(.iFrame960x540) ? .iFrame960x540 : .hd1280x720
        case "1080p":
            return captureSession.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .hd1280x720
        case "1440p", "4k":
            return captureSession.canSetSessionPreset(.hd4K3840x2160)
            ? .hd4K3840x2160
            : (captureSession.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .hd1280x720)
        default: // "720p"
            return captureSession.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .medium
        }
    }

    private func dimensionsForResolution(_ resolution: String) -> (width: Int, height: Int, bitrate: Int) {
        switch resolution {
        case "360p":  return (360, 640, 1_200_000)
        case "480p":  return (480, 854, 2_000_000)
        case "540p":  return (540, 960, 2_500_000)
        case "1080p": return (1080, 1920, 6_000_000)
        case "1440p": return (1440, 2560, 10_000_000)
        case "4k":    return (2160, 3840, 18_000_000)
        default:      return (720, 1280, 3_500_000) // "720p"
        }
    }

    private func updateSessionPreset(_ preset: AVCaptureSession.Preset) {
        guard captureSession.canSetSessionPreset(preset) else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.captureSession.beginConfiguration()
            self.captureSession.sessionPreset = preset
            if let connection = self.videoOutput.connection(with: .video), connection.isVideoOrientationSupported {
                connection.videoOrientation = .portrait
            }
            self.captureSession.commitConfiguration()
        }
    }

    /// very_low ≈8%, low 20%, medium 50%, high 75%, very_high 100% số frame. Detector tự xen 1 lượt full-frame / 3 lượt ROI.
    private func shouldRunAIOnCurrentFrame() -> Bool {
        frameCounter &+= 1
        let idx = frameCounter
        switch settings.aiDetectionFrequency {
        case "low":       return idx % 5 == 0
        case "medium":    return idx % 2 == 0
        case "high":      return idx % 4 != 0
        case "very_high": return true
        default:          return idx % 12 == 0 // "very_low"
        }
    }

    // MARK: - Sensors / GPS

    private func setupSensorsAndGPS() {
        // Một luồng DeviceMotion duy nhất (10 Hz) cho cả hướng thiết bị lẫn tốc độ quay (độ cong quỹ đạo)
        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 0.1
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let self = self, let m = motion else { return }
                let g = m.gravity

                // Hướng thiết bị
                var newOrientation = self.currentDeviceOrientation
                if abs(g.x) > abs(g.y) {
                    if g.x < -0.3 {
                        newOrientation = .landscapeLeft
                    } else if g.x > 0.3 {
                        newOrientation = .landscapeRight
                    }
                } else {
                    if g.y > 0.3 {
                        newOrientation = .portraitUpsideDown
                    } else if g.y < -0.3 {
                        newOrientation = .portrait
                    }
                }
                if newOrientation != self.currentDeviceOrientation {
                    self.currentDeviceOrientation = newOrientation
                }

                // Tốc độ quay quanh trục thẳng đứng (trục lên = -gravity), dương = quay trái
                let gn = (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot()
                if gn > 0.5 {
                    let r = m.rotationRate
                    let up = -(r.x * g.x + r.y * g.y + r.z * g.z) / gn
                    self.yawRateUp += (up - self.yawRateUp) * 0.3
                }
            }
        }

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()

        updateTimestampString()
        timestampTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateTimestampString()
        }
    }

    private func updateTimestampString() {
        dateFormatter.locale = Locale.autoupdatingCurrent
        dateFormatter.timeZone = TimeZone.autoupdatingCurrent
        currentTelemetry.timestampString = dateFormatter.string(from: Date())
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        currentTelemetry.speedKmh = max(0.0, location.speed * 3.6)
        currentTelemetry.latitude = location.coordinate.latitude
        currentTelemetry.longitude = location.coordinate.longitude
    }

    /// Độ cong quỹ đạo κ = ω / v (1/m), dương = cong trái
    private func currentCurvature(speedMps: Double) -> Double {
        guard speedMps >= 3.0 else { return 0 }
        return min(max(yawRateUp / speedMps, -1.0 / 40.0), 1.0 / 40.0)
    }

    private var isDeviceLandscape: Bool {
        currentDeviceOrientation == .landscapeLeft || currentDeviceOrientation == .landscapeRight
    }

    private func resolveOverlayOrientation() -> AVCaptureVideoOrientation {
        let mode = settings.screenOrientation
        if mode == "portrait" { return .portrait }

        if isRecording, let locked = lockedRecordingOverlayOrientation {
            return locked
        }

        if isDeviceLandscape { return currentDeviceOrientation }
        return mode == "landscape" ? .landscapeLeft : .portrait
    }

    /// Khoảng cách an toàn tối thiểu (mét) theo loại đường và vận tốc (km/h). `nil` = không cảnh báo.
    private func requiredSafeDistanceMeters(forSpeedKmh speed: Double, roadType: String) -> Double? {
        guard speed.isFinite, speed > 0 else { return nil }

#if DEBUG_ADMOB
        let minSpeed = 1.0
#else
        let minSpeed = 0.0
#endif
        guard speed >= minSpeed else { return nil }

        if roadType == "highway" {
            guard speed >= 60.0 else { return nil }
            if speed == 60.0 { return 35.0 }
        } else {
            let streetTiers: [(below: Double, meters: Double)] = [
                (5, 3), (10, 6), (15, 8), (30, 10), (40, 15), (50, 20), (60, 25)
            ]
            if let tier = streetTiers.first(where: { speed < $0.below }) {
                return tier.meters
            }
        }

        if speed <= 80.0 { return 55.0 }
        if speed <= 100.0 { return 70.0 }
        return 100.0
    }

    // MARK: - Cảnh báo & trạng thái làn (gửi sang Dart; Dart quyết định phát âm thanh)

    private func emitAlertIfNeeded(_ alert: ThreatAlert?, laneConfidence: Int) {
        guard let alert = alert, settings.safetyDistanceAlert else { return }

        let now = Date()
        guard now.timeIntervalSince(lastAlertTime) >= 2.5 else { return }
        lastAlertTime = now

        let isMetric = settings.speedUnit != "mph"
        let displayDistance = isMetric ? alert.distanceMeters : alert.distanceMeters * 3.28084

        onSafetyAlert?([
            "distance": displayDistance,
            "unit": isMetric ? "m" : "ft",
            "screenAlert": settings.screenAlert,
            "soundAlert": settings.soundAlert,
            "reason": alert.reason,
            "laneConfidence": laneConfidence
        ])
    }

    private func publishLaneStatus(enabled: Bool, corridor: LaneCorridor?, trusted: Bool) {
        let now = CACurrentMediaTime()
        let confidence = corridor?.confidence ?? 0

        guard enabled else {
            if lastLaneStatus != nil {
                lastLaneStatus = nil
                onLaneStatus?(["enabled": false, "trusted": false, "confidence": 0,
                               "minConfidence": 0, "source": "none"])
            }
            return
        }

        if let last = lastLaneStatus {
            let changed = last.trusted != trusted || abs(last.confidence - confidence) >= 10
            guard now - last.time >= 1.0, changed || now - last.time >= 5.0 else { return }
        }

        lastLaneStatus = (trusted, confidence, now)
        onLaneStatus?([
            "enabled": true,
            "trusted": trusted,
            "confidence": confidence,
            "minConfidence": minLaneConfidence,
            "source": corridor?.source.rawValue ?? "none"
        ])
    }

    // MARK: - Camera

    func initializeCamera(completion: @escaping (Int64?) -> Void) {
        captureSession.beginConfiguration()
        captureSession.sessionPreset = presetForResolution(settings.resolution)

        guard let backCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: backCamera) else {
            captureSession.commitConfiguration()
            print("❌ [CameraNativeManager] Không tìm thấy Camera sau")
            completion(nil)
            return
        }

        if captureSession.canAddInput(input) {
            captureSession.addInput(input)
        }

        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        videoOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "camera.frame.queue", qos: .userInitiated))

        if captureSession.canAddOutput(videoOutput) {
            captureSession.addOutput(videoOutput)
        }

        if let connection = videoOutput.connection(with: .video), connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }

        captureSession.commitConfiguration()
        textureId = textureRegistry.register(self)

        DispatchQueue.global(qos: .userInitiated).async {
            self.captureSession.startRunning()
            DispatchQueue.main.async {
                completion(self.textureId)
            }
        }
    }

    func startRecording(filePath: String) -> Bool {
        let fileURL = URL(fileURLWithPath: filePath)
        let dims = dimensionsForResolution(settings.resolution)

        let resolvedOrientation = resolveOverlayOrientation()
        lockedRecordingOverlayOrientation = resolvedOrientation

        let success = videoEncoder.startRecording(
            outputURL: fileURL,
            orientation: resolvedOrientation,
            width: dims.width,
            height: dims.height,
            bitrate: dims.bitrate
        )

        if success {
            isRecording = true
            print("🎬 [CameraNativeManager] Bắt đầu ghi hình thành công: \(filePath)")
        } else {
            lockedRecordingOverlayOrientation = nil
        }

        return success
    }

    func stopRecording(completion: @escaping (Bool) -> Void) {
        isRecording = false
        lockedRecordingOverlayOrientation = nil

        videoEncoder.stopRecording { success in
            print(success ? "✅ [CameraNativeManager] Dừng ghi hình thành công" : "❌ [CameraNativeManager] Dừng ghi hình thất bại")
            completion(success)
        }
    }

    // MARK: - Mỗi frame

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let rawPixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timeStamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        let overlayOrientation = resolveOverlayOrientation()
        let now = CACurrentMediaTime()
        let egoSpeedMps = max(0.0, currentTelemetry.speedKmh / 3.6)

        var objectsToDraw: [DetectedObject] = []
        var laneShape: LaneOverlayShape?

        if isAIEnabled {
            // 1. Làn đường (CV cổ điển + quỹ đạo), tự giới hạn ~6 Hz
            let laneEnabled = isLaneDetectionEnabled
            if laneEnabled {
                laneEstimator.process(
                    pixelBuffer: rawPixelBuffer,
                    orientation: overlayOrientation,
                    egoSpeedMps: egoSpeedMps,
                    curvature: currentCurvature(speedMps: egoSpeedMps)
                )
            }

            // 2. Detect xe theo tần suất cài đặt
            if shouldRunAIOnCurrentFrame() {
                visionDetector.processFrame(pixelBuffer: rawPixelBuffer, orientation: overlayOrientation)
            }

            // 3. Phân loại + quyết định vẽ / cảnh báo
            let corridor = laneEnabled ? laneEstimator.latestCorridor(for: overlayOrientation) : nil
            let result = threatAnalyzer.analyze(
                tracks: detections(for: overlayOrientation),
                corridor: corridor,
                settings: ThreatSettings(
                    safetyAlertEnabled: settings.safetyDistanceAlert,
                    screenAlertEnabled: settings.screenAlert,
                    laneDetectionEnabled: laneEnabled,
                    minLaneConfidence: minLaneConfidence
                ),
                egoSpeedMps: egoSpeedMps,
                thresholdMeters: requiredSafeDistanceMeters(forSpeedKmh: currentTelemetry.speedKmh, roadType: settings.roadType),
                now: now
            )

            objectsToDraw = result.visibleObjects
            if result.laneTrusted { laneShape = corridor?.overlayShape() }

            emitAlertIfNeeded(result.alert, laneConfidence: laneEnabled ? (corridor?.confidence ?? 0) : 0)
            publishLaneStatus(enabled: laneEnabled, corridor: corridor, trusted: result.laneTrusted)
        } else {
            storeDetections([], orientation: overlayOrientation)
            threatAnalyzer.reset()
            publishLaneStatus(enabled: false, corridor: nil, trusted: false)
        }

        let renderedPixelBuffer = overlayRenderer.renderOverlay(
            on: rawPixelBuffer,
            detectedObjects: objectsToDraw,
            telemetry: currentTelemetry,
            orientation: overlayOrientation,
            laneOverlay: laneShape
        ) ?? rawPixelBuffer

        currentPixelBuffer = renderedPixelBuffer

        if isRecording {
            videoEncoder.encodeFrame(pixelBuffer: renderedPixelBuffer, timeStamp: timeStamp)
        }

        textureRegistry.textureFrameAvailable(textureId)
    }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        guard let pixelBuffer = currentPixelBuffer else { return nil }
        return Unmanaged.passRetained(pixelBuffer)
    }

    func dispose() {
        timestampTimer?.invalidate()
        motionManager.stopDeviceMotionUpdates()
        locationManager.stopUpdatingLocation()
        videoOutput.setSampleBufferDelegate(nil, queue: nil)
        captureSession.stopRunning()
        if textureId != -1 {
            textureRegistry.unregisterTexture(textureId)
            textureId = -1
        }
    }
}
