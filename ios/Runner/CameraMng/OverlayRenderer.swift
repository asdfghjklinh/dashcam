// File: Runner/CameraMng/OverlayRenderer.swift
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import UIKit

// MARK: - TelemetryData

/// Số liệu hiển thị trên video (góc chữ + khung xe). Renderer chỉ biết struct này.
struct TelemetryData {
    var appName: String = "aDashcam"
    var timestampString: String = ""
    var speedKmh: Double = 0.0
    var speedUnit: String = "kmh"
    var latitude: Double = 0.0
    var longitude: Double = 0.0
    var showBoundingBox: Bool = true       // Khung quanh xe (xanh / đỏ khi vi phạm)
    var showDistance: Bool = true          // Nhãn khoảng cách, dưới khung
    var fontLevel: OverlayFontLevel = .medium   // Cỡ chữ overlay do Dart chọn (isFontSize)
    var showStopTime: Bool = false         // Nhãn thời gian dừng, trên khung
    var stopTimeSeconds: Double? = nil     // Thời gian ước lượng dừng được sau khi đạp phanh (nil: chưa đủ tốc độ)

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

// MARK: - OverlayTextConfig

/// Mức cỡ chữ do Dart chọn (key `isFontSize`): "small" | "medium" | "large" (hoặc số 0 | 1 | 2). Mặc định medium.
enum OverlayFontLevel: Int {
    case small = 0, medium, large

    init(dartValue: Any?) {
        if let s = dartValue as? String {
            let k = s.lowercased()
            if k.contains("small") { self = .small; return }
            if k.contains("large") { self = .large; return }
            if k.contains("medium") { self = .medium; return }
            if let n = Int(k), let l = OverlayFontLevel(rawValue: n) { self = l; return }
        } else if let n = (dartValue as? NSNumber)?.intValue, let l = OverlayFontLevel(rawValue: n) {
            self = l; return
        }
        self = .medium
    }
}

/// Cỡ chữ overlay theo TỶ LỆ khung hình, không phụ thuộc độ phân giải (480p / 720p / 1080p / 4K trông cùng cỡ).
/// Cỡ chữ (pixel) = % × cạnh NGẮN của khung hình theo chiều người xem (dọc: bề ngang; ngang: bề cao).
/// Tất cả các số dưới đây là để bạn chỉnh và thử.
enum OverlayTextConfig {
    // Theo mức cỡ chữ [small, medium, large]
    static var portraitUpPercent: [CGFloat] = [2.6, 3.2, 3.8]   // Quay dọc, dòng TRÊN (ngày giờ + toạ độ): % bề ngang
    static var labelRatio: [CGFloat] = [0.8, 1.0, 1.2]          // Nhãn quanh khung xe = chữ dòng trên × hệ số (quay dọc)

    // Độ lệch (cùng đơn vị %, hệ số nhãn cộng thẳng vào); 0 = bằng nhau
    static var downExtraPercent: CGFloat = 1.0          // Dòng DƯỚI (tên app + tốc độ) lớn hơn dòng trên chừng này
    static var landscapeExtraPercent: CGFloat = 0.5     // Quay ngang lớn hơn quay dọc chừng này (áp cho cả dòng trên và dưới)
    static var landscapeLabelRatioExtra: CGFloat = 0.0  // Hệ số nhãn khi quay ngang cộng thêm chừng này

    static var paddingPercent: [CGFloat] = [5.0, 4.0, 3.0]   // Lề từ chữ tới mép khung hình (% cạnh ngắn) theo [small, medium, large]; cùng mức thì cố định cho cả 4 góc

    static func padding(level: OverlayFontLevel, viewWidth: CGFloat, viewHeight: CGFloat) -> CGFloat {
        (min(viewWidth, viewHeight) * paddingPercent[level.rawValue] / 100.0).rounded()
    }

    static let minFontSize: CGFloat = 10                // Chặn dưới để video rất nhỏ vẫn đọc được

