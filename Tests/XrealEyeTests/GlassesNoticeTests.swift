import Foundation
import Testing
@testable import XrealEye

/// 接続の状態と、電池と温度から、知らせることを選ぶ動きを確かめます。
struct GlassesNoticeTests {
    private static let all = Set(GlassesNotice.allCases)

    @Test(arguments: [
        (EyeStreamPhase.stopped, HeadTrackingPhase.stopped, GlassesControlPhase.stopped),
        (.connecting, .connecting, .connecting),
        (.awaitingVideo, .tracking, .connected),
        (.live, .tracking, .connected),
    ])
    func 途切れていなければ何も知らせない(
        video: EyeStreamPhase, headTracking: HeadTrackingPhase, control: GlassesControlPhase
    ) {
        #expect(notices(video, headTracking, control) == [])
    }

    @Test func 途切れたものを知らせる() {
        #expect(notices(.interrupted(.stalled(nil))) == [.videoInterrupted])
        #expect(notices(headTracking: .interrupted(.noData)) == [.headTrackingInterrupted])
        #expect(notices(control: .interrupted(.disconnected(nil))) == [.controlInterrupted])
        let everything = notices(
            .interrupted(.startReplyTimedOut), .interrupted(.noData),
            .interrupted(.connectionFailed(.ncm, .timedOut))
        )
        #expect(everything == [.videoInterrupted, .headTrackingInterrupted, .controlInterrupted])
    }

    @Test func 見つからないときは結果として途切れたものを並べない() {
        let lost = GlassesInterruption.disconnected(nil)
        #expect(notices(.interrupted(.glassesNotFound), .interrupted(lost), .interrupted(lost)) == [.glassesNotFound])
        #expect(notices(.interrupted(.disconnected(.video, nil)), .interrupted(.glassesNotFound)) == [.glassesNotFound])
        #expect(notices(.connecting, .interrupted(lost), .interrupted(.glassesNotFound)) == [.glassesNotFound])
    }

    @Test func ネットワークが許可されていないときは原因だけを知らせる() {
        let denied = EyeStreamPhase.interrupted(.connectionFailed(.video, .ncm, .localNetworkDenied))
        #expect(notices(denied, .interrupted(.noData)) == [.localNetworkDenied])
        let others = GlassesInterruption.connectionFailed(.ecm, .localNetworkDenied)
        #expect(notices(.interrupted(.startReplyTimedOut), .interrupted(others)) == [.localNetworkDenied])
        #expect(notices(control: .interrupted(others)) == [.localNetworkDenied])
        #expect(notices(denied, .interrupted(.glassesNotFound)) == [.glassesNotFound])
    }

    /// 挿し直した後は、先に戻った接続と、まだ接続し直していない接続が混ざります。
    @Test func どれかが通信できていれば残った古い理由を原因とみなさない() {
        let old = GlassesInterruption.glassesNotFound
        #expect(notices(.live, .interrupted(old)) == [.headTrackingInterrupted])
        #expect(notices(.awaitingVideo, .interrupted(old)) == [.headTrackingInterrupted])
        #expect(notices(.interrupted(.glassesNotFound), .tracking) == [.videoInterrupted])
        #expect(notices(.interrupted(.glassesNotFound), .stopped, .connected) == [.videoInterrupted])
    }

    @Test func 原因を出さない設定では途切れたものごとに知らせる() {
        let kinds = Self.all.subtracting([.glassesNotFound, .headTrackingInterrupted])
        let found = notices(
            .interrupted(.glassesNotFound), .interrupted(.glassesNotFound), .interrupted(.glassesNotFound), showing: kinds
        )
        #expect(found == [.videoInterrupted, .controlInterrupted])
    }

    @Test(arguments: [
        (Float(0.2), true, [GlassesNotice.lowBattery]),
        (0, true, [.lowBattery]),
        (0.21, true, []),
        (0.1, false, []),
        (-1, true, []),
    ])
    func 充電していない電池が少ないときだけ知らせる(level: Float, isOnBattery: Bool, expected: [GlassesNotice]) {
        let phone = PhoneCondition(batteryLevel: level, isOnBattery: isOnBattery, thermalState: .nominal)
        #expect(phone.notices == expected)
    }

    @Test(arguments: [
        (ProcessInfo.ThermalState.nominal, [GlassesNotice]()),
        (.fair, []),
        (.serious, [.highTemperature]),
        (.critical, [.highTemperature]),
    ])
    func 負荷を減らすよう求められる段階から熱いと知らせる(state: ProcessInfo.ThermalState, expected: [GlassesNotice]) {
        #expect(PhoneCondition(batteryLevel: 1, isOnBattery: true, thermalState: state).notices == expected)
    }

    private func notices(
        _ video: EyeStreamPhase = .stopped,
        _ headTracking: HeadTrackingPhase = .stopped,
        _ control: GlassesControlPhase = .stopped,
        showing kinds: Set<GlassesNotice> = all
    ) -> [GlassesNotice] {
        GlassesNotice.interruptions(video: video, headTracking: headTracking, control: control, showing: kinds)
    }

    private func notices(headTracking: HeadTrackingPhase) -> [GlassesNotice] { notices(.stopped, headTracking) }

    private func notices(control: GlassesControlPhase) -> [GlassesNotice] { notices(.stopped, .stopped, control) }
}
