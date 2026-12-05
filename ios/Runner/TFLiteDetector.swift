import Foundation
import AVFoundation
import UIKit
import TensorFlowLite

struct DetectedObject {
    let rect: CGRect
    let label: String
    let confidence: Float
    let distanceMeters: Float
}

class TFLiteDetector {
    private var interpreter: Interpreter?
    var onObjectsDetected: (([DetectedObject]) -> Void)?

    // Serial Queue chuyên biệt đảm bảo Thread-Safety cho TFLite
    private let processingQueue = DispatchQueue(label: "com.dashcam.tflite.processing", qos: .userInitiated)
    private var isProcessing = false

    // Model efficientdet_lite0 của bạn trả về 2 output thô:
    // tensor[0]: [1, 19206, 90] (scores)
    // tensor[1]: [1, 19206, 4]  (boxes)
    private let numAnchors = 19206
    private let numClasses = 90
    private let confidenceThreshold: Float = 0.35
    private let iouThreshold: Float = 0.45

    private let focalLengthPixels: CGFloat = 1000.0
    private let realVehicleHeightMeters: CGFloat = 1.5

    // CIContext dùng chung để tránh leak bộ nhớ GPU/CPU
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
            print("🚀 [TFLite] Đã kích hoạt Metal GPU Delegate (iOS 16+ Mode)")
        } else {
            options.threadCount = min(4, ProcessInfo.processInfo.activeProcessorCount)
            print("🛡️ [TFLite] Khởi chạy ở chế độ CPU Safe Mode (iOS 15 Fallback)")
        }

        do {
            interpreter = try Interpreter(modelPath: modelPath, options: options, delegates: delegates)
            try interpreter?.allocateTensors()
            print("✅ [TFLite] Đã khởi tạo Interpreter thành công")
        } catch {
            print("❌ [TFLite] Lỗi khởi tạo Interpreter: \(error)")
        }
    }

    private func labelForCocoClass(_ classId: Int) -> String? {
        // Nếu model của bạn dùng bộ nhãn khác COCO chuẩn và không ra kết quả,
        // có thể tạm mở log debug ở dưới để xem classId thực tế trả về.
        switch classId {
        case 0: return "Pedestrian"
        case 2: return "Car"
        case 3: return "Motorcycle"
        case 5: return "Bus"
        case 7: return "Truck"
        default: return nil
        }
    }

    private func estimateDistanceMeters(boxHeightNormalized: CGFloat, frameHeight: CGFloat) -> Float {
        let validBoxHeight = max(0.02, boxHeightNormalized)
        let validFrameHeight = max(1.0, frameHeight)
        let rawDistance = (focalLengthPixels * realVehicleHeightMeters) / (validBoxHeight * validFrameHeight)
        guard rawDistance.isFinite, !rawDistance.isNaN else { return 20.0 }
        return Float(max(1.0, min(rawDistance, 100.0)))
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

    func processFrame(pixelBuffer: CVPixelBuffer) {
        guard let interpreter = interpreter else { return }
        guard !isProcessing else { return }
        isProcessing = true

        let frameHeight = CGFloat(CVPixelBufferGetHeight(pixelBuffer))

        processingQueue.async { [weak self] in
            defer { self?.isProcessing = false }
            guard let self = self else { return }

            guard let inputData = self.extractRGBDataAdaptive(from: pixelBuffer, width: 320, height: 320) else {
                return
            }

            do {
                try interpreter.copy(inputData, toInputAt: 0)
                try interpreter.invoke()

                guard interpreter.outputTensorCount >= 2 else { return }

                let scoresArray = try interpreter.output(at: 0).data.toArray(type: Float32.self)
                let boxesArray = try interpreter.output(at: 1).data.toArray(type: Float32.self)

                let totalAnchors = min(self.numAnchors, scoresArray.count / self.numClasses, boxesArray.count / 4)
                var candidates: [DetectedObject] = []

                // Tạm bật log dưới nếu muốn kiểm tra classId & score cao nhất của từng frame:
                // var debugTopScore: Float = 0
                // var debugTopClass: Int = -1

                for anchorIdx in 0..<totalAnchors {
                    let scoreBase = anchorIdx * self.numClasses
                    var bestScore: Float = 0.0
                    var bestClass: Int = -1

                    for cls in 0..<self.numClasses {
                        let s = scoresArray[scoreBase + cls]
                        if s > bestScore {
                            bestScore = s
                            bestClass = cls
                        }
                    }

                    // if bestScore > debugTopScore { debugTopScore = bestScore; debugTopClass = bestClass }

                    guard bestScore >= self.confidenceThreshold,
                          let label = self.labelForCocoClass(bestClass) else {
                        continue
                    }

                    let boxBase = anchorIdx * 4
                    let ymin = CGFloat(boxesArray[boxBase + 0]).clamped(to: 0...1)
                    let xmin = CGFloat(boxesArray[boxBase + 1]).clamped(to: 0...1)
                    let ymax = CGFloat(boxesArray[boxBase + 2]).clamped(to: 0...1)
                    let xmax = CGFloat(boxesArray[boxBase + 3]).clamped(to: 0...1)

                    let w = xmax - xmin
                    let h = ymax - ymin
                    guard w > 0.02, h > 0.02 else { continue }

                    let rect = CGRect(x: xmin, y: ymin, width: w, height: h)
                    let distance = self.estimateDistanceMeters(boxHeightNormalized: h, frameHeight: frameHeight)

                    candidates.append(DetectedObject(
                        rect: rect,
                        label: label,
                        confidence: bestScore,
                        distanceMeters: distance
                    ))
                }

                // print("🎯 topClass=\(debugTopClass), topScore=\(debugTopScore), matched=\(candidates.count)")

                let finalObjects = self.nonMaxSuppression(
                    candidates,
                    iouThreshold: self.iouThreshold,
                    maxResults: 10
                )
                self.onObjectsDetected?(finalObjects)
            } catch {
                print("❌ [TFLite] Lỗi Invoke: \(error)")
            }
        }
    }

    private func extractRGBDataAdaptive(from pixelBuffer: CVPixelBuffer, width: Int, height: Int) -> Data? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)

        let scaleX = CGFloat(width) / CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let scaleY = CGFloat(height) / CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let resizedImage = ciImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        guard let cgImage = self.ciContext.createCGImage(resizedImage, from: CGRect(x: 0, y: 0, width: width, height: height)) else {
            return nil
        }

        var pixelData = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let cgContext = CGContext(
            data: &pixelData,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        cgContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Đã sửa: gán đúng kênh B vào chỉ số [i * 3 + 2] (trước đó ghi nhầm [i * 4 + 2])
        var floatValues = [Float32](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            floatValues[i * 3 + 0] = Float32(pixelData[i * 4 + 0]) / 255.0
            floatValues[i * 3 + 1] = Float32(pixelData[i * 4 + 1]) / 255.0
            floatValues[i * 3 + 2] = Float32(pixelData[i * 4 + 2]) / 255.0
        }

        return floatValues.withUnsafeBufferPointer { buffer in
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