    struct Sizes { let up: CGFloat; let down: CGFloat; let label: CGFloat }

    static func sizes(level: OverlayFontLevel, isLandscape: Bool, viewWidth: CGFloat, viewHeight: CGFloat) -> Sizes {
        let base = isLandscape ? viewHeight : viewWidth
        let upPercent = portraitUpPercent[level.rawValue] + (isLandscape ? landscapeExtraPercent : 0)
        let downPercent = upPercent + downExtraPercent
        let ratio = labelRatio[level.rawValue] + (isLandscape ? landscapeLabelRatioExtra : 0)
        let up = max(minFontSize, (base * upPercent / 100.0).rounded())
        let down = max(minFontSize, (base * downPercent / 100.0).rounded())
        return Sizes(up: up, down: down, label: max(minFontSize, (up * ratio).rounded()))
    }
}

// MARK: - TelemetryOverlayRenderer

class TelemetryOverlayRenderer {
    private let context = CIContext.dashcamGPU()
    private let fontName = "HelveticaNeue-Bold"
    private var pixelBufferPool: CVPixelBufferPool?
    private var cachedPoolWidth: Int = 0
    private var cachedPoolHeight: Int = 0

    private var textCache: [String: CIImage] = [:]

    // Cache lớp phủ làn đường: chỉ dựng lại khi làn đổi (~6 lần/giây), không phải mỗi frame
    private var laneCache: (version: Int, orientation: AVCaptureVideoOrientation, width: Int, height: Int, image: CIImage)?

    private static let safeColor = (r: 0.0, g: 0.95, b: 0.4)
    private static let dangerColor = (r: 1.0, g: 0.15, b: 0.15)

    /// Cỡ chữ góc (pixel) của frame đang vẽ; tính lại mỗi frame từ độ phân giải + hướng (xem OverlayTextConfig)
    private var fontUp: CGFloat = 28.0          // Dòng trên (ngày giờ + toạ độ)
    private var fontDown: CGFloat = 28.0        // Dòng dưới (tên app + tốc độ)
    private var labelFontSize: CGFloat = 22.0   // Nhãn quanh khung xe
    private var fitCache: [String: CGFloat] = [:]
    private var textInsets: [String: CGSize] = [:]      // Phần đệm trong suốt quanh chữ của từng ảnh chữ (để căn chữ thật sát lề)
    private var attributesCache: [String: [NSAttributedString.Key: Any]] = [:]

    /// Chữ góc (ngày giờ, toạ độ, tên app, tốc độ): trắng, đổ bóng theo tỷ lệ cỡ chữ
    private func cornerAttributes(size: CGFloat) -> [NSAttributedString.Key: Any] {
        let key = "corner_\(Int(size))"
        if let a = attributesCache[key] { return a }
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.9)
        shadow.shadowOffset = CGSize(width: size * 0.07, height: size * 0.07)
        shadow.shadowBlurRadius = size * 0.14
        let a: [NSAttributedString.Key: Any] = [
            .font: UIFont(name: fontName, size: size) ?? UIFont.boldSystemFont(ofSize: size),
            .foregroundColor: UIColor.white,
            .shadow: shadow
        ]
        attributesCache[key] = a
        return a
    }

    /// Nhãn khoảng cách / thời gian dừng: xanh (an toàn) hoặc đỏ (nguy hiểm)
    private func badgeAttributes(isDanger: Bool) -> [NSAttributedString.Key: Any] {
        let size = labelFontSize
        let key = "badge_\(isDanger ? "d" : "s")_\(Int(size))"
        if let a = attributesCache[key] { return a }
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.85)
        shadow.shadowOffset = CGSize(width: size * 0.07, height: size * 0.07)
        shadow.shadowBlurRadius = size * 0.14

