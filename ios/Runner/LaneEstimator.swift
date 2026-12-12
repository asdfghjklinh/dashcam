import Foundation
import CoreImage
import CoreGraphics
import AVFoundation
import QuartzCore

private let laneGridW = 256
private let laneGridH = 128

// MARK: - Kết quả

/// Hình dạng làn để vẽ overlay (toạ độ ảnh đứng chuẩn hoá, gốc trên-trái)
struct LaneOverlayShape {
    let left: [CGPoint]
    let right: [CGPoint]
    let version: Int
}

/// Hành lang làn đường của xe mình, trong hệ pixel của ảnh đứng thẳng.
/// x(y) = xBottom + k * (y - yBottom) + curveC * (1/dy - 1/dyBottom),  dy = y - horizonY
/// (hai số hạng đầu: đường thẳng từ thị giác / dự đoán; số hạng cuối: bù độ cong từ cảm biến quay)
struct LaneCorridor {
    enum Source: String {
        case vision          // Thấy cả hai vạch
        case visionOneLine   // Thấy một vạch, suy ra vạch còn lại
        case trajectory      // Không thấy vạch: chỉ dự đoán từ hình học + cảm biến
    }

    let srcW: CGFloat
    let srcH: CGFloat
    let yBottom: CGFloat
    let horizonY: CGFloat
    let xLeft: CGFloat
    let xRight: CGFloat
    let kLeft: CGFloat
    let kRight: CGFloat
    let curveC: CGFloat
    let confidence: Int          // 1...100
    let source: Source
    let orientation: AVCaptureVideoOrientation
    let version: Int
    let timestamp: CFTimeInterval

    /// Biên trái/phải (chuẩn hoá theo chiều rộng ảnh) của làn tại hàng y chuẩn hoá
    func bounds(atNormalizedY yn: CGFloat) -> (left: CGFloat, right: CGFloat)? {
        let y = yn * srcH
        let dy = y - horizonY
        guard dy > 4 else { return nil }
        let dyBottom = max(1, yBottom - horizonY)
        let rawShift = curveC * (1.0 / dy - 1.0 / dyBottom)
        let shift = max(-0.25 * srcW, min(0.25 * srcW, rawShift))
        let l = xLeft + kLeft * (y - yBottom) + shift
        let r = xRight + kRight * (y - yBottom) + shift
        return (l / srcW, r / srcW)
    }

    func overlayShape() -> LaneOverlayShape? {
        let yStart = (horizonY + 0.10 * srcH) / srcH
        let yEnd = yBottom / srcH
        guard yEnd > yStart + 0.05 else { return nil }

        var left: [CGPoint] = []
        var right: [CGPoint] = []
        let steps = 8
        for i in 0...steps {
            let yn = yStart + (yEnd - yStart) * CGFloat(i) / CGFloat(steps)
            guard let b = bounds(atNormalizedY: yn) else { continue }
            left.append(CGPoint(x: b.left, y: yn))
            right.append(CGPoint(x: b.right, y: yn))
        }
        guard left.count >= 2 else { return nil }
        return LaneOverlayShape(left: left, right: right, version: version)
    }
}

// MARK: - Bộ ước lượng

/// Nhận diện làn đường bằng CV cổ điển + dự đoán quỹ đạo từ cảm biến. Không dùng model.
///
/// Chi phí (ước lượng, chưa đo): ~6 lần/giây, mỗi lần = 1 lượt crop+scale trên GPU (Core Image) xuống
/// ảnh 256x128, sau đó ~33 nghìn pixel xử lý trên CPU (ridge filter + Hough 2 tham số có ràng buộc điểm triệt tiêu).
/// Dữ liệu quá nhỏ nên chạy Hough trên GPU không có lợi (chi phí khởi tạo compute lớn hơn phần tính).
final class LaneEstimator {
    private let minInterval: CFTimeInterval = 1.0 / 6.0
    private let holdSeconds: CFTimeInterval = 1.2
    private let roiTopBelowHorizon: CGFloat = 0.05
    private let roiBottomFraction: CGFloat = 0.88
    private let nominalLaneWidthMeters: CGFloat = 3.5
    private let fallbackHalfWidthMeters: CGFloat = 1.75
    private let maxPoints = 4000

