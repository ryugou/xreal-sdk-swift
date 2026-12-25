import Foundation

// 模擬のメガネがやり取りする、1Sと同じ形のメッセージです。読む側の決まりは、それぞれの型の `init` にあります。

/// 模擬のメガネが受け取った、制御の要求です。
struct SimulatedRequest: Sendable, Equatable {
    let kind: UInt16
    let transaction: UInt32
    /// 取引番号に続く内容です。
    let body: [UInt8]

    /// 取引番号の後ろに本体を付けた応答です。取引番号は、1Sと同じく最上位ビットを落として返します。
    func reply(_ body: [UInt8] = EyeControlReply.body()) -> Data {
        EyeMessage(kind: kind, transaction: transaction & ~EyeProtocol.transactionFlag, body: body).encoded
    }
}

extension SimulatedRequest {
    /// 取引番号に足りない短いメッセージには `nil` を返します。
    init?(_ message: EyeMessage) {
        guard let content = message.control else { return nil }
        self.init(kind: message.kind, transaction: content.transaction, body: content.body)
    }
}

extension EyeControlReply {
    /// 要求を受け付けた、応答の本体です。
    ///
    /// - Parameter value: 読み取った値です。省くと、受け付けたことだけを表します。
    static func body(_ value: ProtobufField.Value? = nil) -> [UInt8] {
        let content = value.map { ProtobufField(number: Field.value, value: $0).encoded } ?? []
        return ProtobufField(number: Field.result, value: .bytes(content)).encoded
    }
}

extension ProtobufField {
    /// 送る形です。
    var encoded: [UInt8] {
        switch value {
        case .number(let number):
            Self.varint(self.number << 3 | WireType.number) + Self.varint(number)
        case .bytes(let bytes):
            Self.varint(self.number << 3 | WireType.bytes) + Self.varint(UInt64(bytes.count)) + bytes
        case .fixed32(let bits):
            Self.varint(self.number << 3 | WireType.fixed32) + withUnsafeBytes(of: bits.littleEndian, Array.init)
        }
    }

    /// 下位から7ビットずつに分け、続きがあるバイトの最上位ビットを立てます。
    private static func varint(_ value: UInt64) -> [UInt8] {
        var (rest, bytes) = (value, [UInt8]())
        while rest > 0x7F {
            bytes.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        return bytes + [UInt8(rest)]
    }
}

extension GlassesButton {
    /// このボタンを押したか離したときに、メガネが送るメッセージです。
    func message(isPressed: Bool) -> EyeMessage {
        typealias Layout = GlassesEvent.ButtonLayout
        var payload = Data(count: Layout.length)
        payload.put(number, at: Layout.button)
        payload.put(isPressed ? Layout.pressed : Layout.released, at: Layout.state)
        return EyeMessage(kind: EyeProtocol.buttonKind, payload: payload)
    }
}

extension GlassesEvent {
    /// メガネが自分から送るメッセージです。つながり方の変化と、メガネが送れない番号や温度には `nil` を返します。
    var message: EyeMessage? {
        switch self {
        case .phase:
            return nil
        case .button(let button, let isPressed):
            return button.message(isPressed: isPressed)
        case .temperature(let celsius, let sensor):
            guard sensor >= 0, Float(celsius).isFinite else { return nil }
            // 1Sと同じく、番号が0なら、番号の欄を省きます。
            let number = sensor > 0 ? ProtobufField(number: TemperatureField.sensor, value: .number(UInt64(sensor))).encoded : []
            let degrees = ProtobufField(number: TemperatureField.celsius, value: .fixed32(Float(celsius).bitPattern)).encoded
            let field = ProtobufField(number: TemperatureField.content, value: .bytes(number + degrees))
            return EyeMessage(kind: EyeProtocol.temperatureKind, payload: Data(field.encoded))
        case .displaySignal(let isPresent):
            let field = ProtobufField(
                number: SignalField.state, value: .number(isPresent ? SignalField.present : SignalField.lost))
            return EyeMessage(kind: EyeProtocol.displaySignalKind, payload: Data(field.encoded))
        }
    }
}

extension MotionSample {
    /// 1Sで観測された、本体の長さ（バイト）です。
    private static let messageLength = 128

    /// センサーの座標（右がX、下がY、前がZ）に直して入れたメッセージです。
    var message: EyeMessage {
        let values = [angularVelocity, acceleration].flatMap { [Float($0.x), Float(-$0.y), Float(-$0.z)] }
        return Self.message(timestamp: timestamp, kind: Self.motionKind, values)
    }

    /// - Parameters:
    ///   - kind: 値の種類です。
    ///   - values: 角速度の位置から順に入れる値です。角速度の3つの次は、加速度の3つです。
    static func message(timestamp: UInt64, kind: UInt32, _ values: [Float]) -> EyeMessage {
        var payload = Data(count: messageLength)
        payload.put(timestamp, at: Offset.timestamp)
        payload.put(kind, at: Offset.kind)
        for (index, value) in values.enumerated() {
            payload.put(value.bitPattern, at: Offset.angularVelocity + index * MemoryLayout<Float>.size)
        }
        return EyeMessage(kind: EyeProtocol.motionKind, payload: payload)
    }
}

extension EyeVideoPacket {
    /// 撮影した時刻だけを入れたメッセージです。画像は、アプリの中で直接渡します。
    static func message(capturedAt: UInt64) -> EyeMessage {
        var payload = Data(count: EyeProtocol.videoMetadataLength)
        payload.put(capturedAt, at: capturedAtOffset)
        return EyeMessage(kind: EyeProtocol.videoKind, payload: payload)
    }
}

extension Data {
    /// リトルエンディアンの数を、この位置に入れます。
    fileprivate mutating func put(_ value: some FixedWidthInteger, at offset: Int) {
        Swift.withUnsafeBytes(of: value.littleEndian) { replaceSubrange(offset..<(offset + $0.count), with: $0) }
    }
}
