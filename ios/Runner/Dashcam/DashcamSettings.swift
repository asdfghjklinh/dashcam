// File: Runner/Dashcam/DashcamSettings.swift
import Foundation
import QuartzCore

// Khoá nhận từ Dart (xem ControllerNativeCamera._buildSettingsPayload):
//   resolution: "360p" | "480p" | "540p" | "720p" | "1080p" | "1440p" | "4k"
//   orientation: "portrait" | "landscape" | "auto"
//      Native quyết định hướng cho CẢ text overlay và UI Dart (xem OrientationController). Khi đang quay thì khoá.
//   speedUnit: "kmh" | "mph"          roadType: "street" | "highway"
//   aiDetectCar / aiDetectLane: "turnOff" | "veryLow" | "low" | "medium" | "high" | "veryHigh"  (tần suất lấy mẫu)
//   boundingLabel: "turnOff" | "distance" | "stopTime" | "showBoth"
//   speedAlert: Bool bật Cảnh báo tốc độ;  speedMax / speedMin: số (cùng đơn vị speedUnit đang chọn; 0 hoặc thiếu = không báo chiều đó)
//       -> native gửi event onSpeedAlert (xem SpeedAlertMonitor)
//   soundDistanceAlert, showCarBounding, showLaneBounding, recordAudio: Bool;   isFontSize: "small" | "medium" | "large" (hoặc 0|1|2)
// Tuỳ chọn (Dart điều phối tải / thử nghiệm; null hoặc thiếu = dùng mặc định):
//   performanceMode: "powerSaving" | "normal" (mặc định) | "performance". Chọn điểm trong vùng % frame của mỗi mức
//       (veryLow 5-23, low 23-41, medium 41-59, high 59-77, veryHigh 77-95) và cách hạ tải. Xem LoadPolicy.percent:
//       powerSaving: điểm DƯỚI 5/23/41/59/77. Máy nóng / xe đứng yên: cả 2 model hạ một mức. Làn ổn định lâu / ít xe: model đó thưa hơn 1.5-2 lần
//       normal: điểm GIỮA 14/32/50/68/86. Máy nóng / xe đứng yên / làn ổn định / ít xe: hạ về điểm dưới của chính mức đó
//       performance: điểm TRÊN 23/41/59/77/95, không hạ tải
//       Ngoài ra performanceMode chọn fps camera + bitrate ghi (VideoPolicy): powerSaving 24 fps / bitrate x0.8, normal 30 / x0.9, performance 30 / x1.0
//       (fps áp ngay; bitrate áp ở lần bắt đầu ghi kế tiếp)
//   laneRunPattern: chuỗi "cv:model" ghi đè mẫu xen kẽ của mức (LaneRunPattern). 0:1 = chỉ model, 1:0 = chỉ CV,
//       5:5 = 5 frame CV rồi 5 frame model, 1:9, 8:4 ... (tổng số frame làn vẫn theo aiDetectLane + performanceMode)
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

enum RoadType: String {
    case street, highway

    init(dartKey: String?) {
        self = RoadType(rawValue: (dartKey ?? "").lowercased()) ?? .street
    }
}

/// Toàn bộ cài đặt nhận từ Dart (một nguồn sự thật). Giá trị đã được chuyển sang kiểu mạnh; thiếu / sai = mặc định.
struct DashcamRuntimeSettings {
    var resolution: Resolution = .p720
    var recordAudio = true
    var orientation: OrientationMode = .auto
    var appName = "aDashcam"
    var isMetric = true                 // speedUnit "mph" -> false
    var roadType: RoadType = .street
    var soundDistanceAlert = true
    var aiDetectCar: SamplingLevel = .veryLow
    var showCarBounding = true
    var boundingLabel: BoundingLabelMode = .distance
    var aiDetectLane: SamplingLevel = .veryLow
    var showLaneBounding = true
    var fontLevel: OverlayFontLevel = .medium
    var speedAlertEnabled = false
    var speedMax = 0.0                  // Theo đơn vị đang chọn (km/h hoặc mph); 0 = không báo
    var speedMin = 0.0
    var speedAlertSmart = true          // true: lọc chống spam; false: vi phạm là báo ngay (vẫn không báo khi chưa từng đạt tốc độ tối thiểu)

