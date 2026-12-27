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
