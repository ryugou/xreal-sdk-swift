import Foundation
import Network

/// 1Sから映像と頭の動きを受け取り、メガネを操作するための、USB Ethernet上のローカルTCPの決まりです。
/// 公開資料にある実機での観測に合わせ、独自に実装しています。根拠と未確認の点は XrealEye.docc/Protocol.md に記載しています。
enum EyeProtocol {
    /// 1S側の固定アドレスです。この機器は、それぞれと同じ範囲のアドレスを受け取ります。
    static let ncmHost = "169.254.2.1"
    static let ecmHost = "169.254.1.1"
    /// この機器自身です。模擬のメガネだけが使います。
    static let loopbackHost = "127.0.0.1"
    static let videoPort: UInt16 = 52995
    static let motionPort: UInt16 = 52998
    static let controlPort: UInt16 = 52999
    /// 映像メッセージの種類です。
    static let videoKind: UInt16 = 0x2785
    /// 1Sが送る、頭の動きのメッセージの種類です。
    static let motionKind: UInt16 = 0x2836
    /// 頭の動きとして読むメッセージの種類です。1Sでの観測は0x2836だけですが、公開資料は0x2736も同じ形として扱っています。
    static let motionKinds: Set<UInt16> = [motionKind, 0x2736]
    /// ボタンを押したか離したことを知らせるメッセージの種類です。
    static let buttonKind: UInt16 = 0x272E
    /// 温度を知らせるメッセージの種類です。
    static let temperatureKind: UInt16 = 0x278A
    /// 画面の映像がメガネに届き始めたか途切れたことを知らせるメッセージの種類です。
    static let displaySignalKind: UInt16 = 0x2766
    /// メガネが制御の接続に自分から送るメッセージの種類です。取引番号がなく、見出しのすぐ後に中身が続きます。
    /// 0x2712（メガネのボタンによる操作）と0x273D（意味は不明）は、読み飛ばします。
    static let notificationKinds: Set<UInt16> = [buttonKind, temperatureKind, displaySignalKind, 0x2712, 0x273D]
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
    /// 制御1メッセージの上限です。観測された最大は校正値の約220 KBですが、自発の通知（0x278Aなど）の大きさの上限は確かめられていません。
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

/// 接続先です。1S（USBのリンクローカル固定アドレス）か、模擬のメガネが待ち受けるこの機器自身に限ります。
struct EyeEndpoint: Equatable, Sendable {
    let host: String
    let videoPort: UInt16
    let controlPort: UInt16
    let motionPort: UInt16

    static let glasses = EyeEndpoint(
        checkedHost: EyeProtocol.ncmHost, videoPort: EyeProtocol.videoPort, controlPort: EyeProtocol.controlPort,
        motionPort: EyeProtocol.motionPort)

    /// 模擬のメガネが待ち受けている、この機器自身です。
    static func simulator(videoPort: UInt16, controlPort: UInt16, motionPort: UInt16) -> EyeEndpoint {
        EyeEndpoint(
            checkedHost: EyeProtocol.loopbackHost, videoPort: videoPort, controlPort: controlPort, motionPort: motionPort)
    }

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

/// メガネに送ってよい要求です。未知の番号は制御サービスを止めることがある（0x2711での観測）ため、1Sで動くことが公開資料に記録されているものだけに限ります。
enum EyeCommand: Equatable, Sendable {
    case startStream
    case stopStream
    case softwareVersion
    case dspVersion
    case displayMode
    /// メガネごとに工場で測った値（校正値）です。
    case calibration
    /// 0から9までです。
    case setBrightness(UInt8)
    case setDimming(GlassesDimming)
    case setDisplayMode(GlassesDisplayMode)

    /// メッセージの種類です。応答も同じ種類で届きます。
    var kind: UInt16 {
        switch self {
        case .startStream: 0x2781
        case .stopStream: 0x2782
        case .softwareVersion: 0x271D
        case .dspVersion: 0x272D
        case .displayMode: 0x2821
        case .calibration: 0x271F
        case .setBrightness: 0x271C
        case .setDimming: 0x2727
        case .setDisplayMode: 0x2822
        }
    }

    /// 取引番号に続く内容です。
    var body: [UInt8] {
        switch self {
        // 解像度などは変えず、メガネの既定のまま受け取ります。
        case .startStream, .stopStream: [0x1A, 0x00]
        case .softwareVersion, .dspVersion, .displayMode, .calibration: [0x18, 0x00]
        case .setBrightness(let level): Self.setting(level)
        case .setDimming(let dimming): Self.setting(dimming.value)
        case .setDisplayMode(let mode): Self.setting(mode.value)
        }
    }

    /// 値は1バイトのvarintなので、127までに限ります。
    private static func setting(_ value: UInt8) -> [UInt8] { [0x1A, 0x02, 0x08, value] }
}

/// 制御の要求です。見出しの長さは取引番号と本体を数えます。
struct EyeControlRequest: Equatable, Sendable {
    let command: EyeCommand
    let transaction: UInt32

