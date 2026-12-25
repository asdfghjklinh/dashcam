// File: Runner/aiDetectCar/VehicleTracking.swift
import AVFoundation
import CoreGraphics
import Foundation
import QuartzCore

// MARK: - DetectedObject

/// Một xe được theo dõi (kết quả của VehicleDetector, đầu vào của VehicleThreatAnalyzer và renderer)
struct DetectedObject {
    let rect: CGRect            // Chuẩn hoá [0..1] trong ảnh "đứng thẳng" (gốc trên-trái, y xuống)
    let label: String
    let confidence: Float
    let distanceMeters: Float
    var isDanger: Bool = false          // Do VehicleThreatAnalyzer quyết định
    var id: Int = 0                     // Mã track ổn định theo thời gian
    var hits: Int = 1                   // Số lần được model xác nhận
    var closingSpeedMps: Float? = nil   // >0: đang lại gần; nil: chưa đủ lịch sử
}

// MARK: - DetectionMath

/// Toán học dùng chung của detector và tracker (IoU, NMS)
enum DetectionMath {
    static func iou(_ a: CGRect, _ b: CGRect) -> Float {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0 }
        return Float(interArea / unionArea)
    }

    static func overlapRatio(_ a: CGRect, inside b: CGRect) -> Float {
        let inter = a.intersection(b)
        guard !inter.isNull, a.width > 0, a.height > 0 else { return 0 }
        return Float((inter.width * inter.height) / (a.width * a.height))
    }

    static func suppress<T>(
        _ items: [T],
        iouThreshold: Float,
        maxResults: Int,
        rect: (T) -> CGRect,
        score: (T) -> Float
    ) -> [T] {
        var selected: [T] = []
        for item in items.sorted(by: { score($0) > score($1) }) {
            if selected.contains(where: { iou(rect(item), rect($0)) > iouThreshold }) { continue }
            selected.append(item)
            if selected.count >= maxResults { break }
        }
        return selected
    }
}

// MARK: - DetectionTracker

/// Gộp kết quả các lượt ROI / full-frame theo thời gian, làm mượt, giữ box khi model hụt,
/// và tính tốc độ lại gần từ lịch sử khoảng cách.
final class DetectionTracker {
    private struct Track {
        let id: Int
        var object: DetectedObject
        let firstSeen: CFTimeInterval
        var lastSeen: CFTimeInterval
        var misses: Int
        var hits: Int
        var history: [(t: CFTimeInterval, d: Float)]
    }

    private var tracks: [Track] = []
    private var nextId = 1

    private let matchIoU: Float = 0.30
    private let dedupeIoU: Float = 0.60
    private let positionAlpha: CGFloat = 0.6
    private let distanceAlpha: Float = 0.5
    private let holdSeconds: CFTimeInterval = 0.5
    private let maxMisses = 2
    private let maxAgeSeconds: CFTimeInterval = 3.0
    private let maxTracks = 6
    private let historyWindow: CFTimeInterval = 1.5
    private let distanceStep: Float

    init(distanceStep: Float) {
        self.distanceStep = distanceStep
    }

    func reset() {
        tracks.removeAll()
    }

