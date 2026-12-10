import Foundation
import AVFoundation
import UIKit
import TensorFlowLite

struct DetectedObject {
    let rect: CGRect
    let label: String
    let confidence: Float
    let distanceMeters: Float
    var isDanger: Bool = false // Đánh dấu xe vi phạm khoảng cách an toàn
}

private struct AnchorBox {
    let cy: Float
    let cx: Float
    let h: Float
    let w: Float
}

private struct LetterboxInfo {
    let scale: CGFloat
    let offsetX: CGFloat
    let offsetY: CGFloat
    let contentWidth: CGFloat
    let contentHeight: CGFloat
    let canvasWidth: CGFloat
    let canvasHeight: CGFloat
}

class TFLiteDetector {
    private var interpreter: Interpreter?
    var onObjectsDetected: (([DetectedObject]) -> Void)?
    
    private let processingQueue = DispatchQueue(label: "com.dashcam.tflite.processing", qos: .userInitiated)
    private var isProcessing = false
    
    private let numAnchors = 19206
    private let numClasses = 90
    private let confidenceThreshold: Float = 0.32
    private let iouThreshold: Float = 0.40
    
    // Điều chỉnh độ chi tiết khoảng cách: 1.0 (từng 1m), 2.0 (từng 2m), 5.0 (từng 5m)
    private let distanceStepMeters: Float = 0.5
    
    // Hiệu chuẩn tiêu cự thực tế cho camera iPhone góc rộng (1x)
    // Bạn có thể tinh chỉnh hệ số này (thường từ 750 - 950) theo thực tế đo trên đường
    private let focalLengthFactor: CGFloat = 0.85
    private let realVehicleHeightMeters: CGFloat = 1.55
    
    // Ngưỡng loại bỏ xe quá xa (trên 115m không cần vẽ khung/cảnh báo)
    private let maxTrackingDistanceMeters: Float = 115.0
    
    private var rgbFloatBuffer = [Float32](repeating: 0, count: 320 * 320 * 3)
    private var rgbaPixelBuffer = [UInt8](repeating: 0, count: 320 * 320 * 4)
    
    private lazy var anchors: [AnchorBox] = Self.generateEfficientDetAnchors()
    
    private var lastLandscapeLetterbox: LetterboxInfo?
    
