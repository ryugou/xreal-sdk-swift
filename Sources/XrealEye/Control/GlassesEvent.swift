/// メガネからの知らせです。
public enum GlassesEvent: Equatable, Sendable {
    /// メガネを操作できるかどうかが変わりました。
    case phase(GlassesControlPhase)
    /// メガネのボタンを押したか、離しました。
    case button(GlassesButton, isPressed: Bool)
    /// メガネの温度です。単位は℃で、センサーごとに届きます。
    case temperature(Double, sensor: Int)
    /// この機器の画面が、メガネに届き始めたか、途切れました。同じ知らせが続けて届くことがあります。
    case displaySignal(isPresent: Bool)
}

extension GlassesEvent {
    /// ボタンの知らせの本体の長さと、中の位置と値です。数値はリトルエンディアンです。
    private enum ButtonLayout {
        static let length = 64
        static let button = 0
        static let state = 4
        static let pressed: UInt32 = 1
        static let released: UInt32 = 2
    }

    /// 温度の知らせの欄の番号です。
    private enum TemperatureField {
        /// センサーの番号と温度を包む欄です。
        static let content: UInt64 = 3
        /// 番号が0のときは省かれます。
        static let sensor: UInt64 = 1
        static let celsius: UInt64 = 2
    }

    /// 画面の信号の知らせの、欄の番号と値です。
    private enum SignalField {
        static let state: UInt64 = 3
        static let present: UInt64 = 1
        static let lost: UInt64 = 2
    }

    /// メガネが自分から送る知らせを読みます。使わない種類と、知らない値には `nil` を返します。
    init?(_ message: EyeMessage) {
        let bytes = [UInt8](message.payload)
        let event: GlassesEvent? = switch message.kind {
        case EyeProtocol.buttonKind: Self.button(bytes)
        case EyeProtocol.temperatureKind: Self.temperature(bytes)
        case EyeProtocol.displaySignalKind: Self.displaySignal(bytes)
        default: nil
        }
        guard let event else { return nil }
        self = event
    }

    private static func button(_ bytes: [UInt8]) -> GlassesEvent? {
        guard bytes.count == ButtonLayout.length,
              let button = GlassesButton(number: bytes.littleEndian(UInt32.self, at: ButtonLayout.button)) else { return nil }
        switch bytes.littleEndian(UInt32.self, at: ButtonLayout.state) {
        case ButtonLayout.pressed: return .button(button, isPressed: true)
        case ButtonLayout.released: return .button(button, isPressed: false)
        default: return nil
        }
    }

    private static func temperature(_ bytes: [UInt8]) -> GlassesEvent? {
        guard case .bytes(let content)? = value(of: TemperatureField.content, in: bytes),
              case .fixed32(let bits)? = value(of: TemperatureField.celsius, in: content) else { return nil }
        let celsius = Double(Float(bitPattern: bits))
        guard celsius.isFinite else { return nil }
        switch value(of: TemperatureField.sensor, in: content) {
        case nil: return .temperature(celsius, sensor: 0)
        case .number(let sensor): return Int(exactly: sensor).map { .temperature(celsius, sensor: $0) }
        default: return nil
        }
    }

    private static func displaySignal(_ bytes: [UInt8]) -> GlassesEvent? {
        switch value(of: SignalField.state, in: bytes) {
        case .number(SignalField.present): .displaySignal(isPresent: true)
        case .number(SignalField.lost): .displaySignal(isPresent: false)
        default: nil
        }
    }

    private static func value(of number: UInt64, in bytes: [UInt8]) -> ProtobufField.Value? {
        ProtobufField.all(in: bytes)?.first { $0.number == number }?.value
    }
}