        let c = isDanger ? Self.dangerColor : Self.safeColor
        let a: [NSAttributedString.Key: Any] = [
            .font: UIFont(name: fontName, size: size) ?? UIFont.boldSystemFont(ofSize: size),
            .foregroundColor: UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1.0),
            .shadow: shadow
        ]
        attributesCache[key] = a
        return a
    }

    private func cachedTextCIImage(key: String, text: String, attributes: [NSAttributedString.Key: Any]) -> CIImage? {
        if let existing = textCache[key] {
            return existing
        }
        if textCache.count > 128 {
            textCache.removeAll(keepingCapacity: true)
            textInsets.removeAll(keepingCapacity: true)
        }

        let attr = NSAttributedString(string: text, attributes: attributes)
        let strSize = attr.size()
        let padX = max(4, ceil(strSize.height * 0.3))     // Đệm cho bóng chữ, theo cỡ chữ
        let padY = max(3, ceil(strSize.height * 0.2))
        let w = max(1, Int(ceil(strSize.width + 2 * padX)))
        let h = max(1, Int(ceil(strSize.height + 2 * padY)))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
        let img = renderer.image { _ in
            attr.draw(at: CGPoint(x: padX, y: padY))
        }
        guard let cgImg = img.cgImage else { return nil }

        let rawCI = CIImage(cgImage: cgImg)
        let normalizedCI = rawCI.transformed(
            by: CGAffineTransform(translationX: -rawCI.extent.origin.x, y: -rawCI.extent.origin.y)
        )
        textCache[key] = normalizedCI
        textInsets[key] = CGSize(width: padX, height: padY)
        return normalizedCI
    }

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
        default:
            return badge
        }
    }

    /// Nhãn (khoảng cách / thời gian dừng) đã xoay đúng chiều người xem và đặt cạnh khung xe.
    private func labelLayer(
        text: String,
        prefix: String,
        isDanger: Bool,
        bufferBox: CGRect,
        above: Bool,
        orientation: AVCaptureVideoOrientation,
        bufferWidth: CGFloat,
        bufferHeight: CGFloat
    ) -> CIImage? {
        let key = "\(prefix)_\(isDanger ? "danger" : "safe")_\(Int(labelFontSize))_\(text)"
        guard let rawBadge = cachedTextCIImage(
            key: key,
            text: text,
            attributes: badgeAttributes(isDanger: isDanger)
        ) else { return nil }

        let rotated = rotateBadgeForViewer(rawBadge, orientation: orientation)
        let origin = distanceBadgeBufferOrigin(
            bufferBox: bufferBox,
            rotatedBadgeSize: rotated.extent.size,
            orientation: orientation,
            above: above,
            bufferWidth: bufferWidth,
            bufferHeight: bufferHeight
        )
        return rotated.transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
    }

    /// `above` = phía TRÊN khung theo chiều người xem; ngược lại là phía dưới.
    private func distanceBadgeBufferOrigin(
        bufferBox: CGRect,
        rotatedBadgeSize: CGSize,
        orientation: AVCaptureVideoOrientation,
        above: Bool,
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
            desiredX = above ? bufferBox.maxX + gap : bufferBox.minX - rw - gap
            desiredY = bufferBox.maxY - rh
        case .landscapeRight:
            desiredX = above ? bufferBox.minX - rw - gap : bufferBox.maxX + gap
            desiredY = bufferBox.minY
        default:
            desiredX = bufferBox.minX
            desiredY = above ? bufferBox.maxY + gap : bufferBox.minY - rh - gap
        }

        return CGPoint(
            x: max(pad, min(desiredX, bufferWidth - rw - pad)),
            y: max(pad, min(desiredY, bufferHeight - rh - pad))
        )
    }

    func renderOverlay(
        on pixelBuffer: CVPixelBuffer,
        detectedObjects: [DetectedObject],
        telemetry: TelemetryData,
        orientation: AVCaptureVideoOrientation,
        laneOverlay: LaneOverlayShape? = nil
    ) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let wCG = CGFloat(width)
        let hCG = CGFloat(height)

        var composite = CIImage(cvPixelBuffer: pixelBuffer)

        let isLandscapeView = FrameGeometry.isLandscape(orientation)
        let sizes = OverlayTextConfig.sizes(
            level: telemetry.fontLevel,
            isLandscape: isLandscapeView,
            viewWidth: isLandscapeView ? hCG : wCG,
            viewHeight: isLandscapeView ? wCG : hCG
        )
        fontUp = sizes.up
        fontDown = sizes.down
        labelFontSize = sizes.label

        // Lớp phủ làn đường (xanh dương nhạt, trong suốt) nằm dưới khung xe
        if let lane = laneOverlay,
           let laneImage = laneOverlayImage(lane, orientation: orientation, bufferWidth: width, bufferHeight: height) {
            composite = laneImage.composited(over: composite)
        }

        if telemetry.showBoundingBox || telemetry.showDistance || (telemetry.showStopTime && telemetry.stopTimeSeconds != nil) {
            let isMetric = telemetry.speedUnit != "mph"

            for object in detectedObjects {
                let bufferBox = mapNormalizedRectToBuffer(
                    normRect: object.rect,
                    orientation: orientation,
                    bufferWidth: wCG,
                    bufferHeight: hCG
                )
                guard bufferBox.width > 4.0, bufferBox.height > 4.0 else { continue }

                if telemetry.showBoundingBox {
                    let c = object.isDanger ? Self.dangerColor : Self.safeColor
                    if let borderImg = makeBoxBorderCIImage(
                        x: bufferBox.origin.x,
                        y: bufferBox.origin.y,
                        width: bufferBox.width,
                        height: bufferBox.height,
                        thickness: 4.0,
                        color: CIColor(red: c.r, green: c.g, blue: c.b, alpha: 1.0)
                    ) {
                        composite = borderImg.composited(over: composite)
                    }
                }

                if telemetry.showDistance {
                    let distValue = isMetric
                        ? Double(object.distanceMeters)
                        : Double(object.distanceMeters) * 3.28084
                    let distText = String(format: "%.1f %@", distValue, isMetric ? "m" : "ft")
                    if let layer = labelLayer(text: distText, prefix: "dist", isDanger: object.isDanger,
                                              bufferBox: bufferBox, above: false,
                                              orientation: orientation, bufferWidth: wCG, bufferHeight: hCG) {
                        composite = layer.composited(over: composite)
                    }
                }

                if telemetry.showStopTime, let st = telemetry.stopTimeSeconds {
                    let stopText = String(format: "%.1fs", st)
                    if let layer = labelLayer(text: stopText, prefix: "stop", isDanger: object.isDanger,
                                              bufferBox: bufferBox, above: true,
                                              orientation: orientation, bufferWidth: wCG, bufferHeight: hCG) {
                        composite = layer.composited(over: composite)
                    }
                }
            }
        }

        for layer in buildCornerTextLayers(
            telemetry: telemetry,
            orientation: orientation,
            bufferWidth: wCG,
            bufferHeight: hCG
        ) {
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

    // MARK: - Lớp phủ làn đường

    /// Vẽ đa giác làn (kéo dài tới chân trời) vào bitmap 1/4 kích thước buffer (chỉ khi làn đổi), Core Image phóng to lúc ghép.
    private func laneOverlayImage(
        _ shape: LaneOverlayShape,
        orientation: AVCaptureVideoOrientation,
        bufferWidth: Int,
        bufferHeight: Int
    ) -> CIImage? {
        if let c = laneCache, c.version == shape.version, c.orientation == orientation,
           c.width == bufferWidth, c.height == bufferHeight {
            return c.image
        }

        let q: CGFloat = 0.25
        let sw = max(8, Int(CGFloat(bufferWidth) * q))
        let sh = max(8, Int(CGFloat(bufferHeight) * q))
        let bw = CGFloat(bufferWidth)
        let bh = CGFloat(bufferHeight)

        guard let ctx = CGContext(
            data: nil, width: sw, height: sh, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }

        func toSmall(_ p: CGPoint) -> CGPoint {
            let b = mapNormalizedPointToBuffer(p, orientation: orientation, bufferWidth: bw, bufferHeight: bh)
            return CGPoint(x: b.x * CGFloat(sw) / bw, y: b.y * CGFloat(sh) / bh)
        }

        let leftPts = shape.left.map(toSmall)
        let rightPts = shape.right.map(toSmall)
        guard let first = leftPts.first else { return nil }

        // Vùng làn
        ctx.beginPath()
        ctx.move(to: first)
        for p in leftPts.dropFirst() { ctx.addLine(to: p) }
        for p in rightPts.reversed() { ctx.addLine(to: p) }
        ctx.closePath()
        ctx.setFillColor(CGColor(red: 0.35, green: 0.70, blue: 1.0, alpha: 0.28))   // xanh dương nhạt, trong suốt
        ctx.fillPath()

        // Hai vạch biên
        ctx.setStrokeColor(CGColor(red: 0.45, green: 0.78, blue: 1.0, alpha: 0.75))
        ctx.setLineWidth(2.0)
        for pts in [leftPts, rightPts] {
            guard let s = pts.first else { continue }
            ctx.beginPath()
            ctx.move(to: s)
            for p in pts.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        }

        guard let cg = ctx.makeImage() else { return nil }
        let image = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(scaleX: bw / CGFloat(sw), y: bh / CGFloat(sh)))
        laneCache = (shape.version, orientation, bufferWidth, bufferHeight, image)
        return image
    }

    // MARK: - Ánh xạ toạ độ

    /// Điểm chuẩn hoá của ảnh ĐỨNG THẲNG (gốc trên-trái, y xuống) -> toạ độ buffer (gốc dưới-trái, y lên).
    private func mapNormalizedPointToBuffer(
        _ p: CGPoint,
        orientation: AVCaptureVideoOrientation,
        bufferWidth: CGFloat,
        bufferHeight: CGFloat
    ) -> CGPoint {
        switch orientation {
        case .landscapeLeft:
            return CGPoint(x: (1.0 - p.y) * bufferWidth, y: (1.0 - p.x) * bufferHeight)
        case .landscapeRight:
            return CGPoint(x: p.y * bufferWidth, y: p.x * bufferHeight)
        default:
            return CGPoint(x: p.x * bufferWidth, y: (1.0 - p.y) * bufferHeight)
        }
    }

    /// Phải khớp với FrameGeometry.uprightImage:
    ///  - landscapeLeft : ảnh đứng = buffer xoay +90° (CCW)
    ///  - landscapeRight: ảnh đứng = buffer xoay -90° (CW)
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
        case .landscapeLeft:
            return CGRect(
                x: (1.0 - (y0 + h0)) * bufferWidth,
                y: (1.0 - (x0 + w0)) * bufferHeight,
                width: h0 * bufferWidth,
                height: w0 * bufferHeight
            )
        case .landscapeRight:
            return CGRect(
                x: y0 * bufferWidth,
                y: x0 * bufferHeight,
                width: h0 * bufferWidth,
                height: w0 * bufferHeight
            )
        default:
            return CGRect(
                x: x0 * bufferWidth,
                y: (1.0 - (y0 + h0)) * bufferHeight,
                width: w0 * bufferWidth,
                height: h0 * bufferHeight
            )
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
        let isLandscape = FrameGeometry.isLandscape(orientation)
        let viewWidth = isLandscape ? bufferHeight : bufferWidth
        let viewHeight = isLandscape ? bufferWidth : bufferHeight

        let gpsText = formatGPS(lat: telemetry.latitude, lon: telemetry.longitude)

        // Mỗi dòng 2 chữ cùng cỡ; nếu 2 chữ cộng lại rộng hơn khung hình thì thu nhỏ vừa đủ để không chồng nhau
        let padding = OverlayTextConfig.padding(level: telemetry.fontLevel, viewWidth: viewWidth, viewHeight: viewHeight)
        let sizeUp = fittedSize(fontUp, viewWidth: viewWidth, padding: padding, left: telemetry.timestampString, right: gpsText)
        let sizeDown = fittedSize(fontDown, viewWidth: viewWidth, padding: padding, left: telemetry.appName, right: telemetry.formattedSpeed)

        let items: [(key: String, text: String, corner: Corner, size: CGFloat)] = [
            ("ts_\(Int(sizeUp))_\(telemetry.timestampString)", telemetry.timestampString, .topLeft, sizeUp),
            ("gps_\(Int(sizeUp))_\(gpsText)", gpsText, .topRight, sizeUp),
            ("app_\(Int(sizeDown))_\(telemetry.appName)", telemetry.appName, .bottomLeft, sizeDown),
            ("spd_\(Int(sizeDown))_\(telemetry.formattedSpeed)", telemetry.formattedSpeed, .bottomRight, sizeDown)
        ]

        var layers: [CIImage] = []

        for item in items {
            guard let badge = cachedTextCIImage(
                key: item.key,
                text: item.text,
                attributes: cornerAttributes(size: item.size)
            ) else { continue }

            // Lề cố định (không phụ thuộc cỡ chữ); trừ phần đệm trong suốt của ảnh chữ để nét chữ thật sự cách mép đúng `padding`
            let inset = textInsets[item.key] ?? .zero
            let marginX = padding - inset.width
            let marginY = padding - inset.height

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
            return rotated.transformed(by: CGAffineTransform(translationX: bufferWidth - vyTop - bh, y: vxLeft))

        case .landscapeLeft:
            let rotated = rotateBadgeForViewer(badge, orientation: .landscapeLeft)
            return rotated.transformed(by: CGAffineTransform(translationX: vyTop, y: bufferHeight - vxLeft - bw))

        default:
            return badge.transformed(by: CGAffineTransform(translationX: vxLeft, y: bufferHeight - vyTop - bh))
        }
    }

    /// Thu nhỏ cỡ chữ (nếu cần) để `left` + khoảng cách + `right` vừa bề ngang khung hình. Kết quả nhớ theo khoá nên không đo lại mỗi frame.
    private func fittedSize(_ size: CGFloat, viewWidth: CGFloat, padding: CGFloat, left: String, right: String) -> CGFloat {
        let key = "\(Int(size))|\(Int(viewWidth))|\(Int(padding))|\(left)|\(right)"
        if let cached = fitCache[key] { return cached }
        let attrs = cornerAttributes(size: size)
        let total = NSAttributedString(string: left, attributes: attrs).size().width
            + NSAttributedString(string: right, attributes: attrs).size().width
        let available = viewWidth - 2 * padding - size      // trừ 2 lề + một khoảng trống giữa hai chữ
        var result = size
        if total > available, total > 0 { result = max(OverlayTextConfig.minFontSize, floor(size * available / total)) }
        if fitCache.count > 64 { fitCache.removeAll(keepingCapacity: true) }
        fitCache[key] = result
        return result
    }

    private func formatGPS(lat: Double, lon: Double) -> String {
        guard lat != 0.0 || lon != 0.0 else { return "Location Disabled" }
        let latRef = lat >= 0 ? "N" : "S"
        let lonRef = lon >= 0 ? "E" : "W"

        func degMin(_ value: Double) -> (Int, Double) {
            var deg = Int(abs(value))
            var min = ((abs(value) - Double(deg)) * 60.0 * 1000).rounded() / 1000    // Làm tròn 3 số lẻ trước, tránh ra "60.000"
            if min >= 60 { deg += 1; min = 0 }
            return (deg, min)
        }
        let (latDeg, latMin) = degMin(lat)
        let (lonDeg, lonMin) = degMin(lon)

        return String(format: "%02d°%06.3f'%@, %03d°%06.3f'%@", latDeg, latMin, latRef, lonDeg, lonMin, lonRef)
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
