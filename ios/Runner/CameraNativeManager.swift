// File: ios/Runner/CameraNativeManager.swift
import Foundation
import AVFoundation
import Flutter
import CoreMotion
import CoreLocation
import QuartzCore
import UIKit

// Khoá nhận từ Dart (xem ControllerNativeCamera._buildSettingsPayload):
//   resolution: "360p" | "480p" | "540p" | "720p" | "1080p" | "1440p" | "4k"
//   orientation: "portrait" | "landscape" | "auto"
//   speedUnit: "kmh" | "mph"          roadType: "street" | "highway"
//   aiDetectCar / aiDetectLane: "turnOff" | "veryLow" | "low" | "medium" | "high" | "veryHigh"  (tần suất lấy mẫu)
//   boundingLabel: "turnOff" | "distance" | "stopTime" | "showBoth"
//   soundDistanceAlert, showCarBounding, showLaneBounding: Bool
// Tuỳ chọn (Dart điều phối tải / thử nghiệm; null hoặc thiếu = dùng mặc định):
//   performanceMode: "powerSaving" | "normal" (mặc định) | "performance". Chọn điểm trong vùng % frame của mỗi mức
//       (veryLow 5-23, low 23-41, medium 41-59, high 59-77, veryHigh 77-95) và cách hạ tải. Xem LoadPolicy.percent:
//       powerSaving: điểm DƯỚI 5/23/41/59/77. Máy nóng / xe đứng yên: cả 2 model hạ một mức. Làn ổn định lâu / ít xe: model đó thưa hơn 1.5-2 lần
//       normal: điểm GIỮA 14/32/50/68/86. Máy nóng / xe đứng yên / làn ổn định / ít xe: hạ về điểm dưới của chính mức đó
//       performance: điểm TRÊN 23/41/59/77/95, không hạ tải
//       Ngoài ra performanceMode chọn fps camera + bitrate ghi (VideoPolicy): powerSaving 24 fps / bitrate x0.8, normal 30 / x0.9, performance 30 / x1.0
//       (fps áp ngay; bitrate áp ở lần bắt đầu ghi kế tiếp)
//   laneRunPattern: chuỗi "cv:model" ghi đè mẫu xen kẽ của mức (SamplingLevel.laneRunPattern). 0:1 = chỉ model, 1:0 = chỉ CV,
//       5:5 = 5 frame CV rồi 5 frame model, 1:9, 8:4 ... (tổng số frame làn vẫn theo aiDetectLane + performanceMode)
//   measureCompute: true = đo lại nhân CoreML tốt nhất cho model làn ngay (ComputeAutoTuner; gửi true MỘT lần khi người dùng bấm nút đo,
//       muốn đo lần nữa phải gửi false / null rồi true). false = không tự đo. Không gửi: tự đo lần đầu / sau khi iOS nâng cấp.
//   detectScheduleMode: "staggered" (mặc định, xen kẽ lệch pha) | "synchronized" (chạy chung frame) | "natural" (không điều phối).
//       Chỉ có tác dụng khi cả nhận diện xe và làn đều bật.

enum BoundingLabelMode: String {
    case turnOff, distance, stopTime, showBoth

    init(dartKey: String?) {
        self = BoundingLabelMode(rawValue: dartKey ?? "") ?? .distance
    }

    var showsDistance: Bool { self == .distance || self == .showBoth }
    var showsStopTime: Bool { self == .stopTime || self == .showBoth }
}

