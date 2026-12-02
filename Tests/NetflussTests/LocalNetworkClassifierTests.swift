import Foundation
import Testing
@testable import Netfluss

@Suite
struct LocalNetworkClassifierTests {
    private let classifier = LocalNetworkClassifier.builtinOnly

    @Test func ipv4BuiltInRangesAndBoundaries() {
        // 10.0.0.0/8
        #expect(!classifier.isLocalAddress("9.255.255.255"))
        #expect(classifier.isLocalAddress("10.0.0.0"))
        #expect(classifier.isLocalAddress("10.12.34.56"))
        #expect(classifier.isLocalAddress("10.255.255.255"))
        #expect(!classifier.isLocalAddress("11.0.0.0"))

        // 172.16.0.0/12
        #expect(!classifier.isLocalAddress("172.15.255.255"))
        #expect(classifier.isLocalAddress("172.16.0.0"))
        #expect(classifier.isLocalAddress("172.24.1.9"))
        #expect(classifier.isLocalAddress("172.31.255.255"))
        #expect(!classifier.isLocalAddress("172.32.0.0"))

        // 192.168.0.0/16
        #expect(!classifier.isLocalAddress("192.167.255.255"))
        #expect(classifier.isLocalAddress("192.168.0.0"))
        #expect(classifier.isLocalAddress("192.168.1.50"))
        #expect(classifier.isLocalAddress("192.168.255.255"))
        #expect(!classifier.isLocalAddress("192.169.0.0"))

        // 169.254.0.0/16 (link-local)
        #expect(!classifier.isLocalAddress("169.253.255.255"))
        #expect(classifier.isLocalAddress("169.254.0.0"))
        #expect(classifier.isLocalAddress("169.254.255.255"))
        #expect(!classifier.isLocalAddress("169.255.0.0"))

        // 127.0.0.0/8 (loopback)
        #expect(!classifier.isLocalAddress("126.255.255.255"))
        #expect(classifier.isLocalAddress("127.0.0.1"))
        #expect(classifier.isLocalAddress("127.255.255.255"))
        #expect(!classifier.isLocalAddress("128.0.0.0"))

        // 224.0.0.0/4 (multicast) and 255.255.255.255 (broadcast)
        #expect(!classifier.isLocalAddress("223.255.255.255"))
        #expect(classifier.isLocalAddress("224.0.0.251"))
        #expect(classifier.isLocalAddress("239.255.255.250"))
        #expect(!classifier.isLocalAddress("240.0.0.0"))
        #expect(classifier.isLocalAddress("255.255.255.255"))
        #expect(!classifier.isLocalAddress("1.2.3.255"))
    }

    @Test func ipv6BuiltInRangesAndBoundaries() {
        // Loopback
        #expect(classifier.isLocalAddress("::1"))
        #expect(!classifier.isLocalAddress("::"))
        #expect(!classifier.isLocalAddress("::2"))

        // fe80::/10 (link-local, with optional zone ID)
        #expect(!classifier.isLocalAddress("fe7f:ffff::1"))
        #expect(classifier.isLocalAddress("fe80::1"))
        #expect(classifier.isLocalAddress("fe80::ca1:8e82:4%en0"))
        #expect(classifier.isLocalAddress("febf:ffff::1"))
        #expect(!classifier.isLocalAddress("fec0::1"))

        // fc00::/7 (ULA)
        #expect(!classifier.isLocalAddress("fbff:ffff::1"))
        #expect(classifier.isLocalAddress("fc00::1"))
        #expect(classifier.isLocalAddress("fd12:3456:789a::1"))
        #expect(classifier.isLocalAddress("fdff:ffff::1"))
        #expect(!classifier.isLocalAddress("fe00::1"))

        // ff00::/8 (multicast)
        #expect(classifier.isLocalAddress("ff02::fb"))
        #expect(classifier.isLocalAddress("ffff::1"))
    }