    // Tuỳ chọn điều phối tải / thử nghiệm
    var performanceMode: PerformanceMode = .normal
    var laneRunPattern: LaneRunPattern?
    var detectScheduleMode: DetectMng.Mode = .staggered

    /// Cập nhật từ payload Dart: chỉ các khoá có mặt (khoá tuỳ chọn có mặt với giá trị null = về mặc định)
    mutating func apply(_ args: [String: Any]) {
        if let v = args["resolution"] as? String { resolution = Resolution(dartKey: v) }
        if let v = args["recordAudio"] as? Bool { recordAudio = v }
        if let v = args["orientation"] as? String { orientation = OrientationMode(dartKey: v) }
        if let v = args["appName"] as? String, !v.isEmpty { appName = v }
        if let v = args["speedUnit"] as? String { isMetric = v.lowercased() != "mph" }
        if let v = args["roadType"] as? String { roadType = RoadType(dartKey: v) }
        if let v = args["soundDistanceAlert"] as? Bool { soundDistanceAlert = v }
        if let v = args["aiDetectCar"] as? String { aiDetectCar = SamplingLevel(dartKey: v) }
        if let v = args["showCarBounding"] as? Bool { showCarBounding = v }
        if let v = args["boundingLabel"] as? String { boundingLabel = BoundingLabelMode(dartKey: v) }
        if let v = args["aiDetectLane"] as? String { aiDetectLane = SamplingLevel(dartKey: v) }
        if let v = args["showLaneBounding"] as? Bool { showLaneBounding = v }
        if args.keys.contains("isFontSize") { fontLevel = OverlayFontLevel(dartValue: args["isFontSize"]) }
        if let v = args["speedAlert"] as? Bool { speedAlertEnabled = v }
        if let v = args["speedAlertSmart"] as? Bool { speedAlertSmart = v }
        if args.keys.contains("speedMax") { speedMax = max(0, (args["speedMax"] as? NSNumber)?.doubleValue ?? 0) }
        if args.keys.contains("speedMin") { speedMin = max(0, (args["speedMin"] as? NSNumber)?.doubleValue ?? 0) }

        if args.keys.contains("performanceMode") { performanceMode = PerformanceMode(dartKey: args["performanceMode"] as? String) }
        if args.keys.contains("laneRunPattern") { laneRunPattern = LaneRunPattern(string: args["laneRunPattern"] as? String) }
        if args.keys.contains("detectScheduleMode") { detectScheduleMode = DetectMng.Mode(dartKey: args["detectScheduleMode"] as? String) }
    }

    /// Cấu hình cảnh báo tốc độ đổi sang km/h (nội bộ luôn dùng km/h)
    var speedAlertConfig: SpeedAlertMonitor.Config {
        let k = isMetric ? 1.0 : 1.609344
        return SpeedAlertMonitor.Config(enabled: speedAlertEnabled, maxKmh: speedMax * k, minKmh: speedMin * k, smart: speedAlertSmart)
    }

    // MARK: - Quy tắc chạy model
    //
    // Tầng Dart có thể gửi mức lấy mẫu bật nhưng không có chức năng nào dùng kết quả: native khi đó KHÔNG chạy model (tiết kiệm pin).
    //   Cảnh báo khoảng cách an toàn (soundDistanceAlert) chỉ có hiệu lực khi aiDetectCar VÀ aiDetectLane đều khác "turnOff".
    //   Model xe chạy khi aiDetectCar bật VÀ (hiện khung xe | hiện nhãn | cảnh báo).
    //   Model làn chạy khi aiDetectLane bật VÀ (hiện làn | cảnh báo) [+ khi có xe hiển thị, nếu LaneTuning.laneAssistsCarClassification].
    //   Khung đỏ / khoảng cách đỏ khi vi phạm và tiếng píp đều thuộc về Cảnh báo: chỉ có khi cảnh báo hiệu lực.

