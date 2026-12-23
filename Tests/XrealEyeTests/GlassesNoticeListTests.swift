import Combine
import Foundation
import Observation
import SwiftUI
import Testing
@testable import XrealEye

/// 知らせの表示が、状態に合わせて現れて消えることを確かめます。OSの知らせはアプリ全体に届くので、1つずつ動かします。
@Suite(.serialized) @MainActor
struct GlassesNoticeListTests {
    private static let settleTime = Duration.milliseconds(200)
    private nonisolated static var phoneNotifications: [Notification.Name] {
        #if os(iOS)
        [
            ProcessInfo.thermalStateDidChangeNotification,
            UIDevice.batteryLevelDidChangeNotification,
            UIDevice.batteryStateDidChangeNotification,
        ]
        #else
        [ProcessInfo.thermalStateDidChangeNotification]
        #endif
    }

    @Test func 途切れが続くと知らせを出し戻ると消す() async throws {
        let stage = Stage()
        let host = ViewHost(stage.view(settleTime: Self.settleTime))
        stage.video = .interrupted(.disconnected(.video, nil))
        #expect(await waitUntil { stage.visible == [.videoInterrupted] })
        stage.video = .interrupted(.glassesNotFound)
        stage.headTracking = .interrupted(.glassesNotFound)
        #expect(await waitUntil { stage.visible == [.glassesNotFound] })
        stage.video = .live
        #expect(await waitUntil { stage.visible == [.headTrackingInterrupted] })
        stage.headTracking = .tracking
        #expect(await waitUntil { stage.visible.isEmpty })
        withExtendedLifetime(host) {}
    }

    @Test func すぐに戻る途切れは知らせない() async throws {
        let stage = Stage()
        // 途切れてから戻すまでの間に、ほかの試験がメインスレッドを使っても、過ぎない長さです。
        let host = ViewHost(stage.view(settleTime: .seconds(3)))
        for phase in [.interrupted(.stalled(nil)), .live] as [EyeStreamPhase] {
            stage.video = phase
            host.update()
            #expect(stage.drawn.last == phase)
            // 誤って知らせたときに、画面に出る間を置きます。
            try await Task.sleep(for: .milliseconds(100))
        }
        // 後から起きた途切れを知らせる頃には、先の途切れを知らせる時刻は過ぎています。
        stage.headTracking = .interrupted(.glassesNotFound)
        #expect(await waitUntil { stage.visible == [.headTrackingInterrupted] })
        #expect(stage.appeared == [.headTrackingInterrupted])
        withExtendedLifetime(host) {}
    }

    @Test(arguments: phoneNotifications)
    func 電池か温度が変わると調べ直して知らせを出す(name: Notification.Name) async throws {
        let stage = Stage()
        let host = ViewHost(stage.view(settleTime: Self.settleTime))
        #expect(await waitUntil { !stage.phoneReads.isEmpty })
        stage.phone = PhoneCondition(batteryLevel: 0.1, isOnBattery: true, thermalState: .critical)
        NotificationCenter.default.post(name: name, object: nil)
        #expect(await waitUntil { stage.visible == [.highTemperature, .lowBattery] })
        withExtendedLifetime(host) {}
    }

    /// 温度の変化は、OSがメインでないキューから知らせます。
    @Test func 電池と温度の変化をメインスレッドで受け取る() async throws {
        var receivedOnMain: [Bool] = []
        let subscription = PhoneCondition.changes.sink { receivedOnMain.append(Thread.isMainThread) }
        DispatchQueue.global().async {
            NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        }
        #expect(await waitUntil { !receivedOnMain.isEmpty })
        #expect(receivedOnMain.allSatisfy { $0 })
        subscription.cancel()
    }

    @Test func 選んだ種類だけを出す() async throws {
        let stage = Stage()
        stage.kinds = [.lowBattery]
        stage.video = .interrupted(.stalled(nil))
        stage.phone = PhoneCondition(batteryLevel: 0.1, isOnBattery: true, thermalState: .critical)
        let host = ViewHost(stage.view(settleTime: Self.settleTime))
        #expect(await waitUntil { stage.visible == [.lowBattery] })
        stage.kinds = [.videoInterrupted, .highTemperature]
        #expect(await waitUntil { stage.visible == [.videoInterrupted, .highTemperature] })
        #expect(Set(stage.appeared) == [.lowBattery, .videoInterrupted, .highTemperature])
        withExtendedLifetime(host) {}
    }

    @Test func 電池の知らせを選んだときだけ電池を調べる() async throws {
        let stage = Stage()
        stage.kinds.remove(.lowBattery)
        let host = ViewHost(stage.view(settleTime: Self.settleTime))
        #expect(await waitUntil { !stage.phoneReads.isEmpty })
        #expect(!stage.phoneReads.contains(true))
        stage.kinds.insert(.lowBattery)
        #expect(await waitUntil { stage.phoneReads.last == true })
        withExtendedLifetime(host) {}
    }
}

/// 部品に渡す状態と、表示された知らせの記録です。
@MainActor @Observable
private final class Stage {
    var video = EyeStreamPhase.live
    var headTracking = HeadTrackingPhase.tracking
    var kinds = Set(GlassesNotice.allCases)
    @ObservationIgnored var phone = PhoneCondition(batteryLevel: 1, isOnBattery: true, thermalState: .nominal)
    /// 電池と温度を調べるたびに、電池も調べるかどうかを加えます。
    @ObservationIgnored private(set) var phoneReads: [Bool] = []
    /// 画面に反映された映像の状態です。
    @ObservationIgnored private(set) var drawn: [EyeStreamPhase] = []
    @ObservationIgnored private(set) var appeared: [GlassesNotice] = []
    @ObservationIgnored private var showing: Set<GlassesNotice> = []

    var visible: [GlassesNotice] { GlassesNotice.allCases.filter(showing.contains) }

    func view(settleTime: Duration) -> some View {
        StageView(stage: self, settleTime: settleTime)
    }

    func list(settleTime: Duration) -> some View {
        drawn.append(video)
        return GlassesNoticeList(
            video: video, headTracking: headTracking, showing: kinds, settleTime: settleTime,
            readPhone: { [self] watchesBattery in
                phoneReads.append(watchesBattery)
                return phone
            }
        ) { [self] notice in
            Color.red.frame(width: 4, height: 4)
                .onAppear { self.show(notice) }
                .onDisappear { self.showing.remove(notice) }
        }
    }

    private func show(_ notice: GlassesNotice) {
        appeared.append(notice)
        showing.insert(notice)
    }
}

private struct StageView: View {
    let stage: Stage
    let settleTime: Duration

    var body: some View { stage.list(settleTime: settleTime) }
}
