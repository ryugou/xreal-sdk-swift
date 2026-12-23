import Foundation

extension NSError {
    /// OSの関数が返した番号の誤りです。
    convenience init(status: OSStatus) {
        self.init(domain: NSOSStatusErrorDomain, code: Int(status))
    }
}
