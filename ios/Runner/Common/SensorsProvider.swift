// File: Runner/Common/SensorsProvider.swift
import AVFoundation
import QuartzCore
import CoreLocation
import CoreMotion
import Foundation

/// Cảm biến chuyển động + GPS: hướng thiết bị, tốc độ quay quanh trục đứng (độ cong quỹ đạo), góc ngẩng camera, tốc độ + toạ độ.
/// Không biết gì về camera hay nhận diện: chỉ cung cấp số liệu; nơi dùng tự đọc thuộc tính (đọc từ luồng bất kỳ).
final class MotionLocationProvider: NSObject, CLLocationManagerDelegate {
    /// Hướng thiết bị đổi (gọi trên main)
    var onDeviceOrientationChanged: ((AVCaptureVideoOrientation) -> Void)?

    private let motionManager = CMMotionManager()
    private let locationManager = CLLocationManager()

    private(set) var speedKmh = 0.0
    private var speedValid = false
    private var speedUpdatedAt: CFTimeInterval = 0
    private(set) var latitude = 0.0
    private(set) var longitude = 0.0
    private var yawRateUp = 0.0                 // rad/s quanh trục thẳng đứng, dương = rẽ trái (đã làm mượt)
    private var elevationRad = 0.0
    private var hasGravity = false
    private var orientation: AVCaptureVideoOrientation = .portrait

    var egoSpeedMps: Double { max(0, speedKmh / 3.6) }

    /// Có số đo vận tốc GPS hợp lệ và mới (<= 3 s)? Mất tín hiệu / hầm thì false: nơi dùng không được coi là "đang đứng yên"
    func isSpeedFresh(now: CFTimeInterval) -> Bool { speedValid && now - speedUpdatedAt <= 3.0 }

    /// Góc ngẩng trục camera so với phương ngang (dương = ngẩng lên); nil nếu chưa đọc được trọng lực
    var cameraElevationRad: Double? { hasGravity ? elevationRad : nil }

    /// Độ cong quỹ đạo κ = ω / v (1/m), dương = cong trái
    func curvature(speedMps: Double) -> Double {
        guard speedMps >= 3.0 else { return 0 }
        return min(max(yawRateUp / speedMps, -1.0 / 40.0), 1.0 / 40.0)
    }

    func start() {
        // Một luồng DeviceMotion duy nhất (10 Hz) cho cả hướng thiết bị lẫn tốc độ quay
        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = 0.1
            motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let self = self, let m = motion else { return }
                self.handle(m)
            }
        }
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
    }

    /// Bật / tắt riêng GPS (vận tốc, toạ độ). Tắt thì tốc độ về 0 và không còn hợp lệ; cảm biến chuyển động (hướng máy) vẫn chạy.
    func setLocationActive(_ on: Bool) {
        if on {
            locationManager.startUpdatingLocation()
        } else {
            locationManager.stopUpdatingLocation()
            speedKmh = 0
            speedValid = false
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        locationManager.stopUpdatingLocation()
    }

    private func handle(_ m: CMDeviceMotion) {
        let g = m.gravity

        // Hướng thiết bị (dọc ngược không hỗ trợ: g.y > 0.3 thì giữ hướng cũ)
        var newOrientation = orientation
        if abs(g.x) > abs(g.y) {
            if g.x < -0.3 {
                newOrientation = .landscapeLeft
            } else if g.x > 0.3 {
                newOrientation = .landscapeRight
            }
        } else if g.y < -0.3 {
            newOrientation = .portrait
        }
        if newOrientation != orientation {
            orientation = newOrientation
            onDeviceOrientationChanged?(newOrientation)
        }

        // Tốc độ quay quanh trục thẳng đứng (trục lên = -gravity), dương = quay trái
        let gn = (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot()
        guard gn > 0.5 else { return }
        let r = m.rotationRate
        let up = -(r.x * g.x + r.y * g.y + r.z * g.z) / gn
        yawRateUp += (up - yawRateUp) * 0.3

        // Góc ngẩng của trục camera (trục sau = -z thiết bị): sin(elev) = gz. Dùng để suy ra đường chân trời.
        let elev = asin(max(-1.0, min(1.0, g.z / gn)))
        elevationRad = hasGravity ? elevationRad + (elev - elevationRad) * 0.3 : elev
        hasGravity = true
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        speedKmh = max(0.0, location.speed * 3.6)
        speedValid = location.speed >= 0          // CoreLocation trả -1 khi chưa có tốc độ
        speedUpdatedAt = CACurrentMediaTime()
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
    }
}
