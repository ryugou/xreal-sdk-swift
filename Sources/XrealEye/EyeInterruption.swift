import Foundation
import Network

/// 映像が途切れた理由です。
public enum EyeInterruption: Error, Equatable, Sendable {
    /// この機器の有線インターフェイスを調べられませんでした。値はOSのエラー番号です。
    case interfaceLookupFailed(errno: Int32)
    /// 1Sとつながる有線アドレスが見つかりません。ケーブルが外れているときなどに起きます。
    case glassesNotFound
    /// メガネとの接続に失敗しました。
    case connectionFailed(EyeChannel, EyeLink, EyeConnectionFailure)
    /// メガネとの接続が切れました。OSがエラーを報告したときだけ値が入ります。
    case disconnected(EyeChannel, NWError?)
    /// メガネへ要求を送れませんでした。
    case sendFailed(NWError)
    /// 上限を超える長さのメッセージが届き、続きを読めなくなりました。
    case messageTooLong(EyeChannel, kind: UInt16, length: Int, limit: Int)
    /// メガネが映像の開始を受け付けませんでした。
    case startRejected(status: UInt32)
    /// 映像の開始に対して、種類の違う応答が返りました。
    case startReplyUnexpected(kind: UInt16)
    /// 映像の開始の応答を読めませんでした。
    case startReplyUnreadable
    /// 映像の開始の応答が期限までに届きませんでした。
    case startReplyTimedOut
    /// 映像の開始は受け付けられましたが、期限までにコマを復号できませんでした。
    case noVideo(EyeVideoIssue?)
    /// コマが届かなくなりました。接続を保ったまま、映像が戻るのを待っています。
    case stalled(EyeVideoIssue?)
    /// コマが届かない状態が続いたため、接続し直します。
    case stalledReconnecting(EyeVideoIssue?)
}

/// メガネとの接続が途切れた理由です。
public enum GlassesInterruption: Error, Equatable, Sendable {
    /// この機器の有線インターフェイスを調べられませんでした。値はOSのエラー番号です。
    case interfaceLookupFailed(errno: Int32)
    /// 1Sとつながる有線アドレスが見つかりません。ケーブルが外れているときなどに起きます。
    case glassesNotFound
    /// メガネとの接続に失敗しました。
    case connectionFailed(EyeLink, EyeConnectionFailure)
    /// メガネとの接続が切れました。OSがエラーを報告したときだけ値が入ります。
    case disconnected(NWError?)
    /// メガネへ要求を送れませんでした。
    case sendFailed(NWError)
    /// 接続していますが、読める値や応答が届きません。
    case noData
    /// 上限を超える長さのメッセージが届き、続きを読めなくなりました。
    case messageTooLong(kind: UInt16, length: Int, limit: Int)
}

/// メガネとの2本の接続です。
public enum EyeChannel: Sendable {
    /// 映像を受け取る接続です。
    case video
    /// 映像の開始と停止を求める接続です。
    case control
}

/// 1Sとの有線経路です。
public enum EyeLink: Sendable {
    /// USB NCM。1S側のアドレスは `169.254.2.1` です。
    case ncm
    /// USB ECM。1S側のアドレスは `169.254.1.1` です。
    case ecm
}

/// 接続に失敗した原因です。
public enum EyeConnectionFailure: Equatable, Sendable {
    /// ローカルネットワークの利用が許可されていません。
    case localNetworkDenied
    /// 期限までに接続できず、OSからもエラーの報告がありませんでした。
    case timedOut
    /// OSが報告したエラーです。
    case system(NWError)
}

/// 届いた映像をコマにできなかった理由です。
public enum EyeVideoIssue: Error, Equatable, Sendable {
    /// 映像メッセージが短く、映像の部分を取り出せませんでした。
    case messageTooShort(length: Int, minimum: Int)
    /// 復号に必要な情報（VPS・SPS・PPS）がまだ届いていません。
    case parameterSetsMissing
    /// 映像の形式を読めませんでした。
    case formatRejected(OSStatus)
    /// 復号を始められませんでした。
    case sessionRejected(OSStatus)
    /// 復号に渡すデータを用意できませんでした。
    case sampleRejected(OSStatus)
    /// コマを復号できませんでした。
    case decodeFailed(OSStatus)
    /// 復号しても画像が得られませんでした。
    case noImage
}

/// メガネの停止を確かめられなかった理由です。
public enum EyeStopFailure: Equatable, Sendable {
    /// 1Sとつながる有線経路がなく、停止を求められませんでした。
    case glassesNotFound
    /// 停止を求めるための接続ができませんでした。
    case connectionFailed
    /// 停止の応答を待つ間に接続が切れました。
    case disconnected
    /// 停止の要求を送れませんでした。
    case sendFailed(NWError)
    /// メガネが停止を受け付けませんでした。
    case rejected(status: UInt32)
    /// 停止の応答を読めませんでした。
    case replyUnreadable
    /// 停止の応答が期限までに届きませんでした。
    case replyTimedOut
}
