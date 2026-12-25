// File: Runner/aiDetectLane/LaneGridAnalyzer.swift
import CoreGraphics
import CoreVideo
import Foundation

/// Kích thước lưới CV dùng chung cho ước lượng làn + ngưỡng nhị phân mặt nạ model
enum LaneGrid {
    static let width = 256
    static let height = 128
    static let modelThreshold: UInt8 = 110
}

/// Hình học lưới CV <-> pixel ảnh đứng
struct LaneGridGeometry {
    let yTop: CGFloat
    let sx: CGFloat
    let sy: CGFloat
    let horizonY: CGFloat
    let camH: CGFloat
    var slopeScale: CGFloat { sx / sy }       // dx_lưới/dy_lưới = độ dốc_pixel * slopeScale
}

/// Vùng chấp nhận quanh mỏ neo (đơn vị lưới; độ dốc theo đơn vị pixel ảnh đứng)
struct LaneGate {
    var lxb: Float, lkn: Float
    var rxb: Float, rkn: Float
    var tolX: Float
    var tolK: Float
}

struct LaneLineFit {
    var xb: CGFloat                  // x lưới tại hàng đáy lưới
    var k: CGFloat                   // độ dốc lưới
    var quality: CGFloat
}

struct LaneMeasurement {
    var left: LaneLineFit?
    var right: LaneLineFit?
    var contrastStd: CGFloat = 0
    var meanLuma: CGFloat = 0
}

/// Phân tích lưới 256x128 của ROI đường: lấy điểm ứng viên (ridge của CV hoặc mặt nạ model đã chiếu xuống lưới), rồi tìm hai vạch
/// bằng Hough 2 tham số và chấm chất lượng. Chỉ chứa bộ nhớ đệm + thuật toán ảnh; không biết gì về trạng thái làm mượt, mỏ neo, hiệu chuẩn.
/// Chỉ dùng trên queue của LaneEstimator (không khoá).
final class LaneGridAnalyzer {
    // Bộ nhớ đệm phân tích
    private var luma = [UInt8](repeating: 0, count: LaneGrid.width * LaneGrid.height)
    private var yellow = [Bool](repeating: false, count: LaneGrid.width * LaneGrid.height)
    private var rowMean = [Int](repeating: 0, count: LaneGrid.height)
    private var rowHit = [Bool](repeating: false, count: LaneGrid.height)
    private var ptX: [Float] = []
    private var ptY: [Float] = []
    private var ptW: [Float] = []
    private var acc: [Float] = []
    private var modelGrid = [UInt8](repeating: 0, count: LaneGrid.width * LaneGrid.height)
    private var rowCovered = [Bool](repeating: false, count: LaneGrid.height)
    private var fitRequireCovered = false
    private var fitXMin: Float = 3
    private var fitXMax = Float(LaneGrid.width - 4)

    private let lineWidthMeters: CGFloat = 0.15     // Bề rộng vạch kẻ (m) -> bề rộng bộ lọc ridge
    private let maxPoints = 4000

    /// Số điểm ứng viên của lần `measure` gần nhất (để ghi log gỡ lỗi)
    var candidatePointCount: Int { ptX.count }

    /// Frame CV: tính chất lượng trên toàn lưới
    func resetFitBounds() {
        fitRequireCovered = false
        fitXMin = 3
        fitXMax = Float(LaneGrid.width - 4)
    }

    /// Frame model: chỉ tính chất lượng trên các hàng / cột nằm trong hình chữ nhật đưa vào model
    func restrictFit(xMin: Float, xMax: Float) {
        fitRequireCovered = true
        fitXMin = xMin
        fitXMax = xMax
    }

