// File: Runner/Lane/FrameGeometry.swift
import CoreImage
import CoreGraphics
import AVFoundation

/// Hiệu chuẩn camera dùng chung cho detector và bộ nhận diện làn.
/// Cần tinh chỉnh theo vị trí gắn máy thực tế.
enum CameraCalibration {
    static let vanishingX: CGFloat = 0.52            // Lái xe bên phải: lệch nhẹ sang phải
    static let vanishingYPortrait: CGFloat = 0.32    // Đường chân trời (chuẩn hoá theo chiều cao ảnh đứng)
    static let vanishingYLandscape: CGFloat = 0.45
    static let cameraHeightMeters: CGFloat = 1.4
    static let focalLengthFactor: CGFloat = 0.85     // f_px ≈ factor * cạnh dài của ảnh

    static func vanishingY(landscape: Bool) -> CGFloat {
        landscape ? vanishingYLandscape : vanishingYPortrait
    }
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