    private let ciContext: CIContext = {
        if #available(iOS 16.0, *) {
            return CIContext(options: [
                .useSoftwareRenderer: false,
                .cacheIntermediates: false
            ])
        } else {
            return CIContext(options: [.useSoftwareRenderer: false])
        }
    }()
    
    init() {
        setupTFLiteDynamic()
        _ = anchors
    }
    
    private func setupTFLiteDynamic() {
        guard let modelPath = Bundle.main.path(forResource: "efficientdet_lite0", ofType: "tflite") else {
            print("⚠️ [TFLite] Không tìm thấy file efficientdet_lite0.tflite")
            return
        }
        
        var options = Interpreter.Options()
        var delegates: [Delegate] = []
        
        if #available(iOS 16.0, *) {
            var metalOptions = MetalDelegate.Options()
            metalOptions.isPrecisionLossAllowed = true
            metalOptions.waitType = .passive
            delegates.append(MetalDelegate(options: metalOptions))
        } else {
            options.threadCount = min(4, ProcessInfo.processInfo.activeProcessorCount)
        }
        
        do {
            interpreter = try Interpreter(modelPath: modelPath, options: options, delegates: delegates)
            try interpreter?.allocateTensors()
        } catch {
            print("❌ [TFLite] Lỗi khởi tạo Interpreter: \(error)")
        }
    }
    
    private static func generateEfficientDetAnchors() -> [AnchorBox] {
        let gridSizes: [Int] = [40, 20, 10, 5, 3]
        let strides: [Float] = [8.0, 16.0, 32.0, 64.0, 128.0]
        let inputSize: Float = 320.0
        let anchorScale: Float = 4.0
        
        let scaleMultipliers: [Float] = [1.0, pow(2.0, 1.0 / 3.0), pow(2.0, 2.0 / 3.0)]
        let aspectRatios: [(wRatio: Float, hRatio: Float)] = [
            (1.0, 1.0),
            (sqrt(2.0), 1.0 / sqrt(2.0)),
            (1.0 / sqrt(2.0), sqrt(2.0))
        ]
        
        var result: [AnchorBox] = []
        result.reserveCapacity(19206)
        
        for levelIdx in 0..<gridSizes.count {
            let grid = gridSizes[levelIdx]
            let stride = strides[levelIdx]
            let baseSize = stride * anchorScale
            
            for gy in 0..<grid {
                for gx in 0..<grid {
                    let cy = ((Float(gy) + 0.5) * stride) / inputSize
                    let cx = ((Float(gx) + 0.5) * stride) / inputSize
                    
                    for s in scaleMultipliers {
                        let scaled = baseSize * s
                        for ar in aspectRatios {
                            let h = min(1.0, (scaled * ar.hRatio) / inputSize)
                            let w = min(1.0, (scaled * ar.wRatio) / inputSize)
                            result.append(AnchorBox(cy: cy, cx: cx, h: h, w: w))
                        }
                    }
                }
            }
        }
        return result
    }
    
    private func sigmoid(_ x: Float) -> Float {
        if x >= 0 {
            let z = exp(-x)
            return 1.0 / (1.0 + z)
        } else {
            let z = exp(x)
            return z / (1.0 + z)
        }
    }
    
    private func normalizeScore(_ raw: Float) -> Float {
        return (raw < 0.0 || raw > 1.0) ? sigmoid(raw) : raw
    }
    
    private func labelForCocoClass(_ classId: Int) -> String? {
        // Bỏ Pedestrian (0) vì mục tiêu là cảnh báo đuôi xe trên cao tốc
        switch classId {
        case 2: return "Car"
        case 3: return "Motorcycle"
        case 5: return "Bus"
        case 7: return "Truck"
        default: return nil
        }
    }
    
    // 1. Lọc bỏ taplo của chính xe mình
    private func isOwnDashboardOrHood(rect: CGRect) -> Bool {
        // Taplo nằm sát đáy khung hình (bottom > 0.88) và trải ngang rộng hoặc dẹt ở đáy
        if rect.maxY > 0.90 && rect.width > 0.65 {
            return true
        }
        // Vùng 10% dưới cùng sát kính lái
        if rect.minY > 0.86 {
            return true
        }
        return false
    }
    
    // 2. Kiểm tra tâm đuôi xe (điểm tiếp xúc mặt đường) có nằm trong hình thang làn đường cùng chiều không
    // Giúp loại bỏ xe chạy ngược chiều bên trái và xe bên lề đường ngoài cao tốc
    private func isInSameDirectionLaneROI(rect: CGRect, orientation: AVCaptureVideoOrientation) -> Bool {
        let isLandscape = (orientation == .landscapeLeft || orientation == .landscapeRight)
        let bottomCenterX = rect.midX
        let bottomY = rect.maxY // Điểm chạm mặt đường của đuôi xe (0 = đỉnh ảnh, 1 = đáy ảnh)
        
        // Bỏ qua vật thể lơ lửng trên trời (biển báo, cầu vượt) hoặc quá sát taplo
        guard bottomY >= 0.25 && bottomY <= 0.95 else {
            return false
        }
        
        // Nội suy tuyến tính theo chiều dọc y từ đường chân trời (y = 0.32) xuống đáy kính lái (y = 0.92)
        // Tại y = 0.32 (xa): hành lang làn đường hẹp [0.36 ... 0.68] (lệch nhẹ sang phải do lái xe bên phải)
        // Tại y = 0.92 (gần): hành lang làn đường mở rộng [0.12 ... 0.90]
        let t = ((bottomY - 0.25) / (0.95 - 0.25)).clamped(to: 0...1)
        let minStart: CGFloat = isLandscape ? 0.25 : 0.36
        let maxStart: CGFloat = isLandscape ? 0.78 : 0.68
        let minEnd: CGFloat = isLandscape ? 0.05 : 0.12
        let maxEnd: CGFloat = isLandscape ? 0.96 : 0.90
        
        let minAllowedX = minStart * (1.0 - t) + minEnd * t
        let maxAllowedX = maxStart * (1.0 - t) + maxEnd * t
        
        return bottomCenterX >= minAllowedX && bottomCenterX <= maxAllowedX
    }
    
    // Ước lượng khoảng cách dựa trên tỷ lệ chiều cao chuẩn hóa của đuôi xe
    private func estimateDistanceMeters(boxHeightNormalized: CGFloat, label: String) -> Float {
        let validBoxHeight = max(0.015, boxHeightNormalized)
        // Xe tải / xe buýt cao hơn xe con nên dùng chiều cao tham chiếu lớn hơn
        let objectHeight: CGFloat = (label == "Bus" || label == "Truck") ? 2.8 : realVehicleHeightMeters
        let rawDistance = (focalLengthFactor * objectHeight) / validBoxHeight
        guard rawDistance.isFinite, !rawDistance.isNaN else { return 50.0 }
        return Float(max(1.0, min(rawDistance, 150.0)))
    }
    
    /// Làm tròn khoảng cách theo bước nhảy (ví dụ: 1.0, 2.0, 5.0 mét)
    /// Ví dụ step = 2.0: 49.3 -> 50.0, 47.6 -> 48.0, 51.4 -> 52.0
    private func quantizeDistance(_ meters: Float, stepMeters: Float = 2.0) -> Float {
        guard stepMeters > 0, meters.isFinite else { return meters }
        return (meters / stepMeters).rounded() * stepMeters
    }
    
    private func iou(_ a: CGRect, _ b: CGRect) -> Float {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0.0 }
        let interArea = inter.width * inter.height
        let unionArea = a.width * a.height + b.width * b.height - interArea
        guard unionArea > 0 else { return 0.0 }
        return Float(interArea / unionArea)
    }
    
    private func nonMaxSuppression(_ candidates: [DetectedObject], iouThreshold: Float, maxResults: Int) -> [DetectedObject] {
        let sorted = candidates.sorted { $0.confidence > $1.confidence }
        var selected: [DetectedObject] = []
        
        for item in sorted {
            var overlapped = false
            for chosen in selected {
                if iou(item.rect, chosen.rect) > iouThreshold {
                    overlapped = true
                    break
                }
            }
            if !overlapped {
                selected.append(item)
                if selected.count >= maxResults {
                    break
                }
            }
        }
        return selected
    }
    
    func processFrame(pixelBuffer: CVPixelBuffer, orientation: AVCaptureVideoOrientation = .portrait) {
        guard let interpreter = interpreter else { return }
        guard !isProcessing else { return }
        isProcessing = true
        
        processingQueue.async { [weak self] in
            defer { self?.isProcessing = false }
            guard let self = self else { return }
            
            guard let inputData = self.extractRGBDataAdaptive(
                from: pixelBuffer,
                orientation: orientation,
                width: 320,
                height: 320
            ) else {
                return
            }
            
            do {
                try interpreter.copy(inputData, toInputAt: 0)
                try interpreter.invoke()
                
                guard interpreter.outputTensorCount >= 2 else { return }
                
                let scoresArray = try interpreter.output(at: 0).data.toArray(type: Float32.self)
                let boxesArray = try interpreter.output(at: 1).data.toArray(type: Float32.self)
                
                let totalAnchors = min(
                    self.numAnchors,
                    self.anchors.count,
                    scoresArray.count / self.numClasses,
                    boxesArray.count / 4
                )
                var candidates: [DetectedObject] = []
                
                let isLandscape = (orientation == .landscapeLeft || orientation == .landscapeRight)
                let letterbox = isLandscape ? self.lastLandscapeLetterbox : nil
                
                for anchorIdx in 0..<totalAnchors {
                    let scoreBase = anchorIdx * self.numClasses
                    var bestScore: Float = 0.0
                    var bestClass: Int = -1
                    
                    for cls in 0..<self.numClasses {
                        let s = self.normalizeScore(scoresArray[scoreBase + cls])
                        if s > bestScore {
                            bestScore = s
                            bestClass = cls
                        }
                    }
                    
                    guard bestScore >= self.confidenceThreshold,
                          let label = self.labelForCocoClass(bestClass) else {
                        continue
                    }
                    
                    let boxBase = anchorIdx * 4
                    let ty = boxesArray[boxBase + 0].clamped(to: -4.0...4.0)
                    let tx = boxesArray[boxBase + 1].clamped(to: -4.0...4.0)
                    let th = boxesArray[boxBase + 2].clamped(to: -4.0...2.0)
                    let tw = boxesArray[boxBase + 3].clamped(to: -4.0...2.0)
                    
                    let anchor = self.anchors[anchorIdx]
                    let decCy = ty * anchor.h + anchor.cy
                    let decCx = tx * anchor.w + anchor.cx
                    let decH = exp(th) * anchor.h
                    let decW = exp(tw) * anchor.w
                    
                    var xMin = CGFloat(decCx - decW * 0.5)
                    var yMin = CGFloat(decCy - decH * 0.5)
                    var xMax = CGFloat(decCx + decW * 0.5)
                    var yMax = CGFloat(decCy + decH * 0.5)
                    
                    if let lb = letterbox {
                        let pxXMin = xMin * lb.canvasWidth - lb.offsetX
                        let pxYMin = yMin * lb.canvasHeight - lb.offsetY
                        let pxXMax = xMax * lb.canvasWidth - lb.offsetX
                        let pxYMax = yMax * lb.canvasHeight - lb.offsetY
                        
                        xMin = (pxXMin / lb.contentWidth).clamped(to: 0...1)
                        yMin = (pxYMin / lb.contentHeight).clamped(to: 0...1)
                        xMax = (pxXMax / lb.contentWidth).clamped(to: 0...1)
                        yMax = (pxYMax / lb.contentHeight).clamped(to: 0...1)
                    } else {
                        xMin = xMin.clamped(to: 0...1)
                        yMin = yMin.clamped(to: 0...1)
                        xMax = xMax.clamped(to: 0...1)
                        yMax = yMax.clamped(to: 0...1)
                    }
                    
                    let w = xMax - xMin
                    let h = yMax - yMin
                    
                    // Lọc box nhiễu quá nhỏ hoặc lỗi tràn khung
                    guard w > 0.025, h > 0.025, !(w > 0.90 && h > 0.90) else { continue }
                    
                    let rect = CGRect(x: xMin, y: yMin, width: w, height: h)
                    
                    // Lọc taplo xe mình
                    if self.isOwnDashboardOrHood(rect: rect) { continue }
                    
                    // Lọc xe ngược chiều và xe ngoài làn đường cao tốc theo hướng khung hình
                    if !self.isInSameDirectionLaneROI(rect: rect, orientation: orientation) { continue }
                    
                    let rawDistance = self.estimateDistanceMeters(boxHeightNormalized: h, label: label)
                    let distance = self.quantizeDistance(rawDistance, stepMeters: self.distanceStepMeters)
                    
                    // Bỏ qua các xe ở quá xa (> 115m)
                    guard distance <= self.maxTrackingDistanceMeters else { continue }
                    
                    candidates.append(DetectedObject(
                        rect: rect,
                        label: label,
                        confidence: bestScore,
                        distanceMeters: distance
                    ))
                }
                
                let finalObjects = self.nonMaxSuppression(
                    candidates,
                    iouThreshold: self.iouThreshold,
                    maxResults: 6
                )
                self.onObjectsDetected?(finalObjects)
            } catch {
                print("❌ [TFLite] Lỗi Invoke: \(error)")
            }
        }
    }
    
    private func orientedCIImage(from pixelBuffer: CVPixelBuffer, orientation: AVCaptureVideoOrientation) -> CIImage {
        let base = CIImage(cvPixelBuffer: pixelBuffer)
        let rotated: CIImage
        
        switch orientation {
        case .landscapeRight:
            rotated = base.transformed(by: CGAffineTransform(rotationAngle: -.pi / 2)) // CW
        case .landscapeLeft:
            rotated = base.transformed(by: CGAffineTransform(rotationAngle:  .pi / 2)) // CCW
            
        default:
            rotated = base
        }
        
        let origin = rotated.extent.origin
        return rotated.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }
    
    private func extractRGBDataAdaptive(
        from pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        width: Int,
        height: Int
    ) -> Data? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        
        let isLandscape = (orientation == .landscapeLeft || orientation == .landscapeRight)
        let oriented = orientedCIImage(from: pixelBuffer, orientation: orientation)
        let srcW = max(1.0, oriented.extent.width)
        let srcH = max(1.0, oriented.extent.height)
        let targetW = CGFloat(width)
        let targetH = CGFloat(height)
        
        let finalCIImage: CIImage
        
        if isLandscape {
            // Hướng ngang: giữ đúng tỷ lệ (aspectFit) + nền đen vào khung width x height
            let scale = min(targetW / srcW, targetH / srcH)
            let scaledW = srcW * scale
            let scaledH = srcH * scale
            let offsetX = (targetW - scaledW) * 0.5
            let offsetY = (targetH - scaledH) * 0.5
            
            self.lastLandscapeLetterbox = LetterboxInfo(
                scale: scale,
                offsetX: offsetX,
                offsetY: offsetY,
                contentWidth: max(1.0, scaledW),
                contentHeight: max(1.0, scaledH),
                canvasWidth: targetW,
                canvasHeight: targetH
            )
            
            let fitted = oriented
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))
            
            let blackBg = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1))
                .cropped(to: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            
            finalCIImage = fitted.composited(over: blackBg)
        } else {
            // Hướng dọc: xử lý bình thường như cũ
            self.lastLandscapeLetterbox = nil
            let scaleX = targetW / srcW
            let scaleY = targetH / srcH
            let resized = oriented.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            finalCIImage = resized.transformed(
                by: CGAffineTransform(translationX: -resized.extent.origin.x, y: -resized.extent.origin.y)
            )
        }
        
        guard let cgImage = self.ciContext.createCGImage(
            finalCIImage,
            from: CGRect(x: 0, y: 0, width: width, height: height)
        ) else {
            return nil
        }
        
        let pixelCount = width * height
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let cgContext = CGContext(
            data: &rgbaPixelBuffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        
        cgContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        
#if DEBUG_ADMOB
        if let data = UIImage(cgImage: cgImage).pngData() {
            let isOrientationText = (orientation == .portrait) ? "_THANG_DUNG" :
            (orientation == .landscapeLeft) ? "_NGANG_TRAI" :
            (orientation == .landscapeRight) ? "_NGANG_PHAI" : ""
            
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "HH_mm_ss.SS"
            
            let fileName = "\(formatter.string(from: Date()))_det_input\(isOrientationText).png"
            try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(fileName))
        }
#endif
        
        let inv255: Float32 = 1.0 / 255.0
        for i in 0..<pixelCount {
            let baseRGBA = i * 4
            let baseRGB = i * 3
            rgbFloatBuffer[baseRGB + 0] = Float32(rgbaPixelBuffer[baseRGBA + 0]) * inv255
            rgbFloatBuffer[baseRGB + 1] = Float32(rgbaPixelBuffer[baseRGBA + 1]) * inv255
            rgbFloatBuffer[baseRGB + 2] = Float32(rgbaPixelBuffer[baseRGBA + 2]) * inv255
        }
        
        return rgbFloatBuffer.withUnsafeBufferPointer { buffer in
            Data(buffer: buffer)
        }
    }
}

private extension Comparable {
    func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}

extension Data {
    func toArray<T>(type: T.Type) -> [T] {
        return self.withUnsafeBytes {
            guard let baseAddress = $0.baseAddress else { return [] }
            let pointer = baseAddress.assumingMemoryBound(to: T.self)
            return Array(UnsafeBufferPointer(start: pointer, count: self.count / MemoryLayout<T>.size))
        }
    }
}
