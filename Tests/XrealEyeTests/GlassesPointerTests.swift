import Foundation
import QuartzCore
import simd
import SwiftUI
import Testing
@testable import XrealEye

/// 指した方向にある板を見つけ、そこに印を出すことを確かめます。
@MainActor
struct GlassesPointerTests {
    /// 指す方向を決めます。
    private final class Finger: @unchecked Sendable {
        private let lock = NSLock()
        private var value: SIMD3<Float>?
        private var action: (@Sendable () -> Void)?
        private var log: [TimeInterval] = []

        var direction: SIMD3<Float>? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }

        /// 方向を求められたときに、答える前にすることです。
        var beforeAnswer: (@Sendable () -> Void)? {
            get { lock.withLock { action } }
            set { lock.withLock { action = newValue } }
        }

        /// 求められた、いまからの秒数です。
        var intervals: [TimeInterval] { lock.withLock { log } }

        func answer(_ interval: TimeInterval) -> SIMD3<Float>? {
            beforeAnswer?()
            return lock.withLock {
                log.append(interval)
                return value
            }
        }
    }

    private let finger = Finger()
    private let pointer: GlassesPointer

    init() { pointer = GlassesPointer(direction: finger.answer) }

    /// 決めた色で塗った板です。印と見分けられる、暗い色にします。
    private static func panel(at position: SIMD3<Float> = [0, 0, -2], width: Float = 0.8, color: PixelColor = .blue) throws -> GlassesPanel {
        try GlassesPanel(position: position, width: width, picture: TestPicture.painted(width: 16, height: 9) { _, _ in color })
    }

    private func bench(
        _ panels: [GlassesPanel], displayMode: GlassesDisplayMode = .mono, pose: HeadPose = .front,
        width: Int = 64, height: Int = 36, draw: (@MainActor (GlassesSpaceFrame) async -> Void)? = nil
    ) throws -> SpaceBench {
        try SpaceBench(
            width: width, height: height, displayMode: displayMode, calibration: .uneven, pose: PoseScript(pose), panels: panels,
            pointer: pointer, draw: draw)
    }

    @Test(arguments: GlassesPanelTests.arrangements, [GlassesDisplayMode.mono, .stereo])
    func 置き方によらず指している場所が分かる(arrangement: GlassesPanelTests.Arrangement, displayMode: GlassesDisplayMode) async throws {
        let geometry = arrangement.panel
        let panel = try arrangement.makePanel(showing: TestPicture.painted(width: 16, height: 9) { _, _ in .blue })
        let bench = try bench([panel], displayMode: displayMode, pose: arrangement.pose)
        for place in [SIMD2<Float>(0.5, 0.5), [0.02, 0.1], [0.98, 0.1], [0.3, 0.95]] {
            finger.direction = geometry.direction(of: place, for: arrangement.pose)
            await bench.refresh()
            let target = try #require(pointer.target, "\(place)")
            #expect(target.panel === panel)
            #expect(simd_distance([Float(target.location.x), Float(target.location.y)], place) < 1e-3)
        }
        for place in [SIMD2<Float>(-0.02, 0.5), [1.02, 0.5], [0.5, -0.02], [0.5, 1.02]] {
            finger.direction = geometry.direction(of: place, for: arrangement.pose)
            await bench.refresh()
            #expect(pointer.target == nil, "\(place)")
        }
        // 反対の方向には、何もありません。
        finger.direction = -geometry.direction(of: [0.5, 0.5], for: arrangement.pose)
        await bench.refresh()
        #expect(pointer.target == nil)
    }

    @Test func 手前に見えるものを指す() async throws {
        // 近さではなく、重ねる順で決まります。
        let (near, far, behind) = (try Self.panel(at: [0, 0, -1]), try Self.panel(at: [0, 0, -3], width: 2), try Self.panel())
        behind.isBehindObjects = true
        let bench = try bench([near, far, behind])
        finger.direction = [0, 0, -1]
        await bench.refresh()
        #expect(pointer.target?.panel === far)
        far.isPointable = false
        await bench.refresh()
        #expect(pointer.target?.panel === near)
        near.isPointable = false
        await bench.refresh()
        #expect(pointer.target?.panel === behind)
        // 物体は、奥に出した板より手前に見えます。
        try pointer.setObjectDistance(5)
        await bench.refresh()
        #expect(pointer.target == nil)
        near.isPointable = true
        await bench.refresh()
        #expect(pointer.target?.panel === near)
        near.isPointable = false
        try pointer.setObjectDistance(nil)
        await bench.refresh()
        #expect(pointer.target?.panel === behind)
    }

    @Test(arguments: UnusableValues.lengths)
    func 使えない物体までの距離は受け取らず前の距離のままにする(distance: Float) throws {
        try pointer.setObjectDistance(1.5)
        expectError(GlassesPointerError.invalidObjectDistance(distance)) { try pointer.setObjectDistance(distance) }
        #expect(pointer.objectDistance == 1.5)
    }

    @Test(arguments: [GlassesDisplayMode.mono, .stereo])
    func 当たったところの距離に印を出す(displayMode: GlassesDisplayMode) async throws {
        let panel = try Self.panel(at: [0, 0, -1.2], width: 0.5)
        let bench = try bench(
            [panel], displayMode: displayMode, pose: .turned(left: 3, up: -2, tilted: 5),
            width: displayMode == .stereo ? 960 : 480, height: 270)
        let eyes = displayMode == .stereo
            ? [GlassesCalibration.uneven.leftEye, GlassesCalibration.uneven.rightEye] : [GlassesCalibration.uneven.centerEye]
        // 初めは2 mに、何にも当たらなくなると、最後に当たった距離に出します。
        for (left, objectDistance, distance) in [
            (18.0, nil, 2), (4, nil, 1.2 / cos(degrees(4))), (-15, nil, 1.2 / cos(degrees(4))), (-15, 0.7, 0.7), (-15, nil, 0.7),
            (4, 0.7, 1.2 / cos(degrees(4))),
        ] as [(Double, Float?, Double)] {
            let direction = HeadPose.turned(left: Float(left)).direction
            finger.direction = direction
            try pointer.setObjectDistance(objectDistance)
            await bench.refresh()
            for (index, eye) in eyes.enumerated() {
                let share = 1 / CGFloat(eyes.count)
                let mark = try #require(await bench.screen.center(
                    of: PixelColor(red: 255, green: 255, blue: 255), in: CGRect(x: CGFloat(index) * share, y: 0, width: share, height: 1)))
                let expected = try #require(eye.point(of: direction * Float(distance), for: .turned(left: 3, up: -2, tilted: 5)))
                let error = hypot(((mark.x - CGFloat(index) * share) / share - expected.x) * 480, (mark.y - expected.y) * 270)
                #expect(error < 0.3, "左へ\(left)度、\(index)番目の目、ずれ\(error)画素")
            }
        }
    }

    @Test func 印はどの距離でも同じ大きさに見える() async throws {
        let bench = try bench([], width: 960, height: 540)
        // 方向の長さは問いません。
        finger.direction = [0, 0, -3]
        for distance in [0.5, 2, 20] as [Float] {
            try pointer.setObjectDistance(distance)
            await bench.refresh()
            let bright = await PixelWork.checking.run { [screen = bench.screen] in
                screen.colors.filter { $0.red > 128 }.count
            }
            // 幅は約0.8度で、縁を除くと約0.6度です。
            let diameter = 2 * (Double(bright) / .pi).squareRoot() / (GlassesCalibration.uneven.centerEye.lens.focalLength.x * 960)
            #expect(abs(diameter * 180 / .pi - 0.6) < 0.03, "\(distance) m、\(diameter * 180 / .pi)度")
        }
    }

    @Test func 白い板の上でも縁が見える() async throws {
        let bench = try bench(
            [try Self.panel(color: PixelColor(red: 255, green: 255, blue: 255))], width: 960, height: 540)
        finger.direction = [0, 0, -1]
        await bench.refresh()
        let center = try #require(GlassesCalibration.uneven.centerEye.point(of: [0, 0, -2]))
        let (x, y) = (Int(center.x * 960), Int((1 - center.y) * 540))
        for (stepX, stepY) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
            let line = (0..<40).map { bench.screen.color(x: x + $0 * stepX, y: y + $0 * stepY).red }
            #expect(line.first == 255 && line.last == 255)
            #expect(line.contains { $0 < 150 }, "\(line)")
        }
    }

    @Test func 指していない間は印を出さない() async throws {
        let bench = try bench([try Self.panel()])
        for direction in [nil, SIMD3<Float>.zero, [.nan, 0, -1], [.infinity, 0, -1]] {
            finger.direction = [0, 0, -1]
            await bench.refresh()
            #expect(pointer.target != nil)
            #expect(bench.screen.colors.contains { $0.red > 128 })
            finger.direction = direction
            #expect(pointer.direction(after: 0) == nil)
            await bench.refresh()
            #expect(pointer.target == nil)
            #expect(!bench.screen.colors.contains { $0.red > 128 })
        }
    }

    @Test func 方向にならない値が続く間は理由を1回だけログに出す() async throws {
        let log = PackageLog("GlassesPointer")
        let unusable: SIMD3<Float> = [.nan, 0.25, -1]
        // 指していないのは失敗ではないので、その後の失敗は、もう一度ログに出します。
        for direction in [unusable, unusable, nil, unusable] {
            finger.direction = direction
            #expect(pointer.direction(after: 0) == nil)
        }
        let expected = LoggedEvent(.error, "failed to find direction: InvalidDirection(value: SIMD3<Float>(nan, 0.25, -1.0))")
        #expect(try await log.count(of: expected) == 2)
    }

    @Test func 印を描けない間は理由を1回だけログに出し描ければ出す() async throws {
        let log = PackageLog("GlassesPointer")
        let bench = try bench([], width: 480, height: 270)
        finger.direction = [0, 0, -1]
        // 近すぎると、印の幅が0になります。
        for (distance, isShown) in [(Float.leastNonzeroMagnitude, false), (.leastNonzeroMagnitude, false), (1, true)] {
            try pointer.setObjectDistance(distance)
            await bench.refresh()
            #expect(bench.screen.colors.contains { $0.red > 128 } == isShown)
        }
        #expect(try await log.count(of: LoggedEvent(.error, "failed to draw mark: invalidWidth(0.0)")) == 1)
    }

    @Test func 画面に出る時刻に合わせて方向を求める() async throws {
        let bench = try bench([])
        for period in [0.01, 0.08] {
            let start = CACurrentMediaTime()
            await bench.refresh(waiting: 0.02, period: period)
            let interval = try #require(finger.intervals.last)
            // 更新を始めてから求めるまでにかかった分だけ、短くなります。
            let longest = 0.02 + SpaceLoop.composingTime + period
            #expect((longest - (CACurrentMediaTime() - start)...longest).contains(interval))
        }
    }

    @Test func 印は物体を描き終えるまで待たずに動く() async throws {
        let gate = Gate()
        let bench = try bench([], width: 480, height: 270) { _ in await gate.wait() }
        for left in [0.0, 5, 10] as [Float] {
            finger.direction = HeadPose.turned(left: left).direction
            await bench.refresh(waiting: 0)
            let mark = try #require(await bench.screen.center(
                of: PixelColor(red: 255, green: 255, blue: 255), in: CGRect(x: 0, y: 0, width: 1, height: 1)))
            let expected = try #require(GlassesCalibration.uneven.centerEye.point(of: HeadPose.turned(left: left).direction * 2))
            #expect(abs(mark.x - expected.x) * 480 < 0.5)
        }
        gate.open()
    }

    @Test func 画面から外すと何も指さない() async throws {
        let panel = try Self.panel()
        let bench = try bench([panel])
        finger.direction = [0, 0, -1]
        await bench.refresh()
        #expect(pointer.target != nil)
        bench.close()
        #expect(pointer.target == nil)
        // 外した後に、更新が1回届くことがあります。
        await bench.refresh()
        #expect(pointer.target == nil)
        bench.open()
        await bench.refresh()
        #expect(pointer.target?.panel === panel)
        // ほかのものに付け替えると、付け替えたものだけが指します。
        let other = GlassesPointer(direction: finger.answer)
        bench.show(SpaceContent(
            calibration: .typical, displayMode: .mono, pose: { _ in nil }, panels: [panel], draw: nil, pointer: other))
        #expect(pointer.target == nil)
        await bench.refresh()
        #expect(pointer.target == nil)
        #expect(other.target?.panel === panel)
    }

    @Test func 方向を求めている間に外すか付け替えると指さない() async throws {
        let panel = try Self.panel()
        let bench = try bench([panel])
        let other = GlassesPointer { _ in nil }
        finger.direction = [0, 0, -1]
        for change in [
            { bench.close() },
            {
                bench.show(SpaceContent(
                    calibration: .typical, displayMode: .mono, pose: { _ in nil }, panels: [panel], draw: nil, pointer: other))
            },
        ] as [@Sendable () -> Void] {
            finger.beforeAnswer = nil
            bench.open()
            await bench.refresh()
            #expect(pointer.target?.panel === panel)
            finger.beforeAnswer = change
            await bench.refresh()
            #expect(pointer.target == nil)
        }
    }

    @Test func 指している間にほかのスレッドから読んでも板と場所が混ざらない() async throws {
        let device = try SpaceCompositor.shared.get().device
        // 右の板では右の端の近く、左の板では左の端の近くを指します。
        let panels = try [Float(-1), 1].map { side in
            let panel = try Self.panel(at: [side, 0, -2])
            return (panel: panel, picture: try #require(panel.picture(at: 0, device: device)))
        }
        let directions = [SIMD3<Float>(-1.3, 0, -2), [1.3, 0, -2]]
        let mixed = LockedBox(0)
        await repeatConcurrently(20_000) { [pointer] index in
            if index % 4 == 0 {
                _ = pointer.point(toward: directions[index / 4 % 2], at: panels, for: .front, device: device)
            } else if let target = pointer.target, (target.location.x < 0.5) != (target.panel === panels[0].panel) {
                mixed.mutate { $0 += 1 }
            }
        }
        #expect(mixed.value == 0)
    }

    @Test func 部品に付けた印を渡す() {
        let view = GlassesSpaceView(tracker: HeadTracker { _ in })
        #expect(view.content.pointer == nil)
        #expect(view.pointer(pointer).content.pointer === pointer)
    }
}

extension PanelGeometry {
    /// 頭がこの姿勢のときに、板の中の位置がある方向です。
    ///
    /// - Parameter place: 左上を(0, 0)、右下を(1, 1)とする位置です。
    fileprivate func direction(of place: SIMD2<Float>, for pose: HeadPose) -> SIMD3<Float> {
        let point = position + orientation.act([(place.x - 0.5) * size.x, (0.5 - place.y) * size.y, 0])
        return isFixedToHead ? pose.orientation.act(point) : point
    }
}