struct DashcamRuntimeSettings {
    var resolution: String = "720p"
    var orientation: String = "auto"
    var appName: String = "Dashcam"
    var speedUnit: String = "kmh"
    var roadType: String = "street"
    var soundDistanceAlert: Bool = true
    var aiDetectCar: SamplingLevel = .veryLow
    var showCarBounding: Bool = true
    var boundingLabel: BoundingLabelMode = .distance
    var aiDetectLane: SamplingLevel = .veryLow
    var showLaneBounding: Bool = true
    var laneRunPattern: String? = nil
    var performanceMode: String? = nil
    var detectScheduleMode: String? = nil
    var measureCompute: Bool? = nil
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
    private let powerGovernor = PowerGovernor()
    private let detectMng = DetectMng()
    private var soloCarSampler = FractionSampler()     // Khi chỉ một trong hai nhận diện bật: không dùng DetectMng
    private var soloLaneSampler = FractionSampler()
    private var detectMngWasUsed = false
    private var performanceMode: PerformanceMode = .normal
    private var captureDevice: AVCaptureDevice?          // Camera sau đang dùng (đặt fps)
    private var appliedFps: Double = 0                   // fps đã đặt cho camera (0 = chưa đặt / cần đặt lại sau khi đổi preset)
    private var statusLogTimer: DispatchSourceTimer?
    private var currentLanePercent: Double = 0                       // % frame làn của frame đang xử lý (do scheduleDetection tính)
    private var lastTrafficTime: CFTimeInterval = CACurrentMediaTime()   // Lần cuối thấy nhiều xe hơn LoadPolicy.fewCarsMaxCount (bảo vệ bằng detectionLock)
    private var cameraElevationRad: Double = 0       // Góc ngẩng trục camera so với phương ngang (dương = ngẩng lên)
    private var hasGravity = false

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
    private var cachedLaneShape: LaneOverlayShape?
    private var cachedLaneShapeVersion = -1
    private var lastLaneShapeTime: CFTimeInterval = 0