    var encoded: Data { EyeMessage(kind: command.kind, transaction: transaction, body: command.body).encoded }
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

    /// 送る形（見出しと本体）です。模擬のメガネも同じ形で送ります。
    var encoded: Data {
        var data = Data()
        data.reserveCapacity(EyeProtocol.headerLength + payload.count)
        data.appendBigEndian(kind)
        data.appendBigEndian(UInt32(payload.count))
        data.append(payload)
        return data
    }
}

/// 制御のメッセージの本体は、取引番号で始まり、中身が続きます。
extension EyeMessage {
    init(kind: UInt16, transaction: UInt32, body: [UInt8]) {
        var payload = Data()
        payload.appendBigEndian(transaction)
        payload.append(contentsOf: body)
        self.init(kind: kind, payload: payload)
    }

    /// 取引番号と、それに続く中身です。取引番号に足りない短いメッセージでは `nil` です。
    var control: (transaction: UInt32, body: [UInt8])? {
        let bytes = [UInt8](payload)
        guard bytes.count >= EyeProtocol.transactionLength else { return nil }
        return (EyeMessageFramer.bigEndianUInt32(bytes, at: 0), Array(bytes[EyeProtocol.transactionLength...]))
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
    /// 受け付けました。値を読み取る要求では、値が0であることを表します。
    case accepted
    case number(UInt32)
    case text(String)
    case rejected(status: UInt32)
    /// 取引番号は合いますが、種類が要求と違います。
    case unexpectedKind(UInt16)
    /// 本体が知っている形ではありません。
    case malformed([UInt8])

    var text: String? {
        if case .text(let text) = self { text } else { nil }
    }
}

/// 制御の応答です。本体の先頭4バイトが要求の取引番号で、続きが結果です。
struct EyeControlReply: Equatable, Sendable {
    /// 結果を包む欄の番号と、その中の欄の番号です。
    enum Field {
        static let result: UInt64 = 4
        /// 0は受け付けを表します。
        static let status: UInt64 = 1
        static let value: UInt64 = 2
    }

    let kind: UInt16
    let transaction: UInt32
    let body: [UInt8]

    /// メガネが自分から送る知らせと、取引番号に足りない短いメッセージには `nil` を返します。
    init?(_ message: EyeMessage) {
        guard !EyeProtocol.notificationKinds.contains(message.kind), let content = message.control else { return nil }
        kind = message.kind
        (transaction, body) = content
    }

    /// 要求への応答なら結果を返します。取引番号が違うもの（古い要求の応答など）には `nil` を返します。
    /// 1Sは要求の最上位ビットを落として返す（公開資料での観測）ため、残りのビットで照合します。
    func outcome(for request: EyeControlRequest) -> EyeControlOutcome? {
        guard (transaction ^ request.transaction) & ~EyeProtocol.transactionFlag == 0 else { return nil }
        guard kind == request.command.kind else { return .unexpectedKind(kind) }
        return Self.parseResult(body) ?? .malformed(body)
    }

    private static func parseResult(_ body: [UInt8]) -> EyeControlOutcome? {
        guard let outer = ProtobufField.all(in: body), outer.count == 1, outer[0].number == Field.result,
              case .bytes(let result) = outer[0].value,
              let inner = ProtobufField.all(in: result), inner.count <= 1 else { return nil }
        guard let field = inner.first else { return .accepted }
        switch (field.number, field.value) {
        case (Field.status, .number(let status)):
            return status == 0 ? .accepted : UInt32(exactly: status).map { .rejected(status: $0) }
        case (Field.value, .number(let value)):
            return UInt32(exactly: value).map { .number($0) }
        case (Field.value, .bytes(let bytes)):
            return String(bytes: bytes, encoding: .utf8).map { .text($0) }
        default:
            return nil
        }
    }
}

/// 映像メッセージの本体です。付帯情報のうち、使うのは撮影した時刻だけです。
struct EyeVideoPacket {
    /// 撮影した時刻の位置です。数値はリトルエンディアンです。
    static let capturedAtOffset = 24

    /// コマを撮影した時刻です。頭の動きと同じ、メガネの時計で測ります。単位はナノ秒です。
    let capturedAt: UInt64
    /// HEVC（Annex-B）の部分です。
    let annexB: Data

    init(_ payload: Data) throws(EyeVideoIssue) {
        guard payload.count >= EyeProtocol.videoMetadataLength else {
            throw .messageTooShort(length: payload.count, minimum: EyeProtocol.videoMetadataLength)
        }
        let metadata = [UInt8](payload.prefix(EyeProtocol.videoMetadataLength))
        capturedAt = metadata.littleEndian(UInt64.self, at: Self.capturedAtOffset)
        annexB = Data(payload.dropFirst(EyeProtocol.videoMetadataLength))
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

extension [UInt8] {
    func littleEndian<Value: FixedWidthInteger>(_ type: Value.Type, at offset: Int) -> Value {
        withUnsafeBytes { Value(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: type)) }
    }
}
