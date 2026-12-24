#if os(iOS)
import CoreMotion
import Foundation
import simd
import Testing
@testable import XrealEye

/// iPhoneのセンサーの使い方と、届いた値の扱いを確かめます。
@MainActor
struct PhoneTrackerTests {
    private let sensor = MockPhoneSensor()
    private let tracker: PhoneTracker

    init() { tracker = PhoneTracker(motionManager: sensor) }

    @Test func 始めている間だけ重力を基準にして追う() throws {
        sensor.deviceMotionUpdateInterval = 1
        sensor.move(.identity)
        #expect(tracker.pose() == nil)
        #expect(sensor.log.isEmpty)
        tracker.start()
        #expect(sensor.log == ["始める"])
        #expect(sensor.frame == .xArbitraryZVertical)
        #expect(sensor.deviceMotionUpdateInterval == 0.01)
        sensor.move(.identity)
        #expect(tracker.pose() != nil)
        tracker.stop()
        #expect(sensor.log == ["始める", "止める"])
        #expect(tracker.pose() == nil)
        tracker.stop()
        #expect(sensor.log == ["始める", "止める"])
    }

    @Test func ほかの場所で始めた更新は変えずに使い止めない() throws {
        sensor.deviceMotionUpdateInterval = 1
        sensor.startDeviceMotionUpdates(using: .xArbitraryCorrectedZVertical)
        tracker.start()
        sensor.move(.identity)
        #expect(tracker.pose() != nil)
        tracker.stop()
        #expect(tracker.pose() == nil)
        #expect(sensor.log == ["始める"])
        #expect(sensor.frame == .xArbitraryCorrectedZVertical)
        #expect(sensor.deviceMotionUpdateInterval == 1)
    }

    @Test func 二度始めても正面は変わらず止めてから始めると変わる() throws {
        tracker.start()
        sensor.move(.identity)
        #expect(try direction() == [0, 0, -1])
        sensor.move(simd_quatd(angle: .pi / 2, axis: [0, 0, 1]))
        tracker.start()
        #expect(sensor.log == ["始める"])
        #expect(simd_distance(try direction(), [-1, 0, 0]) < 1e-6)
        tracker.stop()
        tracker.start()
        sensor.move(simd_quatd(angle: .pi / 2, axis: [0, 0, 1]))
        #expect(simd_distance(try direction(), [0, 0, -1]) < 1e-6)
    }

    @Test func 始める前の値と古い値は使わない() throws {
        tracker.start()
        // 前に追っていたときの値が残っていても、新しい値が届くまでは使いません。
        sensor.move(.identity, age: 0.1)
        #expect(tracker.pose() == nil)
        sensor.move(.identity)
        #expect(tracker.pose() != nil)
        sensor.sample = nil
        #expect(tracker.pose() == nil)
    }

    @Test func 値が届かなくなると向きが分からない() async throws {
        tracker.start()
        sensor.move(.identity)
        #expect(tracker.pose() != nil)
        try await Task.sleep(for: .milliseconds(600))
        #expect(tracker.pose() == nil)
        // 向きが分からない間は、正面を合わせ直しても変わりません。
        tracker.recenter()
        sensor.move(simd_quatd(angle: .pi / 2, axis: [0, 0, 1]))
        #expect(simd_distance(try direction(), [-1, 0, 0]) < 1e-6)
    }

    @Test func 回り続けるものとして先の向きを求める() async throws {
        tracker.start()
        sensor.move(.identity)
        #expect(tracker.pose() != nil)
        try await Task.sleep(for: .milliseconds(100))
        // 上の端を30度上げたまま、iPhoneから見て左へ、毎秒1 radで回します。届くまでにかかった時間の分も、先に進めます。
        let up = simd_quatd(angle: degrees(30), axis: [1, 0, 0])
        for (age, interval, angle) in [
            (0.0, 0.05, 0.05), (0, 0.1, 0.1), (0, 0.4, 0.1), (0, -1, 0), (0.04, 0, 0.04), (0.04, 0.03, 0.07), (0.08, 0.05, 0.1),
        ] {
            sensor.move(up, angularVelocity: [0, 0, 1], age: age)
            let expected = SIMD3<Double>(-sin(angle), cos(angle) * sin(degrees(30)), -cos(angle) * cos(degrees(30)))
            // 値を渡してから読み取るまでの時間の分だけ、先に進みます。
            #expect(simd_distance(try direction(after: interval), SIMD3<Float>(expected)) < 0.01)
        }
        for interval in [TimeInterval.nan, .infinity, -.infinity] {
            #expect(tracker.pose(predicting: interval) == nil)
        }
    }

