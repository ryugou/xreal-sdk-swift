import Foundation
import OSLog

/// このパッケージができなかったことのうち、呼び出し元に知らせられないものを、システムのログに出します。
///
/// ファイルの場所は出しません。
struct EventLog: Sendable {
    private let logger: Logger

    /// - Parameter component: できなかった、公開の型か関数の名前です。
    init(_ component: String) {
        logger = Logger(subsystem: "XrealEye", category: component)
    }

    /// できなかったことを、`failed to <すること>: <原因>` の形で出します。
    func failed(to action: String, _ cause: some Sendable) {
        logger.error("failed to \(Self.text(action), privacy: .public): \(Self.text(cause), privacy: .public)")
    }

    /// 文書で探せる型の名前のまま、短くした文字列です。システムの誤りは、説明にファイルの場所が入ることがあるため、領域と番号だけにします。
    private static func text(_ value: some Sendable) -> String {
        let isSystemError = value is any CustomNSError || type(of: value as Any) is NSError.Type
        if isSystemError, let error = value as? NSError { return "\(error.domain) \(error.code)" }
        return String(describing: value).replacingOccurrences(of: "XrealEye.", with: "")
    }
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
