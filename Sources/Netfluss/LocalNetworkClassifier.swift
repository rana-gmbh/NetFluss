// Copyright (C) 2026 Rana GmbH
//
// This file is part of Netfluss.
//
// Netfluss is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Netfluss is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Netfluss. If not, see <https://www.gnu.org/licenses/>.

import Darwin
import Foundation
import SystemConfiguration

/// Pure IP classifier deciding whether a remote host belongs to the local
/// network (RFC 1918, link-local, ULA, loopback, multicast, broadcast, or an
/// active non-tunnel interface's directly connected subnet).
struct LocalNetworkClassifier: Equatable, Sendable {
    struct IPv4Subnet: Equatable, Hashable, Sendable {
        let network: UInt32
        let mask: UInt32

        init?(address: UInt32, mask: UInt32) {
            guard mask != 0, mask != .max, (~mask & (~mask &+ 1)) == 0,
                  mask.nonzeroBitCount >= 8 else { return nil }
            self.network = address & mask
            self.mask = mask
        }

        init?(address: String, prefixLength: Int) {
            guard (8...31).contains(prefixLength),
                  let parsed = LocalNetworkClassifier.parseIPv4(address) else { return nil }
            let mask = UInt32.max << (32 - prefixLength)
            self.init(address: parsed, mask: mask)
        }

        func contains(_ address: UInt32) -> Bool {
            (address & mask) == network
        }
    }

    struct IPv6Subnet: Equatable, Hashable, Sendable {
        let networkHigh: UInt64
        let networkLow: UInt64
        let maskHigh: UInt64
        let maskLow: UInt64

        init?(high: UInt64, low: UInt64, maskHigh: UInt64, maskLow: UInt64) {
            guard Self.isValidMask(high: maskHigh, low: maskLow) else { return nil }
            self.networkHigh = high & maskHigh
            self.networkLow = low & maskLow
            self.maskHigh = maskHigh
            self.maskLow = maskLow
        }

        init?(address: String, prefixLength: Int) {
            guard (16...127).contains(prefixLength),
                  let (high, low) = LocalNetworkClassifier.parseIPv6(address) else { return nil }
            let maskHigh: UInt64
            let maskLow: UInt64
            if prefixLength <= 64 {
                maskHigh = prefixLength == 64 ? .max : (.max << (64 - prefixLength))
                maskLow = 0
            } else {
                maskHigh = .max
                maskLow = .max << (128 - prefixLength)
            }
            self.init(high: high, low: low, maskHigh: maskHigh, maskLow: maskLow)
        }

        func contains(high: UInt64, low: UInt64) -> Bool {
            (high & maskHigh) == networkHigh && (low & maskLow) == networkLow
        }

        private static func isValidMask(high: UInt64, low: UInt64) -> Bool {
            if high == .max {
                return low != .max && (~low & (~low &+ 1)) == 0
            }
            return low == 0 && (~high & (~high &+ 1)) == 0 && high.nonzeroBitCount >= 16
        }
    }

    let ipv4Subnets: [IPv4Subnet]
    let ipv6Subnets: [IPv6Subnet]

    static let builtinOnly = LocalNetworkClassifier(ipv4Subnets: [], ipv6Subnets: [])

    init(ipv4Subnets: [IPv4Subnet] = [], ipv6Subnets: [IPv6Subnet] = []) {
        self.ipv4Subnets = ipv4Subnets
        self.ipv6Subnets = ipv6Subnets
    }

    /// True if `host` is a numeric IP address in a local/private/link-local/
    /// loopback/multicast/broadcast range or in one of the active interface subnets.
    func isLocalAddress(_ host: String) -> Bool {
        let stripped: Substring
        if let percent = host.firstIndex(of: "%") {
            stripped = host[..<percent]
        } else {
            stripped = host[...]
        }
        guard !stripped.isEmpty else { return false }

        if stripped.contains(":") {
            guard let (high, low) = Self.parseIPv6(String(stripped)) else { return false }
            // Unwrap IPv4-mapped IPv6 addresses (::ffff:0:0/96) and classify by IPv4 rules.
            if high == 0, (low >> 32) == 0xffff {
                return isLocalIPv4(UInt32(truncatingIfNeeded: low))
            }
            return isLocalIPv6(high: high, low: low)
        }

        guard let v4 = Self.parseIPv4(String(stripped)) else { return false }
        return isLocalIPv4(v4)
    }

    func isLocalIPv4(_ address: UInt32) -> Bool {
        // 10.0.0.0/8 (RFC 1918)
        if (address & 0xFF00_0000) == 0x0A00_0000 { return true }
        // 172.16.0.0/12 (RFC 1918)
        if (address & 0xFFF0_0000) == 0xAC10_0000 { return true }
        // 192.168.0.0/16 (RFC 1918)
        if (address & 0xFFFF_0000) == 0xC0A8_0000 { return true }
        // 169.254.0.0/16 (link-local)
        if (address & 0xFFFF_0000) == 0xA9FE_0000 { return true }
        // 127.0.0.0/8 (loopback)
        if (address & 0xFF00_0000) == 0x7F00_0000 { return true }
        // 224.0.0.0/4 (multicast)
        if (address & 0xF000_0000) == 0xE000_0000 { return true }
        // 255.255.255.255 (limited broadcast)
        if address == 0xFFFF_FFFF { return true }

        return ipv4Subnets.contains { $0.contains(address) }
    }

