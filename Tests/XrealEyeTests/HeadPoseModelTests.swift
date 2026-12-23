import Foundation
import simd
import Testing
@testable import XrealEye

/// 追い方の切り替えと、正面の合わせ直しです。
struct HeadPoseModelTests {
    private var head = SyntheticHead()

    private func pose(_ model: HeadPoseModel) throws -> simd_quatd {
        let value = try #require(model.pose(after: 0)).orientation
        return simd_quatd(vector: SIMD4<Double>(value.vector))
    }

    /// 1秒止まってから、左に40度、上に20度を向きます。
    private mutating func turnedModel(_ mode: HeadTrackingMode) -> HeadPoseModel {
        var model = HeadPoseModel(mode: mode)
        let samples = head.move(for: 1) + head.move([0, degrees(40), 0], for: 1) + head.move([degrees(20), 0, 0], for: 1)
        for sample in samples { model.update(sample) }
        return model
    }

    @Test func 値が届くまで姿勢はない() {
        var model = HeadPoseModel(mode: .zeroDoF)
        #expect(!model.hasPose)
        #expect(model.pose(after: 0) == nil)
        model.recenter(keepsHorizon: false)
        #expect(model.pose(after: 0) == nil)
    }

    @Test mutating func 正面から見た向きを求める() throws {
        let pose = try pose(turnedModel(.threeDoF))
        #expect(abs(pose.heading - degrees(40)) < degrees(0.2))
        #expect(abs(pose.elevation - degrees(20)) < degrees(0.2))
        #expect(abs(pose.leftTilt) < degrees(0.2))
    }

    @Test mutating func 水平を保って正面を合わせると左右の向きだけが戻る() throws {
        var model = turnedModel(.threeDoF)
        model.recenter(keepsHorizon: true)
        #expect(abs(try pose(model).heading) < 1e-6)
        #expect(abs(try pose(model).elevation - degrees(20)) < degrees(0.2))
        for sample in head.move([degrees(-20), 0, 0], for: 1) { model.update(sample) }
        #expect(try pose(model).angle(to: .identity) < degrees(0.3))
    }

    @Test mutating func 水平を保たずに正面を合わせるといまの向きがすべて正面になる() throws {
        var model = turnedModel(.threeDoF)
        model.recenter(keepsHorizon: false)
        #expect(try pose(model).angle(to: .identity) < 1e-6)
        for sample in head.move([0, degrees(10), 0], for: 1) { model.update(sample) }
        // 頭の座標で左に10度回したので、正面から見ても左に10度です。
        #expect(try pose(model).angle(to: simd_quatd(heading: degrees(10))) < degrees(0.2))
    }

    @Test mutating func 追わないときは正面のままで切り替えると向きを追う() throws {
        var model = turnedModel(.zeroDoF)
        #expect(try pose(model) == .identity)
        model.mode = .threeDoF
        #expect(abs(try pose(model).heading - degrees(40)) < degrees(0.2))
    }

    @Test mutating func 揺れを抑えるときは細かい揺れをそのまま返す() throws {
        var model = HeadPoseModel(mode: .stabilizedZeroDoF)
        for sample in head.move(for: 2) { model.update(sample) }
        var worst = 0.0
        for step in 0..<3000 {
            // 2 Hzで左右に1度ずつ揺れます。
            let rate = degrees(1) * 2 * .pi * 2 * cos(2 * .pi * 2 * Double(step) / 1000)
            model.update(head.next([0, rate, 0]))
            worst = max(worst, abs(try pose(model).heading - head.orientation.heading))
        }
        #expect(worst < degrees(0.2))
    }

    @Test mutating func 揺れを抑えるときも大きく回すと付いてきて止まると正面に戻る() throws {
        var model = HeadPoseModel(mode: .stabilizedZeroDoF)
        for sample in head.move(for: 1) { model.update(sample) }
        var farthest = 0.0
        for _ in 0..<1500 {
            model.update(head.next([0, 1, 0]))
            farthest = max(farthest, try pose(model).heading)
        }
        // 1Sの画面は、正面から上下に約12度、左右に約21度までです。
        #expect(farthest > degrees(4) && farthest < degrees(8))
        for sample in head.move(for: 5) { model.update(sample) }
        #expect(try pose(model).angle(to: .identity) < degrees(0.1))
    }

    @Test mutating func 揺れを抑える追い方に戻した直後は正面にある() throws {
        var model = turnedModel(.stabilizedZeroDoF)
        model.mode = .threeDoF
        for sample in head.move([0, degrees(-30), 0], for: 1) { model.update(sample) }
        model.mode = .stabilizedZeroDoF
        #expect(try pose(model).angle(to: .identity) < 1e-6)
    }

    @Test mutating func 途切れた後も同じ正面から見た向きを続ける() throws {
        var model = turnedModel(.threeDoF)
        model.interrupt()
        head.skip(5, turning: [degrees(-20), 0, 0])
        for sample in head.move(for: 0.1) { model.update(sample) }
        #expect(abs(try pose(model).heading - degrees(40)) < degrees(0.2))
        #expect(abs(try pose(model).elevation) < degrees(0.2))
    }

    @Test mutating func 始め直すとそのとき向いている方が正面になる() throws {
        var model = turnedModel(.threeDoF)
        model.recenter(keepsHorizon: false)
        model.reset()
        #expect(!model.hasPose)
        for sample in head.move(for: 0.1) { model.update(sample) }
        #expect(abs(try pose(model).heading) < degrees(0.01))
        #expect(abs(try pose(model).elevation - degrees(20)) < degrees(0.2))
    }
}
