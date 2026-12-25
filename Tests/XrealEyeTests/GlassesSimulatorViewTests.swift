import CoreGraphics
import simd
import Testing
@testable import XrealEye

/// 模擬のメガネの部品で、触れたところと頭の向きを対応させる計算です。
@MainActor
struct GlassesSimulatorViewTests {
    private nonisolated static let size = CGSize(width: 200, height: 100)

    /// - Parameters:
    ///   - left: 正面から左への角度（度）です。
    ///   - up: 正面から上への角度（度）です。
    @Test(arguments: [
        (CGPoint(x: 100, y: 50), 0, 0), (CGPoint(x: 0, y: 50), 90, 0), (CGPoint(x: 200, y: 50), -90, 0),
        (CGPoint(x: 100, y: 0), 0, 45), (CGPoint(x: 100, y: 100), 0, -45), (CGPoint(x: 50, y: 75), 45, -22.5),
    ] as [(CGPoint, Float, Float)])
    func 触れたところの方へ頭を向け印をそこに置く(point: CGPoint, left: Float, up: Float) {
        let orientation = HeadPad.orientation(toward: point, in: Self.size)
        #expect(orientation.angle(to: HeadPose.turned(left: left, up: up).orientation) < 0.05)
        #expect(HeadPad.point(toward: orientation, in: Self.size).isClose(to: point, within: 0.01))
    }

    @Test func 枠の外へドラッグしても端までしか向かない() {
        let orientation = HeadPad.orientation(toward: CGPoint(x: 500, y: -80), in: Self.size)
        #expect(orientation.angle(to: HeadPose.turned(left: -90, up: 45).orientation) < 0.05)
    }

    @Test func 枠に入らない向きの印は端に置き首の傾きは無視する() {
        let behind = HeadPose.turned(left: 170, up: -80).orientation
        #expect(HeadPad.point(toward: behind, in: Self.size).isClose(to: CGPoint(x: 0, y: 100), within: 0.01))
        let tilted = HeadPose.turned(left: 45, up: 20, tilted: 60).orientation
        let upright = HeadPose.turned(left: 45, up: 20).orientation
        #expect(HeadPad.point(toward: tilted, in: Self.size).isClose(to: HeadPad.point(toward: upright, in: Self.size), within: 0.01))
    }
}
