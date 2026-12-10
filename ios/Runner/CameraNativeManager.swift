import Foundation
import AVFoundation
import Flutter
import CoreMotion
import CoreLocation

// resolution: "360p", "480p", "540p", "720p", "1080p", "1440p", "4k"
// speedUnit: "kmh", "mph"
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
}

private struct DangerEvaluation {
    var objects: [DetectedObject]
    var closestDangerMeters: Double?
}

class CameraNativeManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, CLLocationManagerDelegate, FlutterTexture {
    private let captureSession = AVCaptureSession()
    private var videoOutput = AVCaptureVideoDataOutput()
    private var textureRegistry: FlutterTextureRegistry
    private var textureId: Int64 = -1

    private var currentPixelBuffer: CVPixelBuffer?
    private let visionDetector = TFLiteDetector()
    private let videoEncoder = MetalVideoEncoder()
    private let overlayRenderer = TelemetryOverlayRenderer()

    // Kết quả detect (ghi từ queue của detector, đọc từ queue camera) -> bảo vệ bằng lock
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

    private var timestampTimer: Timer?
    private var isRecording = false
    private var lastAlertTime: Date = .distantPast
    private var frameCounter: Int = 0

    private lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter
    }()

    var onSafetyAlert: ((Double, String, Bool, Bool) -> Void)?

    init(textureRegistry: FlutterTextureRegistry) {
        self.textureRegistry = textureRegistry
        super.init()

        // 1. Nhận diện AI (kết quả đã được tracker làm mượt, kèm hướng đã dùng để detect)
        visionDetector.onObjectsDetected = { [weak self] objects, orientation in
            guard let self = self else { return }
            self.storeDetections(objects, orientation: orientation)
            self.evaluateSafetyAlert(objects: objects)
        }

        // 2. Kích hoạt cảm biến Hướng, GPS & Đồng hồ
        setupSensorsAndGPS()
    }

    // MARK: - Detections (thread-safe)

    private func storeDetections(_ objects: [DetectedObject], orientation: AVCaptureVideoOrientation) {
        detectionLock.lock()
        storedDetections = objects
        storedDetectionsOrientation = orientation
        detectionLock.unlock()
    }

    /// Chỉ trả kết quả nếu được detect ở đúng hướng đang vẽ (tránh vẽ lệch 1-2 frame lúc vừa xoay máy)
    private func detections(for orientation: AVCaptureVideoOrientation) -> [DetectedObject] {
        detectionLock.lock()
        defer { detectionLock.unlock() }
        return storedDetectionsOrientation == orientation ? storedDetections : []
    }

    // MARK: - Settings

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

        currentTelemetry.appName = settings.appName
        currentTelemetry.speedUnit = settings.speedUnit
        currentTelemetry.showBoundingBox = settings.frontVehicleDetection
        currentTelemetry.showDistance = settings.distanceMeasurement

        // Đang preview (chưa quay) mà đổi Hướng màn hình -> reset để preview đồng bộ ngay
        if !isRecording && oldOrientation != settings.screenOrientation {
            lockedRecordingOverlayOrientation = nil
        }

        // Đổi độ phân giải khi camera đã khởi tạo -> cập nhật sessionPreset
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

    /// Tần suất chạy AI (tỉ lệ frame): very_low ≈8%, low 20%, medium 50%, high 75%, very_high 100%.
    /// Trong số các lượt chạy, TFLiteDetector tự xen 1 lượt full-frame sau mỗi 3 lượt ROI.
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
        if motionManager.isAccelerometerAvailable {
            motionManager.accelerometerUpdateInterval = 0.2
            motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let data = data, let self = self else { return }
                let x = data.acceleration.x
                let y = data.acceleration.y

                var newOrientation = self.currentDeviceOrientation

                if abs(x) > abs(y) {
                    if x < -0.3 {
                        newOrientation = .landscapeLeft
                    } else if x > 0.3 {
                        newOrientation = .landscapeRight
                    }
                } else {
                    if y > 0.3 {
                        newOrientation = .portraitUpsideDown
                    } else if y < -0.3 {
                        newOrientation = .portrait
                    }
                }

                if newOrientation != self.currentDeviceOrientation {
                    self.currentDeviceOrientation = newOrientation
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

    private var isDeviceLandscape: Bool {
        currentDeviceOrientation == .landscapeLeft || currentDeviceOrientation == .landscapeRight
    }

    /// Hướng dùng để vẽ overlay VÀ để xoay ảnh đưa vào detector:
    /// - `portrait`: luôn dọc.
    /// - `landscape`: ngang trái/phải theo cảm biến (mặc định ngang trái nếu máy đang dọc).
    /// - `auto`: theo cảm biến (dọc / ngang trái / ngang phải).
    /// Khi đang ghi hình, hướng được chốt lúc bấm quay (trừ chế độ `portrait`).
    private func resolveOverlayOrientation() -> AVCaptureVideoOrientation {
        let mode = settings.screenOrientation
        if mode == "portrait" { return .portrait }

        if isRecording, let locked = lockedRecordingOverlayOrientation {
            return locked
        }

        if isDeviceLandscape { return currentDeviceOrientation }
        return mode == "landscape" ? .landscapeLeft : .portrait
    }

    /// Khoảng cách an toàn tối thiểu (mét) theo loại đường và vận tốc (km/h).
    /// Trả về `nil` khi không cần cảnh báo ở tốc độ/chế độ hiện tại.
    private func requiredSafeDistanceMeters(forSpeedKmh speed: Double, roadType: String) -> Double? {
        guard speed.isFinite, speed > 0 else { return nil }

#if DEBUG_ADMOB
        let minSpeed = 1.0
#else
        let minSpeed = 0.0
#endif
        guard speed >= minSpeed else { return nil }

        if roadType == "highway" {
            // Cao tốc: dưới 60 km/h tắt cảnh báo
            guard speed >= 60.0 else { return nil }
            if speed == 60.0 { return 35.0 }
        } else {
            // Đường phố: các mốc dưới 60 km/h
            let streetTiers: [(below: Double, meters: Double)] = [
                (5, 3), (10, 6), (15, 8), (30, 10), (40, 15), (50, 20), (60, 25)
            ]
            if let tier = streetTiers.first(where: { speed < $0.below }) {
                return tier.meters
            }
        }

        // Chung cho cả hai loại đường từ 60 km/h trở lên
        if speed <= 80.0 { return 55.0 }
        if speed <= 100.0 { return 70.0 }
        return 100.0
    }

    /// Đánh dấu xe nguy hiểm theo TỐC ĐỘ HIỆN TẠI (gọi mỗi frame khi vẽ để màu đổi ngay khi tốc độ đổi)
    private func evaluateDanger(_ objects: [DetectedObject]) -> DangerEvaluation {
        guard let threshold = requiredSafeDistanceMeters(
            forSpeedKmh: currentTelemetry.speedKmh,
            roadType: settings.roadType
        ) else {
            return DangerEvaluation(objects: objects, closestDangerMeters: nil)
        }

        var closest: Double?
        let marked = objects.map { obj -> DetectedObject in
            var o = obj
            let dist = Double(obj.distanceMeters)
            if dist < threshold {
                o.isDanger = true
                closest = min(closest ?? dist, dist)
            }
            return o
        }
        return DangerEvaluation(objects: marked, closestDangerMeters: closest)
    }

    private func evaluateSafetyAlert(objects: [DetectedObject]) {
        guard settings.safetyDistanceAlert,
              settings.frontVehicleDetection || settings.distanceMeasurement,
              let closestDangerMeters = evaluateDanger(objects).closestDangerMeters else {
            return
        }

        let now = Date()
        guard now.timeIntervalSince(lastAlertTime) >= 2.5 else { return }
        lastAlertTime = now

        let isMetric = settings.speedUnit != "mph"
        let displayDistance = isMetric ? closestDangerMeters : (closestDangerMeters * 3.28084)

        onSafetyAlert?(displayDistance, isMetric ? "m" : "ft", settings.screenAlert, settings.soundAlert)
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

    // 🟢 1. Bắt đầu ghi hình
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

    // 🟢 2. Dừng ghi hình
    func stopRecording(completion: @escaping (Bool) -> Void) {
        isRecording = false
        lockedRecordingOverlayOrientation = nil

        videoEncoder.stopRecording { success in
            print(success ? "✅ [CameraNativeManager] Dừng ghi hình thành công" : "❌ [CameraNativeManager] Dừng ghi hình thất bại")
            completion(success)
        }
    }

    // 🟢 Callback xử lý từng Frame
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let rawPixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timeStamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        // 1. Hướng dùng chung cho: xoay ảnh vào detector, ánh xạ box, vẽ text overlay
        let overlayOrientation = resolveOverlayOrientation()

        // 2. AI: chạy theo tần suất cài đặt; vẽ kết quả mới nhất (cùng hướng) với màu theo tốc độ hiện tại
        var objectsToDraw: [DetectedObject] = []
        if settings.frontVehicleDetection || settings.distanceMeasurement {
            if shouldRunAIOnCurrentFrame() {
                visionDetector.processFrame(pixelBuffer: rawPixelBuffer, orientation: overlayOrientation)
            }
            objectsToDraw = evaluateDanger(detections(for: overlayOrientation)).objects
        } else {
            storeDetections([], orientation: overlayOrientation)
        }

        // 3. Render Overlay bằng GPU
        let renderedPixelBuffer = overlayRenderer.renderOverlay(
            on: rawPixelBuffer,
            detectedObjects: objectsToDraw,
            telemetry: currentTelemetry,
            orientation: overlayOrientation
        ) ?? rawPixelBuffer

        currentPixelBuffer = renderedPixelBuffer

        // 4. Ghi hình (nếu đang Record)
        if isRecording {
            videoEncoder.encodeFrame(pixelBuffer: renderedPixelBuffer, timeStamp: timeStamp)
        }

        // 5. Cập nhật Flutter Preview
        textureRegistry.textureFrameAvailable(textureId)
    }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        guard let pixelBuffer = currentPixelBuffer else { return nil }
        return Unmanaged.passRetained(pixelBuffer)
    }

    func dispose() {
        timestampTimer?.invalidate()
        motionManager.stopAccelerometerUpdates()
        locationManager.stopUpdatingLocation()
        videoOutput.setSampleBufferDelegate(nil, queue: nil)
        captureSession.stopRunning()
        if textureId != -1 {
            textureRegistry.unregisterTexture(textureId)
            textureId = -1
        }
    }
}