    var isCarSamplingOn: Bool { aiDetectCar != .turnOff }
    var isLaneSamplingOn: Bool { aiDetectLane != .turnOff }

    /// Cảnh báo khoảng cách an toàn có hiệu lực: người dùng bật VÀ cả nhận diện xe lẫn làn không "turnOff" (cần xe + làn để biết xe CÙNG LÀN)
    var isSafetyAlertOn: Bool { soundDistanceAlert && isCarSamplingOn && isLaneSamplingOn }

    var needsCarDetection: Bool {
        isCarSamplingOn && (showCarBounding || boundingLabel != .turnOff || isSafetyAlertOn)
    }

    var needsLaneDetection: Bool {
        isLaneSamplingOn && (showLaneBounding || isSafetyAlertOn
                             || (LaneTuning.laneAssistsCarClassification && needsCarDetection))
    }
}

extension TelemetryData {
    /// Phần overlay phụ thuộc cài đặt (không gồm số liệu cảm biến)
    mutating func applyDisplay(from s: DashcamRuntimeSettings) {
        appName = s.appName
        fontLevel = s.fontLevel
        speedUnit = s.isMetric ? "kmh" : "mph"
        showBoundingBox = s.showCarBounding
        showDistance = s.boundingLabel.showsDistance
        showStopTime = s.boundingLabel.showsStopTime
    }
}

// MARK: - Cảnh báo tốc độ

struct SpeedAlert {
    enum Kind: String { case max, min }
    let kind: Kind
    let speedKmh: Double
    let limitKmh: Double
}

/// Ngưỡng + thời gian của thuật toán chống spam cảnh báo tốc độ
enum SpeedAlertPolicy {
    // Vượt tốc độ tối đa
    static let maxSustainSeconds = 3.0          // Phải vượt liên tục chừng này (lọc nhiễu GPS)
    static let maxRearmMarginKmh = 3.0          // Giảm xuống dưới (tối đa - 3) mới tính là đã về mức an toàn
    static let maxRepeatSeconds = 30.0          // Còn vượt: nhắc lại mỗi chừng này giây ...
    static let maxMaxRepeats = 3                // ... tối đa chừng này lần mỗi đợt vượt

    // Dưới tốc độ tối thiểu
    static let minArmSeconds = 10.0             // Phải chạy >= tối thiểu liên tục chừng này mới "vào guồng" (chưa vào guồng = mới khởi hành / vừa dừng: không báo)
    static let stopKmh = 5.0                    // Dưới mức này coi là dừng (đèn đỏ, trạm): thoát guồng, phải vào guồng lại
    static let minSustainSeconds = 5.0          // Phải thấp hơn liên tục chừng này mới báo
    static let brakeWindowSeconds = 6.0         // Giảm >= brakeDropKmh trong chừng này giây trước khi xuống dưới ngưỡng = chủ động phanh (cố tình)
    static let brakeDropKmh = 12.0
    static let slopeWindowSeconds = 8.0         // Đang giảm tốc (>= fallingKmhPerSecond) thì chưa báo: có thể sắp tới đích / trạm
    static let fallingKmhPerSecond = 0.3
    static let respondRiseKmh = 2.0             // Sau khi đã báo: chỉ báo lại nếu người lái ĐÃ tăng tốc ít nhất chừng này mà vẫn chưa đủ ...
    static let minRepeatSeconds = 45.0          // ... và cách lần báo trước ít nhất chừng này
    static let minGapSeconds = 20.0             // Hai đợt báo "quá chậm" liên tiếp cách nhau ít nhất chừng này

    // Chế độ KHÔNG thông minh (speedAlertSmart = false): vi phạm là báo, chỉ giữ khoảng cách tối thiểu để âm báo không chồng nhau
    static let plainRepeatSeconds = 3.0         // Còn vi phạm thì báo lại mỗi chừng này giây (đặt 1.0 = mỗi mẫu 1 giây)
}

