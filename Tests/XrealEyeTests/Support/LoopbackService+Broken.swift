import Network
@testable import XrealEye

extension LoopbackService {
    /// `isBroken` の間は、ポートが空いていないときの理由で失敗する待ち受けです。
    static func listen(failingWhile isBroken: LockedBox<Bool>) -> Listen {
        { listener, completion in
            if isBroken.value { completion(NWError.portInUse) } else { listener.open(completion) }
        }
    }

    /// `isPausing` の間は、待ち受けを始める前に、`probe` で止まる待ち受けです。
    static func listen(pausing probe: ExclusionProbe, while isPausing: LockedBox<Bool> = LockedBox(true)) -> Listen {
        { listener, completion in
            if isPausing.value { probe.pause() }
            listener.open(completion)
        }
    }
}

extension NWError {
    static let portInUse = NWError.posix(.EADDRINUSE)
}
