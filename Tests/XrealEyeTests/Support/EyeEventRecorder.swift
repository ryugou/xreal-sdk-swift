import CoreVideo
import Foundation
@testable import XrealEye

/// 受信の通知を記録します。コマは届いた順の印と、最後の1枚だけを持ちます。
final class EyeEventRecorder: @unchecked Sendable {
    enum Entry: Equatable, Sendable {
        case phase(EyeStreamPhase)
        case frame
    }

    private let lock = NSLock()
    private var storedEntries: [Entry] = []
    private var storedFrameCount = 0
    private var storedLastFrame: EyeFrame?

    func record(_ event: EyeStreamEvent) {
        lock.withLock {
            switch event {
            case .phase(let phase):
                storedEntries.append(.phase(phase))
            case .frame(let frame):
                storedEntries.append(.frame)
                storedFrameCount += 1
                storedLastFrame = frame
            }
        }
    }

    var entries: [Entry] { lock.withLock { storedEntries } }
    var phases: [EyeStreamPhase] {
        entries.compactMap { entry in
            if case .phase(let phase) = entry { phase } else { nil }
        }
    }
    var phase: EyeStreamPhase? { phases.last }
    var frameCount: Int { lock.withLock { storedFrameCount } }
    var lastFrame: EyeFrame? { lock.withLock { storedLastFrame } }

    /// 途切れとして知らせた理由です。届いた順に並びます。
    var interruptions: [EyeInterruption] {
        phases.compactMap { phase in
            if case .interrupted(let reason) = phase { reason } else { nil }
        }
    }
}

/// 条件が満たされるまで待ちます。期限までに満たされなければ `false` を返します。
func waitUntil(timeout: TimeInterval, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

/// 復号したコマの画素の色を読みます。
enum PixelProbe {
    static func color(in buffer: CVPixelBuffer, x: Int, y: Int) -> HEVCTestEncoder.Color? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              x >= 0, y >= 0, x < CVPixelBufferGetWidth(buffer), y < CVPixelBufferGetHeight(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let pixel = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer) + x * 4).assumingMemoryBound(to: UInt8.self)
        return HEVCTestEncoder.Color(red: pixel[2], green: pixel[1], blue: pixel[0])
    }

    /// 左半分と右半分の中央の色が、試験用の映像の色に近いかどうかです。圧縮と色の変換でずれるため幅を持たせます。
    static func matches(_ buffer: CVPixelBuffer, left: HEVCTestEncoder.Color, right: HEVCTestEncoder.Color,
                        tolerance: Int = 48) -> Bool {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let seenLeft = color(in: buffer, x: width / 4, y: height / 2),
              let seenRight = color(in: buffer, x: width * 3 / 4, y: height / 2) else { return false }
        return seenLeft.isClose(to: left, tolerance: tolerance) && seenRight.isClose(to: right, tolerance: tolerance)
    }
}

extension HEVCTestEncoder.Color {
    func isClose(to other: HEVCTestEncoder.Color, tolerance: Int) -> Bool {
        abs(Int(red) - Int(other.red)) <= tolerance && abs(Int(green) - Int(other.green)) <= tolerance
            && abs(Int(blue) - Int(other.blue)) <= tolerance
    }
}

/// 呼び返しの結果などを試験から読むための、錠で守った値です。
final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value { lock.withLock { stored } }

    func mutate(_ change: (inout Value) -> Void) {
        lock.withLock { change(&stored) }
    }
}