    private let queue = DispatchQueue(label: "com.dashcam.lane", qos: .utility)
    private let lock = NSLock()
    private var busy = false
    private var lastRun: CFTimeInterval = 0
    private var latest: LaneCorridor?
    private var version = 0

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let rgb = CGColorSpaceCreateDeviceRGB()
    private var smallBuffer: CVPixelBuffer?

    // Bộ nhớ đệm phân tích (chỉ dùng trên `queue`)
    private var luma = [UInt8](repeating: 0, count: laneGridW * laneGridH)
    private var yellow = [Bool](repeating: false, count: laneGridW * laneGridH)
    private var rowMean = [Int](repeating: 0, count: laneGridH)
    private var rowHit = [Bool](repeating: false, count: laneGridH)
    private var ptX: [Float] = []
    private var ptY: [Float] = []
    private var ptW: [Float] = []
    private var acc: [Float] = []

    private struct LineFit {
        var xb: CGFloat
        var k: CGFloat
        var quality: CGFloat
    }

    private struct Measurement {
        var left: LineFit?
        var right: LineFit?
        var contrastStd: CGFloat = 0
        var meanLuma: CGFloat = 0
    }

    private struct Smoothed {
        var xbL: CGFloat
        var kL: CGFloat
        var xbR: CGFloat
        var kR: CGFloat
        var width: CGFloat
        var quality: CGFloat
        var widthScore: CGFloat
        var jitter: CGFloat
        var samples: Int
        var lastVisionTime: CFTimeInterval
        var bothLines: Bool
    }

    private var state: Smoothed?
    private var pendingJumps = 0
    private var stateOrientation: AVCaptureVideoOrientation?

    init() {
        CVPixelBufferCreate(
            kCFAllocatorDefault, laneGridW, laneGridH, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
            &smallBuffer
        )
    }

    // MARK: API

    func reset() {
        lock.lock()
        latest = nil
        lock.unlock()
        queue.async { [weak self] in
            self?.state = nil
            self?.pendingJumps = 0
        }
    }

