import Foundation
import simd
import Testing
@testable import XrealEye

/// 模擬の頭の動きと、そのときにセンサーが出す値です。
struct SimulatedHeadTests {
    private static func turn(_ angle: Double, _ axis: SIMD3<Double> = [0, 1, 0]) -> simd_quatd {
        simd_quatd(angle: degrees(angle), axis: simd_normalize(axis))
    }

    /// - Parameters:
    ///   - turn: 向き直る角度（度）と、残りが1度になるまでの時間（ミリ秒）です。
    ///   - sign: 向ける先を表す値の符号です。どちらでも、同じ向きを表します。
    @Test(arguments: [(10, 120...260), (30, 200...340), (90, 260...420), (170, 350...600)] as [(Double, ClosedRange<Int>)], [1.0, -1.0])
    func 向ける先へ近い方から行き過ぎずに滑らかに向き直る(turn: (angle: Double, duration: ClosedRange<Int>), sign: Double) {
        var head = SimulatedHead()
        head.target = simd_quatd(vector: Self.turn(turn.angle, [0.4, 1, -0.2]).vector * sign)
        var (rest, arrival, fastest, jump) = (degrees(turn.angle), 0, 0.0, 0.0)
        var velocity = SIMD3<Double>.zero
        for time in 1...2000 {
            let sample = head.turnTowardTarget()
            let next = head.orientation.angle(to: head.target)
            // 近づき続けます。行き過ぎて戻ることはありません。
            #expect(next < rest + 1e-9)
            rest = next
            fastest = max(fastest, simd_length(sample.angularVelocity))
            jump = max(jump, simd_distance(sample.angularVelocity, velocity))
            velocity = sample.angularVelocity
            if rest > degrees(1) { arrival = time }
        }
        #expect(turn.duration.contains(arrival), "\(arrival)")
        #expect(rest < degrees(0.001))
        #expect(fastest <= 8 + 1e-9)
        // 1 msごとの速さの変わり方も、人の頭の動きを超えません。
        #expect(jump < 1.5)
    }

    @Test func 回っている途中で向ける先を変えても滑らかに向き直る() {
        var head = SimulatedHead()
        head.target = Self.turn(60)
        var velocity = SIMD3<Double>.zero
        for time in 1...1500 {
            if time == 80 { head.target = Self.turn(-40, [1, 0.3, 0]) }
            let sample = head.turnTowardTarget()
            #expect(simd_distance(sample.angularVelocity, velocity) < 1.5)
            velocity = sample.angularVelocity
        }
        #expect(head.orientation.angle(to: head.target) < degrees(0.01))
    }

    @Test func 逆の符号で表した同じ向きへは回らない() {
        var head = SimulatedHead()
        head.target = simd_quatd(vector: -head.target.vector)
        for _ in 1...500 { #expect(simd_length(head.turnTowardTarget().angularVelocity) < 1e-6) }
    }

    @Test func すぐに向くと回っていた勢いも残らない() {
        var head = SimulatedHead()
        head.target = Self.turn(60)
        for _ in 1...80 { _ = head.turnTowardTarget() }
        head.settle()
        #expect(head.orientation == head.target)
        for _ in 1...100 { #expect(simd_length(head.turnTowardTarget().angularVelocity) < 1e-6) }
    }

    @Test func 出した値から求めた向きと重力は本当の向きに合う() {
        var head = SimulatedHead()
        let start = head.timestamp
        var orientation = simd_quatd.identity
        for time in 1...1000 {
            if time == 1 { head.target = Self.turn(50, [0.2, 1, 0.3]) }
            if time == 400 { head.target = Self.turn(-30, [1, 0, 0.5]) }
            let sample = head.turnTowardTarget()
            #expect(sample.timestamp == start + UInt64(time) * 1_000_000)
            let turned = simd_length(sample.angularVelocity) * 0.001
            if turned > 0 { orientation *= simd_quatd(angle: turned, axis: simd_normalize(sample.angularVelocity)) }
            #expect(simd_distance(head.orientation.act(sample.acceleration), [0, 9.81, 0]) < 1e-9)
        }
        #expect(orientation.angle(to: head.orientation) < degrees(0.001))
    }

    // MARK: - 時計

    @Test func 過ぎた時間の分だけ値を出し端数は次に回す() {
        var clock = SimulatedClock()
        #expect(clock.samples(until: 60_000_000_000) == 0)
        #expect(clock.samples(until: 60_000_999_999) == 0)
        #expect(clock.samples(until: 60_004_500_000) == 4)
        #expect(clock.samples(until: 60_004_999_999) == 0)
        #expect(clock.samples(until: 60_005_000_000) == 1)
        #expect(clock.samples(until: 60_105_000_000) == 100)
    }

    @Test func 長く止まっていた間の値は出さない() {
        var clock = SimulatedClock()
        _ = clock.samples(until: 1_000_000_000)
        #expect(clock.samples(until: 60_000_000_000) == 0)
        #expect(clock.samples(until: 60_004_000_000) == 4)
    }
}
