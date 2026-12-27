import Foundation
import simd
import Testing
@testable import XrealEye

/// 手の揺れのならし方を確かめます。
struct HandSmootherTests {
    /// ならし方を確かめる値です。見える方向、奥行きの対数、回した角度（ラジアン）、人差し指の曲げ方（ラジアン）の順に並べます。
    private typealias Values = SIMD4<Double>

    private static func placement(_ values: Values) -> HandPlacement {
        var angles = HandModel.rest
        angles[HandModel.anglesPerDigit] += values[3]
        return HandPlacement(
            position: [values[0], 0, 1] * exp(values[1]), orientation: simd_quatd(angle: values[2], axis: [0, 1, 0]),
            shape: HandShape(angles, isLeft: true), scale: 0.001)
    }

    private static func values(_ placement: HandPlacement) -> Values {
        let turn = 2 * atan(placement.orientation.imag.y / placement.orientation.real)
        return [
            placement.position.x / placement.position.z, log(placement.position.z), turn,
            placement.shape.angles[HandModel.anglesPerDigit] - HandModel.rest[HandModel.anglesPerDigit],
        ]
    }

    /// 毎秒30コマの結果を順にならしたものです。
    private static func smoothed(_ list: [Values]) -> [Values] {
        var (smoother, last) = (HandSmoother(), placement(list[0]))
        return [list[0]] + list.enumerated().dropFirst().map { index, next in
            var next = placement(next)
            // 同じ向きは、符号を逆にしても表せます。
            if index.isMultiple(of: 3) { next.orientation = -next.orientation }
            last = smoother.smoothed(last, toward: next, after: 1 / 30)
            return values(last)
        }
    }

    /// 平均からの差の二乗平均です。
    private static func spread(_ list: ArraySlice<Values>) -> Values {
        let mean = list.reduce(.zero, +) / Double(list.count)
        return (list.reduce(.zero) { $0 + ($1 - mean) * ($1 - mean) } / Double(list.count)).squareRoot()
    }

    @Test func 止まった手の揺れを小さくする() {
        var random = SeededRandom(seed: 7)
        // 見える方向は約2画素、奥行きは1%、向きと指の曲げ方は約1度ずつ揺れます。
        let noise: Values = [0.003, 0.01, 0.02, 0.02]
        let raw = (0..<300).map { _ in Values.random(in: -1...1, using: &random) * noise }
        let share = Self.spread(Self.smoothed(raw)[60...]) / Self.spread(raw[60...])
        let limits: Values = [0.6, 0.45, 0.45, 0.6]
        #expect(all(share .< limits))
    }

    @Test func 動く手には遅れない() {
        // 1秒に、見える方向は約45度、奥行きは約1.6倍、向きと指の曲げ方は約170度ずつ変わります。
        let speed: Values = [1, 0.5, 3, 3]
        let raw = (0..<30).map { step in speed * Double(max(step - 10, 0)) / 30 }
        let late = (raw.last! - Self.smoothed(raw).last!) / speed
        let limits: Values = [0.02, 0.05, 0.05, 0.05]
        #expect(all(late .< limits))
    }
}
