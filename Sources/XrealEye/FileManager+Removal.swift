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
}
