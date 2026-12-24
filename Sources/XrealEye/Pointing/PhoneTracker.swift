#if os(iOS)
import CoreMotion
import Foundation
import QuartzCore
import simd

/// iPhoneの内蔵センサーから、iPhoneの向きを求めます。
///
/// iPhoneを、メガネに出したものを指すコントローラーとして使うためのものです。向きは、``HeadTracker`` と同じ座標で表します。メガネとは通信しません。
///
/// 左右の向きは時間とともに少しずつずれるため、``recenter(to:keepsHorizon:)`` で正面を合わせ直せるようにしてください。
public final class PhoneTracker: @unchecked Sendable {
    /// 向きを受け取る間隔です。単位は秒です。
    private static let interval = 0.01
    /// これより長く届かなければ、向きが分からないものとします。単位は秒です。
    private static let longestSilence = 0.5

    private let manager: CMMotionManager
    private let lock = NSLock()
    // 以下は `lock` で守ります。
    /// 追い始めた時刻です。追っていない間は `nil` です。
    private var startedAt: TimeInterval?
    /// センサーの値の更新を、ここで始めたかどうかです。ほかの場所で始めた更新は、止めません。
    private var ownsUpdates = false
    private var aim = PhoneAim()

    /// 追う準備をします。``start()`` を呼ぶまで、センサーを使いません。
    ///
    /// - Parameter motionManager: センサーの値を受け取る `CMMotionManager` です。アプリのほかの場所でも使っているときは、同じものを渡します。1つのアプリで2つ以上作ると、値の届く間隔に影響するためです。``start()`` を呼んだときに、ほかの場所ですでに向きの更新（`startDeviceMotionUpdates`）を始めていれば、その間隔のまま使い、``stop()`` でも更新を止めません。
    public init(motionManager: CMMotionManager = CMMotionManager()) {
        manager = motionManager
    }

    /// 向きを追い始めます。始めた後、最初に ``pose(predicting:)`` で読み取ったときに向けていた方が、正面になります。すでに始めているときは何もしません。
    @MainActor
    public func start() {
        lock.withLock {
            guard startedAt == nil else { return }
            startedAt = CACurrentMediaTime()
            aim = PhoneAim()
            ownsUpdates = !manager.isDeviceMotionActive
            guard ownsUpdates else { return }
            manager.deviceMotionUpdateInterval = Self.interval
            manager.startDeviceMotionUpdates(using: .xArbitraryZVertical)
        }
    }

    /// 向きを追うのをやめます。
    @MainActor
    public func stop() {
        lock.withLock {
            guard startedAt != nil else { return }
            startedAt = nil
            if ownsUpdates { manager.stopDeviceMotionUpdates() }
        }
    }

    /// iPhoneの姿勢です。追っていない間と、センサーの値が届かない間は `nil` です。どのスレッドからでも呼べます。
    ///
    /// - Parameter interval: 何秒後の姿勢を求めるかです。センサーの最後の値の時刻から、その0.1秒後までの間で求めます。それより前か後を求めると、近い方の端の姿勢になります。有限の数でない値では `nil` を返します。
    public func pose(predicting interval: TimeInterval = 0) -> PhonePose? {
        lock.withLock { orientation(after: interval).map { aim.pose(of: $0) } }
    }

    /// いまiPhoneを向けている方を、頭の向いている方に合わせます。追っていない間と、センサーの値が届かない間は、何もしません。どのスレッドからでも呼べます。
    ///
    /// - Parameters:
    ///   - head: いまの頭の姿勢です。省くと、正面を向いているものとします。
    ///   - keepsHorizon: `true` では左右の向きだけを合わせ、水平を保ちます。`false` では上下の向きと傾きも合わせます。``HeadTracker/recenter(keepsHorizon:)`` に `false` を渡したときは、こちらにも `false` を渡します。
    public func recenter(to head: HeadPose = .front, keepsHorizon: Bool = true) {
        lock.withLock {
            if let phone = orientation(after: 0) { aim.recenter(phone, to: head, keepsHorizon: keepsHorizon) }
        }
    }

    /// 正面に合わせる前の、いまから `interval` 秒後の向きです。`lock` を持っている間に呼びます。
    private func orientation(after interval: TimeInterval) -> simd_quatd? {
        // 始める前の値は、向きの基準が違うため使いません。
        guard let startedAt, let motion = manager.deviceMotion, motion.timestamp >= startedAt else { return nil }
        let silence = CACurrentMediaTime() - motion.timestamp
        guard silence < Self.longestSilence, let ahead = HeadTracker.prediction(interval, after: silence) else { return nil }
        let attitude = motion.attitude.quaternion
        let rotationRate = motion.rotationRate
        let orientation = simd_quatd(
            real: attitude.w, imag: SIMD3(attitude.x, attitude.y, attitude.z).turnedFromCoreMotion)
        let angularVelocity = SIMD3(rotationRate.x, rotationRate.y, rotationRate.z).turnedFromCoreMotion
        return orientation * simd_quatd(rotationVector: angularVelocity * ahead)
    }
}
#endif