/// Quyết định có phát cảnh báo tốc độ hay không (chỉ dùng trên một luồng: luồng frame).
///
/// - Tối đa: vượt liên tục >= 3 s thì báo, nhắc lại mỗi 30 s (tối đa 3 lần) nếu vẫn vượt; xuống dưới (tối đa - 3) thì làm mới.
/// - Tối thiểu (cố tình hay vô tình): chỉ báo khi (1) đã "vào guồng" (>= tối thiểu liên tục 10 s; vừa khởi hành hay vừa dừng thì không báo),
///   (2) tụt xuống từ từ chứ không phải phanh gấp (phanh = cố tình: tắt báo tới khi vào guồng lại), (3) thấp liên tục >= 5 s,
///   (4) không đang giảm tốc tiếp (sắp tới đích / trạm dừng). Sau khi báo: không báo lại nếu tốc độ không tăng (người lái chủ ý chạy chậm);
///   chỉ nhắc nếu đã tăng tốc >= 2 km/h mà vẫn chưa đủ, và cách >= 45 s.
/// - Mỗi giới hạn bằng 0 thì không báo chiều đó. Mất tín hiệu GPS thì tạm dừng đánh giá (không coi là đứng yên).
final class SpeedAlertMonitor {
    struct Config: Equatable {
        var enabled: Bool
        var maxKmh: Double
        var minKmh: Double
        var smart: Bool = true
    }

    private typealias P = SpeedAlertPolicy

    private var config = Config(enabled: false, maxKmh: 0, minKmh: 0)
    private var lastSample: CFTimeInterval = 0
    private var history: [(t: CFTimeInterval, v: Double)] = []

    // Trạng thái chiều "vượt tối đa"
    private var overSince: CFTimeInterval?
    private var maxAlertCount = 0
    private var lastMaxAlert: CFTimeInterval = 0

    // Trạng thái chiều "dưới tối thiểu"
    private var cruiseSince: CFTimeInterval?
    private var inGroove = false
    private var underSince: CFTimeInterval?
    private var alertSpeed: Double?           // Tốc độ lúc báo gần nhất trong đợt thấp hiện tại
    private var lastMinAlert: CFTimeInterval = 0

    // Chế độ không lọc
    private var reachedMin = false
    private var lastPlainAlert: CFTimeInterval = 0

    func reset() {
        reachedMin = false; lastPlainAlert = 0
        history.removeAll()
        overSince = nil; maxAlertCount = 0; lastMaxAlert = 0
        cruiseSince = nil; inGroove = false; underSince = nil; alertSpeed = nil; lastMinAlert = 0
    }

    /// Gọi mỗi frame; tự lấy mẫu 1 lần/giây. `isValid` = có số đo GPS mới.
    func evaluate(config newConfig: Config, speedKmh: Double, isValid: Bool, now: CFTimeInterval) -> SpeedAlert? {
        if newConfig != config {
            config = newConfig
            reset()
        }
        guard config.enabled, isValid else { return nil }
        guard now - lastSample >= 1.0 else { return nil }
        lastSample = now

        history.append((now, speedKmh))
        history.removeAll { now - $0.t > 20 }

        if !config.smart { return checkPlain(speedKmh, now: now) }
        if let a = checkMax(speedKmh, now: now) { return a }
        return checkMin(speedKmh, now: now)
    }

    /// Không lọc: vượt tối đa => báo ngay; đã từng đạt >= tối thiểu rồi tụt xuống dưới => báo ngay.
    /// Lúc mới khởi hành (chưa đạt tối thiểu) hoặc sau khi dừng (< stopKmh) thì không báo "quá chậm" cho tới khi đạt tối thiểu lại.
    private func checkPlain(_ speed: Double, now: CFTimeInterval) -> SpeedAlert? {
        let maxLimit = config.maxKmh
        let minLimit = config.minKmh

        if minLimit > 0 {
            if speed < P.stopKmh { reachedMin = false }
            else if speed >= minLimit { reachedMin = true }
        }

        var kind: SpeedAlert.Kind?
        var limit = 0.0
        if maxLimit > 0, speed > maxLimit {
            kind = .max; limit = maxLimit
        } else if minLimit > 0, reachedMin, speed < minLimit {
            kind = .min; limit = minLimit
        }
        guard let k = kind else { return nil }
        guard now - lastPlainAlert >= P.plainRepeatSeconds else { return nil }
        lastPlainAlert = now
        return SpeedAlert(kind: k, speedKmh: speed, limitKmh: limit)
    }

