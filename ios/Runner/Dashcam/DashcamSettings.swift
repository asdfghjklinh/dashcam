// File: Runner/Dashcam/DashcamSettings.swift
import Foundation

// Khoá nhận từ Dart (xem ControllerNativeCamera._buildSettingsPayload):
//   resolution: "360p" | "480p" | "540p" | "720p" | "1080p" | "1440p" | "4k"
//   orientation: "portrait" | "landscape" | "auto"
//      Native quyết định hướng cho CẢ text overlay và UI Dart (xem OrientationController). Khi đang quay thì khoá.
//   speedUnit: "kmh" | "mph"          roadType: "street" | "highway"
//   aiDetectCar / aiDetectLane: "turnOff" | "veryLow" | "low" | "medium" | "high" | "veryHigh"  (tần suất lấy mẫu)
//   boundingLabel: "turnOff" | "distance" | "stopTime" | "showBoth"
//   soundDistanceAlert, showCarBounding, showLaneBounding, recordAudio: Bool;   language: "vi" | khác = en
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
    var appName = "Dashcam"
    var isMetric = true                 // speedUnit "mph" -> false
    var roadType: RoadType = .street
    var soundDistanceAlert = true
    var aiDetectCar: SamplingLevel = .veryLow
    var showCarBounding = true
    var boundingLabel: BoundingLabelMode = .distance
    var aiDetectLane: SamplingLevel = .veryLow
    var showLaneBounding = true
    var language: String?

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
        if let v = args["language"] as? String { language = v }

        if args.keys.contains("performanceMode") { performanceMode = PerformanceMode(dartKey: args["performanceMode"] as? String) }
        if args.keys.contains("laneRunPattern") { laneRunPattern = LaneRunPattern(string: args["laneRunPattern"] as? String) }
        if args.keys.contains("detectScheduleMode") { detectScheduleMode = DetectMng.Mode(dartKey: args["detectScheduleMode"] as? String) }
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
        speedUnit = s.isMetric ? "kmh" : "mph"
        showBoundingBox = s.showCarBounding
        showDistance = s.boundingLabel.showsDistance
        showStopTime = s.boundingLabel.showsStopTime
    }
}
