import Foundation
import simd
@testable import XrealEye

/// 計算で作った頭の動きです。決めたとおりに回したときに、1Sのセンサーが出す値を1 msごとに作ります。
struct SyntheticHead: Sendable {
    private static let step = 0.001

    private var head = SimulatedHead()
    /// 角速度に加わる、センサーのずれです。
    var bias = SIMD3<Double>.zero
    /// かぶったまま静止したときの細かい揺れの大きさ（rad/s）です。
    var tremor = 0.0
    private var count = 0

    /// 本当の向きです。上がY、手前がZの座標で表します。
    var orientation: simd_quatd { head.orientation }
    var timestamp: UInt64 { head.timestamp }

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
        let phase = 2 * .pi * Double(count) * Self.step
        let shake = SIMD3(cos(3 * phase), cos(4 * phase), cos(5 * phase)) * tremor
        let sample = head.turn(angularVelocity + shake)
        return MotionSample(
            timestamp: sample.timestamp, angularVelocity: sample.angularVelocity + bias, acceleration: sample.acceleration + push)
    }

    /// 値を出さずに、時刻と向きだけを進めます。
    mutating func skip(_ duration: Double, turning rotation: SIMD3<Double> = .zero) {
        head.timestamp += UInt64(duration * 1e9)
        head.orientation = (head.orientation * simd_quatd(rotationVector: rotation)).normalized
    }
}

extension MotionSample {
    /// 磁気の値のメッセージです。角速度と加速度の位置には、1Sと同じく数でない値が入ります。
    static func magneticMessage(timestamp: UInt64) -> EyeMessage {
        message(timestamp: timestamp, kind: 0x04, Array(repeating: .nan, count: 6))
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
