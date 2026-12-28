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

import Combine
import Foundation

// MARK: - Models

/// Bytes since the window was opened, and the rates of the last interval.
struct NetworkSliceTraffic: Equatable {
    var rxBytes: UInt64 = 0
    var txBytes: UInt64 = 0
    var rxRateBps: Double = 0
    var txRateBps: Double = 0

    var totalBytes: UInt64 { rxBytes &+ txBytes }
    var rateBps: Double { rxRateBps + txRateBps }

    static func += (lhs: inout NetworkSliceTraffic, rhs: NetworkSliceTraffic) {
        lhs.rxBytes &+= rhs.rxBytes
        lhs.txBytes &+= rhs.txBytes
        lhs.rxRateBps += rhs.rxRateBps
        lhs.txRateBps += rhs.txRateBps
    }

    /// One more interval. What moved nothing in it only loses its rates.
    mutating func add(rx: UInt64, tx: UInt64, seconds: Double) {
        rxBytes &+= rx
        txBytes &+= tx
        rxRateBps = Double(rx) / seconds
        txRateBps = Double(tx) / seconds
    }
}

enum NetworkSliceSort: CaseIterable {
    case now, download, upload, total

    func precedes(_ lhs: NetworkSliceTraffic, _ rhs: NetworkSliceTraffic) -> Bool? {
        func order<Value: Comparable>(_ left: Value, _ right: Value) -> Bool? { left == right ? nil : left > right }
        switch self {
        case .now: return order(lhs.rateBps, rhs.rateBps) ?? order(lhs.totalBytes, rhs.totalBytes)
        case .download: return order(lhs.rxBytes, rhs.rxBytes)
        case .upload: return order(lhs.txBytes, rhs.txBytes)
        case .total: return order(lhs.totalBytes, rhs.totalBytes)
        }
    }
}

protocol NetworkSliceRow: Identifiable where ID == String {
    var traffic: NetworkSliceTraffic { get }
}

/// The biggest rows of a list, and what the ones without a line add up to.
struct NetworkSliceTop<Row: NetworkSliceRow> {
    struct Rest {
        let count: Int
        let traffic: NetworkSliceTraffic
    }

    let rows: [Row]
    let rest: Rest?
    let count: Int
    /// Of the whole list.
    let traffic: NetworkSliceTraffic

    /// `lines`: how many there is room for, the one for the rest included.
    init(_ all: [Row], lines: Int, by sort: NetworkSliceSort) {
        let sorted = all.sorted { sort.precedes($0.traffic, $1.traffic) ?? ($0.id < $1.id) }
        count = all.count
        traffic = all.reduce(into: NetworkSliceTraffic()) { $0 += $1.traffic }
        guard all.count > lines else {
            rows = sorted
            rest = nil
            return
        }
        let shown = max(lines - 1, 1)
        rows = Array(sorted.prefix(shown))
        rest = Rest(
            count: all.count - shown,
            traffic: sorted.dropFirst(shown).reduce(into: NetworkSliceTraffic()) { $0 += $1.traffic }
        )
    }

    private init(rows: [Row], rest: Rest?, count: Int, traffic: NetworkSliceTraffic) {
        (self.rows, self.rest, self.count, self.traffic) = (rows, rest, count, traffic)
    }

    func map<New: NetworkSliceRow>(_ change: (Row) -> New) -> NetworkSliceTop<New> {
        NetworkSliceTop<New>(
            rows: rows.map(change),
            rest: rest.map { .init(count: $0.count, traffic: $0.traffic) },
            count: count,
            traffic: traffic
        )
    }
}

enum NetworkSliceKind: Hashable {
    case host, service, app
}

struct NetworkSliceSelection: Equatable {
    let kind: NetworkSliceKind
    let id: String
}

struct NetworkSliceEntry: NetworkSliceRow, Equatable {
    let id: String
    var label: String
    var detail: String?
    var isPrivateHost: Bool
    var countryCode: String?
    var traffic: NetworkSliceTraffic

    /// "DE" → "🇩🇪" via regional indicator symbols — no bundled flag assets.
    var flagEmoji: String? {
        guard let countryCode, countryCode.count == 2 else { return nil }
        var flag = ""
        for scalar in countryCode.uppercased().unicodeScalars {
            guard let indicator = UnicodeScalar(127397 + scalar.value) else { return nil }
            flag.unicodeScalars.append(indicator)
        }
        return flag
    }
}