    private func checkMax(_ speed: Double, now: CFTimeInterval) -> SpeedAlert? {
        let limit = config.maxKmh
        guard limit > 0 else { return nil }

        if speed <= limit - P.maxRearmMarginKmh {         // Đã về mức an toàn: làm mới
            overSince = nil
            maxAlertCount = 0
            return nil
        }
        guard speed > limit else {                        // Sát ngưỡng: giữ nguyên đếm, chỉ ngắt "liên tục"
            overSince = nil
            return nil
        }
        if overSince == nil { overSince = now }
        guard let since = overSince, now - since >= P.maxSustainSeconds else { return nil }
        guard maxAlertCount < P.maxMaxRepeats else { return nil }
        if maxAlertCount > 0 && now - lastMaxAlert < P.maxRepeatSeconds { return nil }

        maxAlertCount += 1
        lastMaxAlert = now
        return SpeedAlert(kind: .max, speedKmh: speed, limitKmh: limit)
    }

    private func checkMin(_ speed: Double, now: CFTimeInterval) -> SpeedAlert? {
        let limit = config.minKmh
        guard limit > 0 else { return nil }

        if speed < P.stopKmh {                            // Dừng: thoát guồng
            inGroove = false; cruiseSince = nil; underSince = nil; alertSpeed = nil
            return nil
        }
        if speed >= limit {                               // Đủ tốc độ: kết thúc đợt thấp, đếm thời gian vào guồng
            underSince = nil
            alertSpeed = nil
            if cruiseSince == nil { cruiseSince = now }
            if !inGroove, let c = cruiseSince, now - c >= P.minArmSeconds { inGroove = true }
            return nil
        }

        // Dưới tối thiểu
        cruiseSince = nil
        guard inGroove else { return nil }                // Mới khởi hành / vừa dừng: không báo

        if underSince == nil {
            underSince = now
            let recentMax = history.filter { now - $0.t <= P.brakeWindowSeconds }.map { $0.v }.max() ?? speed
            if recentMax - speed >= P.brakeDropKmh {      // Phanh / giảm tốc gấp: cố tình, tắt báo tới khi vào guồng lại
                inGroove = false
                underSince = nil
                return nil
            }
        }
        guard let since = underSince, now - since >= P.minSustainSeconds else { return nil }
        if fallingRate(speed, now: now) >= P.fallingKmhPerSecond { return nil }     // Đang giảm tiếp: sắp dừng / tới đích

        if let s0 = alertSpeed {
            // Đã báo trong đợt này: không tăng tốc = cố tình chạy chậm, không báo nữa
            guard speed >= s0 + P.respondRiseKmh, now - lastMinAlert >= P.minRepeatSeconds else { return nil }
        } else if lastMinAlert > 0 && now - lastMinAlert < P.minGapSeconds {
            return nil
        }
        alertSpeed = speed
        lastMinAlert = now
        return SpeedAlert(kind: .min, speedKmh: speed, limitKmh: limit)
    }

    /// Tốc độ giảm trung bình (km/h mỗi giây, dương = đang giảm) trong `slopeWindowSeconds` gần nhất; 0 nếu chưa đủ dữ liệu (< 4 s)
    private func fallingRate(_ speed: Double, now: CFTimeInterval) -> Double {
        guard let past = history.first(where: { now - $0.t <= P.slopeWindowSeconds + 0.5 }), now - past.t >= 4 else { return 0 }
        return (past.v - speed) / (now - past.t)
    }
}