    @Test func ipv4MappedIPv6AndPublicAddresses() {
        // IPv4-mapped IPv6 (dotted and pure hex forms)
        #expect(classifier.isLocalAddress("::ffff:192.168.1.10"))
        #expect(classifier.isLocalAddress("::ffff:c0a8:10a"))
        #expect(classifier.isLocalAddress("::ffff:10.0.0.5"))
        #expect(classifier.isLocalAddress("::ffff:172.16.0.1"))
        #expect(!classifier.isLocalAddress("::ffff:172.32.0.1"))
        #expect(!classifier.isLocalAddress("::ffff:8.8.8.8"))

        // Public addresses
        #expect(!classifier.isLocalAddress("8.8.8.8"))
        #expect(!classifier.isLocalAddress("1.1.1.1"))
        #expect(!classifier.isLocalAddress("2a00:1450::1"))
        #expect(!classifier.isLocalAddress("2606:4700:4700::1111"))

        // Unspecified / invalid inputs
        #expect(!classifier.isLocalAddress("0.0.0.0"))
        #expect(!classifier.isLocalAddress(""))
        #expect(!classifier.isLocalAddress("nas.local"))
        #expect(!classifier.isLocalAddress("999.1.1.1"))
    }

    @Test func interfaceSubnetMatchingCoversPublicLookingLANs() throws {
        let v4Subnet = try #require(LocalNetworkClassifier.IPv4Subnet(address: "198.51.100.42", prefixLength: 24))
        let v6Subnet = try #require(LocalNetworkClassifier.IPv6Subnet(address: "2001:db8:abcd:1234::5", prefixLength: 64))
        let withSubnets = LocalNetworkClassifier(ipv4Subnets: [v4Subnet], ipv6Subnets: [v6Subnet])

        // IPv4 subnet (and IPv4-mapped IPv6 in the same subnet)
        #expect(withSubnets.isLocalAddress("198.51.100.1"))
        #expect(withSubnets.isLocalAddress("198.51.100.255"))
        #expect(withSubnets.isLocalAddress("::ffff:198.51.100.99"))
        #expect(!withSubnets.isLocalAddress("198.51.101.1"))

        // IPv6 subnet
        #expect(withSubnets.isLocalAddress("2001:db8:abcd:1234::99"))
        #expect(!withSubnets.isLocalAddress("2001:db8:abcd:1235::1"))

        // Network Slice delegates to the shared classifier
        #expect(NetworkSliceSampler.isPrivateHost("198.51.100.99", classifier: withSubnets))
        #expect(!NetworkSliceSampler.isPrivateHost("1.1.1.1", classifier: withSubnets))
    }

    @Test func invalidSubnetMasksAreRejected() {
        #expect(LocalNetworkClassifier.IPv4Subnet(address: 0x0A00_0001, mask: 0) == nil)
        #expect(LocalNetworkClassifier.IPv4Subnet(address: 0x0A00_0001, mask: .max) == nil)
        #expect(LocalNetworkClassifier.IPv4Subnet(address: 0x0A00_0001, mask: 0xFE00_0000) == nil) // /7 too broad
        #expect(LocalNetworkClassifier.IPv4Subnet(address: 0x0A00_0001, mask: 0xFF00_FF00) == nil) // non-contiguous
        #expect(LocalNetworkClassifier.IPv6Subnet(address: "2001:db8::1", prefixLength: 0) == nil)
        #expect(LocalNetworkClassifier.IPv6Subnet(address: "2001:db8::1", prefixLength: 15) == nil)
        #expect(LocalNetworkClassifier.IPv6Subnet(address: "2001:db8::1", prefixLength: 128) == nil)
    }
}

@Suite
struct LocalNetworkFilteringTests {
    private typealias Counts = NetworkStatisticsClient.FlowCounts
    private typealias Pending = NetworkStatisticsClient.PendingFlowCounts
    private typealias Descriptor = NetworkStatisticsClient.FlowDescriptor
    private typealias Endpoint = NetworkStatisticsClient.Endpoint

    private func tcp(pid: pid_t, app: String, remote: String?, ifindex: UInt32 = 4) -> Descriptor {
        Descriptor(
            provider: NetworkStatisticsClient.providerTCPKernel,
            ifindex: ifindex,
            pid: pid,
            processName: app,
            local: Endpoint(host: "192.168.1.94", port: 50000),
            remote: remote.map { Endpoint(host: $0, port: 443) },
            appName: app
        )
    }

    private func udp(pid: pid_t, app: String, remote: String?, ifindex: UInt32 = 4) -> Descriptor {
        Descriptor(
            provider: NetworkStatisticsClient.providerUDPKernel,
            ifindex: ifindex,
            pid: pid,
            processName: app,
            local: Endpoint(host: "192.168.1.94", port: 5353),
            remote: remote.map { Endpoint(host: $0, port: 443) },
            appName: app
        )
    }

