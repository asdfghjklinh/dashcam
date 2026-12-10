import CoreImage
import CoreGraphics
import UIKit
import AVFoundation

struct TelemetryData {
    var appName: String = "Dashcam"
    var timestampString: String = ""
    var speedKmh: Double = 0.0
    var speedUnit: String = "kmh"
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
    
    private lazy var badgeFont: UIFont = {
        UIFont(name: fontName, size: 22.0) ?? UIFont.boldSystemFont(ofSize: 22.0)
    }()
    
    private func distanceBadgeAttributes(isDanger: Bool) -> [NSAttributedString.Key: Any] {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.85)
        shadow.shadowOffset = CGSize(width: 1.5, height: 1.5)
        shadow.shadowBlurRadius = 3.0
        
        let textColor: UIColor = isDanger
        ? UIColor(red: 1.0, green: 0.15, blue: 0.15, alpha: 1.0) // Đỏ cảnh báo
        : UIColor(red: 0.0, green: 0.95, blue: 0.4, alpha: 1.0)  // Xanh an toàn
        
        return [
            .font: badgeFont,
            .foregroundColor: textColor,
            .shadow: shadow
        ]
    }
    
    private func cachedTextCIImage(key: String, text: String, attributes: [NSAttributedString.Key: Any]) -> CIImage? {
        if let existing = textCache[key] {
            return existing
        }
        if textCache.count > 128 {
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
    
    /// Xoay badge text theo hướng nhìn của người dùng (giống logic của info_text)
    private func rotateBadgeForViewer(_ badge: CIImage, orientation: AVCaptureVideoOrientation) -> CIImage {
        let bw = badge.extent.width
        let bh = badge.extent.height
        
        switch orientation {
        case .landscapeRight:
            return badge
                .transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
                .transformed(by: CGAffineTransform(translationX: bh, y: 0))
        case .landscapeLeft:
            return badge
                .transformed(by: CGAffineTransform(rotationAngle: -.pi / 2))
                .transformed(by: CGAffineTransform(translationX: 0, y: bw))
        case .portrait, .portraitUpsideDown:
            return badge
        @unknown default:
            return badge
        }
    }
    
    /// Tính vị trí (cx, cy) trong hệ buffer CIImage (gốc dưới-trái, y hướng lên)
    /// sao cho badge nằm ngay phía DƯỚI đáy box theo góc nhìn của người dùng.
    private func distanceBadgeBufferOrigin(
        bufferBox: CGRect,
        rotatedBadgeSize: CGSize,
        orientation: AVCaptureVideoOrientation,
        bufferWidth: CGFloat,
        bufferHeight: CGFloat
    ) -> CGPoint {
        let gap: CGFloat = 6.0
        let pad: CGFloat = 8.0
        let rw = rotatedBadgeSize.width
        let rh = rotatedBadgeSize.height
        
        let desiredX: CGFloat
        let desiredY: CGFloat
        
        switch orientation {
        case .landscapeLeft:
            // Dưới cạnh dưới của box = minX - rw - gap; canh bên trái của box = maxY - rh
            desiredX = bufferBox.minX - rw - gap
            desiredY = bufferBox.maxY - rh
            
        case .landscapeRight:
            // Dưới cạnh dưới của box = maxX + gap; canh bên trái của box = minY
            desiredX = bufferBox.maxX + gap
            desiredY = bufferBox.minY
            
        case .portrait, .portraitUpsideDown:
            // Dưới cạnh dưới của box = minY - rh - gap; canh bên trái của box = minX
            desiredX = bufferBox.minX
            desiredY = bufferBox.minY - rh - gap
            
        @unknown default:
            desiredX = bufferBox.minX
            desiredY = bufferBox.minY - rh - gap
        }
        
        let cx = max(pad, min(desiredX, bufferWidth - rw - pad))
        let cy = max(pad, min(desiredY, bufferHeight - rh - pad))
        return CGPoint(x: cx, y: cy)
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
        
        if telemetry.showBoundingBox || telemetry.showDistance {
            for object in detectedObjects {
                let bufferBox = mapNormalizedRectToBuffer(
                    normRect: object.rect,
                    orientation: orientation,
                    bufferWidth: wCG,
                    bufferHeight: hCG
                )
                
                guard bufferBox.width > 4.0, bufferBox.height > 4.0 else { continue }
                
                let boxColor = object.isDanger
                ? CIColor(red: 1.0, green: 0.15, blue: 0.15, alpha: 1.0) // Đỏ cảnh báo khi < ngưỡng an toàn
                : CIColor(red: 0.0, green: 0.95, blue: 0.4, alpha: 1.0)  // Xanh lá khi an toàn
                
                if telemetry.showBoundingBox {
                    if let borderImg = makeBoxBorderCIImage(
                        x: bufferBox.origin.x,
                        y: bufferBox.origin.y,
                        width: bufferBox.width,
                        height: bufferBox.height,
                        thickness: 4.0,
                        color: boxColor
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
                    
                    let attrs = distanceBadgeAttributes(isDanger: object.isDanger)
                    let dangerTag = object.isDanger ? "danger" : "safe"
                    let cacheKey = "dist_\(dangerTag)_\(distText)"
                    
                    if let rawBadge = cachedTextCIImage(
                        key: cacheKey,
                        text: distText,
                        attributes: attrs
                    ) {
                        let rotatedBadge = rotateBadgeForViewer(rawBadge, orientation: orientation)
                        let origin = distanceBadgeBufferOrigin(
                            bufferBox: bufferBox,
                            rotatedBadgeSize: rotatedBadge.extent.size,
                            orientation: orientation,
                            bufferWidth: wCG,
                            bufferHeight: hCG
                        )
                        let positionedBadge = rotatedBadge.transformed(
                            by: CGAffineTransform(translationX: origin.x, y: origin.y)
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
    
    // Chuyển rect chuẩn hóa [0..1] (hệ tọa độ ảnh đã xoay theo orientation, gốc trên-trái, y xuống dưới)
    // về tọa độ buffer (gốc dưới-trái, y hướng lên)
    private func mapNormalizedRectToBuffer(
        normRect: CGRect,
        orientation: AVCaptureVideoOrientation,
        bufferWidth: CGFloat,
        bufferHeight: CGFloat
    ) -> CGRect {
        let x0 = normRect.origin.x
        let y0 = normRect.origin.y
        let w0 = normRect.size.width
        let h0 = normRect.size.height
        
        switch orientation {
        case .landscapeLeft:   // ảnh đứng = buffer xoay CCW
            return CGRect(x: (1.0 - (y0 + h0)) * bufferWidth,
                          y: (1.0 - (x0 + w0)) * bufferHeight,
                          width: h0 * bufferWidth,
                          height: w0 * bufferHeight)
        case .landscapeRight:  // ảnh đứng = buffer xoay CW
            return CGRect(x: y0 * bufferWidth,
                          y: x0 * bufferHeight,
                          width: h0 * bufferWidth,
                          height: w0 * bufferHeight)
            
        case .portrait, .portraitUpsideDown:
            let bx = x0 * bufferWidth
            let by = (1.0 - (y0 + h0)) * bufferHeight
            let bw = w0 * bufferWidth
            let bh = h0 * bufferHeight
            return CGRect(x: bx, y: by, width: bw, height: bh)
            
        @unknown default:
            let bx = x0 * bufferWidth
            let by = (1.0 - (y0 + h0)) * bufferHeight
            let bw = w0 * bufferWidth
            let bh = h0 * bufferHeight
            return CGRect(x: bx, y: by, width: bw, height: bh)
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
        let t = min(thickness, width * 0.5, height * 0.5)
        guard t > 0 else { return nil }
        
        let base = CIImage(color: color)
        let bottom = base.cropped(to: CGRect(x: x, y: y, width: width, height: t))
        let top = base.cropped(to: CGRect(x: x, y: y + height - t, width: width, height: t))
        let left = base.cropped(to: CGRect(x: x, y: y + t, width: t, height: max(0, height - 2 * t)))
        let right = base.cropped(to: CGRect(x: x + width - t, y: y + t, width: t, height: max(0, height - 2 * t)))
        
        return top
            .composited(over: bottom)
            .composited(over: left)
            .composited(over: right)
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
            let rotated = rotateBadgeForViewer(badge, orientation: .landscapeRight)
            let cx = bufferWidth - vyTop - bh
            let cy = vxLeft
            return rotated.transformed(by: CGAffineTransform(translationX: cx, y: cy))
            
        case .landscapeLeft:
            let rotated = rotateBadgeForViewer(badge, orientation: .landscapeLeft)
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
