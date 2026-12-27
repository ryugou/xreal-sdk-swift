import Network
@testable import XrealEye

extension LoopbackListener {
    /// 待ち受けを始め、整うまで待ちます。`queue` の外で呼びます。
    ///
    /// 待ち受けていない間に、ほかの接続が同じポートを使うことがあります。その接続を閉じた後も約30秒は使えないため、空くまで繰り返します。
    func listen() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while let error = await openingFailure() {
            guard error as? NWError == .posix(.EADDRINUSE), ContinuousClock.now < deadline else { throw error }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private func openingFailure() async -> (any Error)? {
        await withCheckedContinuation { continuation in
            queue.async { self.open { continuation.resume(returning: $0) } }
        }
    }
}
