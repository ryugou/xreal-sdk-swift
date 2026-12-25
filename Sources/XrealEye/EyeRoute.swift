import Darwin
import Foundation
import Network

extension EyeLink {
    /// この機器の有線アドレスから経路を見分けます。1Sが割り当てる既知のアドレスだけを使います。
    init?(localAddress: Data, type: NWInterface.InterfaceType) {
        guard type == .wiredEthernet else { return nil }
        switch Array(localAddress) {
        case [169, 254, 2, 10]: self = .ncm
        case [169, 254, 1, 10]: self = .ecm
        default: return nil
        }
    }

    /// 1S側のアドレスです。
    var host: String {
        switch self {
        case .ncm: EyeProtocol.ncmHost
        case .ecm: EyeProtocol.ecmHost
        }
    }

    /// 試す順番です。最初はNCMを優先し、失敗するたびに優先する経路を入れ替えます。
    static func order(afterFailures failures: Int) -> [EyeLink] {
        failures.isMultiple(of: 2) ? [.ncm, .ecm] : [.ecm, .ncm]
    }
}

extension EyeInterruption {
    /// 映像か制御の接続が途切れた理由です。
    init(_ reason: GlassesInterruption, channel: EyeChannel) {
        self = switch reason {
        case .interfaceLookupFailed(let errno): .interfaceLookupFailed(errno: errno)
        case .glassesNotFound: .glassesNotFound
        case .connectionFailed(let link, let cause): .connectionFailed(channel, link, cause)
        case .disconnected(let error): .disconnected(channel, error)
        case .sendFailed(let error): .sendFailed(error)
        // メガネの操作が、応答のない接続を閉じました。
        case .noData: .disconnected(channel, nil)
        case .messageTooLong(let kind, let length, let limit):
            .messageTooLong(channel, kind: kind, length: length, limit: limit)
        }
    }
}

extension EyeConnectionFailure {
    init(_ error: NWError, localNetworkDenied: Bool) {
        self = localNetworkDenied ? .localNetworkDenied : .system(error)
    }
}

/// 1Sへ届く有線経路です。接続を、見つけたインターフェイスに限定します。
struct EyeRoute {
    /// 接続先です。模擬のメガネが動いていれば、1Sの代わりにそちらになります。
    let endpoint: EyeEndpoint
    private let host: NWEndpoint.Host
    private let link: EyeLink

    init(endpoint wanted: EyeEndpoint, afterFailures failures: Int) throws(GlassesInterruption) {
        endpoint = wanted == .glasses ? try GlassesSimulator.shared.endpoint() ?? wanted : wanted
        if endpoint.host == EyeProtocol.loopbackHost {
            // 模擬のメガネは、NCMでつながる1Sの代わりとして扱います。
            host = NWEndpoint.Host(endpoint.host)
            link = .ncm
            return
        }
        let interfaces = try Self.wiredInterfaces()
        for candidate in EyeLink.order(afterFailures: failures) {
            guard let interface = interfaces[candidate],
                  let address = IPv4Address("\(candidate.host)%\(interface.name)"),
                  address.interface == interface else { continue }
            host = .ipv4(address)
            link = candidate
            return
        }
        throw .glassesNotFound
    }

    private static func wiredInterfaces() throws(GlassesInterruption) -> [EyeLink: NWInterface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { throw .interfaceLookupFailed(errno: errno) }
        defer { freeifaddrs(list) }
        var interfaces = [EyeLink: NWInterface]()
        var cursor = list
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard let address = item.ifa_addr, address.pointee.sa_family == AF_INET,
                  item.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var raw = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let bytes = withUnsafeBytes(of: &raw) { Data($0) }
            guard let local = IPv4Address(bytes),
                  let interface = IPv4Address("\(local)%\(String(cString: item.ifa_name))")?.interface,
                  let link = EyeLink(localAddress: bytes, type: interface.type) else { continue }
            interfaces[link] = interface
        }
        return interfaces
    }

    func connection(port: UInt16) -> NWConnection {
        let parameters = EyeEndpoint.connectionParameters()
        parameters.requiredInterface = host.interface
        parameters.preferNoProxies = true
        return NWConnection(host: host, port: NWEndpoint.Port(integerLiteral: port), using: parameters)
    }

    /// 接続できなかったときの、途切れの理由です。
    func failure(of connection: NWConnection) -> GlassesInterruption {
        .connectionFailed(link, Self.cause(of: connection))
    }

    /// 接続できなかった原因を、接続の状態から調べます。
    private static func cause(of connection: NWConnection) -> EyeConnectionFailure {
        switch connection.state {
        case .waiting(let error), .failed(let error):
            let path = connection.currentPath
            let denied = path?.status == .unsatisfied && path?.unsatisfiedReason == .localNetworkDenied
            return EyeConnectionFailure(error, localNetworkDenied: denied)
        default:
            return .timedOut
        }
    }
}
