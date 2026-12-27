import Combine
import Foundation
#if os(iOS)
import UIKit
#endif

/// この機器の電池と温度のうち、利用者に知らせることです。
struct PhoneCondition: Equatable {
    /// 電池の残りが少ないとみなす量です。
    static let lowBatteryLevel: Float = 0.2

    let isBatteryLow: Bool
    let isHot: Bool

    /// - Parameter batteryLevel: 0から1までの残りの量です。分からないときは、OSと同じく負の値にします。
    init(batteryLevel: Float, isOnBattery: Bool, thermalState: ProcessInfo.ThermalState) {
        isBatteryLow = isOnBattery && (0...Self.lowBatteryLevel).contains(batteryLevel)
        // 値が大きいほど熱い段階です。
        isHot = thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    var notices: [GlassesNotice] {
        (isHot ? [.highTemperature] : []) + (isBatteryLow ? [.lowBattery] : [])
    }
}

@MainActor
extension PhoneCondition {
    /// いまの電池と温度です。
    ///
    /// - Parameter watchesBattery: 電池も調べるかどうかです。調べるときは、アプリ全体の電池の監視を有効にします。利用側の使い方を妨げないよう、無効には戻しません。
    static func current(watchesBattery: Bool) -> PhoneCondition {
        let thermalState = ProcessInfo.processInfo.thermalState
        #if os(iOS)
        let device = UIDevice.current
        if watchesBattery { device.isBatteryMonitoringEnabled = true }
        return PhoneCondition(
            batteryLevel: device.batteryLevel,
            isOnBattery: device.batteryState == .unplugged,
            thermalState: thermalState
        )
        #else
        return PhoneCondition(batteryLevel: -1, isOnBattery: false, thermalState: thermalState)
        #endif
    }

    /// 電池か温度が変わったことを、メインスレッドで知らせます。
    static let changes: AnyPublisher<Void, Never> = {
        // OSの決まりで、登録の前に温度を読んでおかないと、温度の通知が届きません。
        _ = ProcessInfo.processInfo.thermalState
        var names = [ProcessInfo.thermalStateDidChangeNotification]
        #if os(iOS)
        names += [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification]
        #endif
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
            .map { _ in }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }()
}