/// One connection, accumulated since the window was opened.
struct NetworkSliceConnectionRow: NetworkSliceRow, Equatable {
    let id: String
    let host: String
    let localAddress: String
    let localPort: Int?
    let remotePort: Int?
    let protocolName: String
    let serviceKey: String?
    let processName: String
    var traffic = NetworkSliceTraffic()

    func belongs(to selection: NetworkSliceSelection) -> Bool {
        switch selection.kind {
        case .host: return host == selection.id
        case .service: return serviceKey == selection.id
        case .app: return processName == selection.id
        }
    }
}

struct NetworkSliceRatePoint: Equatable {
    let time: Date
    let rxRateBps: Double
    let txRateBps: Double
    /// Nothing was measured before it, so no line leads here.
    var isAfterPause = false
}

struct NetworkSlicePeak: Equatable {
    let rateBps: Double
    let time: Date
}

// MARK: - Manager

/// Drives the "Network Slice" window: while the window is open it takes each
/// connection's bytes per interval from the kernel-statistics client and
/// aggregates them into remote hosts, services (well-known ports), and apps.
/// Only when the client can't attribute flows does it fall back to diffing
/// `netstat -n -b -v` snapshots every couple of seconds (on macOS 27.2.1
/// netstat reports TCP downloads at twice their size). Never `nettop`.
@MainActor
final class NetworkSliceManager: ObservableObject {
    /// How far back the graph reaches.
    nonisolated static let rateWindow: TimeInterval = 240

    @Published private(set) var ratePoints: [NetworkSliceRatePoint] = []
    @Published private(set) var currentTotals = RateTotals(rxRateBps: 0, txRateBps: 0)
    @Published private(set) var startedAt = Date()
    /// nil while it is measuring.
    @Published private(set) var pausedAt: Date?
    @Published private(set) var hasSample = false
    private(set) var session = NetworkSliceTraffic()
    private(set) var downloadPeak: NetworkSlicePeak?
    private(set) var uploadPeak: NetworkSlicePeak?

    // Not published one by one: `apply` changes them all and announces it once.
    private var traffic: [NetworkSliceKind: [String: NetworkSliceTraffic]] = [:]
    private var connectionRows: [String: NetworkSliceConnectionRow] = [:]
    /// What had a rate in the last interval.
    private var active: [NetworkSliceKind: Set<String>] = [:]
    private var activeConnections: Set<String> = []
    private var lastApplyDate: Date?
    private var isResuming = false

    private let monitor: NetworkMonitor
    private var timer: Timer?
    /// True while the kernel-statistics client feeds the window.
    private var usingFlowStatistics = false
    private var totalsCancellable: AnyCancellable?
    private var sampleInFlight = false
    /// nil → the next snapshot only establishes the diff baseline.
    private var previousSnapshot: [String: NetworkSliceSampler.Connection]?

    private var hostnames: [String: String?] = [:]
    private var dnsLookupsInFlight: Set<String> = []
    private static let dnsQueue = DispatchQueue(label: "com.local.netfluss.slice.dns", qos: .utility)

    private var countryCodes: [String: String?] = [:]
    private var countryLookupsInFlight: Set<String> = []

    /// Only the biggest hosts are looked up, however long the list is.
    private static let lookedUpHosts = 12
    private static let sampleInterval: TimeInterval = 2

    init(monitor: NetworkMonitor) {
        self.monitor = monitor
    }

    var isRunning: Bool { timer != nil }
    var isPaused: Bool { pausedAt != nil }

