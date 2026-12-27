import Foundation
import simd
import Testing
@testable import XrealEye

/// 角速度と加速度から頭の向きを求める計算です。
struct HeadOrientationFilterTests {
    private var filter = HeadOrientationFilter()
    private var head = SyntheticHead()

    private mutating func feed(_ samples: [MotionSample]) {
        for sample in samples { filter.update(sample) }
    }

    private func orientation() throws -> simd_quatd {
        try #require(filter.orientation)
    }

    /// 公開資料に記録された1Sの符号です。センサーの座標で、左を向くとYが負、上を向くとXが正、左に傾けるとZが負になります。
    @Test(arguments: [
        ([0, -1, 0], \.heading), ([1, 0, 0], \.elevation), ([0, 0, -1], \.leftTilt),
    ] as [(SIMD3<Double>, KeyPath<simd_quatd, Double> & Sendable)])
    mutating func 一Sで観測された符号のとおりに左と上と左への傾きを正にする(
        turn: SIMD3<Double>, angle: KeyPath<simd_quatd, Double> & Sendable
    ) throws {
        for step in 0...500 {
            let turned = Double(step) / 1000
            // 右がX、下がY、前がZの座標で、重力の反対がどちらに見えるかです。上を向くと前に、左に傾けると右に寄ります。
            let up: SIMD3<Double> = turn.y != 0 ? [0, -1, 0] : [turn.z != 0 ? sin(turned) : 0, -cos(turned), turn.x != 0 ? sin(turned) : 0]
            let acceleration = up * 9.81
            let values = [turn, acceleration].flatMap { [Float($0.x), Float($0.y), Float($0.z)] }
            let message = MotionSample.message(timestamp: UInt64(step + 1) * 1_000_000, kind: 0x0B, values)
            filter.update(try #require(MotionSample(message)))
        }
        let result = try orientation()
        #expect(abs(result[keyPath: angle] - 0.5) < 0.005)
        #expect(abs(result.angle(to: .identity) - 0.5) < 0.005)
    }

    @Test mutating func 最初の向きを正面とし傾きは重力から求める() throws {
        head.skip(0.1, turning: [degrees(20), 0, 0])
        head.skip(0.1, turning: [0, 0, degrees(-15)])
        feed(head.move(for: 0.01))
        #expect(abs(try orientation().heading) < 1e-6)
        #expect(abs(try orientation().elevation - head.orientation.elevation) < 1e-3)
        #expect(abs(try orientation().leftTilt - head.orientation.leftTilt) < 1e-3)
    }

    @Test mutating func いろいろな向きに動かしても本当の向きから外れない() throws {
        feed(head.move(for: 1))
        for turn in [[0, 1, 0], [0.8, 0, 0], [0, 0, -0.7], [-1.2, -2, 0.4], [0.3, 0.9, 0.3]] as [SIMD3<Double>] {
            feed(head.move(turn, for: 0.7))
            feed(head.move(-turn, for: 0.1))
        }
        #expect(head.orientation.angle(to: .identity) > degrees(20))
        #expect(try orientation().angle(to: head.orientation) < degrees(0.2))
    }

    @Test mutating func ほぼ止まっている間に角速度のずれを求め左右の向きを止める() throws {
        head.bias = [-0.004, 0.007, 0.006]
        head.tremor = 0.015
        feed(head.move(for: 30))
        let settled = try orientation().heading
        feed(head.move(for: 60))
        // ずれを除かなければ、60秒で約24度回ります。
        let drift = abs(try orientation().heading - settled)
        #expect(drift < degrees(1))
        #expect(abs(try orientation().elevation) < degrees(0.2))
    }

    @Test mutating func 揺れの大きい区間は小さい区間より軽く扱う() throws {
        head.tremor = 0.02
        head.bias = [0, 0.02, 0]
        feed(head.move(for: 5))
        head.tremor = 0.001
        head.bias = [0, 0.004, 0]
        feed(head.move(for: 3))
        let settled = try orientation().heading
        feed(head.move(for: 10))
        #expect(abs(try orientation().heading - settled) < degrees(0.2))
    }

    @Test mutating func ゆっくり回り続けても角速度のずれとはみなさない() throws {
        feed(head.move(for: 3))
        feed(head.move([0, 0.05, 0], for: 20))
        #expect(abs(try orientation().heading - 1) < degrees(0.2))
    }

    @Test mutating func 歩くときのような往復する加速度では傾かない() throws {
        feed(head.move(for: 3))
        var worst = 0.0
        for step in 0..<10_000 {
            let sway = 3 * sin(2 * .pi * 2 * Double(step) / 1000)
            filter.update(head.next(push: [sway, 0, sway]))
            worst = max(worst, try orientation().angle(to: .identity))
        }
        #expect(worst < degrees(1))
    }

    @Test mutating func ずれた傾きは重力に合わせて戻る() throws {
        // 最初の値だけ、動きによる加速度で上の向きが約8度ずれて見えます。
        filter.update(head.next(push: [1.4, 0, 0]))
        #expect(try orientation().angle(to: .identity) > degrees(7))
        feed(head.move(for: 3))
        #expect(try orientation().angle(to: .identity) < degrees(0.1))
    }

    @Test mutating func 激しく動いている間は傾きの基準を決めず落ち着いてから始める() throws {
        filter.update(head.next(push: [0, 5, 0]))
        #expect(filter.orientation == nil)
        filter.update(head.next())
        #expect(filter.orientation != nil)
    }

    @Test(arguments: [0.5, 60]) mutating func 時刻が飛んだら左右の向きを保ち傾きを求め直す(gap: Double) throws {
        feed(head.move([0, 1, 0], for: 0.5))
        let heading = try orientation().heading
        head.skip(gap, turning: [degrees(30), 0, 0])
        feed(head.move(for: 0.01))
        #expect(abs(try orientation().heading - heading) < degrees(0.1))
        #expect(abs(try orientation().elevation - degrees(30)) < degrees(0.1))
    }

    @Test mutating func メガネの時計が戻っても続きから追う() throws {
        feed(head.move([0, 1, 0], for: 0.5))
        let heading = try orientation().heading
        var restarted = SyntheticHead()
        feed(restarted.move([0, 1, 0], for: 0.3))
        #expect(abs(try orientation().heading - heading - 0.3) < degrees(0.2))
    }

    @Test mutating func 同じ時刻の値と順番の前後した値は使わない() throws {
        let samples = head.move([0, 1, 0], for: 0.5)
        feed(samples)
        let before = try orientation()
        feed([samples[498], samples[499]])
        #expect(try orientation() == before)
    }

    @Test mutating func 同じ速さで回り続けるとしたときの先の向きを求める() throws {
        feed(head.move(for: 1))
        feed(head.move([0.4, 2, 0], for: 0.5))
        let predicted = try #require(filter.orientation(after: 0.05))
        #expect(predicted.angle(to: try orientation()) > degrees(5))
        feed(head.move([0.4, 2, 0], for: 0.05))
        #expect(predicted.angle(to: try orientation()) < degrees(0.1))
    }

    @Test mutating func 真上を向いても左右の向きを失わない() throws {
        feed(head.move([0, 1, 0], for: 0.5))
        for _ in 0..<1600 {
            filter.update(head.next([1, 0, 0]))
            #expect(abs(try orientation().heading - 0.5) < degrees(0.5))
        }
        #expect(try orientation().elevation > degrees(87))
    }

    @Test mutating func 止めて始め直しても求めた角速度のずれを使い続ける() throws {
        head.bias = [0, 0.01, 0]
        feed(head.move(for: 10))
        filter.reset()
        #expect(filter.orientation == nil)
        feed(head.move(for: 0.9))
        #expect(abs(try orientation().heading) < degrees(0.05))
    }
}
