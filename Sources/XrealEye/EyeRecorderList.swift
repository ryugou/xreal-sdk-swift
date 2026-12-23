import CoreMedia
import Foundation

/// 届いたコマを、すべての録画に渡します。録画を手放すと、渡すのをやめます。
final class EyeRecorderList: @unchecked Sendable {
    private let lock = NSLock()
    /// `lock` で守ります。
    private let recorders = NSHashTable<EyeRecorder>.weakObjects()

    func add(_ recorder: EyeRecorder) {
        lock.withLock { recorders.add(recorder) }
    }

    func receive(_ event: EyeStreamEvent) {
        guard case .frame(let frame) = event else { return }
        let time = CMClockGetTime(CMClockGetHostTimeClock())
        for recorder in lock.withLock({ recorders.allObjects }) { recorder.append(frame.pixelBuffer, at: time) }
    }
}