    @Test func localFlowsAreFilteredOnlyWhenEnabledWhileFallbackAndSliceStayUnfiltered() throws {
        let lanSubnet = try #require(LocalNetworkClassifier.IPv4Subnet(address: "198.51.100.1", prefixLength: 24))
        let classifier = LocalNetworkClassifier(ipv4Subnets: [lanSubnet])

        let descriptors: [UInt64: Descriptor] = [
            1: tcp(pid: 10, app: "Finder", remote: "192.168.1.50"),
            2: tcp(pid: 11, app: "Plex", remote: "::ffff:198.51.100.20"),
            3: tcp(pid: 12, app: "Safari", remote: "1.1.1.1"),
            4: udp(pid: 13, app: "Chrome", remote: "8.8.8.8"),
            5: udp(pid: 14, app: "mDNSResponder", remote: nil),
        ]
        let current: [UInt64: Counts] = [
            1: Counts(rx: 10_000, tx: 5_000),
            2: Counts(rx: 8_000, tx: 1_000),
            3: Counts(rx: 4_000, tx: 500),
            4: Counts(rx: 2_000, tx: 300),
            5: Counts(rx: 100, tx: 50),
        ]

        // Option OFF: every app counts
        var unattrOff: [UInt64: Pending] = [:], heldAppOff: [UInt64: Counts] = [:], heldFlowOff: [UInt64: Counts] = [:]
        let off = NetworkStatisticsClient.accumulatePoll(
            currentCounts: current, lastCounts: [:], descriptors: descriptors,
            unattributed: &unattrOff, heldAppBytes: &heldAppOff, heldFlowBytes: &heldFlowOff,
            baselined: true, resolveOwners: true, wantFlows: true,
            excludeLocalNetwork: false, localClassifier: classifier, loopbackIndex: 1
        ) { $0.processName }
        #expect(off.appDeltas["Finder"]?.rx == 10_000)
        #expect(off.appDeltas["Plex"]?.rx == 8_000)
        #expect(off.appDeltas["Safari"]?.rx == 4_000)
        #expect(off.appDeltas["Chrome"]?.rx == 2_000)
        #expect(off.appDeltas["mDNSResponder"]?.rx == 100)

        // Option ON: LAN flows drop out of appDeltas, but rxFallback and Network Slice keep all flows
        var unattrOn: [UInt64: Pending] = [:], heldAppOn: [UInt64: Counts] = [:], heldFlowOn: [UInt64: Counts] = [:]
        let on = NetworkStatisticsClient.accumulatePoll(
            currentCounts: current, lastCounts: [:], descriptors: descriptors,
            unattributed: &unattrOn, heldAppBytes: &heldAppOn, heldFlowBytes: &heldFlowOn,
            baselined: true, resolveOwners: true, wantFlows: true,
            excludeLocalNetwork: true, localClassifier: classifier, loopbackIndex: 1
        ) { $0.processName }
        #expect(on.appDeltas["Finder"] == nil)
        #expect(on.appDeltas["Plex"] == nil)
        #expect(on.appDeltas["Safari"]?.rx == 4_000)
        #expect(on.appDeltas["Chrome"]?.rx == 2_000)
        #expect(on.appDeltas["mDNSResponder"]?.rx == 100)
        #expect(on.intervalRx == 24_100)
        #expect(on.intervalRxByIf[4] == 24_100)
        #expect(on.flows.count == 5)
    }