    /// Chiếu mặt nạ model (toạ độ model) lên lưới CV 256x128. Trả về true nếu model "khoẻ"
    /// (thấy vạch ở ít nhất ~12% số hàng nó phủ).
    func projectModel(_ mo: LaneModelOutput, yTop: CGFloat, sx: CGFloat, sy: CGFloat) -> Bool {
        let gw = LaneGrid.width, gh = LaneGrid.height
        let mw = mo.width, mh = mo.height
        let kx = CGFloat(mw) / mo.band.width      // pixel model trên mỗi pixel ảnh đứng
        let ky = CGFloat(mh) / mo.band.height
        let hSpan = min(3, max(1, Int(ceil(kx / sx))))
        let vSpan = min(4, max(1, Int(ceil(ky / sy))))

        var colStart = [Int](repeating: -1, count: gw)
        for gx in 0..<gw {
            let xImg = CGFloat(gx) / sx
            let s = Int((xImg - mo.band.minX) * kx)
            colStart[gx] = (s >= 0 && s < mw && xImg >= mo.content.minX && xImg < mo.content.maxX) ? s : -1
        }

        var covered = 0
        var evidence = 0
        mo.mask.withUnsafeBufferPointer { mask in
            for gy in 0..<gh {
                let yImg = yTop + CGFloat(gy) / sy
                let ys = Int((yImg - mo.band.minY) * ky)
                guard ys >= 0 && ys < mh && yImg >= mo.content.minY && yImg < mo.content.maxY else {
                    rowCovered[gy] = false
                    let base = gy * gw
                    for gx in 0..<gw { modelGrid[base + gx] = 0 }
                    continue
                }
                rowCovered[gy] = true
                covered += 1
                let yEnd = min(ys + vSpan, mh)
                var rowHasLine = false
                let base = gy * gw
                for gx in 0..<gw {
                    let xs = colStart[gx]
                    if xs < 0 { modelGrid[base + gx] = 0; continue }
                    let xEnd = min(xs + hSpan, mw)
                    var best: UInt8 = 0
                    var yy = ys
                    while yy < yEnd {
                        let rb = yy * mw
                        var xx = xs
                        while xx < xEnd {
                            let v = mask[rb + xx]
                            if v > best { best = v }
                            xx += 1
                        }
                        yy += 1
                    }
                    modelGrid[base + gx] = best
                    if best >= LaneGrid.modelThreshold { rowHasLine = true }
                }
                if rowHasLine { evidence += 1 }
            }
        }
        return covered >= 12 && Double(evidence) >= 0.12 * Double(covered)
    }

    // MARK: Phân tích ảnh nhỏ

    func measure(buffer: CVPixelBuffer?,
                         geom: LaneGridGeometry,
                         vx: Float,
                         vy: Float,
                         modelFrame: Bool,
                         gate: LaneGate?) -> LaneMeasurement {
        var result = LaneMeasurement()
        let gw = LaneGrid.width, gh = LaneGrid.height

        ptX.removeAll(keepingCapacity: true)
        ptY.removeAll(keepingCapacity: true)
        ptW.removeAll(keepingCapacity: true)

        // 1. Độ sáng, cờ vàng, thống kê (chỉ frame CV)
        var ridgeThreshold = 16
        if !modelFrame {
            guard let buffer = buffer else { return result }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return result }
            let bpr = CVPixelBufferGetBytesPerRow(buffer)
            let src = base.assumingMemoryBound(to: UInt8.self)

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
            ridgeThreshold = max(16, Int(0.55 * std))
        }

        // 2. Điểm ứng viên
        scan: for y in 0..<gh {
            let rowBase = y * gw

            // Bề rộng vạch kỳ vọng (pixel lưới) theo khoảng cách tới chân trời -> nửa bề rộng bộ lọc.
            let dyImg = max(8, geom.yTop + (CGFloat(y) + 0.5) / geom.sy - geom.horizonY)
            let widthGrid = lineWidthMeters * dyImg / geom.camH * geom.sx
            let hw = max(1, min(6, Int(widthGrid * 0.6 + 0.5)))

            if !modelFrame {
                let brightLimit = rowMean[y] + 18
                for x in hw..<(gw - hw) {
                    let i = rowBase + x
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
            } else if rowCovered[y] {
                let maxRun = 8 + 3 * hw                       // Bỏ qua mảng rộng bất thường (vạch qua đường, vệt bóng)
                var x = 0
                while x < gw {
                    if modelGrid[rowBase + x] >= LaneGrid.modelThreshold {
                        var e = x
                        var s = 0
                        while e < gw && modelGrid[rowBase + e] >= LaneGrid.modelThreshold {
                            s += Int(modelGrid[rowBase + e])
                            e += 1
                        }
                        let runW = e - x
                        if runW <= maxRun {
                            ptX.append(Float(x + e - 1) / 2)
                            ptY.append(Float(y))
                            ptW.append(0.9 * Float(s) / Float(runW) / 255)
                            if ptX.count >= maxPoints { break scan }
                        }
                        x = e
                    } else {
                        x += 1
                    }
                }
            }
        }
        guard ptX.count >= 30 else { return result }

        // 3. Hough 2 tham số: x = xb + k * (y - yb). Quét độ dốc theo đơn vị PIXEL ẢNH ĐỨNG (±2)
        //    rồi đổi sang độ dốc lưới bằng slopeScale, nên đúng cả khi ảnh đứng.
        let slopeScale = Float(geom.slopeScale)
        let nK = 101
        let knMin: Float = -2.0
        let knStep: Float = 0.04
        let xStep: Float = 4
        let xOff = Float(2 * gw)
        let nX = Int((5 * Float(gw)) / xStep) + 1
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
            var kn = knMin
            for ki in 0..<nK {
                let xb = px + kn * slopeScale * dy
                let idx = Int((xb + xOff) / xStep)
                if idx >= 0 && idx < nX { acc[ki * nX + idx] += pw }
                kn += knStep
            }
        }

