import CoreImage
import CoreGraphics
import UIKit
import AVFoundation

struct TelemetryData {
    var appName: String = "Dashcam"
    var timestampString: String = ""
    var speedKmh: Double = 0.0
    var speedUnit: String = "kmh" // "kmh" hoặc "mph"
    var latitude: Double = 0.0
    var longitude: Double = 0.0
    var showBoundingBox: Bool = true
    var showDistance: Bool = true

    var formattedSpeed: String {
        if speedUnit == "mph" {
            let mph = Int((speedKmh * 0.621371).rounded())
            return "\(mph) mph"
        } else {
            let kmh = Int(speedKmh.rounded())
            return "\(kmh) km/h"
        }
    }
}

class TelemetryOverlayRenderer {
    private let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let fontName = "HelveticaNeue-Bold"
    private var pixelBufferPool: CVPixelBufferPool?
    private var cachedPoolWidth: Int = 0
    private var cachedPoolHeight: Int = 0

    private var textCache: [String: CIImage] = [:]

    private lazy var baseAttributes: [NSAttributedString.Key: Any] = {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.9)
        shadow.shadowOffset = CGSize(width: 2.0, height: 2.0)
        shadow.shadowBlurRadius = 4.0
        return [
            .font: UIFont(name: fontName, size: 28.0) ?? UIFont.boldSystemFont(ofSize: 28.0),
            .foregroundColor: UIColor.white,
            .shadow: shadow
        ]
    }()

    private lazy var distanceBadgeAttributes: [NSAttributedString.Key: Any] = {
        let greenColor = UIColor(red: 0.0, green: 0.95, blue: 0.4, alpha: 1.0)
        return [
            .font: UIFont(name: fontName, size: 22.0) ?? UIFont.boldSystemFont(ofSize: 22.0),
            .foregroundColor: greenColor
        ]
    }()

    private func cachedTextCIImage(key: String, text: String, attributes: [NSAttributedString.Key: Any]) -> CIImage? {
        if let existing = textCache[key] {
            return existing
        }
        if textCache.count > 96 {
            textCache.removeAll(keepingCapacity: true)
        }

        let attr = NSAttributedString(string: text, attributes: attributes)
        let strSize = attr.size()
        let w = max(1, Int(ceil(strSize.width + 16)))
        let h = max(1, Int(ceil(strSize.height + 12)))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
        let img = renderer.image { _ in
            attr.draw(at: CGPoint(x: 8, y: 6))
        }
        guard let cgImg = img.cgImage else { return nil }

        let rawCI = CIImage(cgImage: cgImg)
        let normalizedCI = rawCI.transformed(
            by: CGAffineTransform(translationX: -rawCI.extent.origin.x, y: -rawCI.extent.origin.y)
        )
        textCache[key] = normalizedCI
        return normalizedCI
    }

    func renderOverlay(
        on pixelBuffer: CVPixelBuffer,
        detectedObjects: [DetectedObject],
        telemetry: TelemetryData,
        orientation: AVCaptureVideoOrientation
    ) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let wCG = CGFloat(width)
        let hCG = CGFloat(height)

        var composite = CIImage(cvPixelBuffer: pixelBuffer)
        let greenColor = CIColor(red: 0.0, green: 0.95, blue: 0.4, alpha: 1.0)

        if telemetry.showBoundingBox || telemetry.showDistance {
            for object in detectedObjects {
                zLog("detectedObjects: '\(detectedObjects)'.")
                let boxWidth = max(2.0, object.rect.size.width * wCG)
                let boxHeight = max(2.0, object.rect.size.height * hCG)
                let boxX = object.rect.origin.x * wCG
                let boxY = hCG - ((object.rect.origin.y + object.rect.size.height) * hCG)

                if telemetry.showBoundingBox {
                    if let borderImg = makeBoxBorderCIImage(
                        x: boxX,
                        y: boxY,
                        width: boxWidth,
                        height: boxHeight,
                        thickness: 4.0,
                        color: greenColor
                    ) {
                        composite = borderImg.composited(over: composite)
                    }
                }

                if telemetry.showDistance {
                    let isMetric = telemetry.speedUnit != "mph"
                    let distValue = isMetric
                        ? Double(object.distanceMeters)
                        : Double(object.distanceMeters) * 3.28084
                    let unitSuffix = isMetric ? "m" : "ft"
                    let distText = String(format: "%.1f %@", distValue, unitSuffix)

                    if let badgeImg = cachedTextCIImage(
                        key: "dist_\(distText)",
                        text: distText,
                        attributes: distanceBadgeAttributes
                    ) {
                        let badgeX = max(8.0, min(boxX, wCG - badgeImg.extent.width - 8.0))
                        let belowBoxY = boxY - badgeImg.extent.height - 6.0
                        let badgeY = max(8.0, min(belowBoxY, hCG - badgeImg.extent.height - 8.0))
                        let positionedBadge = badgeImg.transformed(
                            by: CGAffineTransform(translationX: badgeX, y: badgeY)
                        )
                        composite = positionedBadge.composited(over: composite)
                    }
                }
            }
        }

        let textLayers = buildCornerTextLayers(
            telemetry: telemetry,
            orientation: orientation,
            bufferWidth: wCG,
            bufferHeight: hCG
        )
        for layer in textLayers {
            composite = layer.composited(over: composite)
        }

        if pixelBufferPool == nil || cachedPoolWidth != width || cachedPoolHeight != height {
            pixelBufferPool = makePixelBufferPool(width: width, height: height)
            cachedPoolWidth = width
            cachedPoolHeight = height
        }

        guard let pool = pixelBufferPool else { return nil }

        var outputPixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outputPixelBuffer)
        guard status == kCVReturnSuccess, let outputBuffer = outputPixelBuffer else {
            return nil
        }

        context.render(composite, to: outputBuffer)
        return outputBuffer
    }

    private enum Corner {
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight
    }

    private func buildCornerTextLayers(
        telemetry: TelemetryData,
        orientation: AVCaptureVideoOrientation,
        bufferWidth: CGFloat,
        bufferHeight: CGFloat
    ) -> [CIImage] {
        let isLandscape = (orientation == .landscapeLeft || orientation == .landscapeRight)
        let viewWidth = isLandscape ? bufferHeight : bufferWidth
        let viewHeight = isLandscape ? bufferWidth : bufferHeight

        let marginX: CGFloat = 36.0
        let marginY: CGFloat = 32.0
        let gpsText = formatGPS(lat: telemetry.latitude, lon: telemetry.longitude)

        // Trên-trái: Ngày giờ | Trên-phải: Toạ độ
        // Dưới-trái: Tên app   | Dưới-phải: Vận tốc
        let items: [(key: String, text: String, corner: Corner)] = [
            ("ts_\(telemetry.timestampString)", telemetry.timestampString, .topLeft),
            ("gps_\(gpsText)", gpsText, .topRight),
            ("app_\(telemetry.appName)", telemetry.appName, .bottomLeft),
            ("spd_\(telemetry.formattedSpeed)", telemetry.formattedSpeed, .bottomRight)
        ]

        var layers: [CIImage] = []

        for item in items {
            guard let badge = cachedTextCIImage(
                key: item.key,
                text: item.text,
                attributes: baseAttributes
            ) else { continue }

            let bw = badge.extent.width
            let bh = badge.extent.height

            let vxLeft: CGFloat
            let vyTop: CGFloat

            switch item.corner {
            case .topLeft:
                vxLeft = marginX
                vyTop = marginY
            case .topRight:
                vxLeft = viewWidth - bw - marginX
                vyTop = marginY
            case .bottomLeft:
                vxLeft = marginX
                vyTop = viewHeight - bh - marginY
            case .bottomRight:
                vxLeft = viewWidth - bw - marginX
                vyTop = viewHeight - bh - marginY
            }

            let alignedVyTop = isLandscape ? (viewHeight - vyTop - bh) : vyTop

            if let placed = placeBadgeOnBuffer(
                badge: badge,
                vxLeft: vxLeft,
                vyTop: alignedVyTop,
                orientation: orientation,
                bufferWidth: bufferWidth,
                bufferHeight: bufferHeight
            ) {
                layers.append(placed)
            }
        }

        return layers
    }

    /// Đặt badge (kích thước bw x bh, origin (0,0)) vào buffer (bufferWidth x bufferHeight, gốc dưới-trái).
    private func placeBadgeOnBuffer(
        badge: CIImage,
        vxLeft: CGFloat,
        vyTop: CGFloat,
        orientation: AVCaptureVideoOrientation,
        bufferWidth: CGFloat,
        bufferHeight: CGFloat
    ) -> CIImage? {
        let bw = badge.extent.width
        let bh = badge.extent.height

        switch orientation {
        case .landscapeRight:
            let rotated = badge
                .transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
                .transformed(by: CGAffineTransform(translationX: bh, y: 0))

            let cx = bufferWidth - vyTop - bh
            let cy = vxLeft
            return rotated.transformed(by: CGAffineTransform(translationX: cx, y: cy))

        case .landscapeLeft:
            let rotated = badge
                .transformed(by: CGAffineTransform(rotationAngle: -.pi / 2))
                .transformed(by: CGAffineTransform(translationX: 0, y: bw))

            let cx = vyTop
            let cy = bufferHeight - vxLeft - bw
            return rotated.transformed(by: CGAffineTransform(translationX: cx, y: cy))

        case .portrait, .portraitUpsideDown:
            let cx = vxLeft
            let cy = bufferHeight - vyTop - bh
            return badge.transformed(by: CGAffineTransform(translationX: cx, y: cy))

        @unknown default:
            let cx = vxLeft
            let cy = bufferHeight - vyTop - bh
            return badge.transformed(by: CGAffineTransform(translationX: cx, y: cy))
        }
    }

    private func makeBoxBorderCIImage(
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat,
        thickness: CGFloat,
        color: CIColor
    ) -> CIImage? {
        let solid = CIImage(color: color).cropped(to: CGRect(x: x, y: y, width: width, height: height))
        let innerRect = CGRect(
            x: x + thickness,
            y: y + thickness,
            width: max(0, width - thickness * 2),
            height: max(0, height - thickness * 2)
        )
        guard innerRect.width > 0, innerRect.height > 0 else { return solid }
        let transparent = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: innerRect)
        return transparent.composited(over: solid)
    }

    private func formatGPS(lat: Double, lon: Double) -> String {
        guard lat != 0.0 || lon != 0.0 else { return "105° 46.116' E, 21° 2.541' N" }
        let latRef = lat >= 0 ? "N" : "S"
        let lonRef = lon >= 0 ? "E" : "W"

        let absLat = abs(lat)
        let absLon = abs(lon)

        let latDeg = Int(absLat)
        let latMin = (absLat - Double(latDeg)) * 60.0

        let lonDeg = Int(absLon)
        let lonMin = (absLon - Double(lonDeg)) * 60.0

        return String(format: "%03d° %06.3f' %@, %02d° %06.3f' %@", lonDeg, lonMin, lonRef, latDeg, latMin, latRef)
    }

    private func makePixelBufferPool(width: Int, height: Int) -> CVPixelBufferPool? {
        var pool: CVPixelBufferPool?
        let poolAttributes: [String: Any] = [kCVPixelBufferPoolMinimumBufferCountKey as String: 12]
        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttributes as CFDictionary, pixelBufferAttributes as CFDictionary, &pool)
        return pool
    }
}
