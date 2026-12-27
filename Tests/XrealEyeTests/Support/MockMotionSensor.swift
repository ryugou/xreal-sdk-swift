import Foundation
import Network
import simd
import Testing
@testable import XrealEye

/// 試験用の模擬センサーです。この機器自身（127.0.0.1）でだけ待ち受け、1Sと同じ形で頭の動きを送り続けます。
/// まねるのは、公開資料で確かめられている振る舞い（接続するだけで値が届くこと、磁気の値が混ざること）だけです。
final class MockMotionSensor: @unchecked Sendable {
    /// 値をまとめて送る間隔です。
    private static let interval = 0.01

    private let queue = DispatchQueue(label: "mock.motion")
    private lazy var listener = LoopbackListener(queue: queue) { [weak self] in self?.accept($0) }

    // 以下は `queue` の中だけで使います。
    private var head: SyntheticHead
    private var angularVelocity = SIMD3<Double>.zero
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var silent = false
    /// メガネの時計でこの時刻になったら、値を送るのをやめます。
    private var silentTime: UInt64?
    private var accepted = 0
    private var received = 0

    init(head: SyntheticHead = SyntheticHead()) {
        self.head = head
    }

    deinit {
        timer?.cancel()
        connection?.cancel()
    }

    /// 待ち受けを始めます。`suspend()` の後に呼ぶと、同じポートで待ち受け直します。
    func start() async throws {
        try await listener.listen()
    }

    /// 接続先です。待ち受けを始めた後に使います。
    func endpoint() throws -> EyeEndpoint {
        try EyeEndpoint(host: EyeProtocol.loopbackHost, motionPort: try #require(queue.sync { listener.port }).rawValue)
    }

    /// ケーブルを抜いたときのように、待ち受けと接続を閉じます。
    func suspend() {
        queue.sync {
            listener.close()
            drop()
        }
    }

    /// 頭をこの角速度で回し続けます。
    func turn(_ angularVelocity: SIMD3<Double>) {
        queue.sync { self.angularVelocity = angularVelocity }
    }

    /// 頭をこの角速度で `duration` 秒だけ回し、接続を保ったまま、値を送るのをやめます。長さはメガネの時計で測るので、遅れて動く環境でも、同じ動きになります。
    ///
    /// - Returns: 回し始める時刻です。
    func turn(_ angularVelocity: SIMD3<Double>, for duration: Double) -> UInt64 {
        queue.sync {
            self.angularVelocity = angularVelocity
            silentTime = head.timestamp + UInt64(duration * 1e9)
            return head.timestamp
        }
    }

    /// 接続を保ったまま、値を送るのをやめるか、再び送ります。
    func setSilent(_ silent: Bool) {
        queue.sync { self.silent = silent }
    }

    /// 上限を超える長さの見出しを送ります。
    func sendCorruptHeader() {
        queue.sync {
            connection?.send(content: Data([0x28, 0x36, 0xFF, 0xFF, 0xFF, 0xF0]), completion: .idempotent)
        }
    }

    /// メガネの時計の時刻と、頭の本当の向きです。
    var current: (timestamp: UInt64, orientation: simd_quatd) { queue.sync { (head.timestamp, head.orientation) } }
    var connectionCount: Int { queue.sync { accepted } }
    var isConnected: Bool { queue.sync { connection != nil } }
    /// 相手から受け取ったバイト数です。
    var receivedByteCount: Int { queue.sync { received } }

    private func accept(_ connection: NWConnection) {
        drop()
        accepted += 1
        self.connection = connection
        connection.start(queue: queue)
        read(connection)
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: Self.interval)
        source.setEventHandler { [weak self] in self?.send() }
        source.resume()
        timer = source
    }

    private func read(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self, connection === self.connection else { return }
            self.received += data?.count ?? 0
            if isComplete || error != nil { self.drop() } else { self.read(connection) }
        }
    }

    private func send() {
        guard !silent, let connection else { return }
        let samples = head.move(angularVelocity, for: Self.interval)
        var data = samples.reduce(into: Data()) { $0 += $1.message.encoded }
        data += MotionSample.magneticMessage(timestamp: head.timestamp).encoded
        connection.send(content: data, completion: .idempotent)
        if let silentTime, head.timestamp >= silentTime { silent = true }
    }

    private func drop() {
        timer?.cancel()
        timer = nil
        connection?.cancel()
        connection = nil
    }
}
