import Foundation
import OSLog

/// このパッケージの出来事を、システムのログに出します。どの出来事も、``notice(_:_:)`` と ``failed(to:_:)`` を通して、同じ形で出します。
///
/// メガネの個体の番号と校正値、ファイルの場所は出しません。`info` の段階のものは、システムが十数秒しか覚えていないことがあるため、`notice` か `error` で出します。
struct EventLog: Sendable {
    private let logger: Logger

    /// - Parameter component: 出来事を起こした、公開の型か関数の名前です。
    init(_ component: String) {
        logger = Logger(subsystem: "XrealEye", category: component)
    }

    /// 起きたことを、`<本文> <名前>=<値> …` の形で出します。
    func notice(_ body: String, _ values: KeyValuePairs<String, any Sendable> = [:]) {
        let line = values.reduce(into: body) { line, item in
            let value = Self.text(item.value)
            // 空白のある値は、どこまでが値かを見分けられるように囲みます。
            line += " \(item.key)=\(value.contains(" ") ? "\"\(value)\"" : value)"
        }
        logger.notice("\(line, privacy: .public)")
    }

    /// できなかったことを、`failed to <すること>: <原因>` の形で出します。
    func failed(to action: String, _ cause: some Sendable) {
        logger.error("failed to \(Self.text(action), privacy: .public): \(Self.text(cause), privacy: .public)")
    }

    /// メガネとつなぎ始めたことを出します。
    func connecting(over link: EyeLink, afterFailures failures: Int) {
        notice("connecting", ["link": link, "failures": failures])
    }

    /// メガネとの接続の状態が変わったことを出します。途切れは、できなかったこととして、理由を出します。
    ///
    /// - Parameter action: 途切れたときに、``failed(to:_:)`` に渡します。
    func changed(to phase: some LinkPhase, failing action: String) {
        if let reason = phase.interruption {
            failed(to: action, reason)
        } else {
            notice("phase changed", ["phase": phase])
        }
    }

    /// 文書で探せる型の名前のまま、短くした文字列です。システムの誤りは、説明にファイルの場所が入ることがあるため、領域と番号だけにします。
    private static func text(_ value: some Sendable) -> String {
        let isSystemError = value is any CustomNSError || type(of: value as Any) is NSError.Type
        if isSystemError, let error = value as? NSError { return "\(error.domain) \(error.code)" }
        return String(describing: value).replacingOccurrences(of: "XrealEye.", with: "")
    }
}

/// メガネとの接続の状態です。
protocol LinkPhase: Sendable {
    /// 途切れているときの理由です。
    var interruption: (any Error)? { get }
}

extension EyeStreamPhase: LinkPhase {
    var interruption: (any Error)? { if case .interrupted(let reason) = self { reason } else { nil } }
}

extension HeadTrackingPhase: LinkPhase {
    var interruption: (any Error)? { if case .interrupted(let reason) = self { reason } else { nil } }
}

extension GlassesControlPhase: LinkPhase {
    var interruption: (any Error)? { if case .interrupted(let reason) = self { reason } else { nil } }
}

/// コマや画面の更新のたびに行う、1つの処理の失敗を、ログに出します。続けて失敗する間は、最初の1回だけ出します。
struct FailureLog: Sendable {
    private let log: EventLog
    private let action: String
    private var isFailing = false

    /// - Parameters:
    ///   - component: ``EventLog`` に渡すものと同じです。
    ///   - action: 失敗したときに、``EventLog/failed(to:_:)`` に渡します。
    init(_ component: String, _ action: String) {
        log = EventLog(component)
        self.action = action
    }

    /// 1回分の結果を伝えます。うまくいけば `nil` です。
    mutating func report(_ error: (any Error)?) {
        if let error, !isFailing { log.failed(to: action, error) }
        isFailing = error != nil
    }

    /// `work` の答えです。失敗すれば `nil` です。
    mutating func attempt<Value>(_ work: () throws -> Value) -> Value? {
        do {
            let value = try work()
            report(nil)
            return value
        } catch {
            report(error)
            return nil
        }
    }
}
