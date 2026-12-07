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

class CameraNativeManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, CLLocationManagerDelegate, FlutterTexture {
    private let captureSession = AVCaptureSession()
    private var videoOutput = AVCaptureVideoDataOutput()
    private var textureRegistry: FlutterTextureRegistry
    private var textureId: Int64 = -1
    
    private var currentPixelBuffer: CVPixelBuffer?
    private let visionDetector = TFLiteDetector()
    private let videoEncoder = MetalVideoEncoder()
    private let overlayRenderer = TelemetryOverlayRenderer()
    
    private var detectedObjects: [DetectedObject] = []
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
        
        // 1. Nhận diện AI
        visionDetector.onObjectsDetected = { [weak self] objects in
            guard let self = self else { return }
            self.detectedObjects = objects
            self.evaluateSafetyAlert(objects: objects)
        }
        
        // 2. Kích hoạt cảm biến Hướng, GPS & Đồng hồ
        setupSensorsAndGPS()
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
        
        currentTelemetry.appName = settings.appName
        currentTelemetry.speedUnit = settings.speedUnit
        currentTelemetry.showBoundingBox = settings.frontVehicleDetection
        currentTelemetry.showDistance = settings.distanceMeasurement
        
        // Nếu đang ở chế độ preview (chưa bấm quay) và đổi Hướng màn hình -> reset ngay để preview đồng bộ
        if !isRecording && oldOrientation != settings.screenOrientation {
            lockedRecordingOverlayOrientation = nil
        }
        