    private lazy var dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.timeZone = TimeZone.autoupdatingCurrent
        formatter.dateStyle = .short
        formatter.timeStyle = .medium
        return formatter
    }()

    /// Chỉ gửi khi: soundDistanceAlert bật VÀ nhận diện xe + làn đều không "turnOff" VÀ có xe CÙNG LÀN vi phạm.
    /// Payload: distance, unit ("m"|"ft"), reason ("distance"|"ttc"), laneConfidence (Int). Dart phát tiếng píp píp.
    /// (soundAlert luôn true. Khung / khoảng cách đỏ khi vi phạm do native tự vẽ, không có cờ gửi lên Dart)
    var onSafetyAlert: (([String: Any]) -> Void)?
    /// Payload: enabled, trusted, confidence, minConfidence, source
    var onLaneStatus: (([String: Any]) -> Void)?

    init(textureRegistry: FlutterTextureRegistry) {
        self.textureRegistry = textureRegistry
        super.init()

        visionDetector.onObjectsDetected = { [weak self] objects, orientation in
            self?.storeDetections(objects, orientation: orientation)
        }

        // Nhân CoreML cho model làn: dùng kết quả đã lưu (nếu iOS không đổi), nếu không thì ComputeAutoTuner sẽ đo khi cần
        ComputeAutoTuner.bootstrap()
        ComputeAutoTuner.onChoiceChanged = { [weak self] in self?.laneEstimator.reloadModel() }

        setupSensorsAndGPS()
        refreshDerivedSettings()
        startStatusLog()
    }

    // MARK: - Điều kiện đo nhân CoreML

    /// Báo ComputeAutoTuner điều kiện hiện tại (đang ghi hình + tần suất lấy mẫu + độ phân giải): đổi giữa lúc đo thì đo lại từ đầu
    private func publishTuneConditions() {
        let s = settings
        let sampling = [s.aiDetectCar.rawValue, s.aiDetectLane.rawValue, s.performanceMode ?? "", s.laneRunPattern ?? "",
                        s.detectScheduleMode ?? "", s.resolution].joined(separator: "|")
        ComputeAutoTuner.updateConditions(recording: isRecording, sampling: sampling)
    }

    // MARK: - fps camera + log nhiệt

    /// Đặt fps camera theo chế độ hiệu suất (VideoPolicy). Kẹp vào khoảng fps định dạng camera hỗ trợ. Gọi lại sau khi đổi preset.
    private func applyFrameRate() {
        guard let device = captureDevice else { return }
        let target = performanceMode.videoFps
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
            zLog("[Video] fps camera = \(fps) (chế độ \(performanceMode.rawValue))")
        } catch {
            zLog("⚠️ [Video] Không đặt được fps \(fps): \(error)")
        }
    }

    /// Mỗi 5 giây in 1 dòng: nhiệt, Low Power Mode, pin, fps, chế độ, đang ghi hay không (để so sánh các bài thử dài). Chỉ khi LaneTuning.debugLog.
    private func startStatusLog() {
        guard LaneTuning.statsLog else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            let thermal: String
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: thermal = "nominal"
            case .fair: thermal = "fair"
            case .serious: thermal = "serious"
            case .critical: thermal = "critical"
            @unknown default: thermal = "?"
            }
            let level = UIDevice.current.batteryLevel
            let battery = level < 0 ? "?" : String(format: "%.0f%%", level * 100)
            let charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
            zLog("[Thermal] state=\(thermal) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled) battery=\(battery)\(charging ? "(sạc)" : "") fps=\(self.appliedFps) mode=\(self.performanceMode.rawValue) recording=\(self.isRecording)")
        }
        timer.resume()
        statusLogTimer = timer
    }

    // MARK: - Detections (thread-safe)

    private func storeDetections(_ objects: [DetectedObject], orientation: AVCaptureVideoOrientation) {
        detectionLock.lock()
        storedDetections = objects
        storedDetectionsOrientation = orientation
        if objects.count > LoadPolicy.fewCarsMaxCount { lastTrafficTime = CACurrentMediaTime() }
        detectionLock.unlock()
    }

    private func detections(for orientation: AVCaptureVideoOrientation) -> [DetectedObject] {
        detectionLock.lock()
        defer { detectionLock.unlock() }
        return storedDetectionsOrientation == orientation ? storedDetections : []
    }

    // MARK: - Settings

    /// Độ tin cậy tối thiểu để dùng làn (vẽ + xét cùng làn + cảnh báo). Thấp hơn: coi như chưa biết làn -> không cảnh báo.
    private let laneTrustMinConfidence = 50

    /// Thời gian ước lượng dừng sau khi đạp phanh = v / a, a = 7 m/s² (đường khô, ~0.7g). Ước lượng, chỉnh theo ý.
    private let brakingDecelMps2 = 7.0

    // QUY TẮC CHẠY MODEL (tầng Dart có thể gửi mức lấy mẫu bật nhưng không có chức năng nào dùng kết quả: native khi đó KHÔNG chạy model):
    //   Cảnh báo khoảng cách an toàn (soundDistanceAlert) chỉ có hiệu lực khi aiDetectCar VÀ aiDetectLane đều khác "turnOff".
    //   Model xe chạy khi aiDetectCar bật VÀ (hiện khung xe | hiện nhãn | cảnh báo).
    //   Model làn chạy khi aiDetectLane bật VÀ (hiện làn | cảnh báo) [+ khi có xe hiển thị, nếu LaneTuning.laneAssistsCarClassification].
    //   Khung đỏ / khoảng cách đỏ khi vi phạm (trước đây "screenAlert") và tiếng píp đều thuộc về Cảnh báo: chỉ có khi cảnh báo hiệu lực.

    private var isCarSamplingOn: Bool { settings.aiDetectCar != .turnOff }
    private var isLaneSamplingOn: Bool { settings.aiDetectLane != .turnOff }

    /// Cảnh báo khoảng cách an toàn có hiệu lực: người dùng bật VÀ cả nhận diện xe lẫn làn không "turnOff" (cần xe + làn để biết xe CÙNG LÀN)
    private var isSafetyAlertOn: Bool { settings.soundDistanceAlert && isCarSamplingOn && isLaneSamplingOn }

    /// Chạy model xe chỉ khi có thứ dùng đến kết quả (khung, nhãn hoặc cảnh báo) -> tiết kiệm pin
    private var needsCarDetection: Bool {
        isCarSamplingOn && (settings.showCarBounding || settings.boundingLabel != .turnOff || isSafetyAlertOn)
    }

    /// Chạy model làn chỉ khi có thứ dùng đến kết quả: vẽ làn hoặc cảnh báo (tuỳ chọn: phân loại xe hiển thị, mặc định tắt)
    private var needsLaneDetection: Bool {
        isLaneSamplingOn && (settings.showLaneBounding || isSafetyAlertOn
                             || (LaneTuning.laneAssistsCarClassification && needsCarDetection))
    }

    private func refreshDerivedSettings() {
        // Có nhận diện làn: cổng thô rộng để thấy cả xe làn bên cạnh. Không: chỉ xét quanh trục đường.
        visionDetector.corridorGateHalfWidthMeters = needsLaneDetection ? 6.5 : 3.0
        // `.turnOff` reset trạng thái và giải phóng model CoreML; mức khác nạp trước model
        laneEstimator.frequency = needsLaneDetection ? settings.aiDetectLane : .turnOff
        laneEstimator.patternOverride = LaneRunPattern(string: settings.laneRunPattern)
        detectMng.mode = DetectMng.Mode(dartKey: settings.detectScheduleMode)
        performanceMode = PerformanceMode(dartKey: settings.performanceMode)
        applyFrameRate()
        publishTuneConditions()
        if needsLaneDetection || ComputeAutoTuner.isForced { ComputeAutoTuner.startIfNeeded() }      // Đo nhân CoreML khi dùng model làn (hoặc Dart yêu cầu)
        if !needsLaneDetection { cachedLaneShape = nil }
        if !needsCarDetection { threatAnalyzer.reset() }
    }

    func applySettings(_ args: [String: Any]?) {
        guard let args = args else { return }

        let oldResolution = settings.resolution
        let oldOrientation = settings.orientation

        if let v = args["resolution"] as? String { settings.resolution = v.lowercased() }
        if let v = args["orientation"] as? String { settings.orientation = v.lowercased() }
        if let v = args["appName"] as? String, !v.isEmpty { settings.appName = v }
        if let v = args["speedUnit"] as? String { settings.speedUnit = v.lowercased() }
        if let v = args["roadType"] as? String { settings.roadType = v.lowercased() }
        if let v = args["soundDistanceAlert"] as? Bool { settings.soundDistanceAlert = v }
        if let v = args["aiDetectCar"] as? String { settings.aiDetectCar = SamplingLevel(dartKey: v) }
        if let v = args["showCarBounding"] as? Bool { settings.showCarBounding = v }
        if let v = args["boundingLabel"] as? String { settings.boundingLabel = BoundingLabelMode(dartKey: v) }
        if let v = args["aiDetectLane"] as? String { settings.aiDetectLane = SamplingLevel(dartKey: v) }
        if let v = args["showLaneBounding"] as? Bool { settings.showLaneBounding = v }
        if args.keys.contains("performanceMode") { settings.performanceMode = args["performanceMode"] as? String }
        if args.keys.contains("measureCompute") {
            let previous = settings.measureCompute
            settings.measureCompute = args["measureCompute"] as? Bool
            ComputeAutoTuner.applyDartRequest(settings.measureCompute, previous: previous)
        }
        if args.keys.contains("laneRunPattern") { settings.laneRunPattern = args["laneRunPattern"] as? String }
        if args.keys.contains("detectScheduleMode") { settings.detectScheduleMode = args["detectScheduleMode"] as? String }

        currentTelemetry.appName = settings.appName
        currentTelemetry.speedUnit = settings.speedUnit
        currentTelemetry.showBoundingBox = settings.showCarBounding
        currentTelemetry.showDistance = settings.boundingLabel.showsDistance
        currentTelemetry.showStopTime = settings.boundingLabel.showsStopTime

        refreshDerivedSettings()

        if !isRecording && oldOrientation != settings.orientation {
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
            self.appliedFps = 0          // Đổi preset đặt lại fps của camera: đặt lại theo chế độ hiệu suất
            self.applyFrameRate()
        }
    }

    /// Ít xe: không có (quá fewCarsMaxCount) xe nào trong LoadPolicy.fewCarsSeconds gần nhất
    private func hasFewCars(now: CFTimeInterval) -> Bool {
        detectionLock.lock()
        defer { detectionLock.unlock() }
        return now - lastTrafficTime >= LoadPolicy.fewCarsSeconds
    }

    /// Quyết định frame này chạy xe / làn. Cả hai bật: DetectMng (mode .natural = không can thiệp).
    /// Một trong hai (hoặc cả hai) tắt: KHÔNG gọi DetectMng, tác vụ còn bật tự lấy mẫu theo tỉ lệ của nó.
    private func scheduleDetection(carOn: Bool, laneOn: Bool, egoSpeedMps: Double, now: CFTimeInterval) -> DetectMng.Plan {
        // % frame của mỗi model theo chế độ hiệu suất (LoadPolicy.percent): hot / stationary áp cho cả hai model,
        // sparse riêng từng model (xe: ít xe; làn: làn ổn định lâu)
        var carPct = 0.0
        var lanePct = 0.0
        if carOn || laneOn {
            let hot = performanceMode == .performance ? false : powerGovernor.isHot(now: now)
            let stationary = egoSpeedMps < LoadPolicy.stationarySpeedMps
            if carOn {
                carPct = LoadPolicy.percent(level: settings.aiDetectCar, mode: performanceMode, hot: hot,
                                            stationary: stationary, sparse: hasFewCars(now: now))
            }
            if laneOn {
                lanePct = LoadPolicy.percent(level: settings.aiDetectLane, mode: performanceMode, hot: hot,
                                             stationary: stationary, sparse: laneEstimator.isStable(now: now))
            }
        }
        currentLanePercent = lanePct

        if carOn && laneOn {
            detectMngWasUsed = true
            return detectMng.plan(
                carRate: carPct / 100,
                laneRate: lanePct / 100,
                carBusy: visionDetector.isBusy,
                laneBusy: laneEstimator.isBusy,
                now: now
            )
        }

        if detectMngWasUsed {              // Vừa chuyển từ hai tác vụ sang một: xoá pha / tín dụng cũ
            detectMngWasUsed = false
            detectMng.reset()
        }
        var p = DetectMng.Plan()
        if carOn { p.runCar = soloCarSampler.next(percent: carPct) }
        if laneOn { p.runLane = soloLaneSampler.next(percent: lanePct) }
        return p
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

                    // Góc ngẩng của trục camera (trục sau = -z thiết bị): sin(elev) = gz. Dùng để suy ra đường chân trời.
                    let elev = asin(max(-1.0, min(1.0, g.z / gn)))
                    self.cameraElevationRad = self.hasGravity ? self.cameraElevationRad + (elev - self.cameraElevationRad) * 0.3 : elev
                    self.hasGravity = true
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
        let mode = settings.orientation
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

    // MARK: - Cảnh báo & trạng thái làn (gửi sang Dart; Dart phát âm thanh)

    private func emitAlertIfNeeded(_ alert: ThreatAlert?, laneConfidence: Int) {
        guard let alert = alert else { return }

        let now = Date()
        guard now.timeIntervalSince(lastAlertTime) >= 2.5 else { return }
        lastAlertTime = now

        let isMetric = settings.speedUnit != "mph"
        let displayDistance = isMetric ? alert.distanceMeters : alert.distanceMeters * 3.28084

        onSafetyAlert?([
            "distance": displayDistance,
            "unit": isMetric ? "m" : "ft",
            "reason": alert.reason,
            "laneConfidence": laneConfidence,
            "soundAlert": true
        ])
    }

    private func publishLaneStatus(enabled: Bool, corridor: LaneCorridor?, trusted: Bool) {
        let now = CACurrentMediaTime()
        let confidence = corridor?.confidence ?? 0

        guard enabled else {
            if lastLaneStatus != nil {
                lastLaneStatus = nil
                onLaneStatus?(["enabled": false, "trusted": false, "confidence": 0,
                               "minConfidence": 0, "source": "none",
                               "frequency": settings.aiDetectLane.rawValue, "modelActive": false])
            }
            return
        }

        if let last = lastLaneStatus {
            let changed = last.trusted != trusted || abs(last.confidence - confidence) >= 10
            guard now - last.time >= 1.0, changed || now - last.time >= 5.0 else { return }
        }

        lastLaneStatus = (trusted, confidence, now)
        let calib = laneEstimator.calibrationStatus
        onLaneStatus?([
            "enabled": true,
            "trusted": trusted,
            "confidence": confidence,
            "minConfidence": laneTrustMinConfidence,
            "source": corridor?.source.rawValue ?? "none",
            "frequency": settings.aiDetectLane.rawValue,
            "modelActive": laneEstimator.isModelActive,
            "runPattern": (LaneRunPattern(string: settings.laneRunPattern) ?? settings.aiDetectLane.laneRunPattern).description,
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

    // MARK: - Camera

    func initializeCamera(completion: @escaping (Int64?) -> Void) {
        captureSession.beginConfiguration()
        captureSession.sessionPreset = presetForResolution(settings.resolution)

        guard let backCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: backCamera) else {
            captureSession.commitConfiguration()
            zLog("❌ [CameraNativeManager] Không tìm thấy Camera sau")
            completion(nil)
            return
        }

        if captureSession.canAddInput(input) {
            captureSession.addInput(input)
        }
        captureDevice = backCamera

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
        applyFrameRate()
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
            bitrate: Int(Double(dims.bitrate) * performanceMode.videoBitrateScale),   // Hệ số theo chế độ hiệu suất (VideoPolicy)
            frameRate: performanceMode.videoFps
        )

        if success {
            isRecording = true
            publishTuneConditions()                                   // Đang đo nhân CoreML: bỏ dữ liệu, đo lại khi đang ghi hình (bộ đo nhanh)
            if needsLaneDetection || ComputeAutoTuner.isForced { ComputeAutoTuner.startIfNeeded() }
            zLog("🎬 [CameraNativeManager] Bắt đầu ghi hình thành công: \(filePath)")
        } else {
            lockedRecordingOverlayOrientation = nil
        }

        return success
    }

    func stopRecording(completion: @escaping (Bool) -> Void) {
        isRecording = false
        lockedRecordingOverlayOrientation = nil
        publishTuneConditions()

        videoEncoder.stopRecording { success in
            zLog(success ? "✅ [CameraNativeManager] Dừng ghi hình thành công" : "❌ [CameraNativeManager] Dừng ghi hình thất bại")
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

        let laneOn = needsLaneDetection
        let carOn = needsCarDetection

        var objectsToDraw: [DetectedObject] = []
        var laneShape: LaneOverlayShape?
        var corridor: LaneCorridor?

        // 0. Điều phối: frame này chạy nhận diện xe, làn, cả hai, hay không cái nào (xen kẽ, lệch pha)
        let schedule = scheduleDetection(carOn: carOn, laneOn: laneOn, egoSpeedMps: egoSpeedMps, now: now)
        LiveLoadMeter.noteFrame(runCar: carOn && schedule.runCar)      // Chỉ ghi khi ComputeAutoTuner đang đo

        // 1. Làn đường lai (model CoreML + CV + quỹ đạo)
        if laneOn && schedule.runLane {
            laneEstimator.process(
                pixelBuffer: rawPixelBuffer,
                orientation: overlayOrientation,
                egoSpeedMps: egoSpeedMps,
                curvature: currentCurvature(speedMps: egoSpeedMps),
                cameraElevationRad: hasGravity ? cameraElevationRad : nil,
                samplingPercent: currentLanePercent
            )
        }
        if laneOn {
            corridor = laneEstimator.latestCorridor(for: overlayOrientation)
        }
        let laneTrusted = laneOn && (corridor?.confidence ?? 0) >= laneTrustMinConfidence

        // 2. Xe: detect theo aiDetectCar, rồi phân loại + quyết định vẽ / đỏ / cảnh báo
        if carOn {
            if schedule.runCar {
                visionDetector.processFrame(pixelBuffer: rawPixelBuffer, orientation: overlayOrientation)
            }

            let result = threatAnalyzer.analyze(
                tracks: detections(for: overlayOrientation),
                corridor: corridor,
                settings: ThreatSettings(
                    safetyAlertEnabled: isSafetyAlertOn,
                    laneDetectionEnabled: laneOn,
                    minLaneConfidence: laneTrustMinConfidence
                ),
                egoSpeedMps: egoSpeedMps,
                thresholdMeters: requiredSafeDistanceMeters(forSpeedKmh: currentTelemetry.speedKmh, roadType: settings.roadType),
                now: now
            )
            objectsToDraw = result.visibleObjects

            // Cảnh báo (píp + khung đỏ) chỉ có khi isSafetyAlertOn: cần cài đặt bật + cả hai model xe, làn không "turnOff"
            if isSafetyAlertOn {
                emitAlertIfNeeded(result.alert, laneConfidence: corridor?.confidence ?? 0)
            }
        } else {
            storeDetections([], orientation: overlayOrientation)
            threatAnalyzer.reset()
        }

        publishLaneStatus(enabled: laneOn, corridor: corridor, trusted: laneTrusted)

        // 3. Đa giác làn: dựng lại theo tần suất vẽ; giữa hai lần dùng lại hình cũ (renderer cache theo version)
        if settings.showLaneBounding, laneTrusted, let c = corridor {
            let interval = 1.0 / max(0.5, laneEstimator.overlayRefreshHz)
            if cachedLaneShape == nil || (c.version != cachedLaneShapeVersion && now - lastLaneShapeTime >= interval) {
                cachedLaneShape = c.overlayShape()
                cachedLaneShapeVersion = c.version
                lastLaneShapeTime = now
            }
            laneShape = cachedLaneShape
        } else {
            cachedLaneShape = nil
        }

        // 4. Thời gian dừng ước lượng (nhãn phía trên khung xe)
        currentTelemetry.stopTimeSeconds = egoSpeedMps >= 1.5 ? egoSpeedMps / brakingDecelMps2 : nil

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
