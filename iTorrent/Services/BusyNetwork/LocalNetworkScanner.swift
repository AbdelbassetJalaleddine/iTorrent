//
//  LocalNetworkScanner.swift
//  iTorrent
//
//  Finds the devices on the current Wi-Fi network, like Fing does:
//   - ping (ICMP echo) to every address of the network,
//   - Bonjour: devices that announce services (names come from here),
//   - TCP: a device that accepts or refuses a connection on a common port
//     is there, even if it doesn't answer ping.
//  iOS doesn't let apps read the router's device list or MAC addresses, so
//  this is the best available picture. Devices that sleep may be missed.
//

import Darwin
import Foundation
import Network

nonisolated struct ScannedDevice: Identifiable, Hashable, Sendable {
    nonisolated enum Method: String, Hashable, Sendable, CaseIterable {
        case ping
        case bonjour
        case port
    }

    let ip: String
    var name: String?
    var methods: Set<Method>
    var lastSeen: Date

    var id: String { ip }
    var displayName: String { name ?? ip }

    /// Key used to remember "don't count this device": the name when the
    /// device announces one (its IP may change), otherwise the IP.
    var ignoreKey: String {
        if let name, !name.isEmpty { return "name:" + name }
        return "ip:" + ip
    }
}

nonisolated struct LocalNetworkScanResult: Sendable {
    var devices: [ScannedDevice]
    /// Set when the scan could not run (e.g. not on Wi-Fi).
    var failure: String?
}

nonisolated final class LocalNetworkScanner: @unchecked Sendable {
    /// Ports that phones, computers, TVs and routers commonly answer on
    /// (62078 = iPhone/iPad, 7000 = AirPlay, 8009 = Chromecast, 445 = file sharing).
    static let probePorts: [UInt16] = [62078, 80, 443, 445, 7000, 8009]

    /// Must match NSBonjourServices in Info.plist.
    static let bonjourTypes: [String] = [
        "_airplay._tcp", "_raop._tcp", "_googlecast._tcp", "_companion-link._tcp",
        "_device-info._tcp", "_http._tcp", "_ipp._tcp", "_printer._tcp", "_smb._tcp",
        "_hap._tcp", "_spotify-connect._tcp", "_androidtvremote2._tcp", "_rdlink._tcp",
        "_afpovertcp._tcp", "_ssh._tcp", "_adb-tls-connect._tcp"
    ]

    private let queue = DispatchQueue(label: "com.itorrent.network-scan", qos: .utility, attributes: .concurrent)

    func scan() async -> LocalNetworkScanResult {
        guard let subnet = Self.wifiSubnet() else {
            return .init(devices: [], failure: String(localized: "busyNetwork.error.noWifi", defaultValue: "Not connected to Wi-Fi"))
        }
        let gateway = await gatewayIP() ?? (subnet.network &+ 1)
        let hosts = subnet.hosts.filter { $0 != subnet.ownIP && $0 != gateway }

        async let pingTask = Self.pingSweep(hosts, timeout: 2.5)
        async let bonjourTask = bonjourDiscover(duration: 4, subnet: subnet)
        let pinged = await pingTask
        let announced = await bonjourTask

        var found: [UInt32: ScannedDevice] = [:]
        let now = Date()
        func add(_ host: UInt32, _ method: ScannedDevice.Method, name: String? = nil) {
            guard host != subnet.ownIP, host != gateway, subnet.contains(host) else { return }
            var device = found[host] ?? ScannedDevice(ip: Self.ipString(host), name: nil, methods: [], lastSeen: now)
            device.methods.insert(method)
            if device.name == nil, let name, !name.isEmpty { device.name = name }
            found[host] = device
        }

        pinged.forEach { add($0, .ping) }
        announced.forEach { add($0.key, .bonjour, name: $0.value) }

        // Devices that ignore ping and don't announce anything.
        let remaining = hosts.filter { found[$0] == nil }
        let portAlive = await tcpSweep(remaining, ports: Self.probePorts, timeout: 1.2)
        portAlive.forEach { add($0, .port) }

        let devices = found.keys.sorted().compactMap { found[$0] }
        return .init(devices: devices, failure: nil)
    }
}

