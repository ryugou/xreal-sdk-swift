import simd
import Testing
@testable import XrealEye

/// カメラから見た画像の場所と向きを確かめます。
struct PlanePoseTests {
    @Test(arguments: [(0, true), (70, true), (80, false), (180, false)] as [(Double, Bool)])
    func 大きく傾いた画像と裏返しの画像は見えないとみなす(angle: Double, isVisible: Bool) {
        let orientation = simd_quatd(angle: angle * .pi / 180, axis: [0, 1, 0])
        #expect(PlanePose(position: [0, 0, 1], orientation: orientation).isVisible == isVisible)
        #expect(!PlanePose(position: [0, 0, -1], orientation: orientation).isVisible)
    }

    /// 変わり方の式がずれていても、繰り返して直せば同じ答えに近づくため、追跡の精度だけでは気づけません。
    @Test func 見える方向の変わり方は少し動かしたときの差と合う() throws {
        let pose = PlanePose(position: [0.1, -0.05, 0.6], orientation: simd_quatd(rotationVector: [0.4, 0.8, 0.2]))
        let (point, step) = (SIMD2(0.12, -0.08), 1e-5)
        let motion = try #require(pose.motion(of: point))
        #expect(motion.direction == pose.direction(of: point))
        for axis in [SIMD3(1.0, 0, 0), [0, 1, 0], [0, 0, 1]] {
            func change(_ turn: SIMD3<Double>, _ shift: SIMD3<Double>) throws -> SIMD2<Double> {
                var (ahead, behind) = (pose, pose)
                ahead.move(by: PlaneStep.Change(turn: turn * step, shift: shift * step))
                behind.move(by: PlaneStep.Change(turn: turn * -step, shift: shift * -step))
                return (try #require(ahead.direction(of: point)) - #require(behind.direction(of: point))) / (2 * step)
            }
            #expect(simd_distance(motion.turns.transpose * axis, try change(axis, .zero)) < 1e-6)
            #expect(simd_distance(motion.shifts.transpose * axis, try change(.zero, axis)) < 1e-6)
        }
    }
}