        // 4. Tìm đỉnh mỗi bên. Có cổng (mỏ neo model): chỉ nhận đường gần vị trí model. Không: ràng buộc hướng hội tụ về điểm triệt tiêu.
        let denom = yb - vy
        let minVotes: Float = 10
        var bestL: (v: Float, xb: Float, k: Float)?
        var bestR: (v: Float, xb: Float, k: Float)?
        let centerMargin = 0.03 * Float(gw)

        for ki in 0..<nK {
            let kn = knMin + Float(ki) * knStep
            let rowBase = ki * nX
            for xi in 1..<(nX - 1) {
                let raw = acc[rowBase + xi]
                if raw < 4 { continue }
                let v = raw + 0.5 * (acc[rowBase + xi - 1] + acc[rowBase + xi + 1])
                if v < minVotes { continue }
                let xb = Float(xi) * xStep - xOff
                let kg = kn * slopeScale

                if let g = gate {
                    if abs(xb - g.lxb) <= g.tolX && abs(kn - g.lkn) <= g.tolK {
                        if bestL == nil || v > bestL!.v { bestL = (v, xb, kg) }
                    }
                    if abs(xb - g.rxb) <= g.tolX && abs(kn - g.rkn) <= g.tolK {
                        if bestR == nil || v > bestR!.v { bestR = (v, xb, kg) }
                    }
                    continue
                }

                let kExpN = ((xb - vx) / denom) / slopeScale
                // Frame model: mặt nạ đã chính xác nên không ép hướng về điểm triệt tiêu giả định (video / camera khác giả định)
                if !modelFrame && abs(kn - kExpN) > 0.30 + 0.35 * abs(kExpN) { continue }
                if xb < vx - centerMargin {
                    if bestL == nil || v > bestL!.v { bestL = (v, xb, kg) }
                } else if xb > vx + centerMargin {
                    if bestR == nil || v > bestR!.v { bestR = (v, xb, kg) }
                }
            }
        }

        if let b = bestL { result.left = makeFit(xb: b.xb, k: b.k, yb: yb) }
        if let b = bestR { result.right = makeFit(xb: b.xb, k: b.k, yb: yb) }
        return result
    }

    /// Chất lượng đường thẳng: tỉ lệ hàng có điểm ứng viên sát đường trong phần NHÌN THẤY được
    /// (còn trong khung hình; frame model: chỉ các hàng và cột nằm trong hình chữ nhật đưa vào model),
    /// phạt nhẹ nếu đoạn nhìn thấy quá ngắn.
    private func makeFit(xb: Float, k: Float, yb: Float) -> LaneLineFit {
        for i in rowHit.indices { rowHit[i] = false }
        for p in 0..<ptX.count {
            let expected = xb + k * (ptY[p] - yb)
            if abs(ptX[p] - expected) <= 3.0 {
                rowHit[Int(ptY[p])] = true
            }
        }

        var hits = 0
        var visible = 0
        for y in 0..<LaneGrid.height {
            if fitRequireCovered && !rowCovered[y] { continue }
            let ex = xb + k * (Float(y) - yb)
            if ex >= fitXMin && ex <= fitXMax {
                visible += 1
                if rowHit[y] { hits += 1 }
            }
        }
        let coverage = CGFloat(hits) / CGFloat(max(visible, 20))
        let lengthFactor = min(1, CGFloat(visible) / 40)
        return LaneLineFit(xb: CGFloat(xb), k: CGFloat(k),
                       quality: min(1, coverage / 0.55) * (0.5 + 0.5 * lengthFactor))
    }
}