    func start() {
        stop()
        reset(at: Date())

        totalsCancellable = monitor.$totals
            .receive(on: DispatchQueue.main)
            .sink { [weak self] totals in self?.record(totals, at: Date()) }

        let client = monitor.flowStatistics
        usingFlowStatistics = client.canAttributeApps
        if usingFlowStatistics {
            client.onFlowSample = { [weak self] flows, elapsed, _ in
                guard let self, self.usingFlowStatistics, self.timer != nil, !self.isPaused else { return }
                self.apply(NetworkSliceSampler.aggregate(flows: flows), firstInterval: elapsed)
            }
            client.setDemand(.networkSlice, true)
        }

        // Also the netstat fallback's clock: it samples only while the client
        // isn't serving, which it notices on each tick.
        let timer = Timer.scheduledTimer(withTimeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleTick()
            }
        }
        timer.tolerance = 0.5
        self.timer = timer
        sampleTick()
    }

    func stop() {
        if usingFlowStatistics {
            monitor.flowStatistics.setDemand(.networkSlice, false)
            monitor.flowStatistics.onFlowSample = nil
            usingFlowStatistics = false
        }
        timer?.invalidate()
        timer = nil
        totalsCancellable = nil
        sampleInFlight = false
    }

    func reset(at date: Date) {
        startedAt = date
        pausedAt = nil
        hasSample = false
        ratePoints = []
        currentTotals = RateTotals(rxRateBps: 0, txRateBps: 0)
        session = NetworkSliceTraffic()
        downloadPeak = nil
        uploadPeak = nil
        traffic = [:]
        connectionRows = [:]
        active = [:]
        activeConnections = []
        lastApplyDate = nil
        isResuming = false
        previousSnapshot = nil
    }

    func setPaused(_ paused: Bool, at date: Date = Date()) {
        guard paused != isPaused else { return }
        pausedAt = paused ? date : nil
        if !paused {
            // Re-baseline so traffic that flowed while paused is not counted
            // as one giant burst on the first sample after resuming.
            previousSnapshot = nil
            lastApplyDate = nil
            isResuming = true
        }
    }

    private func sampleTick() {
        if usingFlowStatistics {
            guard !monitor.flowStatistics.canAttributeApps else { return }
            // The client stopped serving mid-session: netstat takes over,
            // starting from a fresh baseline.
            usingFlowStatistics = false
            monitor.flowStatistics.setDemand(.networkSlice, false)
            monitor.flowStatistics.onFlowSample = nil
            previousSnapshot = nil
        }
        guard timer != nil, !isPaused, !sampleInFlight else { return }
        sampleInFlight = true
        let previous = previousSnapshot

        Task { [weak self] in
            let (snapshot, aggregate) = await ProcessRunner.offloaded {
                let snapshot = NetworkSliceSampler.snapshot()
                return (snapshot, previous.map { NetworkSliceSampler.aggregate(current: snapshot, previous: $0) })
            }
            guard let self else { return }
            self.sampleInFlight = false
            guard self.timer != nil, !self.isPaused else { return }
            self.previousSnapshot = snapshot
            if let aggregate {
                self.apply(aggregate, firstInterval: Self.sampleInterval)
            }
        }
    }

    // MARK: - Recording

    func record(_ totals: RateTotals, at date: Date) {
        guard !isPaused else { return }
        currentTotals = totals
        ratePoints.append(NetworkSliceRatePoint(
            time: date, rxRateBps: totals.rxRateBps, txRateBps: totals.txRateBps, isAfterPause: isResuming
        ))
        isResuming = false
        // Keeps the last one that is too old: the line starts from there.
        let start = date.addingTimeInterval(-Self.rateWindow)
        if let first = ratePoints.firstIndex(where: { $0.time > start }), first > 1 {
            ratePoints.removeFirst(first - 1)
        }
        if totals.rxRateBps > downloadPeak?.rateBps ?? 0 {
            downloadPeak = NetworkSlicePeak(rateBps: totals.rxRateBps, time: date)
        }
        if totals.txRateBps > uploadPeak?.rateBps ?? 0 {
            uploadPeak = NetworkSlicePeak(rateBps: totals.txRateBps, time: date)
        }
    }

    /// `firstInterval`: how long the sample took if there is none before it.
    func apply(_ aggregate: NetworkSliceSampler.IntervalAggregate, firstInterval: TimeInterval, at date: Date = Date()) {
        objectWillChange.send()
        let seconds = max(lastApplyDate.map { date.timeIntervalSince($0) } ?? firstInterval, 0.5)
        lastApplyDate = date

        let deltas: [(NetworkSliceKind, [String: (rx: UInt64, tx: UInt64)])] = [
            (.host, aggregate.hostDeltas), (.service, aggregate.serviceDeltas), (.app, aggregate.programDeltas)
        ]
        for (kind, deltas) in deltas {
            for id in active[kind] ?? [] where deltas[id] == nil {
                traffic[kind]?[id]?.add(rx: 0, tx: 0, seconds: seconds)
            }
            for (id, delta) in deltas {
                traffic[kind, default: [:]][id, default: NetworkSliceTraffic()].add(rx: delta.rx, tx: delta.tx, seconds: seconds)
            }
            active[kind] = Set(deltas.keys)
        }
        let sum = aggregate.programDeltas.values.reduce((rx: UInt64(0), tx: UInt64(0))) { ($0.rx &+ $1.rx, $0.tx &+ $1.tx) }
        session.add(rx: sum.rx, tx: sum.tx, seconds: seconds)

        let moved = Set(aggregate.connectionDeltas.map(\.id))
        for id in activeConnections.subtracting(moved) {
            connectionRows[id]?.traffic.add(rx: 0, tx: 0, seconds: seconds)
        }
        for delta in aggregate.connectionDeltas {
            connectionRows[delta.id, default: NetworkSliceConnectionRow(
                id: delta.id,
                host: delta.host,
                localAddress: delta.localAddress,
                localPort: delta.localPort,
                remotePort: delta.remotePort,
                protocolName: delta.protocolName,
                serviceKey: delta.serviceKey,
                processName: delta.processName
            )].traffic.add(rx: delta.rx, tx: delta.tx, seconds: seconds)
        }
        activeConnections = moved

        hasSample = true
        lookUpHosts()
    }

    // MARK: - Lists

    func count(_ kind: NetworkSliceKind) -> Int { traffic[kind]?.count ?? 0 }
    var connectionCount: Int { connectionRows.count }

    func top(_ kind: NetworkSliceKind, lines: Int, by sort: NetworkSliceSort) -> NetworkSliceTop<NetworkSliceEntry> {
        NetworkSliceTop(tallies(kind), lines: lines, by: sort).map { entry(kind, $0.id, $0.traffic) }
    }

    /// Names and flags are only worked out for the rows that show.
    private struct Tally: NetworkSliceRow {
        let id: String
        let traffic: NetworkSliceTraffic
    }

    private func tallies(_ kind: NetworkSliceKind) -> [Tally] {
        (traffic[kind] ?? [:]).map { Tally(id: $0.key, traffic: $0.value) }
    }

    func connections(of selection: NetworkSliceSelection?, lines: Int, by sort: NetworkSliceSort) -> NetworkSliceTop<NetworkSliceConnectionRow> {
        let rows = selection.map { selection in connectionRows.values.filter { $0.belongs(to: selection) } }
        return NetworkSliceTop(rows ?? Array(connectionRows.values), lines: lines, by: sort)
    }

    func entry(_ kind: NetworkSliceKind, _ id: String) -> NetworkSliceEntry {
        entry(kind, id, traffic[kind]?[id] ?? NetworkSliceTraffic())
    }

    private func entry(_ kind: NetworkSliceKind, _ id: String, _ traffic: NetworkSliceTraffic) -> NetworkSliceEntry {
        switch kind {
        case .host:
            let resolved = hostnames[id] ?? nil
            return NetworkSliceEntry(
                id: id,
                label: resolved ?? id,
                detail: resolved != nil ? id : nil,
                isPrivateHost: NetworkSliceSampler.isPrivateHost(id),
                countryCode: countryCodes[id] ?? nil,
                traffic: traffic
            )
        case .service:
            return NetworkSliceEntry(id: id, label: NetworkSliceSampler.serviceDisplayName(for: id), isPrivateHost: false, traffic: traffic)
        case .app:
            return NetworkSliceEntry(id: id, label: id, isPrivateHost: false, traffic: traffic)
        }
    }

    // MARK: - Names and countries

    func setHostname(_ name: String?, for host: String) {
        objectWillChange.send()
        hostnames[host] = .some(name)
    }

    func setCountryCode(_ code: String?, for host: String) {
        objectWillChange.send()
        countryCodes[host] = .some(code)
    }

    private func lookUpHosts() {
        let hosts = tallies(.host)
        for sort in [NetworkSliceSort.total, .now] {
            // One line more, which the rest takes.
            for host in NetworkSliceTop(hosts, lines: Self.lookedUpHosts + 1, by: sort).rows where sort == .total || host.traffic.rateBps > 0 {
                lookUpHostname(host.id)
                lookUpCountry(host.id)
            }
        }
    }

    /// Resolves the country of the top public hosts via api.country.is (HTTPS,
    /// keyless), one request per IP per session, cached including failures.
    private func lookUpCountry(_ host: String) {
        guard countryCodes.index(forKey: host) == nil, !countryLookupsInFlight.contains(host),
              UserDefaults.standard.bool(forKey: "lookUpPublicIP"), !NetworkSliceSampler.isPrivateHost(host)
        else { return }
        countryLookupsInFlight.insert(host)
        Task { [weak self] in
            let code = await NetworkSliceSampler.countryCode(for: host)
            self?.countryLookupsInFlight.remove(host)
            self?.setCountryCode(code, for: host)
        }
    }

    private func lookUpHostname(_ host: String) {
        guard hostnames.index(forKey: host) == nil, !dnsLookupsInFlight.contains(host) else { return }
        dnsLookupsInFlight.insert(host)
        Self.dnsQueue.async { [weak self] in
            let resolved = NetworkSliceSampler.reverseLookup(host)
            DispatchQueue.main.async {
                self?.dnsLookupsInFlight.remove(host)
                self?.setHostname(resolved, for: host)
            }
        }
    }
}