    /// Gọi mỗi frame từ queue camera; tự giới hạn ~6 Hz và bỏ qua nếu lượt trước chưa xong.
    func process(
        pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        egoSpeedMps: Double,
        curvature: Double
    ) {
        let now = CACurrentMediaTime()
        guard now - lastRun >= minInterval else { return }

        lock.lock()
        if busy { lock.unlock(); return }
        busy = true
        lock.unlock()
        lastRun = now

        queue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.lock.lock()
                self.busy = false
                self.lock.unlock()
            }
            self.run(pixelBuffer: pixelBuffer, orientation: orientation,
                     egoSpeedMps: egoSpeedMps, curvature: curvature, now: now)
        }
    }

    func latestCorridor(for orientation: AVCaptureVideoOrientation) -> LaneCorridor? {
        lock.lock()
        defer { lock.unlock() }
        guard let c = latest, c.orientation == orientation,
              CACurrentMediaTime() - c.timestamp < 1.5 else { return nil }
        return c
    }

    // MARK: Xử lý

    private func run(
        pixelBuffer: CVPixelBuffer,
        orientation: AVCaptureVideoOrientation,
        egoSpeedMps: Double,
        curvature: Double,
        now: CFTimeInterval
    ) {
        guard let buf = smallBuffer else { return }

        if stateOrientation != orientation {
            state = nil
            pendingJumps = 0
            stateOrientation = orientation
        }

        let upright = FrameGeometry.uprightImage(from: pixelBuffer, orientation: orientation)
        let srcW = max(1, upright.extent.width)
        let srcH = max(1, upright.extent.height)
        let landscape = FrameGeometry.isLandscape(orientation)
        let camH = CameraCalibration.cameraHeightMeters

        let horizonY = CameraCalibration.vanishingY(landscape: landscape) * srcH
        let yTop = horizonY + roiTopBelowHorizon * srcH
        let yBot = roiBottomFraction * srcH
        guard yBot - yTop > 40 else { return }
        let roiH = yBot - yTop

        // ROI (từ gần đường chân trời đến trước capô) -> ảnh 256x128 (co không đồng đều, đường thẳng vẫn là đường thẳng)
        let sx = CGFloat(laneGridW) / srcW
        let sy = CGFloat(laneGridH) / roiH
        let scaled = upright
            .cropped(to: CGRect(x: 0, y: srcH - yBot, width: srcW, height: roiH))
            .transformed(by: CGAffineTransform(translationX: 0, y: -(srcH - yBot)))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        ciContext.render(scaled, to: buf,
                         bounds: CGRect(x: 0, y: 0, width: laneGridW, height: laneGridH),
                         colorSpace: rgb)

        // Điểm triệt tiêu và hàng đáy trong toạ độ ảnh nhỏ
        let vxS = CameraCalibration.vanishingX * CGFloat(laneGridW)
        let vyS = (horizonY - yTop) * sy                       // âm: nằm phía trên ROI
        let ybS = CGFloat(laneGridH - 1)
        let denom = ybS - vyS

        let m = measure(buffer: buf, vx: Float(vxS), vy: Float(vyS))

        // Bề rộng làn kỳ vọng tại hàng đáy (pixel ảnh nhỏ)
        let expectedW = nominalLaneWidthMeters * (yBot - horizonY) / camH * sx

        var left = m.left
        var right = m.right
        var widthScore: CGFloat = 1
        if let l = left, let r = right {
            let ratio = (r.xb - l.xb) / expectedW
            if ratio < 0.45 || ratio > 2.3 {
                if l.quality >= r.quality { right = nil } else { left = nil }   // Cặp vạch vô lý -> giữ vạch mạnh hơn
            } else if ratio < 0.65 {
                widthScore = (ratio - 0.45) / 0.20
            } else if ratio > 1.5 {
                widthScore = (2.3 - ratio) / 0.8
            }
        }

        let width0 = state?.width ?? expectedW
        var measured: (xbL: CGFloat, kL: CGFloat, xbR: CGFloat, kR: CGFloat, base: CGFloat, both: Bool)?
        if let l = left, let r = right {
            measured = (l.xb, l.k, r.xb, r.k, (l.quality + r.quality) / 2, true)
        } else if let l = left {
            let xr = l.xb + width0
            measured = (l.xb, l.k, xr, (xr - vxS) / denom, 0.65 * l.quality, false)
        } else if let r = right {
            let xl = r.xb - width0
            measured = (xl, (xl - vxS) / denom, r.xb, r.k, 0.65 * r.quality, false)
        }

        var accepted = false
        if let me = measured {
            if var s = state {
                let w = max(10, s.width)
                let jump = (abs(me.xbL - s.xbL) + abs(me.xbR - s.xbR)) / (2 * w)
                if jump > 0.5 && pendingJumps < 3 {
                    pendingJumps += 1           // Nhảy bất thường: chờ xác nhận thêm vài lượt (đổi làn / nhiễu)
                } else {
                    let snap = jump > 0.5
                    pendingJumps = 0
                    let a: CGFloat = snap ? 1.0 : 0.4
                    s.xbL += (me.xbL - s.xbL) * a
                    s.kL += (me.kL - s.kL) * a
                    s.xbR += (me.xbR - s.xbR) * a
                    s.kR += (me.kR - s.kR) * a
                    if me.both { s.width += ((me.xbR - me.xbL) - s.width) * a }
                    s.quality += (me.base - s.quality) * (snap ? 1.0 : 0.4)
                    s.widthScore += (widthScore - s.widthScore) * 0.4
                    s.jitter = snap ? 0.5 : (0.7 * s.jitter + 0.3 * min(jump, 1))
                    s.samples = snap ? 1 : s.samples + 1
                    s.lastVisionTime = now
                    s.bothLines = me.both
                    state = s
                    accepted = true
                }
            } else {
                let w = me.both ? (me.xbR - me.xbL) : width0
                state = Smoothed(
                    xbL: me.xbL, kL: me.kL, xbR: me.xbR, kR: me.kR,
                    width: w, quality: me.base, widthScore: widthScore,
                    jitter: 0, samples: 1, lastVisionTime: now, bothLines: me.both
                )
                accepted = true
            }
        }

        if let s = state, !accepted, now - s.lastVisionTime > holdSeconds {
            state = nil
        }

        // Số hạng bù độ cong từ cảm biến: shift(y) = C * (1/dy - 1/dyBottom), C = -f² κ h / 2 (κ>0: cua trái)
        let f = CameraCalibration.focalLengthFactor * max(srcW, srcH)
        let curveC: CGFloat = egoSpeedMps >= 3.0 ? -(f * f * CGFloat(curvature) * camH / 2) : 0
        let absKappa = abs(curvature)

        var xbL: CGFloat, kL: CGFloat, xbR: CGFloat, kR: CGFloat
        var confidence: Int
        var source: LaneCorridor.Source

        if let s = state {
            xbL = s.xbL; kL = s.kL; xbR = s.xbR; kR = s.kR
            source = s.bothLines ? .vision : .visionOneLine

            let age = now - s.lastVisionTime
            let stability = exp(-s.jitter / 0.12)
            let egoInside: CGFloat = (vxS >= s.xbL && vxS <= s.xbR) ? 1.0 : 0.5
            let contrast: CGFloat = m.contrastStd < 8 ? 0.5 : (m.contrastStd < 14 ? 0.8 : 1.0)
            let light: CGFloat = m.meanLuma < 30 ? 0.7 : 1.0
            let turn: CGFloat = absKappa > 1.0 / 60 ? 0.55 : (absKappa > 1.0 / 120 ? 0.75 : 1.0)
            let decay: CGFloat = max(0, 1 - CGFloat(age / holdSeconds) * 0.7)
            let ramp = min(1, CGFloat(s.samples) / 3)

            let core = s.quality * (0.4 + 0.3 * s.widthScore + 0.2 * stability + 0.1 * egoInside)
            let score = core * contrast * light * turn * decay * ramp
            confidence = max(1, min(100, Int((score * 100).rounded())))
        } else {
            // Không có vạch: hành lang suy ra từ hình học (nửa làn / độ cao camera) + cảm biến
            let half = fallbackHalfWidthMeters * (yBot - horizonY) / camH * sx
            xbL = vxS - half
            xbR = vxS + half
            kL = (xbL - vxS) / denom
            kR = (xbR - vxS) / denom
            source = .trajectory
            // Chỉ ở mức "rất thấp" (<= 20) để người dùng chọn Thấp trở lên sẽ không tin phép đoán này
            if egoSpeedMps >= 13.9 && absKappa < 1.0 / 800 {
                confidence = 20
            } else if egoSpeedMps >= 8 {
                confidence = 12
            } else {
                confidence = 5
            }
        }

        version += 1
        let corridor = LaneCorridor(
            srcW: srcW, srcH: srcH,
            yBottom: yTop + (CGFloat(laneGridH) - 0.5) / sy,
            horizonY: horizonY,
            xLeft: xbL / sx, xRight: xbR / sx,
            kLeft: kL * sy / sx, kRight: kR * sy / sx,
            curveC: curveC,
            confidence: confidence,
            source: source,
            orientation: orientation,
            version: version,
            timestamp: now
        )

        lock.lock()
        latest = corridor
        lock.unlock()
    }

    // MARK: Phân tích ảnh nhỏ

    private func measure(buffer: CVPixelBuffer, vx: Float, vy: Float) -> Measurement {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        var result = Measurement()
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return result }
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        let src = base.assumingMemoryBound(to: UInt8.self)
        let gw = laneGridW, gh = laneGridH

        // 1. Độ sáng, cờ vàng, thống kê
        var sum = 0
        var sumSq = 0
        for y in 0..<gh {
            let row = src + y * bpr
            var rs = 0
            for x in 0..<gw {
                let p = row + x * 4
                let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                let l = (77 * r + 150 * g + 29 * b) >> 8
                luma[y * gw + x] = UInt8(l)
                yellow[y * gw + x] = (r > 140 && g > 110 && r - b > 60 && g - b > 35)
                rs += l
                sumSq += l * l
            }
            rowMean[y] = rs / gw
            sum += rs
        }
        let n = Float(gw * gh)
        let mean = Float(sum) / n
        let std = max(0, Float(sumSq) / n - mean * mean).squareRoot()
        result.contrastStd = CGFloat(std)
        result.meanLuma = CGFloat(mean)
        let ridgeThreshold = max(16, Int(0.55 * std))

        // 2. Điểm ứng viên: sọc sáng hẹp (ridge) hơn nền nhựa đường của hàng đó, hoặc sọc vàng
        ptX.removeAll(keepingCapacity: true)
        ptY.removeAll(keepingCapacity: true)
        ptW.removeAll(keepingCapacity: true)

        scan: for y in 0..<gh {
            let frac = Float(y + 1) / Float(gh)
            let hw = max(1, Int(frac * 4 + 0.5))          // Vạch gần camera rộng hơn
            let brightLimit = rowMean[y] + 18
            for x in hw..<(gw - hw) {
                let i = y * gw + x
                let c = Int(luma[i])
                let resp = 2 * c - Int(luma[i - hw]) - Int(luma[i + hw])
                let isYellow = yellow[i]
                if resp >= (isYellow ? ridgeThreshold / 2 : ridgeThreshold) && (c > brightLimit || isYellow) {
                    ptX.append(Float(x))
                    ptY.append(Float(y))
                    ptW.append(Float(min(resp, 80)) / 80)
                    if ptX.count >= maxPoints { break scan }
                }
            }
        }
        guard ptX.count >= 30 else { return result }

        // 3. Hough 2 tham số: x = xb + k * (y - yb), mỗi điểm bỏ phiếu cho mọi k
        let nK = 81
        let kMin: Float = -2.0
        let kStep: Float = 0.05
        let xStep: Float = 4
        let xOff = Float(gw)
        let nX = Int((3 * Float(gw)) / xStep) + 1
        if acc.count != nK * nX {
            acc = [Float](repeating: 0, count: nK * nX)
        } else {
            for i in acc.indices { acc[i] = 0 }
        }

        let yb = Float(gh - 1)
        for p in 0..<ptX.count {
            let px = ptX[p]
            let dy = yb - ptY[p]
            let pw = ptW[p]
            var k = kMin
            for ki in 0..<nK {
                let xb = px + k * dy
                let idx = Int((xb + xOff) / xStep)
                if idx >= 0 && idx < nX { acc[ki * nX + idx] += pw }
                k += kStep
            }
        }

        // 4. Tìm đỉnh mỗi bên, ràng buộc gần hướng hội tụ về điểm triệt tiêu
        let denom = yb - vy
        let minVotes: Float = 10
        var bestL: (v: Float, xb: Float, k: Float)?
        var bestR: (v: Float, xb: Float, k: Float)?
        let centerMargin = 0.03 * Float(gw)

        for ki in 0..<nK {
            let k = kMin + Float(ki) * kStep
            let rowBase = ki * nX
            for xi in 1..<(nX - 1) {
                let raw = acc[rowBase + xi]
                if raw < 4 { continue }
                let v = raw + 0.5 * (acc[rowBase + xi - 1] + acc[rowBase + xi + 1])
                if v < minVotes { continue }
                let xb = Float(xi) * xStep - xOff
                let kExp = (xb - vx) / denom
                if abs(k - kExp) > 0.30 + 0.35 * abs(kExp) { continue }
                if xb < vx - centerMargin {
                    if bestL == nil || v > bestL!.v { bestL = (v, xb, k) }
                } else if xb > vx + centerMargin {
                    if bestR == nil || v > bestR!.v { bestR = (v, xb, k) }
                }
            }
        }

        if let b = bestL {
            result.left = LineFit(xb: CGFloat(b.xb), k: CGFloat(b.k), quality: lineQuality(xb: b.xb, k: b.k, yb: yb))
        }
        if let b = bestR {
            result.right = LineFit(xb: CGFloat(b.xb), k: CGFloat(b.k), quality: lineQuality(xb: b.xb, k: b.k, yb: yb))
        }
        return result
    }

    /// Tỉ lệ số hàng có điểm ứng viên nằm sát đường thẳng (vạch liền ~0.9, vạch đứt ~0.4-0.6)
    private func lineQuality(xb: Float, k: Float, yb: Float) -> CGFloat {
        for i in rowHit.indices { rowHit[i] = false }
        for p in 0..<ptX.count {
            let expected = xb + k * (ptY[p] - yb)
            if abs(ptX[p] - expected) <= 3.0 { rowHit[Int(ptY[p])] = true }
        }
        var hits = 0
        for h in rowHit where h { hits += 1 }
        let coverage = CGFloat(hits) / CGFloat(laneGridH)
        return min(1, coverage / 0.55)
    }
}