    @Test func addresslessTCPBytesAreHeldUntilClassified() {
        let classifier = LocalNetworkClassifier.builtinOnly
        var unattr: [UInt64: Pending] = [:]
        var heldApp: [UInt64: Counts] = [:]
        var heldFlow: [UInt64: Counts] = [:]

        // Poll 1: both TCP flows lack remote addresses while excludeLocalNetwork is ON.
        let poll1Counts: [UInt64: Counts] = [
            1: Counts(rx: 5_000, tx: 500),
            2: Counts(rx: 9_000, tx: 900),
        ]
        let poll1Descs: [UInt64: Descriptor] = [
            1: tcp(pid: 20, app: "Safari", remote: nil),
            2: tcp(pid: 21, app: "Finder", remote: nil),
        ]
        let r1 = NetworkStatisticsClient.accumulatePoll(
            currentCounts: poll1Counts, lastCounts: [:], descriptors: poll1Descs,
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: true, resolveOwners: true, wantFlows: true,
            excludeLocalNetwork: true, localClassifier: classifier, loopbackIndex: 1
        ) { $0.processName }

        #expect(r1.appDeltas.isEmpty)
        #expect(r1.flows.isEmpty)
        #expect(heldApp[1] == Counts(rx: 5_000, tx: 500))
        #expect(heldApp[2] == Counts(rx: 9_000, tx: 900))
        // Retry priority counts each byte once, even with Network Slice active.
        let priorities = Dictionary(uniqueKeysWithValues: r1.addressless)
        #expect(priorities[1] == 5_500)
        #expect(priorities[2] == 9_900)

        // Poll 2: flow 1 resolves to public IP with 0 new bytes; flow 2 resolves to LAN with 1,000 new rx.
        let poll2Counts: [UInt64: Counts] = [
            1: Counts(rx: 5_000, tx: 500),
            2: Counts(rx: 10_000, tx: 900),
        ]
        let poll2Descs: [UInt64: Descriptor] = [
            1: tcp(pid: 20, app: "Safari", remote: "1.1.1.1"),
            2: tcp(pid: 21, app: "Finder", remote: "192.168.1.20"),
        ]
        let r2 = NetworkStatisticsClient.accumulatePoll(
            currentCounts: poll2Counts, lastCounts: poll1Counts, descriptors: poll2Descs,
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: true, resolveOwners: true, wantFlows: true,
            excludeLocalNetwork: true, localClassifier: classifier, loopbackIndex: 1
        ) { $0.processName }

        #expect(r2.appDeltas["Safari"]?.rx == 5_000)
        #expect(r2.appDeltas["Safari"]?.tx == 500)
        #expect(r2.appDeltas["Finder"] == nil)
        #expect(heldApp.isEmpty)
        // Network Slice still receives both resolved flows with their held bytes intact.
        #expect(r2.flows.first { $0.appName == "Safari" }?.rx == 5_000)
        #expect(r2.flows.first { $0.appName == "Finder" }?.rx == 10_000)
    }

    @Test func preBaselineWarmupDoesNotHoldAddresslessLifetimeBytes() {
        var unattr: [UInt64: Pending] = [:], heldApp: [UInt64: Counts] = [:], heldFlow: [UInt64: Counts] = [:]
        _ = NetworkStatisticsClient.accumulatePoll(
            currentCounts: [1: Counts(rx: 500_000_000, tx: 1_000)], lastCounts: [:],
            descriptors: [1: tcp(pid: 30, app: "Browser", remote: nil)],
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: false, resolveOwners: true, wantFlows: true,
            excludeLocalNetwork: true, localClassifier: .builtinOnly, loopbackIndex: 1
        ) { $0.processName }
        #expect(heldApp.isEmpty)
        #expect(heldFlow.isEmpty)
    }

    @Test func togglingFilterOffStillFiltersPreviouslyHeldBytes() {
        var unattr: [UInt64: Pending] = [:]
        var heldApp: [UInt64: Counts] = [:]
        var heldFlow: [UInt64: Counts] = [:]

        // Poll 1 (filter ON): 9,000 LAN bytes and 5,000 internet bytes held while addressless.
        let c1: [UInt64: Counts] = [1: Counts(rx: 9_000, tx: 0), 2: Counts(rx: 5_000, tx: 0)]
        let d1: [UInt64: Descriptor] = [1: tcp(pid: 40, app: "Finder", remote: nil), 2: tcp(pid: 41, app: "Safari", remote: nil)]
        _ = NetworkStatisticsClient.accumulatePoll(
            currentCounts: c1, lastCounts: [:], descriptors: d1,
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: true, resolveOwners: true, wantFlows: false,
            excludeLocalNetwork: true, localClassifier: .builtinOnly, loopbackIndex: 1
        ) { $0.processName }

        // Poll 2 (filter OFF, still addressless): 1,000 new bytes on flow 1 attribute immediately,
        // while the 9,000 bytes held under filter ON stay held until the remote address resolves.
        let c2: [UInt64: Counts] = [1: Counts(rx: 10_000, tx: 0), 2: Counts(rx: 5_000, tx: 0)]
        let r2 = NetworkStatisticsClient.accumulatePoll(
            currentCounts: c2, lastCounts: c1, descriptors: d1,
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: true, resolveOwners: true, wantFlows: false,
            excludeLocalNetwork: false, localClassifier: .builtinOnly, loopbackIndex: 1
        ) { $0.processName }
        #expect(r2.appDeltas["Finder"]?.rx == 1_000)
        #expect(r2.appDeltas["Safari"] == nil)
        #expect(heldApp[1] == Counts(rx: 9_000, tx: 0))

        // Poll 3 (filter still OFF, addresses resolve with 0 new bytes): LAN held bytes drop, public flush.
        let d3: [UInt64: Descriptor] = [
            1: tcp(pid: 40, app: "Finder", remote: "192.168.1.20"),
            2: tcp(pid: 41, app: "Safari", remote: "1.1.1.1"),
        ]
        let r3 = NetworkStatisticsClient.accumulatePoll(
            currentCounts: c2, lastCounts: c2, descriptors: d3,
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: true, resolveOwners: true, wantFlows: false,
            excludeLocalNetwork: false, localClassifier: .builtinOnly, loopbackIndex: 1
        ) { $0.processName }
        #expect(r3.appDeltas["Finder"] == nil)
        #expect(r3.appDeltas["Safari"]?.rx == 5_000)
        #expect(heldApp.isEmpty)
    }

