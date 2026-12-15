// File: ios/Runner/Lane/VehicleThreatAnalyzer.swift
import Foundation
import CoreGraphics
import QuartzCore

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
    var laneTrusted: Bool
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

        return ThreatResult(visibleObjects: visible, alert: worst, laneTrusted: usableCorridor != nil)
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
