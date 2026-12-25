import Observation
import Testing
@testable import XrealEye

/// 受信、頭の向きの追跡、メガネの操作と、その知らせの記録です。
struct GlassesApp {
    let events = EyeEventRecorder()
    let phases = LockedBox<[HeadTrackingPhase]>([])
    let controlEvents = LockedBox<[GlassesEvent]>([])
    let client: EyeStreamClient
    let tracker: HeadTracker
    let control: GlassesControl

    /// 公開の作り方で作ります。
    init() {
        client = EyeStreamClient { [events] in events.record($0) }
        tracker = HeadTracker { [phases] phase in phases.mutate { $0.append(phase) } }
        control = GlassesControl { [controlEvents] event in controlEvents.mutate { $0.append(event) } }
    }

    /// 待ち時間を変えて作ります。接続先は、公開の作り方と同じです。
    init(timing: EyeStreamTiming) {
        client = EyeStreamClient(endpoint: .glasses, timing: timing) { [events] in events.record($0) }
        tracker = HeadTracker(endpoint: .glasses, timing: timing, mode: .threeDoF) { [phases] phase in
            phases.mutate { $0.append(phase) }
        }
        control = GlassesControl(endpoint: .glasses, timing: timing) { [controlEvents] event in
            controlEvents.mutate { $0.append(event) }
        }
    }

    func start() {
        client.start()
        tracker.start()
        control.start()
    }

    func stop() {
        client.stop()
        tracker.stop()
        control.stop()
    }

    var controlPhases: [GlassesControlPhase] {
        controlEvents.value.compactMap { if case .phase(let phase) = $0 { phase } else { nil } }
    }
    var controlPhase: GlassesControlPhase? { controlPhases.last }
    /// 状態の変化を除いた知らせです。
    var notices: [GlassesEvent] { controlEvents.value.filter { if case .phase = $0 { false } else { true } } }

    /// 3つともつながっているかどうかです。
    var isConnected: Bool { events.phase == .live && phases.value.last == .tracking && controlPhase == .connected }
    /// 1つでも途切れたことがあるかどうかです。
    var isInterrupted: Bool {
        !events.interruptions.isEmpty || phases.value.contains { if case .interrupted = $0 { true } else { false } }
            || controlPhases.contains { if case .interrupted = $0 { true } else { false } }
    }
    /// 3つとも、メガネを見つけられないかどうかです。
    var isMissing: Bool {
        events.phase == .interrupted(.glassesNotFound) && phases.value.last == .interrupted(.glassesNotFound)
            && controlPhase == .interrupted(.glassesNotFound)
    }
}

extension EyeStreamClient {
    /// コマだけを受け取る受信です。接続先は、公開の作り方と同じです。
    static func receivingFrames(_ receive: @escaping @Sendable (EyeFrame) -> Void) -> EyeStreamClient {
        EyeStreamClient { event in
            if case .frame(let frame) = event { receive(frame) }
        }
    }
}

/// `change` の間に、`read` で読んだ値が変わったことを、表示に一度だけ知らせることを確かめます。
func expectChange(
    of read: () -> Void, sourceLocation: SourceLocation = #_sourceLocation, when change: () throws -> Void
) rethrows {
    let changes = LockedBox(0)
    withObservationTracking(read) { changes.mutate { $0 += 1 } }
    #expect(changes.value == 0, sourceLocation: sourceLocation)
    try change()
    #expect(changes.value == 1, sourceLocation: sourceLocation)
}