    @Test func togglingFilterOnPreservesPreviouslyUnattributedBytes() {
        var unattr: [UInt64: Pending] = [:]
        var heldApp: [UInt64: Counts] = [:]
        var heldFlow: [UInt64: Counts] = [:]

        // Poll 1 (filter OFF): 9,000 bytes observed before descriptor arrives.
        let c1: [UInt64: Counts] = [1: Counts(rx: 9_000, tx: 0)]
        _ = NetworkStatisticsClient.accumulatePoll(
            currentCounts: c1, lastCounts: [:], descriptors: [:],
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: true, resolveOwners: true, wantFlows: false,
            excludeLocalNetwork: false, localClassifier: .builtinOnly, loopbackIndex: 1
        ) { $0.processName }

        // Poll 2 (filter ON): descriptor resolves to LAN with 1,000 new bytes.
        // The 9,000 bytes from when filter was OFF still count; the 1,000 new LAN bytes do not.
        let c2: [UInt64: Counts] = [1: Counts(rx: 10_000, tx: 0)]
        let r2 = NetworkStatisticsClient.accumulatePoll(
            currentCounts: c2, lastCounts: c1,
            descriptors: [1: tcp(pid: 42, app: "Finder", remote: "192.168.1.20")],
            unattributed: &unattr, heldAppBytes: &heldApp, heldFlowBytes: &heldFlow,
            baselined: true, resolveOwners: true, wantFlows: false,
            excludeLocalNetwork: true, localClassifier: .builtinOnly, loopbackIndex: 1
        ) { $0.processName }
        #expect(r2.appDeltas["Finder"]?.rx == 9_000)
        #expect(unattr.isEmpty)
    }

    @Test func netstatFallbackFiltersLocalConnectionsOnlyWhenEnabled() {
        let output = [
            "tcp4       0      0  192.168.1.94.57829     192.168.1.50.445       ESTABLISHED        9000         1000  131072  131860 Finder:100  00102",
            "tcp4       0      0  192.168.1.94.57830     104.18.15.251.443      ESTABLISHED        5000          500  131072  131860 Safari:200  00102",
            "udp4       0      0  *.5353                 *.*                                         300          100  131072  131860 mDNS:300    00102",
        ].joined(separator: "\n")
        let snapshot = ProcessNetworkSampler.parseNetstat(output) { "pid\($0)" }
        #expect(snapshot.values.first { $0.name == "pid100" }?.remoteHost == "192.168.1.50")
        #expect(snapshot.values.first { $0.name == "pid200" }?.remoteHost == "104.18.15.251")
        #expect(snapshot.values.first { $0.name == "pid300" }?.remoteHost == nil)

        let unfiltered = ProcessNetworkSampler.appDeltas(current: snapshot, previous: [:])
        #expect(unfiltered["pid100"]?.rx == 9_000)
        #expect(unfiltered["pid200"]?.rx == 5_000)
        #expect(unfiltered["pid300"]?.rx == 300)

        let filtered = ProcessNetworkSampler.appDeltas(current: snapshot, previous: [:], excludeLocal: .builtinOnly)
        #expect(filtered["pid100"] == nil)
        #expect(filtered["pid200"]?.rx == 5_000)
        #expect(filtered["pid300"]?.rx == 300)
    }

