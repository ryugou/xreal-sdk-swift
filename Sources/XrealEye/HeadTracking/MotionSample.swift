import Foundation

/// センサーの1回分の値です。座標は、右がX、上がY、手前がZです。
struct MotionSample: Equatable, Sendable {
    /// メガネの時計の時刻です。単位はナノ秒です。
    let timestamp: UInt64
    /// 角速度です。単位はrad/sです。
    let angularVelocity: SIMD3<Double>
    /// 加速度です。単位はm/s²です。止まっているときは、重力と反対の上を向きます。
    let acceleration: SIMD3<Double>
}

extension MotionSample {
    /// 本体の中の位置です。数値はリトルエンディアンです。先頭の機器番号は使いません。
    private enum Offset {
        static let timestamp = 0x08
        static let kind = 0x18
        static let angularVelocity = 0x1C
        static let acceleration = 0x28
        static let end = 0x34
    }

    /// 角速度と加速度の入った値の種類です。ほかに磁気（0x04）が届きます。
    private static let motionKind: UInt32 = 0x0B
    /// 頭では起こらない大きさの上限です。壊れた値で向きを失わないために使います。
    private static let maxAngularVelocity = 40.0
    private static let maxAcceleration = 400.0

    /// 頭の動きのメッセージを読みます。ほかの種類の値、足りない長さ、ありえない値には `nil` を返します。
    init?(_ message: EyeMessage) {
        guard EyeProtocol.motionKinds.contains(message.kind), message.payload.count >= Offset.end else { return nil }
        let bytes = [UInt8](message.payload)
        guard bytes.littleEndian(UInt32.self, at: Offset.kind) == Self.motionKind,
              let rotation = Self.vector(bytes, at: Offset.angularVelocity, limit: Self.maxAngularVelocity),
              let acceleration = Self.vector(bytes, at: Offset.acceleration, limit: Self.maxAcceleration) else { return nil }
        self.init(
            timestamp: bytes.littleEndian(UInt64.self, at: Offset.timestamp),
            angularVelocity: rotation, acceleration: acceleration)
    }

    /// センサーの座標（右がX、下がY、前がZ）の3つの値を、上がY、手前がZの座標に直します。
    private static func vector(_ bytes: [UInt8], at offset: Int, limit: Double) -> SIMD3<Double>? {
        let values = (0..<3).map { Double(Float(bitPattern: bytes.littleEndian(UInt32.self, at: offset + $0 * 4))) }
        guard values.allSatisfy({ abs($0) <= limit }) else { return nil }
        return SIMD3(values[0], -values[1], -values[2])
    }
}

private extension [UInt8] {
    func littleEndian<Value: FixedWidthInteger>(_ type: Value.Type, at offset: Int) -> Value {
        withUnsafeBytes { Value(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: type)) }
    }
}
