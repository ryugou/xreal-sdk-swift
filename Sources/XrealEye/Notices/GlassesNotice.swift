/// 利用者に知らせることです。並び順は、``GlassesNoticeList`` に出す順番です。
public enum GlassesNotice: CaseIterable, Sendable {
    /// 1Sが見つかりません。ケーブルが外れているときなどに起きます。
    case glassesNotFound
    /// ローカルネットワークの利用が許可されていません。
    case localNetworkDenied
    /// Eyeの映像が途切れています。
    case videoInterrupted
    /// 頭の向きの追跡が途切れています。
    case headTrackingInterrupted
    /// メガネの操作が途切れています。
    case controlInterrupted
    /// iPhoneが熱くなっています。OSが描画などの負荷を減らすよう求める段階（`ProcessInfo.ThermalState.serious`）からです。
    case highTemperature
    /// 充電していないiPhoneの電池の残りが、20%以下です。
    case lowBattery
}

extension GlassesNotice {
    /// 3つの接続の状態から、途切れについて知らせることを選びます。
    ///
    /// 1Sが見つからないときと、ローカルネットワークを使えないときは、すべてが途切れます。その知らせを出すときは、結果として途切れたものを並べません。
    static func interruptions(
        video: EyeStreamPhase,
        headTracking: HeadTrackingPhase,
        control: GlassesControlPhase,
        showing kinds: Set<GlassesNotice>
    ) -> [GlassesNotice] {
        let links: [(notice: GlassesNotice, state: LinkState)] = [
            (.videoInterrupted, video.linkState),
            (.headTrackingInterrupted, headTracking.linkState),
            (.controlInterrupted, control.linkState),
        ]
        // どれかが1Sと通信できていれば、ほかに残る理由は、次に接続し直すまでの古いものです。
        if !links.contains(where: { $0.state == .alive }) {
            let causes: [GlassesNotice] = [.glassesNotFound, .localNetworkDenied]
            let cause = causes.first { cause in
                kinds.contains(cause) && links.contains { $0.state == .interrupted(cause: cause) }
            }
            if let cause { return [cause] }
        }
        return links.filter { $0.state.isInterrupted && kinds.contains($0.notice) }.map(\.notice)
    }
}

/// 3つの接続の状態を、知らせるかどうかの判断に使う形にそろえたものです。
private enum LinkState: Equatable {
    /// 使っていないか、最初の接続を進めています。
    case idle
    /// 1Sと通信できています。
    case alive
    /// 途切れています。すべての接続に共通の原因があれば、その知らせが付きます。
    case interrupted(cause: GlassesNotice?)

    var isInterrupted: Bool {
        if case .interrupted = self { true } else { false }
    }
}

private extension EyeStreamPhase {
    var linkState: LinkState {
        switch self {
        case .stopped, .connecting: .idle
        case .awaitingVideo, .live: .alive
        case .interrupted(.glassesNotFound): .interrupted(cause: .glassesNotFound)
        case .interrupted(.connectionFailed(_, _, .localNetworkDenied)): .interrupted(cause: .localNetworkDenied)
        case .interrupted: .interrupted(cause: nil)
        }
    }
}

private extension HeadTrackingPhase {
    var linkState: LinkState {
        switch self {
        case .stopped, .connecting: .idle
        case .tracking: .alive
        case .interrupted(let reason): .interrupted(cause: reason.sharedCause)
        }
    }
}

private extension GlassesControlPhase {
    var linkState: LinkState {
        switch self {
        case .stopped, .connecting: .idle
        case .connected: .alive
        case .interrupted(let reason): .interrupted(cause: reason.sharedCause)
        }
    }
}

private extension GlassesInterruption {
    var sharedCause: GlassesNotice? {
        switch self {
        case .glassesNotFound: .glassesNotFound
        case .connectionFailed(_, .localNetworkDenied): .localNetworkDenied
        default: nil
        }
    }
}