    @Test func netstatFallbackDoesNotLetNetsrcReintroduceExcludedLANTraffic() {
        let current: [String: ProcessConnectionSnapshot] = [
            // Mixed app: 9,000 LAN + 1,000 internet + 10,000 overlapping netsrc -> must report 1,000.
            "s-lan": ProcessConnectionSnapshot(id: "s-lan", name: "Safari", source: .internetSocket,
                                               downloadBytes: 9_000, uploadBytes: 0, remoteHost: "192.168.1.50"),
            "s-wan": ProcessConnectionSnapshot(id: "s-wan", name: "Safari", source: .internetSocket,
                                               downloadBytes: 1_000, uploadBytes: 0, remoteHost: "1.1.1.1"),
            "s-ns": ProcessConnectionSnapshot(id: "s-ns", name: "Safari", source: .networkSource,
                                              downloadBytes: 10_000, uploadBytes: 0),
            // LAN-only app with overlapping netsrc -> must drop to 0.
            "p-lan": ProcessConnectionSnapshot(id: "p-lan", name: "Plex", source: .internetSocket,
                                               downloadBytes: 9_000, uploadBytes: 0, remoteHost: "192.168.1.50"),
            "p-ns": ProcessConnectionSnapshot(id: "p-ns", name: "Plex", source: .networkSource,
                                              downloadBytes: 9_000, uploadBytes: 0),
            // App with only netsrc counters -> still preserved.
            "w-ns": ProcessConnectionSnapshot(id: "w-ns", name: "WebKitOnly", source: .networkSource,
                                              downloadBytes: 4_000, uploadBytes: 0),
            // App with only internet sockets + larger netsrc (no LAN traffic) -> netsrc preserved.
            "m-wan": ProcessConnectionSnapshot(id: "m-wan", name: "Mail", source: .internetSocket,
                                               downloadBytes: 1_000, uploadBytes: 0, remoteHost: "1.1.1.1"),
            "m-ns": ProcessConnectionSnapshot(id: "m-ns", name: "Mail", source: .networkSource,
                                              downloadBytes: 4_000, uploadBytes: 0),
        ]

        let filtered = ProcessNetworkSampler.appDeltas(current: current, previous: [:], excludeLocal: .builtinOnly)
        #expect(filtered["Safari"]?.rx == 1_000)
        #expect(filtered["Plex"] == nil)
        #expect(filtered["WebKitOnly"]?.rx == 4_000)
        #expect(filtered["Mail"]?.rx == 4_000)
    }

    @Test func netstatRequestsFullIPv6AddressesAndFiltersLongIPv6Flows() throws {
        #expect(ProcessNetworkSampler.netstatArguments.contains("-l"))
        #expect(NetworkSliceSampler.netstatArguments.contains("-l"))

        let lanV6 = try #require(LocalNetworkClassifier.IPv6Subnet(address: "2001:db8:abcd:1234::1", prefixLength: 64))
        let classifier = LocalNetworkClassifier(ipv6Subnets: [lanV6])

        let output = [
            "tcp6       0      0  fd12:3456:789a:bcde::2.51000  fd12:3456:789a:bcde::1.445         ESTABLISHED        9000         1000  131072  131860 Finder:100  00102",
            "tcp6       0      0  2001:db8:abcd:1234::2.51001   2001:db8:abcd:1234:5678:9abc:def0:1.8096 ESTABLISHED  7000          500  131072  131860 Jellyfin:200 00102",
            "tcp6       0      0  2001:db8:abcd:1234::2.51002   2606:4700:4700::1111.443           ESTABLISHED        3000          200  131072  131860 Safari:300  00102",
        ].joined(separator: "\n")
        let snapshot = ProcessNetworkSampler.parseNetstat(output) { "pid\($0)" }
        let filtered = ProcessNetworkSampler.appDeltas(current: snapshot, previous: [:], excludeLocal: classifier)
        #expect(filtered["pid100"] == nil)
        #expect(filtered["pid200"] == nil)
        #expect(filtered["pid300"]?.rx == 3_000)
    }
}
