import Foundation

/// 受け取ったコマを専用の直列キューで順に復号します。待ちの列には件数とバイト数の上限があり、遅れたら次のIRAPまで捨てます。
/// 受信をやり直すたびに世代を進め、前の世代のコマは復号も通知もしません。
final class EyeDecodeLoop: @unchecked Sendable {
    enum Event {
        case frame(EyeFrame, generation: Int)
        case failure(EyeVideoIssue, generation: Int)
    }

    struct Tag: Sendable {
        let generation: Int
        let parameterSets: HEVCParameterSets
        let receivedAt: Date
    }

    /// 待ちの上限です。30fpsで約1秒分、または8MBとします。
    static let maxQueuedUnits = 30
    static let maxQueuedBytes = 8 * 1024 * 1024

    private let queue = DispatchQueue(label: "eye.decode", qos: .userInitiated)
    private let lock = NSLock()
    private var pending = HEVCDecodeQueue<Tag>(maxCount: maxQueuedUnits, maxBytes: maxQueuedBytes)
    private var generation = 0
    private var draining = false
    private var output: (@Sendable (Event) -> Void)?
    // 以下は `queue` の中だけで使います。
    private let decoder = HEVCDecoder()
    private var decoderGeneration = 0
    private var sequence: UInt64 = 0

    func setOutput(_ output: @escaping @Sendable (Event) -> Void) {
        lock.withLock { self.output = output }
    }

    /// 新しい受信を始めます（止めたときも呼びます）。待っているコマを捨て、新しい世代を返します。
    func reset() -> Int {
        lock.withLock {
            generation += 1
            pending.removeAll()
            return generation
        }
    }

    func submit(_ unit: HEVCAccessUnit, parameterSets: HEVCParameterSets, generation: Int, receivedAt: Date) {
        let startDraining: Bool = lock.withLock {
            guard generation == self.generation else { return false }
            pending.push(unit, item: Tag(generation: generation, parameterSets: parameterSets, receivedAt: receivedAt))
            guard !draining, !pending.isEmpty else { return false }
            draining = true
            return true
        }
        if startDraining { queue.async { self.drain() } }
    }

    private func drain() {
        while let entry = nextEntry() {
            if entry.item.generation != decoderGeneration {
                decoder.invalidate()
                decoderGeneration = entry.item.generation
                sequence = 0
            }
            do {
                guard case .image(let buffer) = try decoder.decode(entry.unit, parameterSets: entry.item.parameterSets) else {
                    continue
                }
                sequence += 1
                let frame = EyeFrame(pixelBuffer: buffer, receivedAt: entry.item.receivedAt, sequence: sequence)
                emit(.frame(frame, generation: entry.item.generation), generation: entry.item.generation)
            } catch {
                emit(.failure(error, generation: entry.item.generation), generation: entry.item.generation)
            }
        }
    }

    private func nextEntry() -> HEVCDecodeQueue<Tag>.Entry? {
        lock.withLock {
            if let entry = pending.popFirst() { return entry }
            draining = false
            return nil
        }
    }

    /// 世代が古いものは知らせません。最終の判定は受け取る側（`EyeStreamClient` の直列キュー）で、止める操作と同じ順序の中で行います。
    private func emit(_ event: Event, generation: Int) {
        let output: (@Sendable (Event) -> Void)? = lock.withLock { generation == self.generation ? self.output : nil }
        output?(event)
    }
}
