import Foundation
import Network

/// 1Sから、XREAL Eyeのカラー映像と頭の動きを、USB Ethernet上のローカルTCPで受け取るための決まりです。
/// 公開資料にある実機での観測に合わせ、独自に実装しています。根拠と未確認の点は XrealEye.docc/Protocol.md に記載しています。
enum EyeProtocol {
    /// 1S側の固定アドレスです。この機器は、それぞれと同じ範囲のアドレスを受け取ります。
    static let ncmHost = "169.254.2.1"
    static let ecmHost = "169.254.1.1"
    /// この機器自身です。試験用の模擬メガネだけが使います。
    static let loopbackHost = "127.0.0.1"
    static let videoPort: UInt16 = 52995
    static let motionPort: UInt16 = 52998
    static let controlPort: UInt16 = 52999
    /// 映像メッセージの種類です。
    static let videoKind: UInt16 = 0x2785
    /// 頭の動きのメッセージの種類です。1Sでの観測は0x2836だけですが、公開資料は0x2736も同じ形として扱っています。
    static let motionKinds: Set<UInt16> = [0x2836, 0x2736]
    /// メッセージの見出し（種類2バイトと長さ4バイト）の長さです。どちらもビッグエンディアンです。
    static let headerLength = 6
    /// 制御メッセージの本体の先頭にある取引番号の長さです。
    static let transactionLength = 4
    /// 要求の取引番号に立てる最上位ビットです。
    static let transactionFlag: UInt32 = 0x8000_0000
    /// 映像メッセージの本体のうち、HEVC（Annex-B）より前にある付帯情報の長さです。
    static let videoMetadataLength = 97
    /// 映像1メッセージの上限です。1280×720のHEVC 1コマより十分に大きく、壊れた長さで際限なく待たない値にします。
    static let maxVideoPayload = 4 * 1024 * 1024
    /// 制御1メッセージの上限です。開始と停止の応答は数バイトですが、自発の通知（0x278Aなど）の大きさの上限は確かめられていません。
    /// 通知のために映像を受け取れなくならないよう余裕を持たせ、それでも際限なく待たない値にします。
    static let maxControlPayload = 1024 * 1024
    /// 頭の動き1メッセージの上限です。観測された長さは128バイトです。形が変わっても読み飛ばせるよう、余裕を持たせます。
    static let maxMotionPayload = 64 * 1024
}

/// 接続先に指定できない値です。
enum EyeEndpointError: Error, Equatable {
    case hostNotPermitted(String)
    case invalidPort
}

/// 接続先です。1S（USBのリンクローカル固定アドレス）か、試験用のこの機器自身に限ります。
struct EyeEndpoint: Equatable, Sendable {
    let host: String
    let videoPort: UInt16
    let controlPort: UInt16
    let motionPort: UInt16

    static let glasses = EyeEndpoint(
        checkedHost: EyeProtocol.ncmHost, videoPort: EyeProtocol.videoPort, controlPort: EyeProtocol.controlPort,
        motionPort: EyeProtocol.motionPort)

    /// 関係のない機器やネットワークを探らないよう、1Sとこの機器自身以外の相手を拒みます。
    init(host: String, videoPort: UInt16 = EyeProtocol.videoPort, controlPort: UInt16 = EyeProtocol.controlPort,
         motionPort: UInt16 = EyeProtocol.motionPort) throws(EyeEndpointError) {
        guard Self.permittedHosts.contains(host) else { throw .hostNotPermitted(host) }
        guard videoPort != 0, controlPort != 0, motionPort != 0 else { throw .invalidPort }
        self.init(checkedHost: host, videoPort: videoPort, controlPort: controlPort, motionPort: motionPort)
    }

    private init(checkedHost: String, videoPort: UInt16, controlPort: UInt16, motionPort: UInt16) {
        self.host = checkedHost
        self.videoPort = videoPort
        self.controlPort = controlPort
        self.motionPort = motionPort
    }

    private static let permittedHosts: Set<String> = [EyeProtocol.ncmHost, EyeProtocol.loopbackHost]