    @Test func 頭の向いている方に合わせ直す() throws {
        tracker.start()
        sensor.move(simd_quatd(angle: degrees(20), axis: [1, 0, 0]))
        #expect(tracker.pose() != nil)
        tracker.recenter(to: .turned(left: 40, up: 10))
        #expect(simd_distance(try direction(), HeadPose.turned(left: 40, up: 20).direction) < 1e-6)
        tracker.recenter(to: .turned(left: 40, up: 10), keepsHorizon: false)
        #expect(simd_distance(try direction(), HeadPose.turned(left: 40, up: 10).direction) < 1e-6)
        tracker.recenter()
        #expect(simd_distance(try direction(), HeadPose.turned(up: 20).direction) < 1e-6)
    }

    @Test func 読み取っている途中にほかのスレッドから合わせ直しても割り込まない() async {
        let probe = ExclusionProbe()
        tracker.start()
        sensor.onRead = { probe.pause() }
        let isIntruded = await probe.isIntruded(during: { [tracker] in _ = tracker.pose() }, by: { [tracker] in tracker.recenter() })
        #expect(isIntruded == false)
    }

    private func direction(after interval: TimeInterval = 0) throws -> SIMD3<Float> {
        try #require(tracker.pose(predicting: interval)).direction
    }
}

/// 決めた値を返す、iPhoneのセンサーの代わりです。
private final class MockPhoneSensor: CMMotionManager {
    var sample: CMDeviceMotion?
    /// 値を読み取るたびに呼びます。
    var onRead: () -> Void = {}
    private(set) var log: [String] = []
    private(set) var frame: CMAttitudeReferenceFrame?

    private var isActive = false

    override var deviceMotion: CMDeviceMotion? {
        onRead()
        return sample
    }
    override var isDeviceMotionActive: Bool { isActive }

    override func startDeviceMotionUpdates(using referenceFrame: CMAttitudeReferenceFrame) {
        frame = referenceFrame
        isActive = true
        log.append("始める")
    }

    override func stopDeviceMotionUpdates() {
        isActive = false
        log.append("止める")
    }

    /// 値を1つ届けます。
    ///
    /// - Parameter age: 何秒前の値とするかです。
    func move(_ attitude: simd_quatd, angularVelocity: SIMD3<Double> = .zero, age: TimeInterval = 0) {
        sample = MockPhoneMotion(attitude, angularVelocity, timestamp: ProcessInfo.processInfo.systemUptime - age)
    }
}

private final class MockPhoneMotion: CMDeviceMotion {
    private let attitudeValue: MockPhoneAttitude
    private let angularVelocity: SIMD3<Double>
    private let time: TimeInterval

    init(_ attitude: simd_quatd, _ angularVelocity: SIMD3<Double>, timestamp: TimeInterval) {
        attitudeValue = MockPhoneAttitude(attitude)
        self.angularVelocity = angularVelocity
        time = timestamp
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var attitude: CMAttitude { attitudeValue }
    override var rotationRate: CMRotationRate {
        CMRotationRate(x: angularVelocity.x, y: angularVelocity.y, z: angularVelocity.z)
    }
    override var timestamp: TimeInterval { time }
    /// もとの説明は、この型では異常終了します。試験が失敗したときに表示されます。
    override var description: String { "\(attitudeValue)、\(time)秒" }
}

private final class MockPhoneAttitude: CMAttitude {
    private let value: simd_quatd

    init(_ value: simd_quatd) {
        self.value = value
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var quaternion: CMQuaternion {
        CMQuaternion(x: value.imag.x, y: value.imag.y, z: value.imag.z, w: value.real)
    }
    override var description: String { "\(value)" }
}
#endif
