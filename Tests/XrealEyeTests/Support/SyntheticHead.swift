import Foundation
import simd
@testable import XrealEye

/// 計算で作った頭の動きです。決めたとおりに回したときに、1Sのセンサーが出す値を1 msごとに作ります。
struct SyntheticHead: Sendable {
    static let gravity = 9.81
    private static let step = 0.001

    /// 本当の向きです。上がY、手前がZの座標で表します。
    private(set) var orientation = simd_quatd.identity
    /// 角速度に加わる、センサーのずれです。
    var bias = SIMD3<Double>.zero
    /// かぶったまま静止したときの細かい揺れの大きさ（rad/s）です。
    var tremor = 0.0
    private(set) var timestamp: UInt64 = 1_000_000_000
    private var count = 0

    /// 頭の座標の角速度で `duration` 秒だけ動かし、その間の値を返します。
    ///
    /// - Parameter push: 動きによる加速度です。頭の座標で、単位はm/s²です。
    mutating func move(
        _ angularVelocity: SIMD3<Double> = .zero, for duration: Double, push: SIMD3<Double> = .zero
    ) -> [MotionSample] {
        (0..<Int((duration / Self.step).rounded())).map { _ in next(angularVelocity, push: push) }
    }

    /// 値を1つ作り、1 ms進めます。
    mutating func next(_ angularVelocity: SIMD3<Double> = .zero, push: SIMD3<Double> = .zero) -> MotionSample {
        count += 1
        timestamp += 1_000_000
        let phase = 2 * .pi * Double(count) * Self.step
        let shake = SIMD3(cos(3 * phase), cos(4 * phase), cos(5 * phase)) * tremor
        let actual = angularVelocity + shake
        orientation = (orientation * simd_quatd(rotationVector: actual * Self.step)).normalized
        return MotionSample(
            timestamp: timestamp, angularVelocity: actual + bias,
            acceleration: orientation.inverse.act([0, Self.gravity, 0]) + push)
    }

    /// 値を出さずに、時刻と向きだけを進めます。
    mutating func skip(_ duration: Double, turning rotation: SIMD3<Double> = .zero) {
        timestamp += UInt64(duration * 1e9)
        orientation = (orientation * simd_quatd(rotationVector: rotation)).normalized
    }
}

extension MotionSample {
    /// 1Sが送る形のメッセージです。センサーの座標（右がX、下がY、前がZ）に直して入れます。
    var message: EyeMessage {
        let turned: [SIMD3<Double>] = [angularVelocity, acceleration].map { [$0.x, -$0.y, -$0.z] }
        return Self.message(timestamp: timestamp, kind: 0x0B, turned.flatMap { [Float($0.x), Float($0.y), Float($0.z)] })
    }

    /// 磁気の値のメッセージです。角速度と加速度の位置には、1Sと同じく数でない値が入ります。
    static func magneticMessage(timestamp: UInt64) -> EyeMessage {
        message(timestamp: timestamp, kind: 0x04, Array(repeating: .nan, count: 6))
    }

    static func message(timestamp: UInt64, kind: UInt32, _ values: [Float]) -> EyeMessage {
        var payload = Data(repeating: 0, count: 128)
        func put<Value: FixedWidthInteger>(_ value: Value, at offset: Int) {
            withUnsafeBytes(of: value.littleEndian) { payload.replaceSubrange(offset..<(offset + $0.count), with: $0) }
        }
        put(UInt64(0x1122_3344_5566_7788), at: 0x00)
        put(timestamp, at: 0x08)
        put(kind, at: 0x18)
        for (index, value) in values.enumerated() { put(value.bitPattern, at: 0x1C + index * 4) }
        return EyeMessage(kind: 0x2836, payload: payload)
    }
}

extension simd_quatd {
    /// 顔の上下の向き（rad）です。上が正です。
    var elevation: Double { asin(min(max(act([0, 0, -1]).y, -1), 1)) }
    /// 左肩への傾き（rad）です。左が正です。
    var leftTilt: Double { asin(min(max(act([1, 0, 0]).y, -1), 1)) }

    /// もう一方の向きとの角度（rad）です。
    func angle(to other: simd_quatd) -> Double { (inverse * other).shortestAngle }
}

/// 度をラジアンに直します。
func degrees(_ value: Double) -> Double { value * .pi / 180 }
