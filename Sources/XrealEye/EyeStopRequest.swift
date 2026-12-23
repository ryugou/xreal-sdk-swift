import Foundation
import Network

/// 送った停止の要求の行方です。`EyeStreamClient` の直列キューの中だけで使います。
/// 制御の接続がないときは停止を送るためだけに接続し、要求（request）が決まるまでは接続中として扱います。
final class EyeStopRequest {
    /// 結果が決まるまで解放させません。利用側が止めた直後に参照を手放しても、停止を求め、結果を返します。
    private let client: EyeStreamClient
    let connection: NWConnection
    private(set) var request: EyeControlRequest?
    private(set) var deadline: ContinuousClock.Instant
    private var framer: EyeMessageFramer
    private var completions: [EyeStreamClient.StopCompletion]

    init(client: EyeStreamClient, connection: NWConnection, request: EyeControlRequest?, deadline: ContinuousClock.Instant,
         framer: EyeMessageFramer, completions: [EyeStreamClient.StopCompletion]) {
        self.client = client
        self.connection = connection
        self.request = request
        self.deadline = deadline
        self.framer = framer
        self.completions = completions
    }

    func add(_ more: [EyeStreamClient.StopCompletion]) {
        completions += more
    }

    /// 停止を送るためだけの接続が整い、要求を送りました。
    func sent(_ request: EyeControlRequest, deadline: ContinuousClock.Instant) {
        self.request = request
        self.deadline = deadline
    }

    /// 届いたバイト列を読み、結果が決まれば返します。取引番号の合わないもの（自発の通知など）は読み飛ばします。
    func received(_ data: Data?, ended: Bool) -> EyeStopResult? {
        let messages: [EyeMessage]
        do {
            messages = try framer.append(data ?? Data())
        } catch {
            return .receiveStoppedOnly(.replyUnreadable)
        }
        for message in messages {
            if let result = result(for: message) { return result }
        }
        return ended ? lostResult : nil
    }

    private func result(for message: EyeMessage) -> EyeStopResult? {
        guard let request, let reply = EyeControlReply(message), let outcome = reply.outcome(for: request) else {
            return nil
        }
        switch outcome {
        case .accepted: return .deviceStopConfirmed
        case .rejected(let status): return .receiveStoppedOnly(.rejected(status: status))
        case .unexpectedKind, .malformed: return .receiveStoppedOnly(.replyUnreadable)
        }
    }

    /// 接続が切れたときの結果です。
    var lostResult: EyeStopResult {
        .receiveStoppedOnly(request == nil ? .connectionFailed : .disconnected)
    }

    /// 期限までに決まらなかったときの結果です。
    var expiredResult: EyeStopResult {
        .receiveStoppedOnly(request == nil ? .connectionFailed : .replyTimedOut)
    }

    /// 接続を閉じ、待っている全員に一度だけ結果を返します。
    func finish(_ result: EyeStopResult) {
        connection.cancel()
        let waiting = completions
        completions = []
        for completion in waiting { completion(result) }
    }
}
