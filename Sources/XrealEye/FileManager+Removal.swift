import Foundation

extension FileManager {
    /// ファイルを消します。すでにないときは、何もしません。
    func removeFileIfPresent(at url: URL) throws(CocoaError) {
        do {
            try removeItem(at: url)
        } catch {
            let error = CocoaError(wrapping: error)
            if error.code != .fileNoSuchFile { throw error }
        }
    }
}

extension CocoaError {
    /// ファイルを扱う処理が投げた誤りです。ほかの領域の誤りは、もとの誤りとして中に入れます。
    init(wrapping error: any Error) {
        self = error as? CocoaError ?? CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: error])
    }

    /// ファイルを扱う処理を行います。途中でできなくなったら、`undo` で元に戻してから、理由を投げます。
    ///
    /// 元に戻すこともできなければ、その理由も `NSMultipleUnderlyingErrorsKey` に入れて、できなくなった理由を投げます。
    static func perform(_ work: () throws -> Void, undo: () throws -> Void) throws(CocoaError) {
        do {
            try work()
        } catch {
            let reason = CocoaError(wrapping: error)
            do {
                try undo()
            } catch {
                throw CocoaError(
                    reason.code, userInfo: reason.userInfo.merging([NSMultipleUnderlyingErrorsKey: [error as NSError]]) { $1 })
            }
            throw reason
        }
    }
}