// MARK: - Sampler (off-main)

/// Parses `netstat -n -b -v` keeping the endpoint addresses that the
/// Top-Apps sampler discards, so traffic can be attributed to remote hosts
/// and well-known service ports as well as processes.
enum NetworkSliceSampler {

    struct Connection {
        let id: String
        let processName: String
        let remoteHost: String?
        let localHost: String?
        let localPort: Int?
        let remotePort: Int?
        let protocolName: String
        let isNetworkSource: Bool
        let rxBytes: UInt64
        let txBytes: UInt64
    }

    struct ConnectionDelta {
        let id: String
        let host: String
        let localAddress: String
        let localPort: Int?
        let remotePort: Int?
        let protocolName: String
        let serviceKey: String?
        let processName: String
        let rx: UInt64
        let tx: UInt64
    }

    struct IntervalAggregate {
        var hostDeltas: [String: (rx: UInt64, tx: UInt64)] = [:]
        var privateHosts: Set<String> = []
        var serviceDeltas: [String: (rx: UInt64, tx: UInt64)] = [:]
        var programDeltas: [String: (rx: UInt64, tx: UInt64)] = [:]
        var connectionDeltas: [ConnectionDelta] = []
    }

    static func snapshot() -> [String: Connection] {
        ProcessNetworkSampler.clearNameCacheIfNeeded()
        let output = runNetstat()
        var connections: [String: Connection] = [:]

        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 8 else { continue }
            let proto = String(parts[0])
            let isTCP = proto.hasPrefix("tcp")
            let isUDP = proto.hasPrefix("udp")
            let isNetworkSource = proto == "kctl" && parts.last == "com.apple.netsrc"
            guard isTCP || isUDP || isNetworkSource else { continue }

            // Same column layout as ProcessNetworkSampler.sampleConnectionsFromNetstat:
            // TCP:  proto recv-q send-q local foreign STATE rxbytes txbytes ...
            // UDP:  proto recv-q send-q local foreign rxbytes txbytes ...
            // KCTL: proto recv-q send-q rxbytes txbytes rhiwat shiwat process:pid ...
            let rxIndex = isTCP ? 6 : (isUDP ? 5 : 3)
            let txIndex = rxIndex + 1
            guard txIndex < parts.count,
                  let rx = UInt64(parts[rxIndex]),
                  let tx = UInt64(parts[txIndex]),
                  rx > 0 || tx > 0 else { continue }

            var pid: pid_t? = nil
            if let pidToken = parts.first(where: { token in
                token.contains(":") &&
                token.split(separator: ":", omittingEmptySubsequences: true)
                     .last.flatMap({ Int32($0) }) != nil
            }) {
                pid = pidToken.split(separator: ":").last.flatMap({ Int32($0) })
            } else {
                let pidIdx = rxIndex + 4
                if pidIdx < parts.count { pid = Int32(parts[pidIdx]) }
            }
            guard let pid, pid > 0 else { continue }
            let name = ProcessNetworkSampler.cachedProcessName(for: pid)

            var remoteHost: String? = nil
            var localHost: String? = nil
            var localPort: Int? = nil
            var remotePort: Int? = nil
            let connectionID: String

            if isNetworkSource {
                guard parts.count >= 19 else { continue }
                connectionID = [proto, String(pid), String(parts[16]), String(parts[17]), String(parts[18])]
                    .joined(separator: "|")
            } else {
                let local = endpoint(parts[3])
                let remote = endpoint(parts[4])
                // Skip loopback traffic entirely — it never touches the network.
                if isLoopback(local.host) || isLoopback(remote.host) { continue }
                remoteHost = remote.host
                localHost = local.host
                localPort = local.port
                remotePort = remote.port
                connectionID = [proto, String(parts[3]), String(parts[4]), String(pid)]
                    .joined(separator: "|")
            }

            connections[connectionID] = Connection(
                id: connectionID,
                processName: name,
                remoteHost: remoteHost,
                localHost: localHost,
                localPort: localPort,
                remotePort: remotePort,
                protocolName: isTCP ? "TCP" : (isUDP ? "UDP" : "kctl"),
                isNetworkSource: isNetworkSource,
                rxBytes: rx,
                txBytes: tx
            )
        }
        return connections
    }

    /// Aggregates one interval of the kernel-statistics client's per-connection
    /// deltas. Loopback flows are already left out by the client.
    static func aggregate(flows: [NetworkStatisticsClient.FlowSample]) -> IntervalAggregate {
        var result = IntervalAggregate()
        for flow in flows where flow.rx > 0 || flow.tx > 0 {
            let program = result.programDeltas[flow.appName] ?? (rx: 0, tx: 0)
            result.programDeltas[flow.appName] = (rx: program.rx &+ flow.rx, tx: program.tx &+ flow.tx)

            let remoteHost = flow.remote?.host
            if let host = remoteHost {
                let hostExisting = result.hostDeltas[host] ?? (rx: 0, tx: 0)
                result.hostDeltas[host] = (rx: hostExisting.rx &+ flow.rx, tx: hostExisting.tx &+ flow.tx)
                if isPrivateHost(host) {
                    result.privateHosts.insert(host)
                }
            }

            let localPort = flow.local.map(\.port).flatMap { $0 > 0 ? $0 : nil }
            let remotePort = flow.remote.map(\.port).flatMap { $0 > 0 ? $0 : nil }
            let service = serviceKey(localPort: localPort, remotePort: remotePort)
            // Unconnected UDP sockets (mDNS, SSDP, …) have no remote end; they
            // are listed under "*" in the detail tables, not as a host.
            result.connectionDeltas.append(ConnectionDelta(
                id: flow.id,
                host: remoteHost ?? "*",
                localAddress: flow.local?.host ?? "*",
                localPort: localPort,
                remotePort: remotePort,
                protocolName: flow.protocolName,
                serviceKey: service,
                processName: flow.appName,
                rx: flow.rx,
                tx: flow.tx
            ))
            if let service {
                let serviceExisting = result.serviceDeltas[service] ?? (rx: 0, tx: 0)
                result.serviceDeltas[service] = (rx: serviceExisting.rx &+ flow.rx, tx: serviceExisting.tx &+ flow.tx)
            }
        }
        return result
    }

    /// Diff two snapshots into per-host / per-service / per-app interval deltas.
    /// Connections absent from `previous` count their full bytes (they opened
    /// within the interval) — same semantics as the statistics sampler.
    static func aggregate(
        current: [String: Connection],
        previous: [String: Connection]
    ) -> IntervalAggregate {
        var result = IntervalAggregate()
        // Per-app socket vs netsrc buckets; the bigger one wins per app, like
        // ProcessNetworkSampler.appDeltas, so WebKit traffic (netsrc-only) is
        // not lost and normal apps are not double-counted.
        var programSocket: [String: (rx: UInt64, tx: UInt64)] = [:]
        var programNetsrc: [String: (rx: UInt64, tx: UInt64)] = [:]

        for connection in current.values {
            let rxDelta: UInt64
            let txDelta: UInt64
            if let prior = previous[connection.id] {
                rxDelta = connection.rxBytes >= prior.rxBytes ? connection.rxBytes - prior.rxBytes : connection.rxBytes
                txDelta = connection.txBytes >= prior.txBytes ? connection.txBytes - prior.txBytes : connection.txBytes
            } else {
                rxDelta = connection.rxBytes
                txDelta = connection.txBytes
            }
            guard rxDelta > 0 || txDelta > 0 else { continue }

            if connection.isNetworkSource {
                let existing = programNetsrc[connection.processName] ?? (rx: 0, tx: 0)
                programNetsrc[connection.processName] = (rx: existing.rx &+ rxDelta, tx: existing.tx &+ txDelta)
                continue
            }

            let existing = programSocket[connection.processName] ?? (rx: 0, tx: 0)
            programSocket[connection.processName] = (rx: existing.rx &+ rxDelta, tx: existing.tx &+ txDelta)

            if let host = connection.remoteHost {
                let hostExisting = result.hostDeltas[host] ?? (rx: 0, tx: 0)
                result.hostDeltas[host] = (rx: hostExisting.rx &+ rxDelta, tx: hostExisting.tx &+ txDelta)
                if isPrivateHost(host) {
                    result.privateHosts.insert(host)
                }
            }

            // Unconnected UDP sockets (mDNS, SSDP, Plex discovery, …) have no
            // remote endpoint in the socket table — record them under "*" so
            // service/app detail tables still list them. Hosts stay real-only.
            result.connectionDeltas.append(ConnectionDelta(
                id: connection.id,
                host: connection.remoteHost ?? "*",
                localAddress: connection.localHost ?? "*",
                localPort: connection.localPort,
                remotePort: connection.remotePort,
                protocolName: connection.protocolName,
                serviceKey: serviceKey(localPort: connection.localPort, remotePort: connection.remotePort),
                processName: connection.processName,
                rx: rxDelta,
                tx: txDelta
            ))

            if let service = serviceKey(localPort: connection.localPort, remotePort: connection.remotePort) {
                let serviceExisting = result.serviceDeltas[service] ?? (rx: 0, tx: 0)
                result.serviceDeltas[service] = (rx: serviceExisting.rx &+ rxDelta, tx: serviceExisting.tx &+ txDelta)
            }
        }

        for name in Set(programSocket.keys).union(programNetsrc.keys) {
            let socket = programSocket[name] ?? (rx: 0, tx: 0)
            let netsrc = programNetsrc[name] ?? (rx: 0, tx: 0)
            result.programDeltas[name] = (netsrc.rx &+ netsrc.tx) > (socket.rx &+ socket.tx) ? netsrc : socket
        }

        return result
    }

    // MARK: - Endpoint helpers

    /// netstat prints endpoints as `address.port` (port after the LAST dot,
    /// which also works for IPv6). `*` means unbound on either side.
    private static func endpoint(_ token: Substring) -> (host: String?, port: Int?) {
        guard let lastDot = token.lastIndex(of: ".") else { return (nil, nil) }
        var host = String(token[..<lastDot])
        let port = Int(token[token.index(after: lastDot)...])
        if host == "*" || host.isEmpty { return (nil, port) }
        if let percent = host.firstIndex(of: "%") {
            host = String(host[..<percent])
        }
        return (host, port)
    }

    private static func isLoopback(_ host: String?) -> Bool {
        guard let host else { return false }
        return host.hasPrefix("127.") || host == "::1"
    }

    static func isPrivateHost(_ host: String, classifier: LocalNetworkClassifier = .shared) -> Bool {
        classifier.isLocalAddress(host)
    }

    // MARK: - Services

    /// Stable aggregation key: a well-known service name, or "#port" for
    /// unrecognized ports (localized to "Port N" at display time).
    private static func serviceKey(localPort: Int?, remotePort: Int?) -> String? {
        if let remotePort, let name = wellKnownPorts[remotePort] { return name }
        if let localPort, let name = wellKnownPorts[localPort] { return name }
        let candidates = [remotePort, localPort].compactMap { $0 }.filter { $0 > 0 }
        guard let port = candidates.min() else { return nil }
        // Ephemeral-to-ephemeral flows (games, P2P, WebRTC) would otherwise
        // flood the column with one-off "Port N" rows — bucket them together.
        if port >= 32768 { return "#other" }
        return "#\(port)"
    }

    static func serviceDisplayName(for key: String) -> String {
        if key == "#other" { return L10n.text("Other") }
        if key.hasPrefix("#"), let port = Int(key.dropFirst()) {
            // Not formatted as a number, which would make it "4,070".
            return L10n.text("Port %d").replacingOccurrences(of: "%d", with: String(port))
        }
        return key
    }

    private static let wellKnownPorts: [Int: String] = [
        20: "ftp-data", 21: "ftp", 22: "ssh", 23: "telnet", 25: "smtp",
        53: "domain", 67: "dhcp", 68: "dhcp", 80: "http", 88: "kerberos",
        110: "pop3", 123: "ntp", 137: "netbios-ns", 138: "netbios-dgm", 139: "netbios-ssn",
        143: "imap", 161: "snmp", 194: "irc", 389: "ldap", 443: "https",
        445: "smb", 465: "smtps", 500: "isakmp", 514: "syslog", 546: "dhcpv6", 547: "dhcpv6",
        548: "afp", 587: "submission", 636: "ldaps", 853: "dns-over-tls", 873: "rsync",
        993: "imaps", 995: "pop3s", 1194: "openvpn", 1701: "l2tp", 1723: "pptp",
        1900: "ssdp", 3283: "net-assistant", 3389: "rdp", 3478: "stun", 3689: "daap",
        4500: "ipsec-nat-t", 5060: "sip", 5222: "xmpp-client", 5223: "apns",
        5228: "google-play", 5353: "zeroconf", 5900: "vnc", 7000: "airplay",
        8080: "http-alt", 8443: "https-alt", 51820: "wireguard", 62078: "iphone-sync"
    ]

    // MARK: - Country lookup

    /// ISO country code for a public IP via https://api.country.is/<ip>.
    /// Keyless and rate-limit friendly at our volume (≤12 hosts, once per
    /// session each). Returns nil on any failure — cached by the caller so a
    /// dead endpoint costs one request per host, not one per sample.
    static func countryCode(for ip: String) async -> String? {
        guard let url = URL(string: "https://api.country.is/\(ip)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        struct CountryResponse: Decodable { let country: String? }
        guard let code = (try? JSONDecoder().decode(CountryResponse.self, from: data))?.country,
              code.count == 2 else { return nil }
        return code.uppercased()
    }

    // MARK: - Reverse DNS

    /// Blocking reverse lookup — must run on a background queue. Returns nil
    /// when the address has no PTR record (NI_NAMEREQD).
    static func reverseLookup(_ ip: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var result: Int32 = -1

        if ip.contains(":") {
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6)
            guard inet_pton(AF_INET6, ip, &addr.sin6_addr) == 1 else { return nil }
            result = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    getnameinfo(sa, socklen_t(MemoryLayout<sockaddr_in6>.size),
                                &buffer, socklen_t(buffer.count), nil, 0, NI_NAMEREQD)
                }
            }
        } else {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return nil }
            result = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    getnameinfo(sa, socklen_t(MemoryLayout<sockaddr_in>.size),
                                &buffer, socklen_t(buffer.count), nil, 0, NI_NAMEREQD)
                }
            }
        }

        guard result == 0 else { return nil }
        var name = String(cString: buffer)
        if name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty, name != ip else { return nil }
        return simplifiedDomain(name)
    }

    /// "ber01s21-in-f14.1e100.net" → "1e100.net"; keeps ".local" names intact.
    static func simplifiedDomain(_ hostname: String) -> String {
        let labels = hostname.split(separator: ".")
        guard labels.count > 2, labels.last != "local" else { return hostname }
        let secondLevelDomains: Set<Substring> = ["co", "com", "net", "org", "ac", "gov", "edu"]
        let keep = (labels.count > 3 && secondLevelDomains.contains(labels[labels.count - 2])) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    /// `-l` prints full IPv6 addresses instead of truncating them to 16 chars.
    static let netstatArguments = ["-n", "-b", "-v", "-l"]

    private static func runNetstat() -> String {
        ProcessRunner.run("/usr/sbin/netstat", netstatArguments).stdoutText
    }
}
