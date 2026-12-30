// File: Runner/Common/VideoRecorder.swift
import AVFoundation
import CoreGraphics
import Foundation

/// Ghi video H.264 + AAC (tuỳ chọn) vào container QuickTime (.mov) ghi theo mảnh (fragmented) bằng AVAssetWriter.
/// Dùng .mov thay vì .mp4 vì `movieFragmentInterval` + `fileType: .mp4` làm writer lỗi ngẫu nhiên (-11800 / -16341 / -11847) sau mốc cắt mảnh;
/// .mov ổn định. Đổi sang MP4 sau này chỉ là đóng gói lại (remux), không mã hoá lại. Luôn nhận frame buffer dọc; hướng xem lại do `transform` của track quyết định.
final class VideoRecorder {
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private let lock = NSLock()   // Khung hình / âm thanh đến từ frame queue, start / stop từ main
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var isRecording = false
    private var startTimeStamp: CMTime?

    /// Fragmented .mov: cứ `fragmentIntervalSeconds` (do lớp trên truyền vào, theo PerformanceMode) ghi một "mảnh" (moof) kèm chỉ mục
    /// xuống file. Nếu app crash / hết pin / bị tắt đột ngột, file vẫn xem được tới mảnh cuối (mất tối đa chừng đó giây).
    /// Không có: chỉ mục (moov) nằm ở CUỐI file nên file hỏng hoàn toàn.
    /// Mảnh ĐẦU TIÊN ngắn hơn (iOS 17+) để sập nguồn ngay lúc mới bấm quay vẫn còn file xem được.
    static let initFragmentIntervalSeconds = 1.0
    static let defaultFragmentIntervalSeconds = 30.0     // Khi lớp trên không truyền

    func startRecording(
        outputURL: URL,
        orientation: AVCaptureVideoOrientation,
        width: Int = 1080,
        height: Int = 1920,
        bitrate: Int = 6_000_000,
        frameRate: Double = 30,
        includeAudio: Bool = false,
        fragmentIntervalSeconds: Double = VideoRecorder.defaultFragmentIntervalSeconds
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        audioInput = nil
        try? FileManager.default.removeItem(at: outputURL)

        do {
            assetWriter = try AVAssetWriter(outputURL: outputURL, fileType: .mov)      // Container QuickTime (xem ghi chú đầu class)
            // Khai báo quay video thành Fragmented .mov: lưu từng đoạn theo block fragmentIntervalSeconds giây
            assetWriter?.movieFragmentInterval = CMTime(seconds: fragmentIntervalSeconds, preferredTimescale: 600)
            if #available(iOS 17.0, *) {
                assetWriter?.initialMovieFragmentInterval = CMTime(
                    seconds: Self.initFragmentIntervalSeconds,
                    preferredTimescale: 600
                )
            }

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

            let video = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            video.expectsMediaDataInRealTime = true
            video.transform = transformForOrientation(orientation)
            videoInput = video

            pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: video,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height
                ]
            )

            if assetWriter?.canAdd(video) == true {
                assetWriter?.add(video)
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
                zLog("❌ [VideoRecorder] startWriting thất bại: \(String(describing: assetWriter?.error))")
                return false
            }
            self.startTimeStamp = nil
            self.isRecording = true
            zLog("🎬 [VideoRecorder] Bắt đầu ghi hình (\(width)x\(height))...")
            return true
        } catch {
            zLog("❌ [VideoRecorder] Lỗi khởi tạo AVAssetWriter: \(error)")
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
            zLog(success ? "✅ [VideoRecorder] Xuất file .mov thành công!" : "❌ [VideoRecorder] Lỗi xuất file .mov")
            completion(success)
        }
    }

    /// Transform của track video để player xoay đúng chiều khi xem lại (buffer luôn dọc)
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
