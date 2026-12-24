// File: Runner/MetalVideoEncoder.swift
import Foundation
import AVFoundation
import CoreGraphics

class MetalVideoEncoder {
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private let lock = NSLock()   // Khung hình / âm thanh đến từ frame queue, start / stop từ main
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var isRecording = false
    private var startTimeStamp: CMTime?

    func startRecording(
        outputURL: URL,
        orientation: AVCaptureVideoOrientation,
        width: Int = 1080,
        height: Int = 1920,
        bitrate: Int = 6_000_000,
        frameRate: Double = 30,
        includeAudio: Bool = false
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        audioInput = nil
        try? FileManager.default.removeItem(at: outputURL)

        do {
            assetWriter = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoExpectedSourceFrameRateKey: frameRate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]

            videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput?.expectsMediaDataInRealTime = true
            videoInput?.transform = transformForOrientation(orientation)

            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]

            pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput!,
                sourcePixelBufferAttributes: attributes
            )

            if assetWriter?.canAdd(videoInput!) == true {
                assetWriter?.add(videoInput!)
            }

            if includeAudio {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 64_000
                ])
                input.expectsMediaDataInRealTime = true
                if assetWriter?.canAdd(input) == true {
                    assetWriter?.add(input)
                    audioInput = input
                }
            }

            guard assetWriter?.startWriting() == true else {
                zLog("❌ [MetalVideoEncoder] startWriting thất bại: \(String(describing: assetWriter?.error))")
                return false
            }
            self.startTimeStamp = nil
            self.isRecording = true
            zLog("🎬 [MetalVideoEncoder] Bắt đầu ghi hình (\(width)x\(height))...")
            return true
        } catch {
            zLog("❌ [MetalVideoEncoder] Lỗi khởi tạo AVAssetWriter: \(error)")
            return false
        }
    }

    func encodeFrame(pixelBuffer: CVPixelBuffer, timeStamp: CMTime) {
        lock.lock()
        defer { lock.unlock() }
        guard isRecording,
              let videoInput = videoInput,
              videoInput.isReadyForMoreMediaData,
              let adaptor = pixelBufferAdaptor else { return }

        // Phiên ghi bắt đầu tại mốc của khung đầu tiên, nên hình và tiếng dùng chung timestamp gốc
        if startTimeStamp == nil {
            startTimeStamp = timeStamp
            assetWriter?.startSession(atSourceTime: timeStamp)
        }
        adaptor.append(pixelBuffer, withPresentationTime: timeStamp)
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard isRecording,
              let input = audioInput,
              let start = startTimeStamp,                       // Bỏ mẫu đến trước khung hình đầu
              CMSampleBufferGetPresentationTimeStamp(sampleBuffer) >= start,
              assetWriter?.status == .writing,
              input.isReadyForMoreMediaData else { return }
        input.append(sampleBuffer)
    }

    func stopRecording(completion: @escaping (Bool) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard isRecording, let writer = assetWriter else {
            completion(false)
            return
        }

        isRecording = false
        videoInput?.markAsFinished()
        audioInput?.markAsFinished()

        writer.finishWriting {
            let success = writer.status == .completed
            zLog(success ? "✅ [MetalVideoEncoder] Xuất file MP4 thành công!" : "❌ [MetalVideoEncoder] Lỗi xuất file MP4")
            completion(success)
        }
    }

    // 🟢 SỬA CHUẨN MA TRẬN XOAY VIDEO
    // 🟢 ĐÃ SỬA: Transform chuẩn giữ nguyên hướng hình ảnh thực tế
    // 🟢 SỬA CHUẨN: Đảo ngược lại góc Transform để Video MP4 không bị chổng ngược 180°
    private func transformForOrientation(_ orientation: AVCaptureVideoOrientation) -> CGAffineTransform {
        switch orientation {
        case .landscapeLeft:
            return CGAffineTransform(rotationAngle: -.pi / 2)
        case .landscapeRight:
            return CGAffineTransform(rotationAngle: .pi / 2)
        case .portraitUpsideDown:
            return CGAffineTransform(rotationAngle: .pi)
        case .portrait:
            return CGAffineTransform.identity
        @unknown default:
            return CGAffineTransform.identity
        }
    }
}
