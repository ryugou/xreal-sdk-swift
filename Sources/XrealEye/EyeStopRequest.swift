import Foundation

/// メガネに停止を求め、応答を待ちます。`EyeStreamClient` の直列キューの中だけで使います。
/// 制御の接続がないときは停止を送るためだけに接続し、整うのを待ってから送ります。
final class EyeStopRequest {
    /// 結果が決まるまで解放させません。利用側が止めた直後に参照を手放しても、停止を求め、結果を返します。
    private let client: EyeStreamClient
    let control: ControlUse
    private var request: EyeControlRequest?
    /// 応答を待つ期限です。要求を送るまではありません。
    private(set) var deadline: ContinuousClock.Instant?
    private var completions: [EyeStreamClient.StopCompletion]

    init(client: EyeStreamClient, control: ControlUse, completions: [EyeStreamClient.StopCompletion]) {
        self.client = client
        self.control = control
        self.completions = completions
    }

    func add(_ more: [EyeStreamClient.StopCompletion]) {
        completions += more
    }

    func send(deadline: ContinuousClock.Instant) {
        request = control.send(.stopStream)
        self.deadline = deadline
    }

    /// 届いたメッセージで結果が決まれば返します。ほかの要求への応答や、メガネが自分から送る知らせには `nil` を返します。
    func result(for message: EyeMessage) -> EyeStopResult? {
        guard let request, let reply = EyeControlReply(message), let outcome = reply.outcome(for: request) else {
            return nil
        }
        switch outcome {
        case .accepted: return .deviceStopConfirmed
        case .rejected(let status): return .receiveStoppedOnly(.rejected(status: status))
        case .number, .text, .unexpectedKind, .malformed: return .receiveStoppedOnly(.replyUnreadable)
        }
    }

    /// 応答の前に接続を失ったときの結果です。
    func result(losing reason: GlassesInterruption) -> EyeStopResult {
        guard request != nil else { return .receiveStoppedOnly(.connectionFailed) }
        switch reason {
        case .sendFailed(let error): return .receiveStoppedOnly(.sendFailed(error))
        case .messageTooLong: return .receiveStoppedOnly(.replyUnreadable)
        default: return .receiveStoppedOnly(.disconnected)
        }
    }

    /// 待っている全員に一度だけ結果を返します。
    func finish(_ result: EyeStopResult) {
        let waiting = completions
        completions = []
        for completion in waiting { completion(result) }
    }
}
