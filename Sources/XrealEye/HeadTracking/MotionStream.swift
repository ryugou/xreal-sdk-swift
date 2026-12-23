import Foundation
import Network

/// 1Sが送り続けるセンサーの値を受け取ります。接続するだけで届くため、メガネには何も送りません。途切れると接続し直します。
final class MotionStream: @unchecked Sendable {
    enum Event: Sendable {
        case started
        case samples([MotionSample])
        case interrupted(GlassesInterruption)
        case stopped
    }

    /// 1回に読む量（バイト）です。値は1秒に約190 KB届きます。
    private static let readChunk = 16 * 1024

    private let endpoint: EyeEndpoint
    private let timing: EyeStreamTiming
    private let onEvent: @Sendable (Event) -> Void
    private let queue = DispatchQueue(label: "glasses.motion", qos: .userInteractive)
    private let clock = ContinuousClock()
    private let ticker: EyeTicker

    // 以下は `queue` の中だけで使います。古い接続からの通知は捨てます。
    private var wanted = false
    private var route: EyeRoute?
    private var connection: NWConnection?
    private var isReady = false
    /// 接続が整うか、次の値が届くまでの期限です。
    private var deadline: ContinuousClock.Instant?
    private var failures = 0
    private var retryWork: DispatchWorkItem?

    /// - Parameter onEvent: 内部の直列キューから順に呼びます。
    init(endpoint: EyeEndpoint, timing: EyeStreamTiming, onEvent: @escaping @Sendable (Event) -> Void) {
        self.endpoint = endpoint
        self.timing = timing
        self.onEvent = onEvent
        ticker = EyeTicker(queue: queue, interval: timing.tick)
    }

    deinit {
        connection?.cancel()
    }

    func start() {
        queue.async { [self] in
            guard !wanted else { return }
            wanted = true
            failures = 0
            onEvent(.started)
            ticker.run(true) { [weak self] in self?.tick() }
            connect()
        }
    }

    func stop() {
        queue.async { [self] in
            guard wanted else { return }
            wanted = false
            retryWork?.cancel()
            retryWork = nil
            close()
            ticker.run(false) {}
            onEvent(.stopped)
        }
    }

    // MARK: - 接続

    private func connect() {
        let selected: EyeRoute
        do {
            selected = try EyeRoute(endpoint: endpoint, afterFailures: failures)
        } catch {
            fail(error)
            return
        }
        let connection = selected.connection(port: endpoint.motionPort)
        route = selected
        self.connection = connection
        isReady = false
        deadline = clock.now + .seconds(timing.connectTimeout)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, connection === self.connection else { return }
            self.stateChanged(state, connection)
        }
        connection.start(queue: queue)
    }

    private func stateChanged(_ state: NWConnection.State, _ connection: NWConnection) {
        switch state {
        case .ready:
            isReady = true
            deadline = clock.now + .seconds(timing.stallTimeout)
            receive(on: connection)
        case .failed:
            if let route { fail(route.failure(of: connection)) }
        case .cancelled:
            fail(.disconnected(nil))
        default:
            break
        }
    }

    private func receive(on connection: NWConnection) {
        EyeMessageReader(connection, framer: .motion(), chunk: Self.readChunk) { [weak self, weak connection] event in
            guard let self, let connection, connection === self.connection else { return }
            switch event {
            case .messages(let messages): received(messages.compactMap(MotionSample.init))
            case .ended(let reason): fail(reason)
            }
        }.start()
    }

    private func received(_ samples: [MotionSample]) {
        guard !samples.isEmpty else { return }
        failures = 0
        deadline = clock.now + .seconds(timing.stallTimeout)
        onEvent(.samples(samples))
    }

    // MARK: - 期限・途切れ・接続し直し

    private func tick() {
        guard let deadline, clock.now >= deadline, let connection, let route else { return }
        fail(isReady ? .noData : route.failure(of: connection))
    }

    /// いまの接続を終えて途切れを知らせ、間を置いて接続し直します。
    private func fail(_ reason: GlassesInterruption) {
        guard wanted else { return }
        close()
        failures += 1
        onEvent(.interrupted(reason))
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.wanted else { return }
            self.retryWork = nil
            self.connect()
        }
        retryWork = work
        queue.asyncAfter(deadline: .now() + timing.retryDelay(afterFailures: failures), execute: work)
    }

    private func close() {
        connection?.cancel()
        connection = nil
        route = nil
        deadline = nil
    }
}