    func update(
        detections: [DetectedObject],
        clippedHints: [CGRect],
        coverage: CGRect,
        now: CFTimeInterval
    ) -> [DetectedObject] {
        var pairs: [(track: Int, det: Int, iou: Float)] = []
        for (ti, t) in tracks.enumerated() {
            for (di, d) in detections.enumerated() {
                let v = DetectionMath.iou(t.object.rect, d.rect)
                if v >= matchIoU { pairs.append((ti, di, v)) }
            }
        }
        pairs.sort { $0.iou > $1.iou }

        var matchedTracks = Set<Int>()
        var matchedDets = Set<Int>()
        for p in pairs where !matchedTracks.contains(p.track) && !matchedDets.contains(p.det) {
            matchedTracks.insert(p.track)
            matchedDets.insert(p.det)
            tracks[p.track] = blend(tracks[p.track], with: detections[p.det], now: now)
        }

        for ti in tracks.indices where !matchedTracks.contains(ti) {
            let rect = tracks[ti].object.rect
            if clippedHints.contains(where: { DetectionMath.overlapRatio($0, inside: rect) >= 0.5 }) {
                tracks[ti].lastSeen = now
                tracks[ti].misses = 0
            } else if coverage.contains(CGPoint(x: rect.midX, y: rect.midY)) {
                tracks[ti].misses += 1
            }
        }

        for (di, d) in detections.enumerated() where !matchedDets.contains(di) {
            tracks.append(Track(
                id: nextId,
                object: d,
                firstSeen: now,
                lastSeen: now,
                misses: 0,
                hits: 1,
                history: [(now, d.distanceMeters)]
            ))
            nextId += 1
        }

        tracks.removeAll { t in
            let age = now - t.lastSeen
            return (t.misses >= maxMisses && age > holdSeconds) || age > maxAgeSeconds
        }

        tracks = DetectionMath.suppress(
            tracks,
            iouThreshold: dedupeIoU,
            maxResults: maxTracks,
            rect: { $0.object.rect },
            score: { $0.object.confidence }
        )

        return tracks.map { t in
            var o = DetectedObject(
                rect: t.object.rect,
                label: t.object.label,
                confidence: t.object.confidence,
                distanceMeters: quantize(t.object.distanceMeters)
            )
            o.id = t.id
            o.hits = t.hits
            o.closingSpeedMps = closingSpeed(t.history)
            return o
        }
    }

    private func blend(_ track: Track, with det: DetectedObject, now: CFTimeInterval) -> Track {
        let a = positionAlpha
        let o = track.object.rect
        let n = det.rect
        let rect = CGRect(
            x: o.minX + (n.minX - o.minX) * a,
            y: o.minY + (n.minY - o.minY) * a,
            width: o.width + (n.width - o.width) * a,
            height: o.height + (n.height - o.height) * a
        )
        let dist = track.object.distanceMeters + (det.distanceMeters - track.object.distanceMeters) * distanceAlpha

        var t = track
        t.object = DetectedObject(rect: rect, label: det.label, confidence: det.confidence, distanceMeters: dist)
        t.lastSeen = now
        t.misses = 0
        t.hits += 1
        t.history.append((now, dist))
        t.history.removeAll { now - $0.t > historyWindow }
        return t
    }

    /// Độ dốc hồi quy tuyến tính của khoảng cách theo thời gian (m/s), dương khi đang lại gần.
    private func closingSpeed(_ history: [(t: CFTimeInterval, d: Float)]) -> Float? {
        guard history.count >= 3, let first = history.first, let last = history.last,
              last.t - first.t >= 0.5 else { return nil }

        let n = Double(history.count)
        var sumT = 0.0, sumD = 0.0, sumTT = 0.0, sumTD = 0.0
        for h in history {
            let t = h.t - first.t
            let d = Double(h.d)
            sumT += t
            sumD += d
            sumTT += t * t
            sumTD += t * d
        }
        let denom = n * sumTT - sumT * sumT
        guard abs(denom) > 1e-6 else { return nil }
        return Float(-((n * sumTD - sumT * sumD) / denom))
    }

    private func quantize(_ meters: Float) -> Float {
        guard distanceStep > 0, meters.isFinite else { return meters }
        return (meters / distanceStep).rounded() * distanceStep
    }
}

// MARK: - DetectionStore

/// Kết quả nhận diện xe mới nhất (luồng detector ghi, luồng frame đọc). Chỉ trả về nếu cùng hướng với hướng đang xét.
final class DetectionStore {
    private let lock = NSLock()
    private var objects: [DetectedObject] = []
    private var orientation: AVCaptureVideoOrientation = .portrait

    func store(_ newObjects: [DetectedObject], orientation newOrientation: AVCaptureVideoOrientation) {
        lock.lock()
        objects = newObjects
        orientation = newOrientation
        lock.unlock()
    }

    func objects(for wanted: AVCaptureVideoOrientation) -> [DetectedObject] {
        lock.lock()
        defer { lock.unlock() }
        return orientation == wanted ? objects : []
    }
}

// MARK: - VehicleThreatAnalyzer

struct ThreatSettings {
    /// Có đánh giá vi phạm khoảng cách (khung đỏ + cảnh báo) không. Chỉ true khi cả nhận diện xe lẫn làn đều bật.
    var safetyAlertEnabled: Bool
    var laneDetectionEnabled: Bool
    var minLaneConfidence: Int
}

