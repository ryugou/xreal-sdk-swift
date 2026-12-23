/// メガネを操作できるかどうかです。
public enum GlassesControlPhase: Equatable, Sendable {
    /// メガネとつないでいません。
    case stopped
    /// メガネとの接続を進めています。``GlassesControl/start()`` の直後の状態です。
    case connecting
    /// メガネが応答しています。情報の読み取りと、設定の変更ができます。
    case connected
    /// 途切れています。止めるまで自動で接続し直し、メガネが応答すると ``connected`` に変わります。
    case interrupted(GlassesInterruption)
}

/// メガネのボタンです。
public enum GlassesButton: Sendable {
    /// Xボタンです。
    case x
    /// ＋ボタンです。
    case plus
    /// −ボタンです。
    case minus
    /// Quick Buttonです。
    case quick

    /// 知らせの中の番号です。
    var number: UInt32 {
        switch self {
        case .x: 1
        case .plus: 2
        case .minus: 3
        case .quick: 4
        }
    }

    /// 知らない番号には `nil` を返します。
    init?(number: UInt32) {
        guard let button = [GlassesButton.x, .plus, .minus, .quick].first(where: { $0.number == number }) else { return nil }
        self = button
    }
}

/// レンズの調光の段階です。
public enum GlassesDimming: CaseIterable, Sendable {
    /// 最も明るく透けます。
    case clear
    /// 中間です。
    case medium
    /// 最も暗くします。
    case dark

    var value: UInt8 {
        switch self {
        case .clear: 0
        case .medium: 1
        case .dark: 2
        }
    }
}

/// メガネの画面の見せ方です。
public enum GlassesDisplayMode: CaseIterable, Sendable {
    /// 両目に同じ画面を見せます（2D）。
    case mono
    /// 3840×1080の画面の、左半分を左目に、右半分を右目に見せます（3D）。
    case stereo

    var value: UInt8 {
        switch self {
        case .mono: 0
        case .stereo: 1
        }
    }
}

/// メガネを操作できなかった理由です。
public enum GlassesControlError: Error, Equatable, Sendable {
    /// 明るさが ``GlassesControl/brightnessLevels`` の外です。メガネには何も求めていません。
    case invalidBrightness(Int)
    /// メガネとつながっていません。メガネには何も求めていません。
    case notConnected
    /// 応答を待つ間に接続が切れました。変更が伝わったかどうかは分かりません。
    case disconnected
    /// 応答が期限までに届きませんでした。変更が伝わったかどうかは分かりません。
    case replyTimedOut
    /// メガネが受け付けませんでした。
    case rejected(status: UInt32)
    /// 応答を読めませんでした。
    case replyUnreadable
    /// 校正値の記録を読めませんでした。足りない欄か、ありえない値の欄の名前が付きます。記録の全体を読めなければ、空の文字列です。
    case calibrationUnreadable(field: String)
}