    func isLocalIPv6(high: UInt64, low: UInt64) -> Bool {
        // ::1 (loopback)
        if high == 0, low == 1 { return true }
        // fe80::/10 (link-local)
        if (high & 0xFFC0_0000_0000_0000) == 0xFE80_0000_0000_0000 { return true }
        // fc00::/7 (unique local address, fc00::/8 + fd00::/8)
        if (high & 0xFE00_0000_0000_0000) == 0xFC00_0000_0000_0000 { return true }
        // ff00::/8 (multicast)
        if (high & 0xFF00_0000_0000_0000) == 0xFF00_0000_0000_0000 { return true }

        return ipv6Subnets.contains { $0.contains(high: high, low: low) }
    }

    // MARK: - Address parsing

    static func parseIPv4(_ text: String) -> UInt32? {
        var addr = in_addr()
        guard text.withCString({ inet_pton(AF_INET, $0, &addr) }) == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)
    }

    static func parseIPv6(_ text: String) -> (high: UInt64, low: UInt64)? {
        var addr = in6_addr()
        guard text.withCString({ inet_pton(AF_INET6, $0, &addr) }) == 1 else { return nil }
        return ipv6Words(from: addr)
    }

    private static func ipv6Words(from addr: in6_addr) -> (high: UInt64, low: UInt64) {
        withUnsafeBytes(of: addr) { raw in
            var high: UInt64 = 0
            var low: UInt64 = 0
            for i in 0..<8 { high = (high << 8) | UInt64(raw[i]) }
            for i in 8..<16 { low = (low << 8) | UInt64(raw[i]) }
            return (high, low)
        }
    }

    // MARK: - Active interface subnets

    /// Reads the directly connected IPv4 and IPv6 subnets of active physical/LAN
    /// interfaces (skipping loopback, point-to-point links, VPN tunnels, and
    /// non-internet virtual interfaces so VPN tunnels do not mark their virtual
    /// pool as LAN).
    static func currentFromInterfaces() -> LocalNetworkClassifier {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return .builtinOnly }
        defer { freeifaddrs(list) }

        var ipv4: [IPv4Subnet] = []
        var ipv6: [IPv6Subnet] = []

        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(bitPattern: entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0,
                  flags & IFF_LOOPBACK == 0,
                  flags & IFF_POINTOPOINT == 0,
                  let addr = entry.pointee.ifa_addr,
                  let mask = entry.pointee.ifa_netmask else { continue }

            let name = String(cString: entry.pointee.ifa_name)
            if AdapterClassifier.isTunnelInterface(named: name)
                || AdapterClassifier.isNonInternetInterface(named: name) {
                continue
            }

            switch Int32(addr.pointee.sa_family) {
            case AF_INET:
                let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
                guard ip != 0 else { continue }
                let netmask = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
                if let subnet = IPv4Subnet(address: ip, mask: netmask), !ipv4.contains(subnet) {
                    ipv4.append(subnet)
                }

            case AF_INET6:
                let ip = addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    ipv6Words(from: $0.pointee.sin6_addr)
                }
                guard ip.high != 0 || ip.low != 0 else { continue }
                // Link-local (fe80::/10) is already covered by built-in rules,
                // and macOS embeds a KAME scope ID in bytes 2..3 of fe80:: addresses.
                if (ip.high & 0xFFC0_0000_0000_0000) == 0xFE80_0000_0000_0000 { continue }
                let netmask = mask.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                    ipv6Words(from: $0.pointee.sin6_addr)
                }
                if let subnet = IPv6Subnet(high: ip.high, low: ip.low, maskHigh: netmask.high, maskLow: netmask.low),
                   !ipv6.contains(subnet) {
                    ipv6.append(subnet)
                }

            default:
                continue
            }
        }

        return LocalNetworkClassifier(ipv4Subnets: ipv4, ipv6Subnets: ipv6)
    }

    // MARK: - Shared cache

    private static let sharedLock = NSLock()
    private static var cachedShared: LocalNetworkClassifier?

    /// Cached snapshot of the Mac's current local-network classifier, refreshed
    /// when interfaces change rather than per connection sample.
    static var shared: LocalNetworkClassifier {
        sharedLock.lock()
        if let cached = cachedShared {
            sharedLock.unlock()
            return cached
        }
        sharedLock.unlock()
        return refreshShared()
    }

    @discardableResult
    static func refreshShared() -> LocalNetworkClassifier {
        let fresh = currentFromInterfaces()
        sharedLock.lock()
        cachedShared = fresh
        sharedLock.unlock()
        return fresh
    }
}

/// Event-driven watcher that refreshes `LocalNetworkClassifier.shared` only
/// when an interface's IPv4 or IPv6 configuration changes (zero polling).
final class LocalNetworkSubnetMonitor {
    private let queue = DispatchQueue(label: "com.local.netfluss.localSubnets", qos: .utility)
    private var store: SCDynamicStore?
    private let onChange: (LocalNetworkClassifier) -> Void

    init(onChange: @escaping (LocalNetworkClassifier) -> Void) {
        self.onChange = onChange
    }

    func start() {
        guard store == nil else { return }
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        guard let store = SCDynamicStoreCreate(
            nil,
            "NetFluss.LocalSubnets" as CFString,
            { _, _, info in
                guard let info else { return }
                let monitor = Unmanaged<LocalNetworkSubnetMonitor>.fromOpaque(info).takeUnretainedValue()
                let updated = LocalNetworkClassifier.refreshShared()
                monitor.onChange(updated)
            },
            &context
        ) else { return }

        let patterns = [
            "State:/Network/Interface/[^/]+/IPv4",
            "State:/Network/Interface/[^/]+/IPv6",
        ] as CFArray
        SCDynamicStoreSetNotificationKeys(store, nil, patterns)
        SCDynamicStoreSetDispatchQueue(store, queue)
        self.store = store
    }

    deinit {
        if let store {
            SCDynamicStoreSetDispatchQueue(store, nil)
            queue.sync {}
        }
    }
}