        // Nếu đổi độ phân giải và camera đã khởi tạo -> cập nhật sessionPreset tương ứng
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
        case "720p":
            fallthrough
        default:
            return captureSession.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .medium
        }
    }
    
    private func dimensionsForResolution(_ resolution: String) -> (width: Int, height: Int, bitrate: Int) {
        switch resolution {
        case "360p":
            return (360, 640, 1_200_000)
        case "480p":
            return (480, 854, 2_000_000)
        case "540p":
            return (540, 960, 2_500_000)
        case "1080p":
            return (1080, 1920, 6_000_000)
        case "1440p":
            return (1440, 2560, 10_000_000)
        case "4k":
            return (2160, 3840, 18_000_000)
        case "720p":
            fallthrough
        default:
            return (720, 1280, 3_500_000)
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
    
    private func shouldRunAIOnCurrentFrame() -> Bool {
        frameCounter += 1
        let idx = frameCounter
        switch settings.aiDetectionFrequency {
        case "very_low":
            return idx % 12 == 0
        case "low":
            return idx % 5 == 0
        case "medium":
            return idx % 2 == 0
        case "high":
            return idx % 4 != 0
        case "very_high":
            return true
        default:
            return idx % 12 == 0
        }
    }
    
    private func setupSensorsAndGPS() {
        if motionManager.isAccelerometerAvailable {
            motionManager.accelerometerUpdateInterval = 0.2
            motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let data = data, let self = self else { return }
                let x = data.acceleration.x
                let y = data.acceleration.y
                
                var newOrientation: AVCaptureVideoOrientation = self.currentDeviceOrientation
                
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
        let speedKmh = max(0.0, location.speed * 3.6)
        self.currentTelemetry.speedKmh = speedKmh
        self.currentTelemetry.latitude = location.coordinate.latitude
        self.currentTelemetry.longitude = location.coordinate.longitude
    }
    
    private func resolveLandscapeOrientation() -> AVCaptureVideoOrientation {
        switch currentDeviceOrientation {
        case .landscapeLeft, .landscapeRight:
            return currentDeviceOrientation
        default:
            return .landscapeLeft
        }
    }
    
    /// Hướng dùng để vẽ text overlay:
    /// - `portrait`: luôn dọc (text ở dưới cùng bên trái theo layout dọc).
    /// - `landscape`: ngang trái/phải theo cảm biến; khi đang ghi hình thì giữ nguyên hướng đã chốt lúc bấm quay.
    /// - `auto`: tự xoay theo thiết bị; khi bấm quay thì chốt hướng hiện tại của thiết bị cho suốt quá trình ghi hình.
    private func resolveOverlayOrientation() -> AVCaptureVideoOrientation {
        let mode = settings.screenOrientation
        if mode == "portrait" {
            return .portrait
        }
        
        if isRecording, let locked = lockedRecordingOverlayOrientation {
            return locked
        }
        
        if mode == "landscape" {
            return resolveLandscapeOrientation()
        }
        
        // "auto"
        switch currentDeviceOrientation {
        case .landscapeLeft, .landscapeRight:
            return currentDeviceOrientation
        case .portrait, .portraitUpsideDown:
            return .portrait
        @unknown default:
            return .portrait
        }
    }
    
    /// Trả về khoảng cách an toàn tối thiểu (mét) theo loại đường và vận tốc (km/h).
    /// Trả về `nil` khi không cần cảnh báo ở tốc độ/chế độ hiện tại.
    private func requiredSafeDistanceMeters(forSpeedKmh speed: Double, roadType: String) -> Double? {
        guard speed.isFinite, speed > 0 else { return nil }
        
        if roadType == "highway" {
            // Trên cao tốc: dưới 60 km/h tắt cảnh báo theo tình hình mật độ thực tế
            guard speed >= 60.0 else { return nil }
            
            if speed == 60.0 {
                return 35.0
            } else if speed <= 80.0 {
                return 55.0
            } else if speed <= 100.0 {
                return 70.0
            } else {
                // Trên 100 km/h đến 120 km/h (và hơn 120 km/h cũng lấy mốc 100m)
                return 100.0
            }
        } else {
            // Đường phố ("street"): áp dụng từ 1 km/h trở lên, bao gồm cả các dải cao tốc
#if DEBUG_ADMOB
            // TODO release thì dùng phiên bản này
            guard speed >= 1.0 else { return nil }
#else
            guard speed >= 0.0 else { return nil }
#endif
            
            if speed < 5.0 {
                return 3.0
            } else if speed < 10.0 {
                return 6.0          // 05 - 10 km/h
            } else if speed < 15.0 {
                return 8.0          // 10 - 15 km/h
            } else if speed < 20.0 {
                return 10.0         // 15 - 20 km/h
            } else if speed < 30.0 {
                return 10.0         // 20 - 30 km/h
            } else if speed < 40.0 {
                return 15.0         // 30 - 40 km/h
            } else if speed < 50.0 {
                return 20.0         // 40 - 50 km/h
            } else if speed < 60.0 {
                return 25.0         // 50 - 60 km/h
            } else if speed <= 80.0 {
                return 55.0
            } else if speed <= 100.0 {
                return 70.0
            } else {
                return 100.0
            }
        }
    }
    
    private func evaluateSafetyAlert(objects: [DetectedObject]) {
        guard settings.frontVehicleDetection else {
            self.detectedObjects = []
            return
        }

        let currentSpeedKmh = currentTelemetry.speedKmh
        let thresholdMeters = requiredSafeDistanceMeters(
            forSpeedKmh: currentSpeedKmh,
            roadType: settings.roadType
        )

        var minDangerDistanceMeters: Double?
        
        // Cập nhật trạng thái nguy hiểm (isDanger) cho từng xe để đổi màu khung viền sang Đỏ
        self.detectedObjects = objects.map { obj in
            var updated = obj
            if let threshold = thresholdMeters {
                let dist = Double(obj.distanceMeters)
                if dist < threshold {
                    updated.isDanger = true
                    if minDangerDistanceMeters == nil || dist < minDangerDistanceMeters! {
                        minDangerDistanceMeters = dist
                    }
                }
            }
            return updated
        }
        
        // Chỉ phát cảnh báo âm thanh/màn hình khi bật cảnh báo và xe đang di chuyển (> 1 km/h)
        guard settings.safetyDistanceAlert,
              thresholdMeters != nil,
              let closestDangerMeters = minDangerDistanceMeters else {
            return
        }

        let now = Date()
        guard now.timeIntervalSince(lastAlertTime) >= 2.5 else { return }
        lastAlertTime = now

        let isMetric = settings.speedUnit != "mph"
        let unitLabel = isMetric ? "m" : "ft"
        let displayDistance = isMetric ? closestDangerMeters : (closestDangerMeters * 3.28084)

        onSafetyAlert?(displayDistance, unitLabel, settings.screenAlert, settings.soundAlert)
    }
    
    func initializeCamera(completion: @escaping (Int64?) -> Void) {
        self.captureSession.beginConfiguration()
        captureSession.sessionPreset = presetForResolution(settings.resolution)
        
        guard let backCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: backCamera) else {
            print("❌ [CameraNativeManager] Không tìm thấy Camera sau")
            completion(nil)
            return
        }
        
        if captureSession.canAddInput(input) {
            captureSession.addInput(input)
        }
        
        self.videoOutput.alwaysDiscardsLateVideoFrames = true
        self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        self.videoOutput.setSampleBufferDelegate(self, queue: DispatchQueue(label: "camera.frame.queue", qos: .userInitiated))
        
        if captureSession.canAddOutput(self.videoOutput) {
            captureSession.addOutput(self.videoOutput)
        }
        
        if let connection = self.videoOutput.connection(with: .video) {
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = .portrait
            }
        }
        
        self.captureSession.commitConfiguration()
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
            self.isRecording = true
            print("🎬 [CameraNativeManager] Bắt đầu ghi hình thành công: \(filePath)")
        } else {
            lockedRecordingOverlayOrientation = nil
        }
        
        return success
    }
    
    // 🟢 2. Dừng ghi hình
    func stopRecording(completion: @escaping (Bool) -> Void) {
        self.isRecording = false
        self.lockedRecordingOverlayOrientation = nil
        
        videoEncoder.stopRecording { success in
            print(success ? "✅ [CameraNativeManager] Dừng ghi hình thành công" : "❌ [CameraNativeManager] Dừng ghi hình thất bại")
            completion(success)
        }
    }
    
    // 🟢 Callback xử lý từng Frame
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let rawPixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timeStamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        
        // 1. Xác định hướng vẽ text overlay
        let overlayOrientation = resolveOverlayOrientation()
        
        if settings.frontVehicleDetection || settings.distanceMeasurement {
            if shouldRunAIOnCurrentFrame() {
                visionDetector.processFrame(pixelBuffer: rawPixelBuffer, orientation: overlayOrientation)
            }
        } else if !detectedObjects.isEmpty {
            detectedObjects = []
        }
        
        // 2. Render Overlay bằng GPU
        let renderedPixelBuffer = overlayRenderer.renderOverlay(
            on: rawPixelBuffer,
            detectedObjects: self.detectedObjects,
            telemetry: self.currentTelemetry,
            orientation: overlayOrientation
        ) ?? rawPixelBuffer
        
        self.currentPixelBuffer = renderedPixelBuffer
        
        // 3. Ghi hình bằng GPU Metal (Nếu đang Record)
        if isRecording {
            videoEncoder.encodeFrame(pixelBuffer: renderedPixelBuffer, timeStamp: timeStamp)
        }
        
        // 4. Cập nhật Flutter Preview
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
        captureSession.stopRunning()
        if textureId != -1 {
            textureRegistry.unregisterTexture(textureId)
        }
    }
}