    /// 接続の条件です。Wi-Fiとモバイル通信を使わせず、同じアドレスの別の機器へ届かないようにします。アプリのほかの通信には影響しません。
    static func connectionParameters() -> NWParameters {
        let parameters = NWParameters.tcp
        parameters.prohibitedInterfaceTypes = [.wifi, .cellular]
        parameters.includePeerToPeer = false
        return parameters
    }
}

/// 送ってよい制御コマンドです。未知の番号は制御サービスを止めることがある（0x2711での観測）ため、映像の開始と停止だけに限ります。
enum EyeCommand: UInt16, Sendable, CaseIterable {
    case startStream = 0x2781
    case stopStream = 0x2782
}

/// 制御の要求です。見出しの長さは取引番号と本体を数えます。
struct EyeControlRequest: Equatable, Sendable {
    /// 映像の開始と停止に付ける空の設定です。解像度などは変えず、メガネの既定のまま受け取ります。
    static let emptySettings: [UInt8] = [0x1A, 0x00]
    let command: EyeCommand
    let transaction: UInt32

    var encoded: Data {
        var data = Data()
        data.reserveCapacity(EyeProtocol.headerLength + EyeProtocol.transactionLength + Self.emptySettings.count)
        data.appendBigEndian(command.rawValue)
        data.appendBigEndian(UInt32(EyeProtocol.transactionLength + Self.emptySettings.count))
        data.appendBigEndian(transaction)
        data.append(contentsOf: Self.emptySettings)
        return data
    }
}

/// 要求ごとに変わる取引番号です。最上位ビットを立て、残りの部分に0は使いません。
struct EyeTransactionCounter: Sendable {
    private var value: UInt32

    init(seed: UInt32) {
        value = seed & ~EyeProtocol.transactionFlag
    }

    mutating func next() -> UInt32 {
        value = (value &+ 1) & ~EyeProtocol.transactionFlag
        if value == 0 { value = 1 }
        return value | EyeProtocol.transactionFlag
    }
}

/// 見出しで区切った1メッセージです。本体は、見出しの長さが数えるバイト列です。
struct EyeMessage: Equatable, Sendable {
    let kind: UInt16
    let payload: Data

    /// 送る形（見出しと本体）です。試験用の模擬メガネも同じ形で送ります。
    var encoded: Data {
        var data = Data()
        data.reserveCapacity(EyeProtocol.headerLength + payload.count)
        data.appendBigEndian(kind)
        data.appendBigEndian(UInt32(payload.count))
        data.append(payload)
        return data
    }
}

/// 上限を超える長さの見出しです。以降の区切りが分からないため、受け取ったら接続を閉じて開始し直します。
struct EyeMessageTooLong: Error, Equatable {
    let kind: UInt16
    let length: Int
    let limit: Int
}

/// TCPで分かれたり連なったりして届くバイト列を、見出しの長さでメッセージに区切ります。
/// 上限を超える長さは本体を待たずに拒み、保持するのは未完成の1メッセージ分だけにします。
struct EyeMessageFramer: Sendable {
    let maxPayload: Int
    private var buffer: [UInt8] = []

    init(maxPayload: Int) {
        self.maxPayload = maxPayload
    }

    static func video() -> EyeMessageFramer { EyeMessageFramer(maxPayload: EyeProtocol.maxVideoPayload) }
    static func control() -> EyeMessageFramer { EyeMessageFramer(maxPayload: EyeProtocol.maxControlPayload) }
    static func motion() -> EyeMessageFramer { EyeMessageFramer(maxPayload: EyeProtocol.maxMotionPayload) }

    /// まだ区切れていないバイト数です。
    var pendingByteCount: Int { buffer.count }

    /// 受け取ったバイト列を足し、そろったメッセージを届いた順に返します。長さが上限を超えたら投げ、以降は使えません。
    mutating func append(_ data: Data) throws(EyeMessageTooLong) -> [EyeMessage] {
        buffer.append(contentsOf: data)
        var messages: [EyeMessage] = []
        var offset = 0
        while buffer.count - offset >= EyeProtocol.headerLength {
            let kind = UInt16(buffer[offset]) << 8 | UInt16(buffer[offset + 1])
            let length = Int(Self.bigEndianUInt32(buffer, at: offset + 2))
            guard length <= maxPayload else {
                buffer.removeAll()
                throw EyeMessageTooLong(kind: kind, length: length, limit: maxPayload)
            }
            let start = offset + EyeProtocol.headerLength
            guard buffer.count - start >= length else { break }
            messages.append(EyeMessage(kind: kind, payload: Data(buffer[start..<(start + length)])))
            offset = start + length
        }
        if offset > 0 { buffer.removeFirst(offset) }
        return messages
    }