// MARK: - Subnet
nonisolated private extension LocalNetworkScanner {
    nonisolated struct Subnet {
        let ownIP: UInt32
        let mask: UInt32

        var network: UInt32 { ownIP & mask }
        var broadcast: UInt32 { network | ~mask }
        var hosts: [UInt32] {
            guard broadcast > network &+ 1 else { return [] }
            return Array((network &+ 1) ..< broadcast)
        }

        func contains(_ ip: UInt32) -> Bool { ip & mask == network }
    }

    /// IPv4 address and netmask of the Wi-Fi interface (en0).
    static func wifiSubnet() -> Subnet? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            let entry = current.pointee
            guard String(cString: entry.ifa_name) == "en0",
                  let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
                  let netmask = entry.ifa_netmask,
                  (Int32(entry.ifa_flags) & IFF_UP) != 0
            else { continue }

            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            var mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            // Very large networks: only scan the /24 around this device.
            if mask.nonzeroBitCount < 22 { mask = 0xFFFF_FF00 }
            return Subnet(ownIP: ip, mask: mask)
        }
        return nil
    }

    func gatewayIP() async -> UInt32? {
        await withCheckedContinuation { (continuation: CheckedContinuation<UInt32?, Never>) in
            let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
            let once = ResumeOnce()
            let finish: @Sendable (UInt32?) -> Void = { value in
                guard once.claim() else { return }
                monitor.cancel()
                continuation.resume(returning: value)
            }
            monitor.pathUpdateHandler = { path in
                for gateway in path.gateways {
                    if case let .hostPort(host, _) = gateway, case let .ipv4(address) = host {
                        finish(Self.ipValue(address.rawValue))
                        return
                    }
                }
                finish(nil)
            }
            monitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 1) { finish(nil) }
        }
    }

    static func ipValue(_ data: Data) -> UInt32? {
        guard data.count == 4 else { return nil }
        return data.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    static func ipString(_ ip: UInt32) -> String {
        "\((ip >> 24) & 0xFF).\((ip >> 16) & 0xFF).\((ip >> 8) & 0xFF).\(ip & 0xFF)"
    }
}

