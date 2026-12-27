import Foundation
import Network
import Testing
@testable import XrealEye

/// 1Sにつながる有線経路の選び方と、接続に失敗した原因の区別です。
struct EyeRouteTests {
    @Test(arguments: [
        ([169, 254, 2, 10], NWInterface.InterfaceType.wiredEthernet, "169.254.2.1"),
        ([169, 254, 1, 10], .wiredEthernet, "169.254.1.1"),
        ([169, 254, 2, 10], .wifi, nil),
        ([169, 254, 1, 10], .other, nil),
        ([169, 254, 2, 10], .cellular, nil),
        ([169, 254, 2, 1], .wiredEthernet, nil),
        ([192, 0, 2, 10], .wiredEthernet, nil),
    ] as [([UInt8], NWInterface.InterfaceType, String?)])
    func 有線の既知の端末アドレスと対応するメガネだけを選ぶ(_ bytes: [UInt8], _ type: NWInterface.InterfaceType, _ host: String?) {
        #expect(EyeLink(localAddress: Data(bytes), type: type)?.host == host)
    }

    @Test func 接続失敗時にもう一方の有線経路を優先する() {
        #expect(EyeLink.order(afterFailures: 0) == [.ncm, .ecm])
        #expect(EyeLink.order(afterFailures: 1) == [.ecm, .ncm])
        #expect(EyeLink.order(afterFailures: 2) == [.ncm, .ecm])
    }

    @Test(arguments: [
        (.interfaceLookupFailed(errno: 5), .interfaceLookupFailed(errno: 5)), (.glassesNotFound, .glassesNotFound),
        (.connectionFailed(.ecm, .timedOut), .connectionFailed(.control, .ecm, .timedOut)),
        (.disconnected(.posix(.ENETDOWN)), .disconnected(.control, .posix(.ENETDOWN))),
        (.sendFailed(.posix(.EPIPE)), .sendFailed(.posix(.EPIPE))), (.noData, .disconnected(.control, nil)),
        (.messageTooLong(kind: 1, length: 3, limit: 2), .messageTooLong(.control, kind: 1, length: 3, limit: 2)),
    ] as [(GlassesInterruption, EyeInterruption)])
    func 接続が途切れた理由にどちらの接続かを添える(reason: GlassesInterruption, expected: EyeInterruption) {
        #expect(EyeInterruption(reason, channel: .control) == expected)
    }

    @Test func 許可の拒否と接続の拒否と経路の問題を区別する() {
        #expect(EyeConnectionFailure(.posix(.ENETDOWN), localNetworkDenied: true) == .localNetworkDenied)
        #expect(EyeConnectionFailure(.posix(.ECONNREFUSED), localNetworkDenied: false) == .system(.posix(.ECONNREFUSED)))
        #expect(EyeConnectionFailure(.posix(.EHOSTUNREACH), localNetworkDenied: false) == .system(.posix(.EHOSTUNREACH)))
    }
}