    static func bigEndianUInt32(_ bytes: [UInt8], at index: Int) -> UInt32 {
        UInt32(bytes[index]) << 24 | UInt32(bytes[index + 1]) << 16 | UInt32(bytes[index + 2]) << 8 | UInt32(bytes[index + 3])
    }
}

/// 制御の応答の中身です。
enum EyeControlOutcome: Equatable, Sendable {
    case accepted
    case rejected(status: UInt32)
    /// 取引番号は合いますが、種類が要求と違います。
    case unexpectedKind(UInt16)
    /// 本体が知っている形（`22 00` か `22 <長さ> 08 <状態>`）ではありません。
    case malformed([UInt8])
}

/// 制御の応答です。本体の先頭4バイトが要求の取引番号で、続きが結果です。
struct EyeControlReply: Equatable, Sendable {
    /// 結果を包む欄（protobufのfield 4、長さ付き）です。
    static let resultTag: UInt8 = 0x22
    /// 状態の欄（protobufのfield 1、整数）です。0は受け付けを表します。
    static let statusTag: UInt8 = 0x08
    static let maxStatusBytes = 5

    let kind: UInt16
    let transaction: UInt32
    let body: [UInt8]

    /// 取引番号に足りない短いメッセージ（自発の通知など）は、応答として扱いません。
    init?(_ message: EyeMessage) {
        let bytes = [UInt8](message.payload)
        guard bytes.count >= EyeProtocol.transactionLength else { return nil }
        kind = message.kind
        transaction = EyeMessageFramer.bigEndianUInt32(bytes, at: 0)
        body = Array(bytes[EyeProtocol.transactionLength...])
    }

    /// 要求への応答なら結果を返します。取引番号が違うもの（自発の通知や古い要求の応答）には `nil` を返します。
    /// 1Sは要求の最上位ビットを落として返す（公開資料での観測）ため、残りのビットで照合します。
    func outcome(for request: EyeControlRequest) -> EyeControlOutcome? {
        guard (transaction ^ request.transaction) & ~EyeProtocol.transactionFlag == 0 else { return nil }
        guard kind == request.command.rawValue else { return .unexpectedKind(kind) }
        return Self.parseResult(body)
    }

    private static func parseResult(_ body: [UInt8]) -> EyeControlOutcome {
        guard body.count >= 2, body[0] == resultTag, Int(body[1]) == body.count - 2 else { return .malformed(body) }
        let inner = body[2...]
        guard let first = inner.first else { return .accepted }
        guard first == statusTag, let status = varint(inner.dropFirst()) else { return .malformed(body) }
        return status == 0 ? .accepted : .rejected(status: status)
    }

    /// 末尾までちょうど1つの整数として読めるときだけ値を返します。
    private static func varint(_ bytes: ArraySlice<UInt8>) -> UInt32? {
        guard !bytes.isEmpty, bytes.count <= maxStatusBytes else { return nil }
        var value: UInt64 = 0
        for (index, byte) in bytes.enumerated() {
            value |= UInt64(byte & 0x7F) << (7 * index)
            let isLast = index == bytes.count - 1
            guard (byte & 0x80 == 0) == isLast else { return nil }
        }
        return value <= UInt64(UInt32.max) ? UInt32(value) : nil
    }
}

/// 映像メッセージの本体から、HEVC（Annex-B）の部分を取り出します。付帯情報の時刻と番号は形が確かめられていないため使いません。
enum EyeVideoPacket {
    static func annexB(from payload: Data) throws(EyeVideoIssue) -> Data {
        guard payload.count >= EyeProtocol.videoMetadataLength else {
            throw .messageTooShort(length: payload.count, minimum: EyeProtocol.videoMetadataLength)
        }
        return Data(payload.dropFirst(EyeProtocol.videoMetadataLength))
    }
}

extension Data {
    mutating func appendBigEndian(_ value: UInt16) {
        append(contentsOf: [UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    mutating func appendBigEndian(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }
}
