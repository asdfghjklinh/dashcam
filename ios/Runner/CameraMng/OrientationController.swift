// File: Runner/CameraMng/OrientationController.swift
import AVFoundation
import CoreGraphics
import CoreImage

// MARK: - OrientationController

/// Cài đặt hướng từ Dart: "portrait" | "landscape" | "auto" (giá trị lạ = auto)
enum OrientationMode: String {
    case portrait, landscape, auto

    init(dartKey: String?) {
        self = OrientationMode(rawValue: (dartKey ?? "").lowercased()) ?? .auto
    }
}

/// Quy tắc hướng DUY NHẤT cho text overlay, nhận diện và UI Dart.
/// Quy ước như cảm biến: .landscapeLeft = đầu máy sang trái (cổng sạc sang phải).
/// Đang quay thì KHOÁ hướng (file đã chốt hướng), kể cả khi cài đặt bị đổi giữa chừng.
final class OrientationController {
    var mode: OrientationMode = .auto
    /// Gọi khi UI Dart cần xoay: tên hướng ("portraitUp" | "landscapeLeft" | "landscapeRight")
    var onViewOrientation: ((String) -> Void)?

    private(set) var deviceOrientation: AVCaptureVideoOrientation = .portrait
    private(set) var lockedOrientation: AVCaptureVideoOrientation?
    private var lastSent: String?

    static func name(of orientation: AVCaptureVideoOrientation) -> String {
        switch orientation {
        case .landscapeLeft: return "landscapeLeft"
        case .landscapeRight: return "landscapeRight"
        default: return "portraitUp"
        }
    }

    func resolve() -> AVCaptureVideoOrientation {
        if let locked = lockedOrientation { return locked }
        if mode == .portrait { return .portrait }
        if FrameGeometry.isLandscape(deviceOrientation) { return deviceOrientation }
        return mode == .landscape ? .landscapeLeft : .portrait
    }

    func deviceOrientationChanged(_ orientation: AVCaptureVideoOrientation) {
        guard orientation != deviceOrientation else { return }
        deviceOrientation = orientation
        emitIfNeeded()
    }

    /// Bắt đầu quay: khoá hướng; trả về hướng đã khoá
    @discardableResult
    func lock() -> AVCaptureVideoOrientation {
        let o = resolve()
        lockedOrientation = o
        return o
    }

    /// Dừng quay (hoặc quay thất bại): mở khoá, UI theo lại hướng hiện tại
    func unlock() {
        lockedOrientation = nil
        emitIfNeeded()
    }

    /// Đã báo Dart hướng này qua kết quả trả về của một lệnh (không cần gửi sự kiện nữa)
    func markSent(_ orientation: AVCaptureVideoOrientation) {
        lastSent = Self.name(of: orientation)
    }

    /// Gửi lại dù giá trị trùng lần trước (khi cài đặt hướng đổi)
    func forceEmit() {
        lastSent = nil
        emitIfNeeded()
    }

    /// Chỉ gửi khi UI thực sự phải đổi: cài đặt Ngang / Tự động, không khoá, khác lần gửi trước.
    func emitIfNeeded() {
        guard mode != .portrait, lockedOrientation == nil else { return }
        let name = Self.name(of: resolve())
        guard name != lastSent else { return }
        lastSent = name
        onViewOrientation?(name)
    }
}

// MARK: - FrameGeometry

/// Hiệu chuẩn camera dùng chung cho detector xe và bộ nhận diện làn.
/// Cần tinh chỉnh theo vị trí gắn máy thực tế.
enum CameraCalibration {
    static let vanishingX: CGFloat = 0.52            // Lái xe bên phải: lệch nhẹ sang phải
    /// Chân trời mặc định (tỉ lệ chiều cao ảnh) khi chưa học được: DÙNG CHUNG cho ảnh ngang và ảnh dọc.
    static let defaultHorizonFraction: CGFloat = 0.45
    static let cameraHeightMeters: CGFloat = 1.4
    static let focalLengthFactor: CGFloat = 0.85     // f_px ≈ factor * cạnh dài của ảnh
}

enum FrameGeometry {
    static func isLandscape(_ orientation: AVCaptureVideoOrientation) -> Bool {
        orientation == .landscapeLeft || orientation == .landscapeRight
    }

    /// Buffer camera luôn ở hướng portrait. Xoay về ảnh "đứng thẳng" đúng với hướng người dùng đang cầm máy.
    /// Phải khớp với TelemetryOverlayRenderer.mapNormalized*ToBuffer.
    static func uprightImage(from pixelBuffer: CVPixelBuffer, orientation: AVCaptureVideoOrientation) -> CIImage {
        let base = CIImage(cvPixelBuffer: pixelBuffer)
        let rotated: CIImage

        switch orientation {
        case .landscapeRight:
            rotated = base.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2))
        case .landscapeLeft:
            rotated = base.transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
        default:
            rotated = base
        }

        let origin = rotated.extent.origin
        return rotated.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }
}
