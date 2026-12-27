import CoreVideo
import Foundation

/// 受信の知らせです。
public enum EyeStreamEvent: Sendable {
    /// 受信の状態が変わりました。
    case phase(EyeStreamPhase)
    /// コマを1枚復号しました。
    case frame(EyeFrame)
}

/// 受信の状態です。
public enum EyeStreamPhase: Equatable, Sendable {
    /// 受信していません。
    case stopped
    /// メガネとの接続と映像の開始を進めています。``EyeStreamClient/start()`` の直後の状態です。
    case connecting
    /// メガネが映像の開始を受け付けました。最初のコマの復号を待っています。
    case awaitingVideo
    /// 復号したコマが届き続けています。
    case live
    /// 映像が途切れています。受信を止めるまで自動で接続し直します。接続し直す間もこの状態のままで、メガネが映像の開始を受け付けると ``awaitingVideo`` に変わります。
    case interrupted(EyeInterruption)
}

/// 復号した1コマです。
public struct EyeFrame: @unchecked Sendable {
    /// BGRA（`kCVPixelFormatType_32BGRA`）の画像です。回転は補正しません。復号器と共有している可能性があるため、書き換えずに使ってください。
    public let pixelBuffer: CVPixelBuffer
    /// 映像のデータを受け取った時刻です。この機器の時計で測ります。
    public let receivedAt: Date
    /// 撮影した時刻です。頭の動きと同じ、メガネの時計で測ります。単位はナノ秒です。
    let capturedAt: UInt64
    /// 1回の接続の中での通し番号です。1から数えます。
    let sequence: UInt64
}

/// 受信を止めた結果です。この機器で受信を止めたことと、メガネが撮影を止めたと確かめられたことを区別します。
public enum EyeStopResult: Equatable, Sendable {
    /// メガネが停止を受け付けました。
    case deviceStopConfirmed
    /// メガネに映像の開始を求めていなかったため、停止も求めていません。
    case notStartedOnDevice
    /// 受信は止めましたが、メガネの停止は確かめられませんでした。メガネが撮影を続けている可能性があります。
    case receiveStoppedOnly(EyeStopFailure)
}