// MARK: - Ping
nonisolated private extension LocalNetworkScanner {
    static func pingSweep(_ hosts: [UInt32], timeout: TimeInterval) async -> Set<UInt32> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: pingSweepBlocking(hosts, timeout: timeout))
            }
        }
    }

    /// iOS allows unprivileged ICMP echo through a datagram socket.
    static func pingSweepBlocking(_ hosts: [UInt32], timeout: TimeInterval) -> Set<UInt32> {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var receiveTimeout = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &receiveTimeout, socklen_t(MemoryLayout<timeval>.size))
        var bufferSize: Int32 = 256 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))

        let identifier = UInt16.random(in: 1 ... UInt16.max)
        for (index, host) in hosts.enumerated() {
            var packet = [UInt8](repeating: 0, count: 16)
            packet[0] = 8 // echo request
            packet[4] = UInt8(identifier >> 8)
            packet[5] = UInt8(identifier & 0xFF)
            packet[6] = UInt8((index >> 8) & 0xFF)
            packet[7] = UInt8(index & 0xFF)
            let sum = checksum(packet)
            packet[2] = UInt8(sum >> 8)
            packet[3] = UInt8(sum & 0xFF)

            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr = in_addr(s_addr: host.bigEndian)

            _ = packet.withUnsafeBytes { bytes in
                withUnsafePointer(to: &address) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            // Don't flood the router.
            if index % 32 == 31 { usleep(3000) }
        }

        var alive = Set<UInt32>()
        var buffer = [UInt8](repeating: 0, count: 1500)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var from = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = buffer.withUnsafeMutableBytes { bytes in
                withUnsafeMutablePointer(to: &from) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        recvfrom(fd, bytes.baseAddress, bytes.count, 0, $0, &length)
                    }
                }
            }
            guard received > 0 else { continue }

            // The reply may start with the IP header.
            var offset = 0
            if buffer[0] >> 4 == 4 { offset = Int(buffer[0] & 0x0F) * 4 }
            guard received > offset, buffer[offset] == 0 else { continue } // 0 = echo reply
            alive.insert(UInt32(bigEndian: from.sin_addr.s_addr))
        }
        return alive
    }

    static func checksum(_ data: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var index = 0
        while index + 1 < data.count {
            sum += (UInt32(data[index]) << 8) | UInt32(data[index + 1])
            index += 2
        }
        if index < data.count { sum += UInt32(data[index]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return ~UInt16(sum & 0xFFFF)
    }
}

// MARK: - TCP
nonisolated private extension LocalNetworkScanner {
    func tcpSweep(_ hosts: [UInt32], ports: [UInt16], timeout: TimeInterval) async -> Set<UInt32> {
        var alive = Set<UInt32>()
        // 32 hosts at a time, all their ports in parallel.
        for start in stride(from: 0, to: hosts.count, by: 32) {
            let chunk = Array(hosts[start ..< min(start + 32, hosts.count)])
            let found = await withTaskGroup(of: UInt32?.self, returning: [UInt32].self) { group in
                for host in chunk {
                    group.addTask { [self] in
                        await respondsOnAnyPort(host, ports: ports, timeout: timeout) ? host : nil
                    }
                }
                var result: [UInt32] = []
                for await host in group {
                    if let host { result.append(host) }
                }
                return result
            }
            alive.formUnion(found)
        }
        return alive
    }

    func respondsOnAnyPort(_ host: UInt32, ports: [UInt16], timeout: TimeInterval) async -> Bool {
        await withTaskGroup(of: Bool.self, returning: Bool.self) { group in
            for port in ports {
                group.addTask { [self] in await tcpProbe(host, port: port, timeout: timeout) }
            }
            for await responded in group where responded {
                group.cancelAll()
                return true
            }
            return false
        }
    }

    /// A device is there if it accepts the connection or actively refuses it.
    func tcpProbe(_ host: UInt32, port: UInt16, timeout: TimeInterval) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .wifi
            let connection = NWConnection(host: NWEndpoint.Host(Self.ipString(host)), port: nwPort, using: parameters)
            let once = ResumeOnce()
            let finish: @Sendable (Bool) -> Void = { value in
                guard once.claim() else { return }
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case let .waiting(error), let .failed(error):
                    if case let .posix(code) = error, code == .ECONNREFUSED {
                        finish(true)
                    } else {
                        finish(false)
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }
}

// MARK: - Bonjour
nonisolated private extension LocalNetworkScanner {
    /// IP → announced name of devices found through Bonjour.
    func bonjourDiscover(duration: TimeInterval, subnet: Subnet) async -> [UInt32: String] {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browsers = Self.bonjourTypes.map { type in
            NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: "local."), using: parameters)
        }
        browsers.forEach { $0.start(queue: queue) }
        try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
        let results = browsers.flatMap { $0.browseResults }
        browsers.forEach { $0.cancel() }

        // Resolve every announced service to an IPv4 address.
        let resolved = await withTaskGroup(of: (UInt32, String?)?.self, returning: [(UInt32, String?)].self) { group in
            for result in results {
                group.addTask { [self] in
                    guard let ip = await resolveIPv4(result.endpoint, timeout: 2) else { return nil }
                    return (ip, Self.name(of: result))
                }
            }
            var list: [(UInt32, String?)] = []
            for await item in group {
                if let item { list.append(item) }
            }
            return list
        }

        var devices: [UInt32: String] = [:]
        for (ip, name) in resolved where subnet.contains(ip) {
            if let name, !name.isEmpty {
                // Keep the first name found for a device.
                if devices[ip]?.isEmpty ?? true { devices[ip] = name }
            } else if devices[ip] == nil {
                devices[ip] = ""
            }
        }
        return devices
    }

    static func name(of result: NWBrowser.Result) -> String? {
        // Chromecast / Google TV: friendly name is in the TXT record.
        if case let .bonjour(txt) = result.metadata, let friendly = txt["fn"], !friendly.isEmpty {
            return friendly
        }
        guard case let .service(name, type, _, _) = result.endpoint else { return nil }
        // AirPlay audio names look like "AABBCCDDEEFF@Living Room".
        if type.hasPrefix("_raop"), let at = name.firstIndex(of: "@") {
            return String(name[name.index(after: at)...])
        }
        // Chromecast service names are IDs, not names.
        if type.hasPrefix("_googlecast") { return nil }
        return name
    }

    func resolveIPv4(_ endpoint: NWEndpoint, timeout: TimeInterval) async -> UInt32? {
        await withCheckedContinuation { (continuation: CheckedContinuation<UInt32?, Never>) in
            let parameters = NWParameters.tcp
            if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
                ip.version = .v4
            }
            let connection = NWConnection(to: endpoint, using: parameters)
            let once = ResumeOnce()
            let finish: @Sendable (UInt32?) -> Void = { value in
                guard once.claim() else { return }
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let remote = connection.currentPath?.remoteEndpoint,
                       case let .hostPort(host, _) = remote,
                       case let .ipv4(address) = host
                    {
                        finish(Self.ipValue(address.rawValue))
                    } else {
                        finish(nil)
                    }
                case .failed, .waiting:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}

/// Makes sure a continuation is resumed only once.
nonisolated private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