struct ThreatAlert {
    let distanceMeters: Double
    let reason: String      // "distance" | "ttc"
}

struct ThreatResult {
    var visibleObjects: [DetectedObject]
    var alert: ThreatAlert?
}

/// Phân loại từng xe (đứng yên / cùng chiều / ngược chiều, cùng làn / khác làn) rồi quyết định
/// vẽ hay ẩn, và xe nào cần cảnh báo. Chạy mỗi frame trên tối đa vài track nên rất rẻ.
final class VehicleThreatAnalyzer {
    private enum Motion { case unknown, stationary, sameDirection, oncoming }
    private enum LaneRelation { case unknown, inLane, outOfLane }

    // Xác nhận theo thời gian
    private let minHitsToDraw = 2
    private let minHitsToAlert = 3
    private let minHitsForMotion = 3

    // Phân loại chuyển động theo tỉ lệ (tốc độ lại gần / v_ego). Dùng tỉ lệ để chịu được sai số hiệu chuẩn khoảng cách ~±25%.
    private let minEgoSpeedForMotion = 5.5     // m/s (~20 km/h)
    private let oncomingRatio = 1.45
    private let stationaryRatio = 0.75

    // Thuộc làn (có trễ để không chớp tắt khi xe đang chuyển làn)
    private let enterLaneOverlap: CGFloat = 0.55
    private let stayLaneOverlap: CGFloat = 0.30

    // Cảnh báo
    private let ttcSeconds = 2.5
    private let holdDistanceSeconds = 0.5
    private let holdTTCSeconds = 0.2
    private let unknownLaneStationaryMaxMeters: Float = 40

    private var inLane: [Int: Bool] = [:]
    private var violatingSince: [Int: CFTimeInterval] = [:]

    func reset() {
        inLane.removeAll()
        violatingSince.removeAll()
    }

    func analyze(
        tracks: [DetectedObject],
        corridor: LaneCorridor?,
        settings: ThreatSettings,
        egoSpeedMps: Double,
        thresholdMeters: Double?,
        now: CFTimeInterval
    ) -> ThreatResult {
        let usableCorridor: LaneCorridor? =
            (settings.laneDetectionEnabled && (corridor?.confidence ?? -1) >= settings.minLaneConfidence) ? corridor : nil

        let liveIds = Set(tracks.map { $0.id })
        inLane = inLane.filter { liveIds.contains($0.key) }
        violatingSince = violatingSince.filter { liveIds.contains($0.key) }

        var visible: [DetectedObject] = []
        var worst: ThreatAlert?

        for var obj in tracks {
            guard obj.hits >= minHitsToDraw else { continue }

            let motion = classifyMotion(obj, egoSpeedMps: egoSpeedMps)
            let relation = laneRelation(obj, corridor: usableCorridor)

            // Ẩn: xe ngược chiều khác làn, xe đứng yên ngoài làn (lề đường), xe đứng yên xa khi chưa biết làn
            if motion == .oncoming && relation != .inLane { violatingSince[obj.id] = nil; continue }
            if motion == .stationary && relation == .outOfLane { violatingSince[obj.id] = nil; continue }
            if motion == .stationary && relation == .unknown && obj.distanceMeters > unknownLaneStationaryMaxMeters {
                violatingSince[obj.id] = nil
                continue
            }

            // Ứng viên cảnh báo: cùng làn đáng tin; hoặc người dùng tắt nhận diện làn (mọi xe ở gần)
            var danger = false
            let laneOK = relation == .inLane || (!settings.laneDetectionEnabled && relation == .unknown)
            if settings.safetyAlertEnabled, let threshold = thresholdMeters,
               obj.hits >= minHitsToAlert, motion != .oncoming, laneOK {

                let dist = Double(obj.distanceMeters)
                var reason: String?
                if dist < threshold {
                    reason = "distance"
                } else if let closing = obj.closingSpeedMps, closing > 2.0,
                          dist / Double(closing) < ttcSeconds, dist < threshold * 1.6 {
                    reason = "ttc"       // Xe trước phanh gấp / xe chen ngang: khoảng cách đang co lại rất nhanh
                }

                if let reason = reason {
                    let since = violatingSince[obj.id] ?? now
                    violatingSince[obj.id] = since
                    let hold = reason == "ttc" ? holdTTCSeconds : holdDistanceSeconds
                    if now - since >= hold {
                        danger = true
                        if worst == nil || dist < worst!.distanceMeters {
                            worst = ThreatAlert(distanceMeters: dist, reason: reason)
                        }
                    }
                } else {
                    violatingSince[obj.id] = nil
                }
            } else {
                violatingSince[obj.id] = nil
            }

            obj.isDanger = danger
            visible.append(obj)
        }

        return ThreatResult(visibleObjects: visible, alert: worst)
    }

