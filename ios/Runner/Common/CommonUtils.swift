// File: Runner/Common/CommonUtils.swift
import CoreImage
import CoreVideo
import Foundation
import UIKit

// MARK: - Comparable+Clamp

extension Comparable {
    /// Kẹp giá trị vào khoảng `limits` (dùng chung cho mọi module)
    func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}

// MARK: - Locked

/// Giá trị dùng chung giữa luồng chính và luồng frame, bảo vệ bằng khoá.
/// `get()` trả về BẢN SAO (struct) nên luồng đọc không bao giờ thấy trạng thái nửa chừng.
final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func get() -> Value {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock(); value = newValue; lock.unlock()
    }

    func update(_ body: (inout Value) -> Void) {
        lock.lock(); body(&value); lock.unlock()
    }
}

// MARK: - PixelBuffers

enum PixelBuffers {
    /// Buffer BGRA có IOSurface (dùng được cho Core Image / CoreML / Metal)
    static func makeBGRA(width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &buffer)
        return buffer
    }
}

extension CIContext {
    /// CIContext chạy trên GPU, không giữ cache trung gian (cùng một cấu hình cho mọi module)
    static func dashcamGPU() -> CIContext {
        CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    }
}

// MARK: - SystemStatus

/// Trạng thái hệ thống dùng chung: nhiệt, Low Power Mode, pin
enum SystemStatus {
    static func name(of state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "?"
        }
    }

    static var thermalName: String { name(of: ProcessInfo.processInfo.thermalState) }

    static func isSeriousOrWorse(_ state: ProcessInfo.ThermalState) -> Bool {
        state == .serious || state == .critical
    }

    /// Máy nóng từ mức serious trở lên
    static var isTooHot: Bool { isSeriousOrWorse(ProcessInfo.processInfo.thermalState) }

    static var isLowPowerMode: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// "73%" hoặc "73%(sạc)"; "?" nếu không đọc được. Gọi được từ luồng bất kỳ (UIDevice đọc trên main).
    static func batteryText() -> String {
        func read() -> String {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let level = UIDevice.current.batteryLevel
            let state = UIDevice.current.batteryState
            let percent = level < 0 ? "?" : String(format: "%.0f%%", level * 100)
            return percent + ((state == .charging || state == .full) ? "(sạc)" : "")
        }
        return Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
    }
}

// MARK: - FractionSampler

/// Lấy mẫu đúng tỉ lệ % số frame (thuật toán tích luỹ kiểu Bresenham, không dồn cục)
struct FractionSampler {
    private var acc = 0.0

    mutating func next(percent: Double) -> Bool {
        guard percent > 0 else { return false }
        acc += min(percent, 100) / 100
        if acc >= 1 {
            acc -= 1
            return true
        }
        return false
    }
}