    private func classifyMotion(_ obj: DetectedObject, egoSpeedMps: Double) -> Motion {
        guard egoSpeedMps >= minEgoSpeedForMotion,
              obj.hits >= minHitsForMotion,
              let closing = obj.closingSpeedMps else { return .unknown }

        let ratio = Double(closing) / egoSpeedMps
        if ratio >= oncomingRatio { return .oncoming }
        if ratio >= stationaryRatio { return .stationary }
        return .sameDirection
    }

    private func laneRelation(_ obj: DetectedObject, corridor: LaneCorridor?) -> LaneRelation {
        guard let corridor = corridor,
              obj.rect.width > 0,
              let b = corridor.bounds(atNormalizedY: obj.rect.maxY) else { return .unknown }

        let overlap = max(0, min(obj.rect.maxX, b.right) - max(obj.rect.minX, b.left))
        let ratio = overlap / obj.rect.width
        let wasIn = inLane[obj.id] ?? false
        let isIn = wasIn ? ratio >= stayLaneOverlap : ratio >= enterLaneOverlap
        inLane[obj.id] = isIn
        return isIn ? .inLane : .outOfLane
    }
}

// MARK: - SafetyPolicy

/// Hằng số + công thức an toàn dùng chung (ngưỡng khoảng cách, độ tin cậy làn, thời gian dừng, giới hạn tần suất cảnh báo)
enum SafetyPolicy {
    /// Độ tin cậy tối thiểu để dùng làn (vẽ + xét cùng làn + cảnh báo). Thấp hơn: coi như chưa biết làn -> không cảnh báo.
    static let laneTrustMinConfidence = 50

    /// Thời gian tối thiểu giữa hai lần gửi cảnh báo sang Dart
    static let alertThrottleSeconds = 2.5

    /// Giảm tốc khi phanh (m/s²): đường khô, ~0.7g. Ước lượng, chỉnh theo ý.
    static let brakingDecelMps2 = 7.0

    /// Tốc độ tối thiểu (m/s) để hiện thời gian dừng
    static let stopTimeMinSpeedMps = 1.5

    #if DEBUG_ADMOB
    /// Xe phải chạy tối thiểu 1 km/h thì mới phát cảnh báo
    private static let minAlertSpeedKmh = 1.0
    #else
    /// Debug: ngồi im vẫn báo nếu xe phía trước nằm trong làn đường
    private static let minAlertSpeedKmh = 0.0
    #endif

    /// Thời gian ước lượng dừng sau khi đạp phanh = v / a; nil nếu chưa đủ tốc độ
    static func stopTimeSeconds(egoSpeedMps: Double) -> Double? {
        egoSpeedMps >= stopTimeMinSpeedMps ? egoSpeedMps / brakingDecelMps2 : nil
    }

    /// (tốc độ dưới ngưỡng km/h, khoảng cách tối thiểu m) cho đường phố
    private static let streetTiers: [(below: Double, meters: Double)] = [
        (5, 3), (10, 6), (15, 8), (30, 10), (40, 15), (50, 20), (60, 25)
    ]

    /// Khoảng cách an toàn tối thiểu (mét) theo loại đường và vận tốc (km/h). `nil` = không cảnh báo.
    static func requiredDistanceMeters(speedKmh speed: Double, roadType: RoadType) -> Double? {
        guard speed.isFinite, speed > 0, speed >= minAlertSpeedKmh else { return nil }

        switch roadType {
        case .highway:
            guard speed >= 60.0 else { return nil }
            if speed == 60.0 { return 35.0 }
        case .street:
            if let tier = streetTiers.first(where: { speed < $0.below }) { return tier.meters }
        }

        if speed <= 80.0 { return 55.0 }
        if speed <= 100.0 { return 70.0 }
        return 100.0
    }
}
