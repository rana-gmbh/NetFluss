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

import CoreWLAN
import NetworkExtension
import AppKit
import Foundation
import PrivilegedExecution
import Security
import SystemConfiguration

@MainActor
final class NetworkMonitor: NSObject, ObservableObject {
    @Published var adapters: [AdapterStatus] = []
    @Published var totals = RateTotals(rxRateBps: 0, txRateBps: 0)
    @Published var topApps: [AppTraffic] = []
    @Published var reconnectingAdapters: Set<String> = []
    @Published var adapterGraceDeadlines: [String: Date] = [:]
    @Published var internalIP: String = "—"
    @Published var gatewayIP: String = "—"
    @Published var externalIP: String = "—"
    @Published var externalIPCountryCode: String = ""
    /// Health and medium of the interface carrying the default route. Only
    /// maintained while the menu bar link indicator or the DNS rules need it.
    @Published var linkStatus: LinkStatus = .offline
    /// Whether any VPN (built-in or from another app) is up. Only maintained
    /// while a menu bar VPN indicator or country flag is enabled.
    @Published var vpnActive = false
    /// BSD names of the tunnels carrying a VPN right now. Maintained while the
    /// popover or a menu bar VPN indicator needs it.
    @Published var vpnTunnels: Set<String> = []
    @Published var recentAppNames: [String] = []
    @Published var currentDNSServers: [String] = []
    @Published var activeDNSPresetID: String? = nil
    @Published var dnsChanging = false
    @Published var dnsError: String?
    /// What the automatic, SSID-based DNS switcher is doing, so the UI can
    /// explain a resolver it changed without being asked.
    @Published var dnsAutoSwitchState: DNSAutoSwitchState = .off
    /// NetFluss's system encrypted-DNS (DoH/DoT) configuration.
    @Published var encryptedDNSStatus: EncryptedDNSStatus = .unknown
    @Published var fritzBox: FritzBoxBandwidth?
    @Published var fritzBoxMaxDown: UInt64 = 0
    @Published var fritzBoxMaxUp: UInt64 = 0
    @Published var fritzBoxError: String?
    @Published var unifi: UniFiBandwidth?
    @Published var unifiError: String?
    @Published var openWRT: OpenWRTBandwidth?
    @Published var openWRTError: String?
    @Published var opnsense: OPNsenseBandwidth?
    @Published var opnsenseError: String?

    private var timer: DispatchSourceTimer?
    private let refreshQueue = DispatchQueue(label: "com.local.netfluss.refresh", qos: .utility)
    private var fritzBoxInFlight = false
    private var fritzBoxLinkFetched = false
    private var fritzBoxFailureCount = 0
    private var unifiInFlight = false
    private var openWRTInFlight = false
    private var openWRTLastSample: OpenWRTSample?
    private var openWRTLastSampleHost: String?
    private var opnsenseInFlight = false
    private var opnsenseLastSample: OPNsenseSample?
    private var opnsenseLastSampleHost: String?
    private var lastSample: [String: InterfaceSample] = [:]
    private var lastUpdate: Date?
    private var currentInterval: Double?
    private var requestedInterval: Double = 1
    private var displaysAsleep = false
    private var primaryInterface: String?
    private var lastExternalIPUpdate: Date?
    private var externalIPInFlight = false
    private var lastExternalIPv6Setting: Bool?
    private var lastNetworkFingerprint: String?
    private var processSnapshot: [String: ProcessConnectionSnapshot] = [:]
    private var processSnapshotTime: Date?
    private var processSampleInFlight = false
    private var adapterLastActiveTime: [String: Date] = [:]
    private var topAppLastActiveTime: [String: (lastSeen: Date, rxRate: Double, txRate: Double)] = [:]
    private var allAppLastSeen: [String: Date] = [:]
    // Per-flow kernel counters at ~0% CPU: the rx fallback's inbound rate
    // (issues #31/#45), Top Apps, app statistics and the Network Slice.
    private let netStatClient = NetworkStatisticsClient()
    private var localSubnetMonitor: LocalNetworkSubnetMonitor?
    private var lastExcludeLocalNetworkTraffic = false
    var flowStatistics: NetworkStatisticsClient { netStatClient }
    let diagnostics = NetworkDiagnostics()

    // Rx fallback for the macOS 26.5 ifi_ibytes-frozen bug. `rxDetector` flags
    // adapters whose kernel rx counter froze, and clears them again once the
    // counter moves. While any adapter is flagged, its rx rate comes from
    // per-flow counters instead: the kernel-statistics client, or `netstat`
    // diffs if that client is unavailable. Never `nettop`: it costs >100% CPU
    // on macOS 27 however it is invoked.
    private enum FallbackSource: String {
        case off
        case kernelStatistics = "kernel statistics"
        case netstat
    }
    private var rxDetector = RxFallbackDetector()
    private var kernelRxBroken: Set<String> { rxDetector.broken }
    private var fallbackSource: FallbackSource = .off
    private var fallbackTotalRxRate: Double = 0
    // Per-interface (BSD name) inbound rate from the kernel-stats client, used
    // to attribute the fallback rx to the correct adapter (issue #45). Empty
    // when netstat is the source (total only).
    private var fallbackRxByInterface: [String: Double] = [:]
    private var fallbackLastSampleAt: Date?
    // Park the netstat fallback when the popover is closed and there's no real
    // traffic. The grace counter is refreshed by any tick whose tx rate exceeds
    // the threshold and decremented otherwise, so a burst keeps sampling alive
    // for the full grace window while a sustained idle period pauses it.
    private var fallbackActivityCounter: Int = 0
    private static let fallbackIdleThresholdBps: Double = 65_536     // 64 KB/s tx (filters background chatter)
    private static let fallbackActivityGraceTicks: Int = 20          // ~20 s grace after the last active tick
    // Monotonic synthetic rxBytes counter per broken adapter — keeps
    // StatisticsManager's byte diffs sensible even though the kernel counter
    // is frozen. Seeded with the reported value when the adapter is flagged and
    // advanced by the substituted rate each tick.
    private var syntheticRxBytes: [String: UInt64] = [:]
    // Added (wrapping) to the kernel counter of an adapter that recovered, so
    // its reported rxBytes continues from the synthetic value instead of
    // jumping and booking a phantom spike (or gap) in the statistics.
    private var rxContinuityOffset: [String: UInt64] = [:]
    private var lastFallbackTickAt: Date?
    // The netstat source samples every 2 s, the kernel-stats client every 1 s.
    private static let fallbackFreshness: TimeInterval = 4.5
    private var refreshInFlight = false
    private var detailMonitoringEnabled = false
    private var forceDetailRefresh = false
    private var detailMonitoringGeneration: UInt64 = 0
    private var lastInterfaceInfoRefresh: Date?
    private var lastWiFiDetailsRefresh: Date?
    private var lastProcessSample: Date?
    private var lastAddressDetailsRefresh: Date?
    private var lastDNSRefresh: Date?
    private var lastRouterRefresh: Date?

    // Cached interface info (type/displayName) — rarely changes
    private var cachedInterfaceInfo: [String: InterfaceSampler.InterfaceInfo] = [:]
    // Cached Wi-Fi info
    private var _cachedWifiInfo: [String: InterfaceSampler.WifiInfo] = [:]
    private let wifiClient = CWWiFiClient.shared()

    private static let interfaceInfoRefreshInterval: TimeInterval = 30
    private static let wifiDetailsRefreshInterval: TimeInterval = 15
    /// `netstat` diffs feed Top Apps and the netstat fallback. Each call takes
    /// ~30 ms; a 2 s window also smooths the per-socket counters.
    private static let processSampleInterval: TimeInterval = 2
    private static let addressDetailsRefreshInterval: TimeInterval = 15
    private static let dnsRefreshInterval: TimeInterval = 5
    /// Nobody reads the rates while the displays sleep, and the byte counters are
    /// cumulative, so statistics lose nothing to a slower tick.
    private static let asleepInterval: Double = 5
    private static let routerRefreshInterval: TimeInterval = 5
    private static let externalIPRefreshInterval: TimeInterval = 300

    // Per-router failure backoff: an unreachable/misconfigured router was retried
    // every 5s forever (a full TLS attempt each time, worse with a pinned window).
    // Back off 10→20→40→60s on repeated failure, reset on success.
    private var routerNextPoll: [String: Date] = [:]
    private var routerFailCount: [String: Int] = [:]

    private func routerPollDue(_ key: String, at now: Date) -> Bool {
        (routerNextPoll[key] ?? .distantPast) <= now
    }

    private func noteRouterOutcome(_ key: String, success: Bool, at now: Date = Date()) {
        if success {
            routerFailCount[key] = 0
            routerNextPoll[key] = nil
        } else {
            let n = (routerFailCount[key] ?? 0) + 1
            routerFailCount[key] = n
            let delay = min(60.0, Self.routerRefreshInterval * pow(2.0, Double(n)))
            routerNextPoll[key] = now.addingTimeInterval(delay)
        }
    }
    private static let fritzBoxFailureThreshold = 3

    private struct RefreshResult {
        let adapters: [AdapterStatus]
        let totals: RateTotals
        let samplesByName: [String: InterfaceSample]
        let interfaceInfo: [String: InterfaceSampler.InterfaceInfo]?
        let wifiInfo: [String: InterfaceSampler.WifiInfo]?
        let vpnSnapshot: VPNDetector.Snapshot?
        let addresses: AddressSample?
    }

    private struct AddressSample: Sendable {
        let primaryInterface: String?
        let internalIP: String
        let gatewayIP: String
    }

    /// Only ever touched from `refreshQueue`.
    private nonisolated(unsafe) static let refreshStore = SCDynamicStoreCreate(nil, "NetFluss" as CFString, nil, nil)

    private static var menuBarVPNIndicatorEnabled: Bool {
        (UserDefaults.standard.string(forKey: "menuBarVPNIndicator") ?? "off") != "off"
    }

    private static var menuBarCountryFlagEnabled: Bool {
        UserDefaults.standard.bool(forKey: "menuBarShowCountryFlag")
    }

    private static var menuBarLinkIndicatorEnabled: Bool {
        UserDefaults.standard.bool(forKey: "menuBarLinkIndicator")
    }

    private static var excludeLocalNetworkTrafficEnabled: Bool {
        UserDefaults.standard.bool(forKey: "excludeLocalNetworkTraffic")
    }

    private lazy var linkHealthTracker: LinkHealthTracker = {
        let tracker = LinkHealthTracker()
        tracker.onChange = { [weak self] status in
            self?.setIfChanged(\.linkStatus, to: status)
        }
        return tracker
    }()

    override init() {
        super.init()
        wifiClient.delegate = self
        netStatClient.onAppSample = { [weak self] apps, at in
            guard let self, self.topAppsVisible, !self.topAppsUseNetstat else { return }
            self.applyTopAppsSample(apps, sampledAt: at)
        }
        netStatClient.onSample = { [weak self] total, byInterface, at in
            guard let self, self.fallbackSource == .kernelStatistics else { return }
            self.fallbackTotalRxRate = total
            self.fallbackRxByInterface = byInterface
            self.fallbackLastSampleAt = at
        }
        let initialClassifier = LocalNetworkClassifier.refreshShared()
        netStatClient.setLocalNetworkClassifier(initialClassifier)
        let excludeLocal = Self.excludeLocalNetworkTrafficEnabled
        lastExcludeLocalNetworkTraffic = excludeLocal
        netStatClient.setExcludeLocalNetwork(excludeLocal)
        let client = netStatClient
        let subnetMonitor = LocalNetworkSubnetMonitor { updated in
            client.setLocalNetworkClassifier(updated)
        }
        subnetMonitor.start()
        localSubnetMonitor = subnetMonitor
        startListeningForWiFiEvents()
        encryptedDNS.onChange = { [weak self] in
            guard let self else { return }
            self.setIfChanged(\.encryptedDNSStatus, to: self.encryptedDNS.status)
            self.setIfChanged(\.activeDNSPresetID, to: self.matchPreset(servers: self.currentDNSServers))
        }
        encryptedDNS.start()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(
            self,
            selector: #selector(handleDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    deinit {
        timer?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Sleep / wake

    /// Re-baselines counters on wake so the first tick doesn't diff them
    /// across the whole sleep.
    @objc private func handleDidWake() {
        lastSample = [:]
        lastUpdate = nil
        processSnapshot = [:]
        processSnapshotTime = nil
        // Drop the pre-sleep fallback rate so it isn't served as fresh while
        // the source warms up again.
        fallbackTotalRxRate = 0
        fallbackRxByInterface = [:]
        fallbackLastSampleAt = nil
        // Kernel counters can jump on wake, which must not read as movement
        // or as staleness.
        rxDetector.resetClocks()
        // Keep a flagged fallback alive through its grace window so it isn't
        // parked before any post-wake traffic is seen.
        if !kernelRxBroken.isEmpty {
            fallbackActivityCounter = Self.fallbackActivityGraceTicks
        }
        netStatClient.setLocalNetworkClassifier(LocalNetworkClassifier.refreshShared())
        updateFallbackSource()
    }

    func applyPreferences() {
        let excludeLocal = Self.excludeLocalNetworkTrafficEnabled
        if excludeLocal != lastExcludeLocalNetworkTraffic {
            lastExcludeLocalNetworkTraffic = excludeLocal
            netStatClient.setExcludeLocalNetwork(excludeLocal)
        }
    }

    func start(interval: Double) {
        requestedInterval = interval
        let wanted = displaysAsleep ? max(interval, Self.asleepInterval) : interval
        let clamped = max(0.2, min(wanted, 10.0))
        if currentInterval == clamped, timer != nil { return }
        currentInterval = clamped

        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        let leeway = DispatchTimeInterval.milliseconds(max(50, Int(clamped * 100)))
        timer.schedule(deadline: .now(), repeating: clamped, leeway: leeway)
        timer.setEventHandler { [weak self] in
            self?.refresh()
        }
        timer.resume()
        self.timer = timer
    }

    func setDisplaysAsleep(_ asleep: Bool) {
        guard displaysAsleep != asleep else { return }
        displaysAsleep = asleep
        start(interval: requestedInterval)
    }

    func setDetailMonitoringEnabled(_ enabled: Bool) {
        guard detailMonitoringEnabled != enabled else { return }
        detailMonitoringEnabled = enabled
        detailMonitoringGeneration &+= 1

        if enabled {
            forceDetailRefresh = true
            // Poll routers immediately on open, regardless of any prior backoff.
            routerNextPoll.removeAll()
            routerFailCount.removeAll()
            refresh()
        } else {
            forceDetailRefresh = false
            updateFallbackSource()
            // The process snapshot stays: the netstat fallback may still diff
            // against it. A stale one is treated as a baseline.
            topAppLastActiveTime.removeAll()
            if !topApps.isEmpty {
                topApps = []
            }
        }
    }

    private func refresh() {
        guard !refreshInFlight else { return }
        refreshInFlight = true
        updateFallbackSource()

        let now = Date()
        let forcedDetailRefresh = forceDetailRefresh
        let refreshInterfaceInfo = cachedInterfaceInfo.isEmpty || shouldRefresh(lastInterfaceInfoRefresh, at: now, interval: Self.interfaceInfoRefreshInterval)
        // The SSID is not just popover decoration any more: the link indicator
        // names the network and the DNS rules match on it, and both have to work
        // with the popover closed — which is most of the time.
        let wifiInfoNeededInBackground = Self.menuBarLinkIndicatorEnabled || Self.dnsAutoSwitchEnabled
        let refreshWifiInfo = (detailMonitoringEnabled || wifiInfoNeededInBackground) && (
            forcedDetailRefresh ||
            _cachedWifiInfo.isEmpty ||
            shouldRefresh(lastWiFiDetailsRefresh, at: now, interval: Self.wifiDetailsRefreshInterval)
        )
        let shouldSampleProcesses = ((topAppsVisible && topAppsUseNetstat) || netstatFallbackActive) &&
            (forcedDetailRefresh || shouldRefresh(lastProcessSample, at: now, interval: Self.processSampleInterval))
        let shouldRefreshAddressDetails = detailMonitoringEnabled &&
            (forcedDetailRefresh || shouldRefresh(lastAddressDetailsRefresh, at: now, interval: Self.addressDetailsRefreshInterval))
        let shouldRefreshRouters = detailMonitoringEnabled &&
            (forcedDetailRefresh || shouldRefresh(lastRouterRefresh, at: now, interval: Self.routerRefreshInterval))
        let previousSamples = lastSample
        let previousUpdate = lastUpdate
        let cachedInterfaceInfo = self.cachedInterfaceInfo
        let cachedWifiInfo = self._cachedWifiInfo
        let detectVPN = detailMonitoringEnabled || Self.menuBarVPNIndicatorEnabled || Self.menuBarCountryFlagEnabled
        let sampleAddresses = detailMonitoringEnabled || wifiInfoNeededInBackground || !kernelRxBroken.isEmpty
        forceDetailRefresh = false

        refreshQueue.async { [weak self] in
            let result = Self.computeRefreshResult(
                now: now,
                previousSamples: previousSamples,
                previousUpdate: previousUpdate,
                cachedInterfaceInfo: cachedInterfaceInfo,
                cachedWifiInfo: cachedWifiInfo,
                refreshInterfaceInfo: refreshInterfaceInfo,
                refreshWifiInfo: refreshWifiInfo,
                detectVPN: detectVPN,
                sampleAddresses: sampleAddresses
            )

            DispatchQueue.main.async { [weak self] in
                self?.applyRefresh(
                    result: result,
                    now: now,
                    shouldSampleProcesses: shouldSampleProcesses,
                    forcedDetailRefresh: forcedDetailRefresh,
                    shouldRefreshAddressDetails: shouldRefreshAddressDetails,
                    shouldRefreshRouters: shouldRefreshRouters
                )
            }
        }
    }

    private nonisolated static func computeRefreshResult(
        now: Date,
        previousSamples: [String: InterfaceSample],
        previousUpdate: Date?,
        cachedInterfaceInfo: [String: InterfaceSampler.InterfaceInfo],
        cachedWifiInfo: [String: InterfaceSampler.WifiInfo],
        refreshInterfaceInfo: Bool,
        refreshWifiInfo: Bool,
        detectVPN: Bool,
        sampleAddresses: Bool
    ) -> RefreshResult {
        let samples = InterfaceSampler.fetchSamples()
        let infoMap = refreshInterfaceInfo ? InterfaceSampler.interfaceInfo() : cachedInterfaceInfo
        let wifiInfoMap = refreshWifiInfo ? InterfaceSampler.wifiInfo() : cachedWifiInfo

        var updatedAdapters: [AdapterStatus] = []
        var totalRxRate: Double = 0
        var totalTxRate: Double = 0
        let deltaTime = now.timeIntervalSince(previousUpdate ?? now)

        for sample in samples {
            let previous = previousSamples[sample.name]
            let rxRate = InterfaceSampler.rate(current: sample.rxBytes, previous: previous?.rxBytes, deltaTime: deltaTime)
            let txRate = InterfaceSampler.rate(current: sample.txBytes, previous: previous?.txBytes, deltaTime: deltaTime)

            let info = infoMap[sample.name]
            let type = info?.type ?? .other
            let displayName = info?.displayName ?? sample.name
            let isTunnelInterface = AdapterClassifier.isTunnelInterface(named: sample.name)
            let wifiInfo = wifiInfoMap[sample.name]
            let isUp = (sample.flags & UInt32(IFF_UP)) != 0
            let linkSpeed = type == .ethernet ? sample.baudrate : nil

            let adapter = AdapterStatus(
                id: sample.name,
                displayName: displayName,
                type: type,
                isTunnelInterface: isTunnelInterface,
                isUp: isUp,
                linkSpeedBps: linkSpeed,
                wifiMode: wifiInfo?.mode,
                wifiTxRateMbps: wifiInfo?.txRate,
                wifiSSID: wifiInfo?.ssid,
                wifiDetail: wifiInfo?.detail,
                rxBytes: sample.rxBytes,
                txBytes: sample.txBytes,
                rxRateBps: rxRate,
                txRateBps: txRate
            )
            updatedAdapters.append(adapter)
            // Loopback / AirDrop / link-local interfaces never carry real internet
            // traffic — keep them in the adapter list but never in totals (#54).
            if !AdapterClassifier.isNonInternetInterface(named: sample.name) {
                totalRxRate += rxRate
                totalTxRate += txRate
            }
        }

        updatedAdapters.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        var addresses: AddressSample?
        if sampleAddresses {
            let primary = primaryInterfaceName(store: refreshStore)
            let carrier = LinkHealthTracker.physicalCarrier(primaryInterface: primary, adapters: updatedAdapters)
            addresses = AddressSample(
                primaryInterface: primary,
                internalIP: InterfaceSampler.primaryInternalIP(preferring: carrier?.id),
                gatewayIP: InterfaceSampler.defaultGatewayIP(store: refreshStore)
            )
        }

        return RefreshResult(
            adapters: updatedAdapters,
            totals: RateTotals(rxRateBps: totalRxRate, txRateBps: totalTxRate),
            samplesByName: Dictionary(samples.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first }),
            interfaceInfo: refreshInterfaceInfo ? infoMap : nil,
            wifiInfo: refreshWifiInfo ? wifiInfoMap : nil,
            vpnSnapshot: detectVPN ? VPNDetector.snapshot() : nil,
            addresses: addresses
        )
    }

    private func applyRefresh(
        result: RefreshResult,
        now: Date,
        shouldSampleProcesses: Bool,
        forcedDetailRefresh: Bool,
        shouldRefreshAddressDetails: Bool,
        shouldRefreshRouters: Bool
    ) {
        if let infoMap = result.interfaceInfo {
            cachedInterfaceInfo = infoMap
            lastInterfaceInfoRefresh = now
        }
        if let wifiInfoMap = result.wifiInfo {
            _cachedWifiInfo = wifiInfoMap
            lastWiFiDetailsRefresh = now
        }
        if let addresses = result.addresses {
            primaryInterface = addresses.primaryInterface
            setIfChanged(\.internalIP, to: addresses.internalIP)
            setIfChanged(\.gatewayIP, to: addresses.gatewayIP)
        }

        let (adjustedAdapters, adjustedTotals) = applyRxFallbackIfNeeded(
            adapters: result.adapters,
            totals: result.totals,
            now: now
        )

        setIfChanged(\.adapters, to: adjustedAdapters)
        setIfChanged(\.totals, to: adjustedTotals)
        lastSample = result.samplesByName
        lastUpdate = now

        diagnostics.record(adapters: adjustedAdapters, at: now)

        updateFallbackActivity(totals: adjustedTotals)

        let updatedAdapters = adjustedAdapters

        // Adapter grace period tracking
        let graceEnabled = UserDefaults.standard.bool(forKey: "adapterGracePeriodEnabled")
        let graceSeconds = UserDefaults.standard.double(forKey: "adapterGracePeriodSeconds")
        let currentAdapterIDs = Set(updatedAdapters.map(\.id))

        for adapter in updatedAdapters {
            let hasBandwidth = adapter.rxRateBps > 0 || adapter.txRateBps > 0
            if hasBandwidth {
                adapterLastActiveTime[adapter.id] = now
            } else if adapterLastActiveTime[adapter.id] == nil {
                // First time seeing this adapter — give it an initial grace window
                // so it doesn't vanish immediately on app start.
                adapterLastActiveTime[adapter.id] = now
            }
        }

        if graceEnabled {
            var deadlines: [String: Date] = [:]
            for adapter in updatedAdapters {
                let hasBandwidth = adapter.rxRateBps > 0 || adapter.txRateBps > 0
                if !hasBandwidth, let lastActive = adapterLastActiveTime[adapter.id] {
                    let deadline = lastActive.addingTimeInterval(graceSeconds)
                    if now < deadline {
                        deadlines[adapter.id] = deadline
                    }
                }
            }
            setIfChanged(\.adapterGraceDeadlines, to: deadlines)
        } else {
            if !adapterGraceDeadlines.isEmpty { adapterGraceDeadlines = [:] }
        }

        // Clean up tracking for adapters no longer returned by getifaddrs
        adapterLastActiveTime = adapterLastActiveTime.filter { currentAdapterIDs.contains($0.key) }

        if shouldSampleProcesses {
            lastProcessSample = now
            sampleProcessTraffic()
        }

        applyVPNSnapshot(result.vpnSnapshot)
        updateLinkHealth()
        refreshDNSForBackgroundConsumers(at: now)
        evaluateDNSRules()

        // Detail sections do not need background refresh while the popover is closed.
        if shouldRefreshAddressDetails {
            lastAddressDetailsRefresh = now
            updateIPsIfNeeded(force: forcedDetailRefresh)
        } else if Self.menuBarCountryFlagEnabled {
            // The menu bar flag stays visible with the popover closed, so keep
            // the public IP's country current on the slow external-IP cadence.
            updateExternalIPIfNeeded(force: false)
        }
        if shouldRefreshRouters {
            lastRouterRefresh = now
            if routerPollDue("fritz", at: now) { updateFritzBox() }
            if routerPollDue("unifi", at: now) { updateUniFi() }
            if routerPollDue("openwrt", at: now) { updateOpenWRT() }
            if routerPollDue("opnsense", at: now) { updateOPNsense() }
        }

        let needsImmediateFollowUp = detailMonitoringEnabled && forceDetailRefresh
        refreshInFlight = false
        if needsImmediateFollowUp {
            refresh()
        }
    }

    private func setIfChanged<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<NetworkMonitor, Value>,
        to newValue: Value
    ) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
        }
    }

    private func shouldRefresh(_ lastRefresh: Date?, at now: Date, interval: TimeInterval) -> Bool {
        guard let lastRefresh else { return true }
        return now.timeIntervalSince(lastRefresh) >= interval
    }

    // MARK: - Rx fallback (macOS 26.5 ifi_ibytes-frozen workaround)

    /// Flags adapters whose kernel `ifi_ibytes` counter is stuck (issue #31) and
    /// clears them once it moves again, then substitutes the per-flow inbound
    /// rate for the flagged adapters.
    private func applyRxFallbackIfNeeded(
        adapters: [AdapterStatus],
        totals: RateTotals,
        now: Date
    ) -> (adapters: [AdapterStatus], totals: RateTotals) {
        let forceFallback = UserDefaults.standard.bool(forKey: "NetfluseForceRxFallback")
        var stateChanged = false

        for adapter in adapters {
            guard adapter.type == .wifi || adapter.type == .ethernet else { continue }
            guard adapter.isUp else { continue }
            switch rxDetector.observe(
                id: adapter.id,
                rxBytes: adapter.rxBytes,
                txBytes: adapter.txBytes,
                at: now,
                force: forceFallback
            ) {
            case .latched(let id):
                // Continue from what was reported so far, not the raw counter.
                syntheticRxBytes[id] = reportedRxBytes(adapter)
                rxContinuityOffset[id] = nil
                diagnostics.noteEvent("Rx counter of \(id) frozen: fallback on", at: now)
                stateChanged = true
            case .recovered(let id):
                let synthetic = syntheticRxBytes.removeValue(forKey: id) ?? adapter.rxBytes
                rxContinuityOffset[id] = synthetic &- adapter.rxBytes
                diagnostics.noteEvent("Rx counter of \(id) moving again: fallback off", at: now)
                stateChanged = true
            case nil:
                break
            }
        }

        if stateChanged {
            // Seed the grace window so the first tick after detection doesn't
            // park the netstat source straight away.
            fallbackActivityCounter = kernelRxBroken.isEmpty ? 0 : Self.fallbackActivityGraceTicks
            updateFallbackSource()
        }

        guard !kernelRxBroken.isEmpty else {
            lastFallbackTickAt = nil
            guard !rxContinuityOffset.isEmpty else { return (adapters, totals) }
            return (adapters.map { $0.with(rxBytes: reportedRxBytes($0)) }, totals)
        }

        // Pick the substitution target: prefer the default-route adapter; fall
        // back to the first broken adapter we encounter.
        let primaryBSDName = primaryInterface
        let targetID: String? = {
            if let primaryBSDName, kernelRxBroken.contains(primaryBSDName) {
                return primaryBSDName
            }
            return adapters.first { kernelRxBroken.contains($0.id) }?.id
        }()

        // Substitute only when the inbound source is fresh (both sources need
        // one sample as a baseline first).
        let sourceFresh: Bool = {
            guard let at = fallbackLastSampleAt else { return false }
            return now.timeIntervalSince(at) <= Self.fallbackFreshness
        }()
        let totalInbound = sourceFresh ? fallbackTotalRxRate : 0
        let elapsed = now.timeIntervalSince(lastFallbackTickAt ?? now)
        lastFallbackTickAt = now

        // Assign each broken adapter a substituted rx rate such that the broken
        // rates plus the (real) non-broken rates sum to the system-wide inbound
        // total — so the same bytes are never counted twice (issue #45). When
        // the kernel-stats per-interface breakdown is available, each broken
        // adapter gets its own attributed share and the primary target also
        // absorbs any not-yet-attributed remainder. With only a system total
        // (netstat source), the breakdown is empty so the target gets
        // `total − (real rx of everything else)`.
        var assignedRx: [String: Double] = [:]
        if sourceFresh {
            var accounted: Double = 0
            for adapter in adapters {
                // Both sources leave loopback flows out of the total, so lo0's
                // rate must not be subtracted from it either. (AirDrop and
                // other link-local flows are in the total, so they stay.)
                if adapter.id.hasPrefix("lo") { continue }
                if !kernelRxBroken.contains(adapter.id) {
                    accounted += adapter.rxRateBps
                } else if adapter.id != targetID {
                    let share = max(0, fallbackRxByInterface[adapter.id] ?? 0)
                    assignedRx[adapter.id] = share
                    accounted += share
                }
            }
            if let targetID {
                assignedRx[targetID] = max(0, totalInbound - accounted)
            }
        }

        var adjusted = adapters
        var newTotalRx: Double = 0
        var newTotalTx: Double = 0
        for index in adjusted.indices {
            let adapter = adjusted[index]
            let countsInTotals = !AdapterClassifier.isNonInternetInterface(named: adapter.id)
            if countsInTotals { newTotalTx += adapter.txRateBps }

            guard kernelRxBroken.contains(adapter.id) else {
                if countsInTotals { newTotalRx += adapter.rxRateBps }
                if rxContinuityOffset[adapter.id] != nil {
                    adjusted[index] = adapter.with(rxBytes: reportedRxBytes(adapter))
                }
                continue
            }

            // Broken adapter: serve the attributed rate and advance a synthetic
            // byte counter by that adapter's own rate so its rxBytes never goes
            // backward relative to the frozen kernel value.
            let rate = assignedRx[adapter.id] ?? 0
            if elapsed > 0, rate > 0 {
                syntheticRxBytes[adapter.id, default: adapter.rxBytes] &+= UInt64((rate * elapsed).rounded())
            }
            let synthetic = syntheticRxBytes[adapter.id] ?? adapter.rxBytes
            adjusted[index] = adapter.with(rxRateBps: rate, rxBytes: synthetic)
            if countsInTotals { newTotalRx += rate }
        }
        return (adjusted, RateTotals(rxRateBps: newTotalRx, txRateBps: newTotalTx))
    }

    private func reportedRxBytes(_ adapter: AdapterStatus) -> UInt64 {
        adapter.rxBytes &+ (rxContinuityOffset[adapter.id] ?? 0)
    }

    /// Drives the grace counter that parks the netstat fallback source on an
    /// idle Mac and wakes it on the first tick of real traffic.
    private func updateFallbackActivity(totals: RateTotals) {
        guard !kernelRxBroken.isEmpty else {
            if fallbackActivityCounter != 0 { fallbackActivityCounter = 0 }
            return
        }
        if totals.txRateBps >= Self.fallbackIdleThresholdBps {
            fallbackActivityCounter = Self.fallbackActivityGraceTicks
        } else if fallbackActivityCounter > 0 {
            fallbackActivityCounter -= 1
        }
    }

    /// IPv4 first; an IPv6-only network has no IPv4 global entity at all.
    private nonisolated static func primaryInterfaceName(store: SCDynamicStore?) -> String? {
        let s = store ?? SCDynamicStoreCreate(nil, "NetFluss" as CFString, nil, nil)
        guard let s else { return nil }
        for entity in [kSCEntNetIPv4, kSCEntNetIPv6] {
            let key = SCDynamicStoreKeyCreateNetworkGlobalEntity(nil, kSCDynamicStoreDomainState, entity)
            if let dict = SCDynamicStoreCopyValue(s, key) as? [String: Any],
               let name = dict[kSCDynamicStorePropNetPrimaryInterface as String] as? String,
               !name.isEmpty {
                return name
            }
        }
        return nil
    }

    // MARK: - Top Apps

    private var topAppsVisible: Bool {
        detailMonitoringEnabled && UserDefaults.standard.bool(forKey: "showTopApps")
    }

    /// Top Apps come from the kernel-statistics client; `netstat` only stands
    /// in when the client can't subscribe or its flow descriptors don't carry
    /// the owning process on this macOS. (On macOS 27.2.1 netstat reports TCP
    /// downloads at twice their size.)
    private var topAppsUseNetstat: Bool {
        netStatClient.subscriptionFailed || netStatClient.processAttributionFailed
    }

    /// The netstat fallback samples while the popover is open or traffic was
    /// seen recently; on an idle Mac there is nothing to measure.
    private var netstatFallbackActive: Bool {
        fallbackSource == .netstat && (detailMonitoringEnabled || fallbackActivityCounter > 0)
    }

    /// Picks the fallback's inbound-rate source and runs the kernel-statistics
    /// client while the fallback or a visible Top Apps list needs it. The client
    /// is preferred; once it reports a failed subscription (its private protocol
    /// changed on some macOS release), `netstat` diffs take over for the rest
    /// of the session. `NetfluseForceNetstatFallback` (debug) keeps the fallback
    /// off the client, to test the netstat path on a Mac where the client works.
    private func updateFallbackSource() {
        let clientUsable = !netStatClient.subscriptionFailed
        let source: FallbackSource
        if kernelRxBroken.isEmpty {
            source = .off
        } else if clientUsable,
                  !UserDefaults.standard.bool(forKey: "NetfluseForceNetstatFallback") {
            source = .kernelStatistics
        } else {
            source = .netstat
        }

        let appsFromClient = topAppsVisible && clientUsable && !netStatClient.processAttributionFailed
        netStatClient.setDemand(.rxFallback, source == .kernelStatistics)
        netStatClient.setDemand(.topApps, appsFromClient)

        if source != fallbackSource {
            fallbackSource = source
            fallbackTotalRxRate = 0
            fallbackRxByInterface = [:]
            fallbackLastSampleAt = nil
            diagnostics.noteEvent("Rx fallback source: \(source.rawValue)", at: Date())
        }
        diagnostics.fallbackSummary = source == .off
            ? "off"
            : "\(kernelRxBroken.sorted().joined(separator: ", ")) via \(source.rawValue)"

        if !topAppsVisible, !topApps.isEmpty {
            topApps = []
        }
    }

    /// Diffs two `netstat -n -b -v` snapshots into per-app rates for Top Apps
    /// and, when it is the fallback source, a system-wide inbound rate.
    ///
    /// `nettop` used to do this and cost >100% CPU on macOS 27 even at its
    /// slowest cadence; one `netstat` call takes ~30 ms. Loopback sockets are
    /// left out: local IPC (game launchers, dev servers) is not network traffic,
    /// and the header totals skip `lo0` too (#54).
    private func sampleProcessTraffic() {
        guard !processSampleInFlight else { return }
        processSampleInFlight = true

        let previousSnapshot = processSnapshot
        let previousTime = processSnapshotTime
        let generation = detailMonitoringGeneration

        Task { [weak self] in
            let snapshot = await ProcessRunner.offloaded {
                ProcessNetworkSampler.sampleConnections().filter { !$0.value.isLoopback }
            }
            let sampleTime = Date()

            guard let self else { return }
            self.processSampleInFlight = false
            self.processSnapshot = snapshot
            self.processSnapshotTime = sampleTime

            // A snapshot older than a few intervals (popover was closed, the
            // fallback was parked) only serves as a baseline.
            guard let previousTime, !previousSnapshot.isEmpty else { return }
            let elapsed = sampleTime.timeIntervalSince(previousTime)
            guard elapsed >= 0.5, elapsed <= Self.processSampleInterval * 3 else { return }

            if self.fallbackSource == .netstat {
                let allActive = ProcessNetworkSampler.rates(
                    from: ProcessNetworkSampler.appDeltas(current: snapshot, previous: previousSnapshot),
                    elapsed: elapsed,
                    limit: Int.max
                )
                self.fallbackTotalRxRate = allActive.reduce(0) { $0 + $1.rxRateBps }
                self.fallbackRxByInterface = [:]
                self.fallbackLastSampleAt = sampleTime
            }
            if self.topAppsVisible, self.topAppsUseNetstat, self.detailMonitoringGeneration == generation {
                let excludeLocal = Self.excludeLocalNetworkTrafficEnabled
                    ? LocalNetworkClassifier.shared
                    : nil
                let topAppsActive = ProcessNetworkSampler.rates(
                    from: ProcessNetworkSampler.appDeltas(
                        current: snapshot,
                        previous: previousSnapshot,
                        excludeLocal: excludeLocal
                    ),
                    elapsed: elapsed,
                    limit: Int.max
                )
                self.applyTopAppsSample(topAppsActive, sampledAt: sampleTime)
            }
        }
    }

    private func applyTopAppsSample(_ allActive: [AppTraffic], sampledAt now: Date) {
        guard detailMonitoringEnabled else { return }

        let hiddenApps = Set(UserDefaults.standard.stringArray(forKey: "hiddenApps") ?? [])

        for app in allActive {
            allAppLastSeen[app.name] = now
        }
        allAppLastSeen = allAppLastSeen.filter { now.timeIntervalSince($0.value) < 60 }
        setIfChanged(\.recentAppNames, to: allAppLastSeen.keys.sorted())

        var apps = Array(allActive.filter { !hiddenApps.contains($0.name) }.prefix(5))

        let topAppsGraceEnabled = UserDefaults.standard.bool(forKey: "topAppsGracePeriodEnabled")
        let topAppsGraceSeconds = UserDefaults.standard.double(forKey: "topAppsGracePeriodSeconds")

        let activeNames = Set(apps.map(\.name))
        for app in apps {
            topAppLastActiveTime[app.name] = (lastSeen: now, rxRate: app.rxRateBps, txRate: app.txRateBps)
        }

        if topAppsGraceEnabled {
            for (name, entry) in topAppLastActiveTime {
                if activeNames.contains(name) { continue }
                if hiddenApps.contains(name) { continue }
                let deadline = entry.lastSeen.addingTimeInterval(topAppsGraceSeconds)
                if now < deadline {
                    apps.append(AppTraffic(id: name, name: name, rxRateBps: 0, txRateBps: 0))
                }
            }
            apps.sort {
                let aTotal = $0.rxRateBps + $0.txRateBps
                let bTotal = $1.rxRateBps + $1.txRateBps
                if aTotal > 0 && bTotal == 0 { return true }
                if aTotal == 0 && bTotal > 0 { return false }
                if aTotal > 0 && bTotal > 0 { return aTotal > bTotal }
                return $0.name < $1.name
            }
            apps = Array(apps.prefix(5))
            topAppLastActiveTime = topAppLastActiveTime.filter {
                now < $0.value.lastSeen.addingTimeInterval(topAppsGraceSeconds)
            }
        } else {
            topAppLastActiveTime.removeAll()
        }

        setIfChanged(\.topApps, to: apps)
    }

    // MARK: - IP Addresses

    /// Force an immediate external-IP (and country) refresh — used right after a
    /// VPN connects/disconnects so the public IP and flag update without waiting
    /// for the slow periodic poll.
    func forceRefreshExternalIP() {
        updateIPsIfNeeded(force: true)
    }

    /// Publishes the VPN state for the menu bar indicator and, when the local
    /// addresses change (VPN up/down, network switch), refreshes the public IP
    /// so the menu bar flag follows without waiting for the 5-minute poll.
    private func applyVPNSnapshot(_ snapshot: VPNDetector.Snapshot?) {
        guard let snapshot else {
            setIfChanged(\.vpnActive, to: false)
            setIfChanged(\.vpnTunnels, to: [])
            lastNetworkFingerprint = nil
            return
        }
        setIfChanged(\.vpnActive, to: snapshot.isVPNActive)
        setIfChanged(\.vpnTunnels, to: Set(snapshot.tunnels.keys))

        let previous = lastNetworkFingerprint
        lastNetworkFingerprint = snapshot.fingerprint
        guard Self.menuBarCountryFlagEnabled else { return }
        guard let previous else {
            // Flag just switched on: the cached public IP may have been
            // fetched without a country (nothing needed a flag back then).
            if externalIPCountryCode.isEmpty { updateExternalIPIfNeeded(force: true) }
            return
        }
        guard previous != snapshot.fingerprint else { return }
        updateExternalIPIfNeeded(force: true)
        // Routes/DNS can take a moment to settle after a tunnel comes up.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self?.updateExternalIPIfNeeded(force: true)
        }
    }

    /// Feeds the menu bar link indicator (issue from the 2.6 feedback thread).
    ///
    /// The two address lookups are cheap — `getifaddrs` and an SCDynamicStore
    /// read — so unlike the popover's detail section they run on every tick while
    /// the indicator is on, on the refresh queue. Without them the indicator would
    /// freeze whenever the popover is closed, which is when it matters most.
    private func updateLinkHealth() {
        // The DNS rules read this too: while nothing maintains it, it stays
        // `.offline`, and the engine won't write DNS on a network that's offline.
        guard Self.menuBarLinkIndicatorEnabled || Self.dnsAutoSwitchEnabled else {
            if linkStatus != .offline { linkStatus = .offline }
            linkHealthTracker.reset()
            return
        }

        let defaults = UserDefaults.standard
        linkHealthTracker.ingest(
            primaryInterface: primaryInterface,
            adapters: adapters,
            gatewayIP: gatewayIP,
            internalIP: internalIP,
            checkInternet: defaults.bool(forKey: "menuBarLinkCheckInternet"),
            probeURL: defaults.string(forKey: "menuBarLinkProbeURL") ?? ""
        )
    }

    private func updateIPsIfNeeded(force: Bool) {
        let now = Date()

        if UserDefaults.standard.bool(forKey: "showDNSSwitcher"),
           (force || shouldRefresh(lastDNSRefresh, at: now, interval: Self.dnsRefreshInterval)) {
            updateCurrentDNS()
            lastDNSRefresh = now
        }
        updateExternalIPIfNeeded(force: force)
    }

    private func updateExternalIPIfNeeded(force: Bool) {
        guard UserDefaults.standard.bool(forKey: "lookUpPublicIP") else {
            setIfChanged(\.externalIP, to: "—")
            setIfChanged(\.externalIPCountryCode, to: "")
            lastExternalIPUpdate = nil   // so switching it back on takes effect at once
            return
        }
        let now = Date()
        let currentIPv6 = UserDefaults.standard.bool(forKey: "externalIPv6")
        let settingChanged = lastExternalIPv6Setting != nil && lastExternalIPv6Setting != currentIPv6
        if !force,
           !settingChanged,
           let lastExternalIPUpdate,
           now.timeIntervalSince(lastExternalIPUpdate) < Self.externalIPRefreshInterval {
            return
        }
        guard !externalIPInFlight else { return }
        lastExternalIPv6Setting = currentIPv6

        externalIPInFlight = true
        Task { [weak self] in
            let result = await Self.fetchExternalIP()
            guard let self else { return }
            self.setIfChanged(\.externalIP, to: result?.ip ?? "—")
            self.setIfChanged(\.externalIPCountryCode, to: result?.countryCode ?? "")
            self.lastExternalIPUpdate = Date()
            self.externalIPInFlight = false
        }
    }

    private static func fetchExternalIP() async -> (ip: String, countryCode: String)? {
        let useIPv6 = UserDefaults.standard.bool(forKey: "externalIPv6")
        let ipifyURL = useIPv6
            ? "https://api64.ipify.org?format=json"
            : "https://api.ipify.org?format=json"

        // Get the IP address from ipify (IPv4 or IPv6 based on preference)
        var ip: String?
        if let url = URL(string: ipifyURL) {
            let request = URLRequest(url: url, timeoutInterval: 8)
            if let (data, _) = try? await URLSession.shared.data(for: request),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                ip = json["ip"] as? String
            }
        }
        guard let ip else { return nil }

        // Fetch the country code when something shows a flag: the connection
        // flow view, the VPN section, or the menu bar.
        let needsCountry = UserDefaults.standard.string(forKey: "connectionStatusMode") == "flow"
            || UserDefaults.standard.bool(forKey: "showVPN")
            || UserDefaults.standard.bool(forKey: "menuBarShowCountryFlag")
        if needsCountry, let url = URL(string: "https://ipwho.is/\(ip)") {
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("NetFluss/1.0", forHTTPHeaderField: "User-Agent")
            if let (data, _) = try? await URLSession.shared.data(for: request),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let country = json["country_code"] as? String {
                return (ip: ip, countryCode: country)
            }
        }
        return (ip: ip, countryCode: "")
    }

    // MARK: - DNS

    private func updateCurrentDNS() {
        encryptedDNS.refreshIfStale()
        // A round trip to configd — never on the main thread.
        Task { [weak self] in
            guard let servers = await ProcessRunner.offloaded({ Self.currentDNSServers() }) else { return }
            guard let self else { return }
            self.setIfChanged(\.currentDNSServers, to: servers)
            self.setIfChanged(\.activeDNSPresetID, to: self.matchPreset(servers: servers))
        }
    }

    private func startListeningForWiFiEvents() {
        do {
            try wifiClient.startMonitoringEvent(with: .ssidDidChange)
        } catch {
            // Best-effort optimization only; periodic refresh remains as fallback.
        }
    }

    private func stopListeningForWiFiEvents() {
        do {
            try wifiClient.stopMonitoringEvent(with: .ssidDidChange)
        } catch {
            // Ignore teardown failures on exit.
        }
    }

    /// Re-match the current resolver after the preset list changed underneath
    /// (a settings import), so the popover marks the right one.
    func refreshDNSPresetSelection() {
        setIfChanged(\.activeDNSPresetID, to: matchPreset(servers: currentDNSServers))
    }

    private func matchPreset(servers: [String]) -> String? {
        DNSPresetMatcher.activePresetID(
            servers: servers,
            encrypted: encryptedDNS.status,
            presets: Self.allDNSPresets(includeHidden: true)
        )
    }

    /// User-chosen labels for the built-in presets, keyed by preset id.
    ///
    /// The servers stay fixed: a built-in is defined by the resolver it points
    /// at, and letting "Cloudflare" mean 8.8.8.8 would make the popover, the
    /// menu bar label and every rule picker lie in the same breath.
    static func dnsPresetCustomNames() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: "dnsPresetCustomNames") as? [String: String] ?? [:]
    }

    static func setDNSPresetName(_ name: String?, for presetID: String) {
        var names = dnsPresetCustomNames()
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespaces)
        let builtIn = DNSPreset.builtIn.first { $0.id == presetID }
        // Typing the original name back clears the rename, so the preset goes on
        // following its translation rather than pinning one language's word.
        if trimmed.isEmpty || trimmed == builtIn?.name || trimmed == builtIn?.localizedName {
            names.removeValue(forKey: presetID)
        } else {
            names[presetID] = trimmed
        }
        UserDefaults.standard.set(names, forKey: "dnsPresetCustomNames")
    }

    /// The built-ins as they are shown: the user's name for one, otherwise its own
    /// name in the app language.
    static func displayedBuiltInDNSPresets() -> [DNSPreset] {
        let customNames = dnsPresetCustomNames()
        return DNSPreset.builtIn.map { preset in
            if let name = customNames[preset.id], !name.isEmpty { return preset.renamed(name) }
            return preset.renamed(preset.localizedName)
        }
    }

    /// Presets in display order. Hidden ones are only for the popover to leave
    /// out: a rule, a VPN profile or the menu bar label may still name one, so
    /// those ask for `includeHidden`, which appends them after the visible ones.
    static func allDNSPresets(includeHidden: Bool = false) -> [DNSPreset] {
        var presets = displayedBuiltInDNSPresets()
        if let data = UserDefaults.standard.data(forKey: "customDNSPresets"),
           let custom = try? JSONDecoder().decode([DNSPreset].self, from: data) {
            presets += custom
        }
        let hidden = Set(UserDefaults.standard.stringArray(forKey: "hiddenDNSPresets") ?? [])
        let hiddenPresets = presets.filter { hidden.contains($0.id) }
        presets.removeAll { hidden.contains($0.id) }
        let order = UserDefaults.standard.stringArray(forKey: "dnsPresetOrder") ?? []
        if !order.isEmpty {
            let orderIndex = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            presets.sort {
                let ai = orderIndex[$0.id] ?? Int.max
                let bi = orderIndex[$1.id] ?? Int.max
                return ai < bi
            }
        }
        return includeHidden ? presets + hiddenPresets : presets
    }

    /// Per-service DNS captured when a VPN with custom DNS connects, so the prior
    /// resolver config can be restored on disconnect.
    private var vpnDNSApplied = false
    private var vpnDNSBackup: [String: [String]] = [:]
    /// The write `applyVPNDNS` has in flight; a restore waits for it.
    private var vpnDNSApplyTask: Task<Void, Never>?

    let encryptedDNS = EncryptedDNSController()

    private lazy var dnsRuleEngine: DNSRuleEngine = {
        let engine = DNSRuleEngine()
        engine.onChange = { [weak self] state in
            self?.setIfChanged(\.dnsAutoSwitchState, to: state)
        }
        return engine
    }()

    /// `PrivilegedHelperManager.isEnabled` is an actor read; the engine runs on
    /// every tick, so the answer is cached and refreshed on its own slow
    /// cadence rather than awaited each time.
    private var helperEnabledCache = false
    private var lastHelperCheck: Date?
    private static let helperCheckInterval: TimeInterval = 30

    private static var dnsAutoSwitchEnabled: Bool {
        UserDefaults.standard.bool(forKey: "dnsAutoSwitchEnabled")
    }

    private static var menuBarResolverEnabled: Bool {
        UserDefaults.standard.bool(forKey: "menuBarShowResolver")
    }

    /// Keeps `currentDNSServers` / `activeDNSPresetID` current with the popover
    /// closed.
    ///
    /// The popover's own refresh only runs while it is open, but the rule engine
    /// needs the live resolver to stay idempotent, and the menu bar label needs
    /// it to be true.
    private func refreshDNSForBackgroundConsumers(at now: Date) {
        guard Self.dnsAutoSwitchEnabled || Self.menuBarResolverEnabled else { return }
        guard shouldRefresh(lastDNSRefresh, at: now, interval: Self.dnsRefreshInterval) else { return }
        lastDNSRefresh = now
        updateCurrentDNS()
    }

    /// Evaluate the SSID rules and, when they call for a different resolver,
    /// apply it. Called on every tick, on an SSID change, and whenever a VPN
    /// DNS override is released.
    func evaluateDNSRules() {
        guard Self.dnsAutoSwitchEnabled else {
            if dnsAutoSwitchState != .off { dnsAutoSwitchState = .off }
            dnsRuleEngine.reset()
            UserDefaults.standard.removeObject(forKey: Self.manualOverrideKey)
            return
        }
        guard !dnsChanging else { return }

        refreshHelperStateIfNeeded()

        let wifi = adapters.first { $0.type == .wifi && $0.isUp && !($0.wifiSSID ?? "").isEmpty }
        let defaults = UserDefaults.standard
        let fallback = defaults.string(forKey: "dnsRuleFallbackPresetID")
        let presets = Self.allDNSPresets(includeHidden: true)
        let input = DNSRuleEngine.Input(
            enabled: true,
            helperEnabled: helperEnabledCache,
            ssid: wifi?.wifiSSID,
            bssid: wifi?.wifiDetail?.bssid,
            linkHealth: linkStatus.health,
            // Without the internet check there is no portal verdict to wait for.
            portalSignalAvailable: defaults.bool(forKey: "menuBarLinkCheckInternet"),
            vpnDNSActive: vpnDNSApplied,
            activePresetID: activeDNSPresetID,
            // Empty and unmatched means it hasn't been read yet.
            currentServers: activeDNSPresetID == nil && currentDNSServers.isEmpty ? nil : currentDNSServers,
            presetTargets: Dictionary(presets.map { ($0.id, $0.target) }, uniquingKeysWith: { first, _ in first }),
            encrypted: encryptedDNS.status,
            encryptedRefused: encryptedDNS.saveRefused,
            rules: DNSRule.load(),
            fallbackPresetID: (fallback?.isEmpty ?? true) ? nil : fallback,
            manualOverrideNetwork: currentManualOverride(ssid: wifi?.wifiSSID)
        )

        switch dnsRuleEngine.evaluate(input) {
        case nil:
            return
        case .apply(let presetID):
            guard let preset = presets.first(where: { $0.id == presetID }) else { return }
            applyDNS(preset: preset, userInitiated: false)
        case .pauseEncrypted:
            dnsChanging = true
            Task { [weak self] in
                guard let self else { return }
                _ = await self.encryptedDNS.pause()
                self.dnsChanging = false
                self.updateCurrentDNS()
            }
        }
    }

    private static let manualOverrideKey = "dnsManualOverrideNetwork"

    /// The stored hand pick, dropped once the Mac is on a different network.
    /// Only a network that is actually up counts as "different": a Wi-Fi drop
    /// or a re-association reads as no SSID for a moment and must not clear it.
    private func currentManualOverride(ssid: String?) -> String? {
        let defaults = UserDefaults.standard
        guard let stored = defaults.string(forKey: Self.manualOverrideKey) else { return nil }
        let current = ssid ?? ""
        if current != stored, linkStatus.health != .offline, adapters.contains(where: { $0.isUp }) {
            defaults.removeObject(forKey: Self.manualOverrideKey)
            return nil
        }
        return stored
    }

    /// Remember a pick from the popover for the network it was made on.
    private func recordManualOverride() {
        guard Self.dnsAutoSwitchEnabled else { return }
        let ssid = adapters.first { $0.type == .wifi && $0.isUp && !($0.wifiSSID ?? "").isEmpty }?.wifiSSID
        UserDefaults.standard.set(ssid ?? "", forKey: Self.manualOverrideKey)
    }

    private func refreshHelperStateIfNeeded() {
        let now = Date()
        if let lastHelperCheck, now.timeIntervalSince(lastHelperCheck) < Self.helperCheckInterval {
            return
        }
        lastHelperCheck = now
        Task { [weak self] in
            let enabled = await PrivilegedHelperManager.shared.isEnabled
            await MainActor.run { [weak self] in self?.helperEnabledCache = enabled }
        }
    }

    /// Apply a VPN profile's DNS servers to the active network services,
    /// remembering each service's prior DNS so `restoreVPNDNS()` can undo it.
    /// No-op if a VPN DNS override is already in effect.
    func applyVPNDNS(_ servers: [String]) {
        guard !vpnDNSApplied else { return }
        let validChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF.:[]")
        let cleaned = servers
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.unicodeScalars.allSatisfy { validChars.contains($0) } }
        guard !cleaned.isEmpty else { return }
        vpnDNSApplied = true
        vpnDNSApplyTask = Task { [weak self] in
            // Encrypted DNS overrides the per-service servers, so the tunnel's
            // resolver would never be asked — internal names would stop
            // resolving. Pause it for the tunnel's lifetime.
            await self?.pauseEncryptedDNSForVPN()
            let (services, captured) = await ProcessRunner.offloaded { () -> ([String], [String: [String]]) in
                let services = Self.dnsTargetServices()
                var captured: [String: [String]] = [:]
                for service in services { captured[service] = Self.dnsServers(forService: service) }
                return (services, captured)
            }
            guard !services.isEmpty else {
                self?.vpnDNSApplied = false
                return
            }
            // Saved before the write, so a crash at any point after it can still
            // be undone at the next launch.
            self?.vpnDNSBackup = captured
            Self.persistDNSBackup(captured)
            _ = await Self.setDNS(services: services, servers: cleaned)
            self?.updateCurrentDNS()
        }
    }

    /// Restore the DNS captured by `applyVPNDNS` (called on VPN disconnect/drop).
    func restoreVPNDNS() {
        Task { await restoreVPNDNSAndWait() }
    }

    /// Waits for a write still in flight first: the backup doesn't exist until
    /// that write has started, and restoring from an empty one left the tunnel's
    /// DNS in place after a quick disconnect.
    func restoreVPNDNSAndWait() async {
        guard vpnDNSApplied else { return }
        vpnDNSApplied = false
        await vpnDNSApplyTask?.value
        vpnDNSApplyTask = nil
        let backup = vpnDNSBackup
        vpnDNSBackup = [:]
        Self.persistDNSBackup(nil)
        for (service, servers) in backup {
            _ = await PrivilegedHelperManager.shared.setDNS(serviceName: service, servers: servers)
        }
        await resumeEncryptedDNSAfterVPN()
        updateCurrentDNS()
        // The override is gone, so an SSID rule may apply again.
        evaluateDNSRules()
    }

    private static let dnsBackupKey = "vpnDNSBackupV1"
    /// Set while a VPN DNS override has NetFluss's encrypted DNS paused, and
    /// persisted so a crash in between still turns it back on at next launch.
    private static let vpnPausedEncryptedDNSKey = "vpnPausedEncryptedDNS"

    private func pauseEncryptedDNSForVPN() async {
        await encryptedDNS.refresh()
        guard encryptedDNS.status.isActive else { return }
        UserDefaults.standard.set(true, forKey: Self.vpnPausedEncryptedDNSKey)
        _ = await encryptedDNS.pause()
    }

    private func resumeEncryptedDNSAfterVPN() async {
        guard UserDefaults.standard.bool(forKey: Self.vpnPausedEncryptedDNSKey) else { return }
        UserDefaults.standard.removeObject(forKey: Self.vpnPausedEncryptedDNSKey)
        await encryptedDNS.refresh()
        _ = await encryptedDNS.resume()
    }

    private static func persistDNSBackup(_ backup: [String: [String]]?) {
        if let backup, !backup.isEmpty, let data = try? JSONEncoder().encode(backup) {
            UserDefaults.standard.set(data, forKey: dnsBackupKey)
        } else {
            UserDefaults.standard.removeObject(forKey: dnsBackupKey)
        }
    }

    /// Undo a VPN DNS override left behind by a previous session that crashed or
    /// whose helper died before restoreVPNDNS() ran (issue #48). Call once at
    /// launch, before any connect-on-launch.
    func restoreStaleVPNDNSIfNeeded() {
        if !vpnDNSApplied, UserDefaults.standard.bool(forKey: Self.vpnPausedEncryptedDNSKey) {
            Task { [weak self] in
                await self?.resumeEncryptedDNSAfterVPN()
                self?.updateCurrentDNS()
            }
        }
        guard !vpnDNSApplied,
              let data = UserDefaults.standard.data(forKey: Self.dnsBackupKey),
              let backup = try? JSONDecoder().decode([String: [String]].self, from: data),
              !backup.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: Self.dnsBackupKey)
        Task { [weak self] in
            for (service, servers) in backup {
                _ = await PrivilegedHelperManager.shared.setDNS(serviceName: service, servers: servers)
            }
            self?.updateCurrentDNS()
        }
    }

    private nonisolated static func dnsServers(forService service: String) -> [String] {
        let result = runSyncResult("/usr/sbin/networksetup", ["-getdnsservers", service])
        guard result.success else { return [] }
        return parseDNSServers(from: result.stdout)
    }

    /// `userInitiated` is false for the rule engine: an automatic switch must not
    /// put macOS's "allow DNS settings" prompt back up after the user declined it.
    func applyDNS(preset: DNSPreset, userInitiated: Bool = true) {
        guard !dnsChanging else { return }
        if userInitiated { recordManualOverride() }
        if preset.isEncrypted {
            applyEncryptedDNS(preset: preset, userInitiated: userInitiated)
            return
        }
        // Validate server addresses: only allow IP-safe characters
        let validChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF.:[]")
        for s in preset.servers {
            guard s.unicodeScalars.allSatisfy({ validChars.contains($0) }) else {
                dnsError = L10n.text("Invalid DNS server address.")
                return
            }
        }
        dnsChanging = true
        dnsError = nil

        let servers = preset.servers
        Task { [weak self] in
            guard let self else { return }
            // Plain servers mean nothing while encrypted DNS overrides them.
            // Pausing keeps the configuration — and the user's approval — for
            // the next switch back.
            let wasEncrypted = self.encryptedDNS.status.isActive
            if self.encryptedDNS.status.isPausable, let error = await self.encryptedDNS.pause() {
                self.dnsChanging = false
                self.dnsError = Self.describeEncryptedDNSFailure(error)
                self.updateCurrentDNS()
                return
            }
            // Coming off encrypted DNS onto servers that are already set needs
            // no privileged write (and no password prompt without the helper).
            if wasEncrypted,
               let current = await ProcessRunner.offloaded({ Self.currentDNSServers() }),
               current == servers {
                self.dnsChanging = false
                self.updateCurrentDNS()
                return
            }
            self.applyPlainDNS(servers)
        }
    }

    private func applyEncryptedDNS(preset: DNSPreset, userInitiated: Bool) {
        guard DNSEntryValidator.isValid(preset) else {
            dnsError = L10n.text("Invalid DNS server address.")
            return
        }
        if encryptedDNS.status == .unavailable {
            dnsError = L10n.text("Encrypted DNS needs the signed NetFluss app from the Releases page.")
            return
        }
        dnsChanging = true
        dnsError = nil
        Task { [weak self] in
            guard let self else { return }
            let error = await self.encryptedDNS.activate(preset, userInitiated: userInitiated)
            self.dnsChanging = false
            self.dnsError = error.map(Self.describeEncryptedDNSFailure)
            self.updateCurrentDNS()
        }
    }

    private static func describeEncryptedDNSFailure(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NEDNSSettingsErrorDomain,
           nsError.code == NEDNSSettingsManagerError.configurationDisabled.rawValue {
            return L10n.format("NetFluss isn't allowed to change DNS settings. Allow it in %@.", EncryptedDNSController.settingsPath)
        }
        return L10n.format("Encrypted DNS couldn't be set: %@", nsError.localizedDescription)
    }

    private func applyPlainDNS(_ servers: [String]) {
        Task { [weak self] in
            let services = await ProcessRunner.offloaded { Self.dnsTargetServices() }
            guard !services.isEmpty else {
                self?.dnsChanging = false
                self?.dnsError = L10n.text("No active network service found.")
                return
            }

            let result = await Self.setDNS(services: services, servers: servers)

            self?.dnsChanging = false
            self?.dnsError = result.success ? nil : Self.describePrivilegedCommandFailure(result)
            self?.updateCurrentDNS()
        }
    }

    /// The servers set on the service in use, or `[]` when it follows DHCP: the
    /// same answer `networksetup -getdnsservers` gives, read straight from configd.
    /// This runs every few seconds with the DNS rules or the resolver label on,
    /// and spawning `networksetup` for it was as much work as the rest of a refresh.
    private nonisolated static func currentDNSServers() -> [String]? {
        guard let store = SCDynamicStoreCreate(nil, "NetFluss.DNS" as CFString, nil, nil),
              let serviceID = dnsServiceID(store: store) else { return nil }
        let key = "Setup:/Network/Service/\(serviceID)/DNS" as CFString
        let dns = SCDynamicStoreCopyValue(store, key) as? [String: Any]
        return (dns?[kSCPropNetDNSServerAddresses as String] as? [String]) ?? []
    }

    /// The primary service, or the first enabled one when that isn't a configured
    /// service (a VPN's, say): the first of `dnsTargetServices()`, without its
    /// processes.
    private nonisolated static func dnsServiceID(store: SCDynamicStore) -> String? {
        let setup = SCDynamicStoreCopyValue(store, "Setup:/Network/Global/IPv4" as CFString) as? [String: Any]
        let order = (setup?[kSCPropNetServiceOrder as String] as? [String]) ?? []
        let enabled = order.filter { id in
            let service = SCDynamicStoreCopyValue(store, "Setup:/Network/Service/\(id)" as CFString) as? [String: Any]
            return service != nil && service?[kSCResvInactive as String] == nil
        }
        let stateKey = SCDynamicStoreKeyCreateNetworkGlobalEntity(nil, kSCDynamicStoreDomainState, kSCEntNetIPv4)
        let state = SCDynamicStoreCopyValue(store, stateKey) as? [String: Any]
        if let primary = state?[kSCDynamicStorePropNetPrimaryService as String] as? String, enabled.contains(primary) {
            return primary
        }
        return enabled.first
    }

    private nonisolated static func parseDNSServers(from output: String) -> [String] {
        let validChars = CharacterSet(charactersIn: "0123456789abcdefABCDEF.:[]")

        return output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { server in
                !server.isEmpty &&
                server.unicodeScalars.allSatisfy { validChars.contains($0) } &&
                server.unicodeScalars.contains(where: CharacterSet.decimalDigits.contains)
            }
    }

    private nonisolated static func dnsTargetServices() -> [String] {
        let enabledServices = enabledNetworkServices()
        let primaryService = primaryNetworkService()

        guard !enabledServices.isEmpty else {
            return primaryService.isEmpty ? [] : [primaryService]
        }

        if primaryService.isEmpty {
            return enabledServices
        }

        var targets = enabledServices
        if let index = targets.firstIndex(of: primaryService) {
            targets.remove(at: index)
            targets.insert(primaryService, at: 0)
        }
        return targets
    }

    private nonisolated static func enabledNetworkServices() -> [String] {
        let output = runSyncOutput("/usr/sbin/networksetup", ["-listallnetworkservices"])
        return output.split(whereSeparator: \.isNewline)
            .dropFirst()
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                !line.isEmpty &&
                !line.hasPrefix("*")
            }
    }

    private nonisolated static func setDNS(services: [String], servers: [String]) async -> CommandResult {
        let fallbackCommand = dnsShellCommand(services: services, servers: servers)
        var failures: [String] = []

        for service in services {
            guard let result = await PrivilegedHelperManager.shared.setDNS(serviceName: service, servers: servers) else {
                return await ProcessRunner.offloaded { executeWithAuth(command: fallbackCommand) }
            }

            guard result.success else {
                if result.terminationStatus < 0 {
                    return result
                }

                let message = firstCommandMessage(from: result) ?? L10n.text("DNS change failed.")
                failures.append("\(service): \(message)")
                continue
            }
        }

        if failures.isEmpty {
            return CommandResult(terminationStatus: 0, stdout: "", stderr: "")
        }

        return CommandResult(
            terminationStatus: 1,
            stdout: "",
            stderr: failures.joined(separator: "\n")
        )
    }

    private nonisolated static func dnsShellCommand(services: [String], servers: [String]) -> String {
        // This runs via `osascript … with administrator privileges` (helper-absent
        // fallback). Shell-quote each server so a malformed/hostile value can't
        // inject commands — servers are otherwise interpolated into a shell string.
        services.map { service in
            let serverArguments = servers.isEmpty ? "empty" : servers.map { shellQuoted($0) }.joined(separator: " ")
            return "/usr/sbin/networksetup -setdnsservers \(shellQuoted(service)) \(serverArguments)"
        }
        .joined(separator: " && ")
    }

    private nonisolated static func shellQuoted(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    private nonisolated static func firstCommandMessage(from result: CommandResult) -> String? {
        [result.stderr, result.stdout]
            .joined(separator: "\n")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }

    private nonisolated static func primaryNetworkService(store: SCDynamicStore? = nil) -> String {
        let s = store ?? SCDynamicStoreCreate(nil, "NetFluss.DNS" as CFString, nil, nil)
        let key = SCDynamicStoreKeyCreateNetworkGlobalEntity(nil, kSCDynamicStoreDomainState, kSCEntNetIPv4)
        guard let dict = SCDynamicStoreCopyValue(s, key) as? [String: Any] else { return "" }

        if let primaryServiceID = dict["PrimaryService"] as? String,
           let serviceName = networkServiceName(for: primaryServiceID),
           !serviceName.isEmpty {
            return serviceName
        }

        if let primaryInterface = dict["PrimaryInterface"] as? String {
            return hardwarePortName(for: primaryInterface)
        }

        return ""
    }

    // MARK: - Reconnect

    func reconnect(adapter: AdapterStatus) {
        guard adapter.type == .wifi || adapter.type == .ethernet else { return }
        let bsdName = adapter.id
        // BSD names from getifaddrs are kernel-provided (e.g. "en0"), but validate
        // before interpolating into a shell command as a defense-in-depth measure.
        guard bsdName.allSatisfy({ $0.isLetter || $0.isNumber }) else { return }
        reconnectingAdapters.insert(bsdName)

        Task { [weak self, bsdName, type = adapter.type] in
            switch type {
            case .wifi:
                let port = await ProcessRunner.offloaded { Self.hardwarePortName(for: bsdName) }
                await ProcessRunner.offloaded { Self.runSync("/usr/sbin/networksetup", ["-setairportpower", port, "off"]) }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await ProcessRunner.offloaded { Self.runSync("/usr/sbin/networksetup", ["-setairportpower", port, "on"]) }
            case .ethernet:
                if await PrivilegedHelperManager.shared.reconnectEthernet(interfaceName: bsdName) == nil {
                    _ = await ProcessRunner.offloaded {
                        Self.executeWithAuth(command: "ifconfig \(bsdName) down && sleep 1 && ifconfig \(bsdName) up")
                    }
                }
            case .other:
                break
            }
            self?.reconnectingAdapters.remove(bsdName)
        }
    }

    /// Returns the hardware port display name (e.g. "Wi-Fi") for a BSD interface.
    /// Falls back to the BSD name if not found.
    private nonisolated static func hardwarePortName(for bsdName: String) -> String {
        let output = runSyncOutput("/usr/sbin/networksetup", ["-listallhardwareports"])
        var currentPort = ""
        for line in output.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("Hardware Port:") {
                currentPort = String(t.dropFirst("Hardware Port:".count)).trimmingCharacters(in: .whitespaces)
            } else if t.hasPrefix("Device:") {
                let dev = String(t.dropFirst("Device:".count)).trimmingCharacters(in: .whitespaces)
                if dev == bsdName { return currentPort }
            }
        }
        return bsdName
    }

    private nonisolated static func networkServiceName(for serviceID: String) -> String? {
        guard let preferences = SCPreferencesCreate(nil, "NetFluss.DNS" as CFString, nil),
              let services = SCNetworkServiceCopyAll(preferences) as? [SCNetworkService] else {
            return nil
        }

        for service in services {
            guard let currentServiceID = SCNetworkServiceGetServiceID(service) as String?,
                  currentServiceID == serviceID else {
                continue
            }

            if let name = SCNetworkServiceGetName(service) as String?,
               !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return name
            }
        }

        return nil
    }

    /// Legacy fallback for raw dev runs where the privileged helper is not bundled.
    private nonisolated static func executeWithAuth(command: String) -> CommandResult {
        let prompt = "Netfluss needs administrator permission to modify network settings."
        let privilegedResult = command.withCString { commandPointer in
            prompt.withCString { promptPointer in
                NetflussExecutePrivilegedCommand(commandPointer, promptPointer)
            }
        }

        let output: String
        if let outputPointer = privilegedResult.output {
            output = String(cString: outputPointer)
        } else {
            output = ""
        }
        NetflussFreePrivilegedCommandResult(privilegedResult)

        if privilegedResult.authorizationStatus == Int32(errAuthorizationSuccess) {
            return CommandResult(
                terminationStatus: privilegedResult.commandStatus,
                stdout: privilegedResult.commandStatus == 0 ? output : "",
                stderr: privilegedResult.commandStatus == 0 ? "" : output
            )
        }

        if shouldFallbackToAppleScript(for: privilegedResult.authorizationStatus) {
            let escapedCommand = command
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let script = "do shell script \"\(escapedCommand)\" with administrator privileges"
            return runSyncResult("/usr/bin/osascript", ["-e", script])
        }

        return CommandResult(
            terminationStatus: privilegedResult.authorizationStatus,
            stdout: "",
            stderr: output
        )
    }

    private nonisolated static func runSync(_ path: String, _ args: [String]) {
        _ = ProcessRunner.run(path, args)
    }

    private nonisolated static func runSyncResult(_ path: String, _ args: [String]) -> CommandResult {
        let result = ProcessRunner.run(path, args)
        guard result.launched else {
            return CommandResult(terminationStatus: -1, stdout: "", stderr: "Failed to launch \(path).")
        }
        return CommandResult(
            terminationStatus: result.status,
            stdout: result.stdoutText,
            stderr: result.timedOut ? "\(path) timed out." : result.stderrText
        )
    }

    private nonisolated static func describePrivilegedCommandFailure(_ result: CommandResult) -> String {
        switch result.terminationStatus {
        case PrivilegedCommandStatus.helperApprovalRequired:
            return L10n.text("Approve the Netfluss helper in System Settings, then try again.")
        case Int32(errAuthorizationCanceled):
            return L10n.text("DNS change was canceled.")
        case Int32(errAuthorizationDenied):
            return L10n.text("Administrator permission was denied.")
        case Int32(errAuthorizationInteractionNotAllowed):
            return L10n.text("Administrator authentication is not available right now.")
        case Int32(errAuthorizationToolExecuteFailure):
            return L10n.text("The privileged helper could not be started.")
        default:
            break
        }

        let combined = [result.stderr, result.stdout]
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if combined.localizedCaseInsensitiveContains("User canceled") {
            return L10n.text("DNS change was canceled.")
        }
        if combined.localizedCaseInsensitiveContains("privilege") ||
            combined.localizedCaseInsensitiveContains("not authorized") {
            return L10n.text("Administrator permission was not granted.")
        }
        if combined.localizedCaseInsensitiveContains("not a recognized network service") {
            return L10n.text("The active network service could not be identified.")
        }

        if let firstLine = combined
            .split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) {
            return firstLine
        }

        return L10n.text("DNS change failed.")
    }

    private nonisolated static func shouldFallbackToAppleScript(for authorizationStatus: Int32) -> Bool {
        switch authorizationStatus {
        case Int32(errAuthorizationCanceled), Int32(errAuthorizationDenied), Int32(errAuthorizationInteractionNotAllowed):
            return false
        default:
            return true
        }
    }

    // MARK: - Fritz!Box

    private func updateFritzBox() {
        guard UserDefaults.standard.bool(forKey: "fritzBoxEnabled") else {
            if fritzBox != nil { fritzBox = nil }
            if fritzBoxError != nil { fritzBoxError = nil }
            fritzBoxLinkFetched = false
            fritzBoxFailureCount = 0
            return
        }
        guard !fritzBoxInFlight else { return }
        fritzBoxInFlight = true

        let customHost = UserDefaults.standard.string(forKey: "fritzBoxHost") ?? ""
        let host = customHost.isEmpty ? gatewayIP : customHost
        let needsLink = !fritzBoxLinkFetched
        let usesAutoHost = customHost.isEmpty

        Task { [weak self] in
            guard let self else { return }
            if needsLink {
                do {
                    let link = try await FritzBoxMonitor.fetchLinkProperties(host: host)
                    if self.fritzBoxMaxDown != link.maxDown { self.fritzBoxMaxDown = link.maxDown }
                    if self.fritzBoxMaxUp != link.maxUp { self.fritzBoxMaxUp = link.maxUp }
                    self.fritzBoxLinkFetched = true
                } catch {
                    self.fritzBoxLinkFetched = false
                }
            }

            do {
                let bandwidth = try await FritzBoxMonitor.fetchBandwidth(host: host)
                self.setIfChanged(\.fritzBox, to: bandwidth)
                self.fritzBoxFailureCount = 0
                self.setIfChanged(\.fritzBoxError, to: nil)
                self.noteRouterOutcome("fritz", success: true)
            } catch {
                self.fritzBoxFailureCount += 1
                self.noteRouterOutcome("fritz", success: false)

                let errorMessage = Self.describeFritzBoxError(
                    error,
                    host: host,
                    usesAutoHost: usesAutoHost
                )
                if self.fritzBox == nil || self.fritzBoxFailureCount >= Self.fritzBoxFailureThreshold {
                    self.setIfChanged(\.fritzBoxError, to: errorMessage)
                }
            }
            self.fritzBoxInFlight = false
        }
    }

    // MARK: - UniFi

    private func updateUniFi() {
        guard UserDefaults.standard.bool(forKey: "unifiEnabled") else {
            if unifi != nil { unifi = nil }
            if unifiError != nil { unifiError = nil }
            return
        }
        guard !unifiInFlight else { return }
        unifiInFlight = true

        let customHost = UserDefaults.standard.string(forKey: "unifiHost") ?? ""
        let host = customHost.isEmpty ? gatewayIP : customHost
        let usesAutoHost = customHost.isEmpty
        let useAPIKey = UserDefaults.standard.bool(forKey: "unifiUseAPIKey")

        Task { [weak self] in
            guard let self else { return }
            do {
                let bandwidth: UniFiBandwidth
                if useAPIKey {
                    guard let apiKey = await ProcessRunner.offloaded({ UniFiMonitor.loadAPIKey(host: host) }) else {
                        let msg = L10n.text("No API key configured")
                        self.setIfChanged(\.unifiError, to: msg)
                        self.setIfChanged(\.unifi, to: nil)
                        self.unifiInFlight = false
                        return
                    }
                    bandwidth = try await UniFiMonitor.fetchBandwidth(host: host, apiKey: apiKey)
                } else {
                    guard let creds = await ProcessRunner.offloaded({ UniFiMonitor.loadCredentials(host: host) }) else {
                        let msg = L10n.text("No credentials configured")
                        self.setIfChanged(\.unifiError, to: msg)
                        self.setIfChanged(\.unifi, to: nil)
                        self.unifiInFlight = false
                        return
                    }
                    bandwidth = try await UniFiMonitor.fetchBandwidth(
                        host: host, username: creds.username, password: creds.password
                    )
                }
                self.setIfChanged(\.unifi, to: bandwidth)
                self.setIfChanged(\.unifiError, to: nil)
                self.noteRouterOutcome("unifi", success: true)
            } catch {
                self.setIfChanged(\.unifi, to: nil)
                self.noteRouterOutcome("unifi", success: false)
                let msg = Self.certificateChangedMessage(host: host, router: "UniFi")
                    ?? Self.describeUniFiError(error, host: host, usesAutoHost: usesAutoHost)
                self.setIfChanged(\.unifiError, to: msg)
            }
            self.unifiInFlight = false
        }
    }

    /// If the router's pinned TLS certificate changed, return a precise warning
    /// (possible MITM) instead of a generic "cannot reach" message. The user
    /// re-trusts by re-saving the router address, which resets the pin.
    private nonisolated static func certificateChangedMessage(host: String, router: String) -> String? {
        RouterConnectionDiagnosis.certificateChangedMessage(
            router: router,
            host: host,
            retrustHint: RouterConnectionDiagnosis.preferencesRetrustHint
        )
    }

    private nonisolated static func describeUniFiError(
        _ error: Error,
        host: String,
        usesAutoHost: Bool
    ) -> String {
        func withAutoHint(_ message: String) -> String {
            usesAutoHost
                ? "\(message) \(L10n.text("Set the controller address manually if auto detection picked the wrong gateway."))"
                : message
        }

        if let unifiError = error as? UniFiError {
            switch unifiError {
            case .invalidURL:
                return L10n.text("Enter a valid UniFi controller address.")
            case .authFailed:
                return L10n.text("UniFi login failed. Check the username and password — the local API needs a local admin account, not a UI.com cloud login.")
            case .twoFactorRequired:
                return L10n.text("UniFi login failed because two-factor authentication is enabled on this account. Create a local admin account without 2FA for Netfluss to use.")
            case .noGatewayFound:
                return L10n.text("Connected to UniFi, but no gateway device was found in the controller response.")
            case .parseError:
                return L10n.text("UniFi returned an unexpected response.")
            case .requestFailed(let urlError):
                return withAutoHint(RouterConnectionDiagnosis.transportMessage(
                    router: "UniFi", host: host, error: urlError, allowsHTTP: false
                ))
            }
        }

        if let urlError = error as? URLError {
            return withAutoHint(RouterConnectionDiagnosis.transportMessage(
                router: "UniFi", host: host, error: urlError, allowsHTTP: false
            ))
        }

        let message = (error as NSError).localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty {
            return message
        }
        return L10n.text("Cannot reach UniFi gateway.")
    }

    // MARK: - OpenWRT

    private func updateOpenWRT() {
        guard UserDefaults.standard.bool(forKey: "openWRTEnabled") else {
            if openWRT != nil { openWRT = nil }
            if openWRTError != nil { openWRTError = nil }
            openWRTLastSample = nil
            openWRTLastSampleHost = nil
            return
        }
        guard !openWRTInFlight else { return }
        openWRTInFlight = true

        let customHost = UserDefaults.standard.string(forKey: "openWRTHost") ?? ""
        let host = customHost.isEmpty ? gatewayIP : customHost
        let usesAutoHost = customHost.isEmpty

        Task { [weak self] in
            guard let self else { return }
            do {
                guard let creds = await ProcessRunner.offloaded({ OpenWRTMonitor.loadCredentials(host: host) }) else {
                    let msg = L10n.text("No credentials configured")
                    self.setIfChanged(\.openWRTError, to: msg)
                    self.setIfChanged(\.openWRT, to: nil)
                    self.openWRTInFlight = false
                    return
                }
                let sample = try await OpenWRTMonitor.fetchSample(
                    host: host, username: creds.username, password: creds.password
                )
                // Compute rates from previous sample
                if let prev = self.openWRTLastSample, self.openWRTLastSampleHost == host {
                    let dt = sample.timestamp.timeIntervalSince(prev.timestamp)
                    if dt > 0 {
                        let rxRate = InterfaceSampler.rate(current: sample.rxBytes, previous: prev.rxBytes, deltaTime: dt)
                        let txRate = InterfaceSampler.rate(current: sample.txBytes, previous: prev.txBytes, deltaTime: dt)
                        self.setIfChanged(\.openWRT, to: OpenWRTBandwidth(
                            rxRateBps: rxRate,
                            txRateBps: txRate,
                            linkSpeedMbps: sample.linkSpeedMbps
                        ))
                    }
                }
                self.openWRTLastSample = sample
                self.openWRTLastSampleHost = host
                self.setIfChanged(\.openWRTError, to: nil)
                self.noteRouterOutcome("openwrt", success: true)
            } catch {
                self.setIfChanged(\.openWRT, to: nil)
                self.openWRTLastSample = nil
                self.openWRTLastSampleHost = nil
                self.noteRouterOutcome("openwrt", success: false)
                let msg = Self.certificateChangedMessage(host: host, router: "OpenWRT")
                    ?? Self.describeOpenWRTError(error, host: host, usesAutoHost: usesAutoHost)
                self.setIfChanged(\.openWRTError, to: msg)
            }
            self.openWRTInFlight = false
        }
    }

    // MARK: - OPNsense

    private func updateOPNsense() {
        guard UserDefaults.standard.bool(forKey: "opnsenseEnabled") else {
            if opnsense != nil { opnsense = nil }
            if opnsenseError != nil { opnsenseError = nil }
            opnsenseLastSample = nil
            opnsenseLastSampleHost = nil
            return
        }
        guard !opnsenseInFlight else { return }
        opnsenseInFlight = true

        let customHost = UserDefaults.standard.string(forKey: "opnsenseHost") ?? ""
        let host = customHost.isEmpty ? gatewayIP : customHost
        let usesAutoHost = customHost.isEmpty

        Task { [weak self] in
            guard let self else { return }
            do {
                guard let creds = await ProcessRunner.offloaded({ OPNsenseMonitor.loadCredentials(host: host) }) else {
                    let msg = L10n.text("No credentials configured")
                    self.setIfChanged(\.opnsenseError, to: msg)
                    self.setIfChanged(\.opnsense, to: nil)
                    self.opnsenseInFlight = false
                    return
                }
                let sample = try await OPNsenseMonitor.fetchSample(
                    host: host, apiKey: creds.apiKey, apiSecret: creds.apiSecret
                )
                // Compute rates from previous sample
                if let prev = self.opnsenseLastSample, self.opnsenseLastSampleHost == host {
                    let dt = sample.timestamp.timeIntervalSince(prev.timestamp)
                    if dt > 0 {
                        let rxRate = InterfaceSampler.rate(current: sample.rxBytes, previous: prev.rxBytes, deltaTime: dt)
                        let txRate = InterfaceSampler.rate(current: sample.txBytes, previous: prev.txBytes, deltaTime: dt)
                        self.setIfChanged(\.opnsense, to: OPNsenseBandwidth(
                            rxRateBps: rxRate,
                            txRateBps: txRate,
                            linkSpeedMbps: sample.linkSpeedMbps
                        ))
                    }
                }
                self.opnsenseLastSample = sample
                self.opnsenseLastSampleHost = host
                self.setIfChanged(\.opnsenseError, to: nil)
                self.noteRouterOutcome("opnsense", success: true)
            } catch {
                self.setIfChanged(\.opnsense, to: nil)
                self.opnsenseLastSample = nil
                self.opnsenseLastSampleHost = nil
                self.noteRouterOutcome("opnsense", success: false)
                let msg = Self.certificateChangedMessage(host: host, router: "OPNsense")
                    ?? Self.describeOPNsenseError(error, host: host, usesAutoHost: usesAutoHost)
                self.setIfChanged(\.opnsenseError, to: msg)
            }
            self.opnsenseInFlight = false
        }
    }

    private nonisolated static func runSyncOutput(_ path: String, _ args: [String]) -> String {
        runSyncResult(path, args).stdout
    }

    private nonisolated static func describeFritzBoxError(
        _ error: Error,
        host: String,
        usesAutoHost: Bool
    ) -> String {
        if let fritzBoxError = error as? FritzBoxError {
            switch fritzBoxError {
            case .invalidHost:
                return usesAutoHost
                    ? L10n.text("No Fritz!Box gateway detected. Set the router address manually.")
                    : L10n.text("Enter a valid Fritz!Box address.")
            case .invalidURL:
                return L10n.text("Enter a valid Fritz!Box address.")
            case .requestFailed(let statusCode):
                if let statusCode {
                    return L10n.format("Fritz!Box TR-064 request failed (HTTP %ld).", statusCode)
                }
                return L10n.text("Fritz!Box TR-064 request failed.")
            case .transport(let description):
                if usesAutoHost {
                    return L10n.format("Cannot reach Fritz!Box at %@. Set the router address manually if auto detection picked the wrong gateway.", host)
                }
                if !description.isEmpty {
                    return description
                }
                return L10n.format("Cannot reach Fritz!Box at %@.", host)
            case .parseError:
                return L10n.text("Fritz!Box returned an unexpected TR-064 response.")
            }
        }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return L10n.text("Fritz!Box did not respond in time.")
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost, .notConnectedToInternet:
                if usesAutoHost {
                    return L10n.format("Cannot reach Fritz!Box at %@. Set the router address manually if auto detection picked the wrong gateway.", host)
                }
                return L10n.format("Cannot reach Fritz!Box at %@.", host)
            default:
                break
            }
        }

        let message = (error as NSError).localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty {
            return message
        }
        return L10n.text("Cannot reach Fritz!Box.")
    }

    private nonisolated static func describeOpenWRTError(
        _ error: Error,
        host: String,
        usesAutoHost: Bool
    ) -> String {
        let autoHint = L10n.text("Auto uses the current default gateway. Set the OpenWRT address manually if that is a different router.")
        func withAutoHint(_ message: String) -> String { usesAutoHost ? "\(message) \(autoHint)" : message }

        if let openWRTError = error as? OpenWRTError {
            switch openWRTError {
            case .invalidURL:
                return usesAutoHost
                    ? "\(L10n.text("No OpenWRT gateway address is available.")) \(autoHint)"
                    : L10n.text("Enter a valid OpenWRT address or URL.")
            case .authFailed:
                return L10n.text("OpenWRT login failed. Check the router credentials.")
            case .ubusUnavailable:
                let unavailable = L10n.format("OpenWRT ubus is not available at %@.", host)
                return usesAutoHost
                    ? "\(unavailable) \(autoHint) \(L10n.text("Install the uhttpd-mod-ubus package if needed."))"
                    : "\(unavailable) \(L10n.text("Install the uhttpd-mod-ubus package and check the router address."))"
            case .httpStatus(let statusCode):
                if statusCode == 404 {
                    return withAutoHint(L10n.format("OpenWRT ubus was not found at %@.", host))
                }
                return L10n.format("OpenWRT request failed (HTTP %ld).", statusCode)
            case .rpcFailure(let code, let message):
                if code == 4 || code == 3 {
                    return usesAutoHost
                        ? "\(L10n.format("OpenWRT network status is not available on %@.", host)) \(autoHint)"
                        : L10n.text("OpenWRT network status is not available on this router.")
                }
                return L10n.format("OpenWRT returned an error: %@.", message)
            case .noWANDevice:
                return L10n.text("OpenWRT responded, but no WAN interface could be identified.")
            case .parseError:
                return L10n.text("OpenWRT returned an unexpected ubus response.")
            case .requestFailed(let urlError):
                return withAutoHint(RouterConnectionDiagnosis.transportMessage(
                    router: "OpenWRT", host: host, error: urlError, allowsHTTP: true
                ))
            }
        }

        if let urlError = error as? URLError {
            return withAutoHint(RouterConnectionDiagnosis.transportMessage(
                router: "OpenWRT", host: host, error: urlError, allowsHTTP: true
            ))
        }

        let message = (error as NSError).localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty {
            return message
        }
        return withAutoHint(L10n.text("Cannot reach OpenWRT."))
    }

    private nonisolated static func describeOPNsenseError(
        _ error: Error,
        host: String,
        usesAutoHost: Bool
    ) -> String {
        let autoHint = L10n.text("Auto uses the current default gateway. Set the OPNsense address manually if that is a different router.")
        func withAutoHint(_ message: String) -> String { usesAutoHost ? "\(message) \(autoHint)" : message }

        if let opnsenseError = error as? OPNsenseError {
            switch opnsenseError {
            case .invalidURL:
                return usesAutoHost
                    ? "\(L10n.text("No OPNsense gateway address is available.")) \(autoHint)"
                    : L10n.text("Enter a valid OPNsense address or URL.")
            case .authFailed:
                return L10n.text("OPNsense login failed. Check the API credentials.")
            case .httpStatus(let statusCode):
                if statusCode == 401 || statusCode == 403 {
                    return L10n.text("OPNsense authentication failed. Check the API key and secret.")
                }
                return L10n.format("OPNsense request failed (HTTP %ld).", statusCode)
            case .noWANInterface:
                return L10n.text("OPNsense responded, but no WAN interface could be identified.")
            case .parseError:
                return L10n.text("OPNsense returned an unexpected response.")
            case .requestFailed(let urlError):
                return withAutoHint(RouterConnectionDiagnosis.transportMessage(
                    router: "OPNsense", host: host, error: urlError, allowsHTTP: true
                ))
            }
        }

        if let urlError = error as? URLError {
            return withAutoHint(RouterConnectionDiagnosis.transportMessage(
                router: "OPNsense", host: host, error: urlError, allowsHTTP: true
            ))
        }

        let message = (error as NSError).localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isEmpty {
            return message
        }
        return withAutoHint(L10n.text("Cannot reach OPNsense."))
    }
}

struct CommandResult: Sendable {
    let terminationStatus: Int32
    let stdout: String
    let stderr: String

    var success: Bool {
        terminationStatus == 0
    }
}

extension NetworkMonitor: CWEventDelegate {
    /// CoreWLAN doesn't say which thread this arrives on, and everything it
    /// touches belongs to the main actor.
    nonisolated func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        Task { @MainActor [weak self] in self?.handleSSIDChange() }
    }

    private func handleSSIDChange() {
        lastWiFiDetailsRefresh = nil
        _cachedWifiInfo = [:]
        forceDetailRefresh = true
        netStatClient.setLocalNetworkClassifier(LocalNetworkClassifier.refreshShared())
        if detailMonitoringEnabled && !refreshInFlight {
            refresh()
        }
        evaluateDNSRules()
    }
}

// MARK: - Process Network Sampler

struct ProcessConnectionSnapshot: Equatable, Sendable {
    let id: String
    let name: String
    let source: ProcessTrafficSource
    let downloadBytes: UInt64
    let uploadBytes: UInt64
    /// Both ends on 127.0.0.0/8 or ::1 — local IPC, not network traffic.
    var isLoopback: Bool = false
    /// Numeric foreign address for TCP/UDP sockets; nil for wildcard (`*.*`) or kctl.
    var remoteHost: String? = nil
}

enum ProcessTrafficSource: Hashable, Sendable {
    case internetSocket
    case networkSource
}

enum ProcessStatisticsSample: Sendable {
    case directDeltas([String: (rx: UInt64, tx: UInt64)])
    case snapshot([String: ProcessConnectionSnapshot])
}

enum ProcessNetworkSampler {

    // PID→name cache: avoids repeated proc_pidpath + filesystem lookups.
    // Cleared every ~10 samples (caller resets via clearNameCache()).
    // Guarded by nameCacheLock: the statistics sampler, the Top Apps sampler,
    // and the Network Slice sampler all resolve names from
    // different background threads — unsynchronized Dictionary mutation
    // corrupts its storage and crashes (seen in the wild as EXC_BAD_ACCESS
    // in Dictionary.setValue). The lock also serializes pathBuffer use.
    private static let nameCacheLock = NSLock()
    private static var pidNameCache: [pid_t: String] = [:]
    private static var pidNameCacheAge: UInt64 = 0

    static func clearNameCacheIfNeeded() {
        nameCacheLock.lock()
        defer { nameCacheLock.unlock() }
        pidNameCacheAge &+= 1
        if pidNameCacheAge % 10 == 0 {
            pidNameCache.removeAll(keepingCapacity: true)
        }
    }

    static func cachedProcessName(for pid: pid_t) -> String {
        nameCacheLock.lock()
        defer { nameCacheLock.unlock() }
        if let cached = pidNameCache[pid] {
            return cached
        }

        let resolved = processName(for: pid) ?? "PID \(pid)"
        pidNameCache[pid] = resolved
        return resolved
    }

    /// Snapshot for Top Apps and the rx fallback: cumulative bytes per live
    /// socket from `netstat -n -b -v`.
    static func sampleConnections() -> [String: ProcessConnectionSnapshot] {
        clearNameCacheIfNeeded()
        return sampleConnectionsFromNetstat()
    }

    /// Historical app statistics are sampled from `netstat -n -b -v` socket
    /// snapshots, which the StatisticsManager diffs per connection into interval
    /// deltas.
    ///
    /// NetFluss never runs `nettop`. It subscribes to the kernel's per-flow
    /// statistics firehose on every invocation; running it in the background
    /// every few seconds pegged NetFluss's energy impact at ~100 in Activity
    /// Monitor, and on macOS 27 it costs >100% CPU even at its slowest cadence.
    /// `netstat` is a cheap
    /// one-shot socket-table dump. Per-connection diffing stays accurate because
    /// the first snapshot establishes a baseline, so only genuinely new (short-
    /// lived, opened-within-the-interval) connections count their full bytes.
    static func sampleStatisticsAppTraffic() -> ProcessStatisticsSample {
        clearNameCacheIfNeeded()
        return .snapshot(sampleConnectionsFromNetstat())
    }

    private static func sampleConnectionsFromNetstat() -> [String: ProcessConnectionSnapshot] {
        parseNetstat(runNetstat(), processName: cachedProcessName(for:))
    }

    /// Parses `netstat -n -b -v` into cumulative bytes per live socket and per
    /// `com.apple.netsrc` control socket (how Safari/WebKit traffic shows up).
    static func parseNetstat(
        _ output: String,
        processName: (pid_t) -> String
    ) -> [String: ProcessConnectionSnapshot] {
        var connections: [String: ProcessConnectionSnapshot] = [:]

        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 8 else { continue }
            let proto = String(parts[0])
            let isTCP = proto.hasPrefix("tcp")
            let isUDP = proto.hasPrefix("udp")
            let isNetworkSource = proto == "kctl" && parts.last == "com.apple.netsrc"
            guard isTCP || isUDP || isNetworkSource else { continue }

            // TCP:  proto recv-q send-q local foreign STATE rxbytes txbytes ...
            // UDP:  proto recv-q send-q local foreign rxbytes txbytes ...
            // KCTL: proto recv-q send-q rxbytes txbytes rhiwat shiwat process:pid ... unit id service
            let rxIndex: Int
            let txIndex: Int
            let source: ProcessTrafficSource
            if isTCP {
                rxIndex = 6
                txIndex = 7
                source = .internetSocket
            } else if isUDP {
                rxIndex = 5
                txIndex = 6
                source = .internetSocket
            } else {
                rxIndex = 3
                txIndex = 4
                source = .networkSource
            }
            guard txIndex < parts.count,
                  let rx = UInt64(parts[rxIndex]),
                  let tx = UInt64(parts[txIndex]),
                  rx > 0 || tx > 0 else { continue }

            // Locate the PID. Two formats exist across macOS versions:
            //   macOS 26+: "name:pid" token appended to the line (the name is
            //              truncated and may contain spaces: "Browser Helper (:82406")
            //   macOS 15:  dedicated numeric column at rxIndex + 4
            //              (proto recv-q send-q local foreign [state] rx tx rhiwat shiwat pid …)
            // IPv6 address tokens (e.g. "2a02:810a:912:d5.57207") are excluded from the
            // token search because their last colon-suffix contains a dot, so Int32 parsing fails.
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

            let name = processName(pid)

            let connectionID: String
            var isLoopback = false
            var remoteHost: String? = nil
            if isNetworkSource, parts.count >= 19 {
                connectionID = [
                    proto,
                    String(pid),
                    String(parts[16]),
                    String(parts[17]),
                    String(parts[18])
                ].joined(separator: "|")
            } else {
                connectionID = [
                    proto,
                    String(parts[3]),
                    String(parts[4]),
                    String(pid)
                ].joined(separator: "|")
                isLoopback = !isNetworkSource &&
                    isLoopbackEndpoint(parts[3]) && isLoopbackEndpoint(parts[4])
                if !isNetworkSource {
                    remoteHost = endpointHost(parts[4])
                }
            }

            connections[connectionID] = ProcessConnectionSnapshot(
                id: connectionID,
                name: name,
                source: source,
                downloadBytes: rx,
                uploadBytes: tx,
                isLoopback: isLoopback,
                remoteHost: remoteHost
            )
        }
        return connections
    }

    /// `127.0.0.1.8080`, `::1.631`; a wildcard foreign end (`*.*`) of a
    /// socket bound to loopback counts too.
    private static func isLoopbackEndpoint(_ endpoint: Substring) -> Bool {
        endpoint.hasPrefix("127.") || endpoint.hasPrefix("::1.") || endpoint == "*.*"
    }

    /// Extracts the numeric host part of a netstat `address.port` token,
    /// stripping any IPv6 `%zone` and returning nil for wildcards (`*.*`).
    private static func endpointHost(_ token: Substring) -> String? {
        guard let lastDot = token.lastIndex(of: ".") else { return nil }
        var host = token[..<lastDot]
        if host == "*" || host.isEmpty { return nil }
        if let percent = host.firstIndex(of: "%") {
            host = host[..<percent]
        }
        return host.isEmpty ? nil : String(host)
    }

    /// Aggregate per-connection deltas back to app names.
    static func appDeltas(
        current: [String: ProcessConnectionSnapshot],
        previous: [String: ProcessConnectionSnapshot],
        excludeLocal: LocalNetworkClassifier? = nil
    ) -> [String: (rx: UInt64, tx: UInt64)] {
        var totals: [String: [ProcessTrafficSource: (rx: UInt64, tx: UInt64)]] = [:]
        var appsWithExcludedLocalTraffic: Set<String> = []

        for connection in current.values {
            let previousConnection = previous[connection.id]
            let rxDelta: UInt64
            let txDelta: UInt64
            if let previousConnection {
                rxDelta = delta(current: connection.downloadBytes, previous: previousConnection.downloadBytes)
                txDelta = delta(current: connection.uploadBytes, previous: previousConnection.uploadBytes)
            } else {
                // A socket opened since the last snapshot: all of its bytes are new.
                rxDelta = connection.downloadBytes
                txDelta = connection.uploadBytes
            }
            guard rxDelta > 0 || txDelta > 0 else { continue }

            if let excludeLocal, let remoteHost = connection.remoteHost,
               excludeLocal.isLocalAddress(remoteHost) {
                appsWithExcludedLocalTraffic.insert(connection.name)
                continue
            }

            var sourceTotals = totals[connection.name] ?? [:]
            let existing = sourceTotals[connection.source] ?? (rx: 0, tx: 0)
            sourceTotals[connection.source] = (
                rx: existing.rx + rxDelta,
                tx: existing.tx + txDelta
            )
            totals[connection.name] = sourceTotals
        }

        var selectedTotals: [String: (rx: UInt64, tx: UInt64)] = [:]
        selectedTotals.reserveCapacity(totals.count)

        for (name, sourceTotals) in totals {
            let socketTotals = sourceTotals[.internetSocket] ?? (rx: 0, tx: 0)
            let networkSourceTotals = sourceTotals[.networkSource] ?? (rx: 0, tx: 0)
            let socketBytes = socketTotals.rx + socketTotals.tx
            let networkSourceBytes = networkSourceTotals.rx + networkSourceTotals.tx
            if appsWithExcludedLocalTraffic.contains(name) {
                // Do not let an unclassified com.apple.netsrc aggregate pull excluded LAN bytes back in.
                if socketBytes > 0 { selectedTotals[name] = socketTotals }
            } else {
                selectedTotals[name] = networkSourceBytes > socketBytes ? networkSourceTotals : socketTotals
            }
        }

        return selectedTotals
    }

    /// Convert app delta totals into per-second rates, sorted by total traffic.
    static func rates(
        from deltas: [String: (rx: UInt64, tx: UInt64)],
        elapsed: Double,
        limit: Int
    ) -> [AppTraffic] {
        var apps: [AppTraffic] = []

        for (name, deltaTotals) in deltas {
            let rxRate = Double(deltaTotals.rx) / elapsed
            let txRate = Double(deltaTotals.tx) / elapsed
            guard rxRate > 0 || txRate > 0 else { continue }
            apps.append(AppTraffic(id: name, name: name, rxRateBps: rxRate, txRateBps: txRate))
        }

        return apps
            .sorted { ($0.rxRateBps + $0.txRateBps) > ($1.rxRateBps + $1.txRateBps) }
            .prefix(limit)
            .map { $0 }
    }

    private static func delta(current: UInt64, previous: UInt64?) -> UInt64 {
        guard let previous else { return current }
        return current >= previous ? current - previous : current
    }

    // MARK: - Helpers

    /// `-l` prints full IPv6 addresses instead of truncating them to 16 chars.
    static let netstatArguments = ["-n", "-b", "-v", "-l"]

    private static func runNetstat() -> String {
        ProcessRunner.run("/usr/sbin/netstat", netstatArguments).stdoutText
    }

    /// Best-effort process name: tries full path (for clean app names), falls back to proc_name.
    /// Uses a shared buffer to avoid per-call heap allocations.
    private static var pathBuffer = [CChar](repeating: 0, count: Int(PATH_MAX) * 4)

    private static func processName(for pid: pid_t) -> String? {
        let pathLen = pathBuffer.withUnsafeMutableBytes {
            proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
        }
        if pathLen > 0 {
            let path = pathBuffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            if let appBundleName = enclosingAppBundleName(from: path) {
                return normalizedProcessName(appBundleName, path: path)
            }
            if let appName = runningApplicationName(for: pid) {
                return normalizedProcessName(appName, path: path)
            }
            let url = URL(fileURLWithPath: path)
            let name = url.deletingPathExtension().lastPathComponent
            if !name.isEmpty { return normalizedProcessName(name, path: path) }
        }

        if let appName = runningApplicationName(for: pid) {
            return normalizedProcessName(appName, path: nil)
        }

        var nameBuf = [CChar](repeating: 0, count: 1024)
        let nameLen = nameBuf.withUnsafeMutableBytes {
            proc_name(pid, $0.baseAddress, UInt32($0.count))
        }
        guard nameLen > 0 else { return nil }
        return nameBuf.withUnsafeBufferPointer { normalizedProcessName(String(cString: $0.baseAddress!), path: nil) }
    }

    private static func enclosingAppBundleName(from path: String) -> String? {
        // Strip .app bundle path: ".../Safari.app/Contents/MacOS/Safari" → "Safari"
        guard let appRange = path.range(of: ".app/", options: .caseInsensitive) else { return nil }
        let appPath = String(path[path.startIndex..<appRange.lowerBound])
        if let lastSlash = appPath.lastIndex(of: "/") {
            let name = String(appPath[appPath.index(after: lastSlash)...])
            if !name.isEmpty { return name }
        }
        let name = appPath.isEmpty ? "" : (appPath as NSString).lastPathComponent
        return name.isEmpty ? nil : name
    }

    private static func runningApplicationName(for pid: pid_t) -> String? {
        guard let app = NSRunningApplication(processIdentifier: pid),
              var name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty
        else {
            return nil
        }

        for suffix in [" Networking", " Web Content", " GPU"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
            break
        }

        return name.isEmpty ? nil : name
    }

    private static func normalizedProcessName(_ rawName: String, path: String?) -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return rawName }

        if name == "Safari" || name.hasPrefix("Safari ") || name.hasPrefix("com.apple.Safari.") {
            return "Safari"
        }

        if let path,
           path.contains("/SafariSafeBrowsing.framework/") || path.contains("/SafariShared.framework/") {
            return "Safari"
        }

        return name
    }
}

// MARK: - Interface Sampler

enum InterfaceSampler {
    static func fetchSamples() -> [InterfaceSample] {
        let routeSamples = fetchSamplesViaRoutingTable()
        if !routeSamples.isEmpty {
            return routeSamples
        }

        return fetchSamplesViaGetifaddrs()
    }

    private static func fetchSamplesViaRoutingTable() -> [InterfaceSample] {
        // getifaddrs(AF_LINK) only exposes `if_data`, whose byte counters are
        // 32-bit on macOS. Fast LAN transfers can wrap those counters and make
        // receive/upload rates collapse to zero. NET_RT_IFLIST2 exposes
        // `if_msghdr2.ifm_data` with 64-bit interface counters.
        var mib = [
            Int32(CTL_NET),
            Int32(PF_ROUTE),
            0,
            0,
            Int32(NET_RT_IFLIST2),
            0
        ]

        var length: size_t = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0,
              length > 0 else {
            return []
        }

        var buffer = [UInt8](repeating: 0, count: length)
        let sysctlResult = buffer.withUnsafeMutableBytes { rawBuffer -> Int32 in
            guard let baseAddress = rawBuffer.baseAddress else { return -1 }
            return sysctl(&mib, u_int(mib.count), baseAddress, &length, nil, 0)
        }
        guard sysctlResult == 0 else { return [] }

        var samples: [InterfaceSample] = []
        samples.reserveCapacity(16)

        buffer.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }

            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let messageHeader = baseAddress
                    .advanced(by: offset)
                    .assumingMemoryBound(to: if_msghdr.self)
                    .pointee

                let messageLength = Int(messageHeader.ifm_msglen)
                guard messageLength > 0, offset + messageLength <= length else { break }
                defer { offset += messageLength }

                guard messageHeader.ifm_type == UInt8(RTM_IFINFO2),
                      messageLength >= MemoryLayout<if_msghdr2>.size else {
                    continue
                }

                let interfaceMessage = baseAddress
                    .advanced(by: offset)
                    .assumingMemoryBound(to: if_msghdr2.self)
                    .pointee

                guard let name = interfaceName(for: interfaceMessage.ifm_index) else {
                    continue
                }

                let sample = InterfaceSample(
                    name: name,
                    flags: UInt32(interfaceMessage.ifm_flags),
                    rxBytes: interfaceMessage.ifm_data.ifi_ibytes,
                    txBytes: interfaceMessage.ifm_data.ifi_obytes,
                    baudrate: interfaceMessage.ifm_data.ifi_baudrate
                )
                samples.append(sample)
            }
        }

        return samples
    }

    private static func fetchSamplesViaGetifaddrs() -> [InterfaceSample] {
        var samples: [InterfaceSample] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }

        defer { freeifaddrs(pointer) }

        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let addr = current?.pointee {
            defer { current = addr.ifa_next }

            guard let sa = addr.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK) else { continue }
            guard let data = addr.ifa_data else { continue }

            let ifdata = data.assumingMemoryBound(to: if_data.self).pointee
            let name = String(cString: addr.ifa_name)

            let sample = InterfaceSample(
                name: name,
                flags: addr.ifa_flags,
                rxBytes: UInt64(ifdata.ifi_ibytes),
                txBytes: UInt64(ifdata.ifi_obytes),
                baudrate: UInt64(ifdata.ifi_baudrate)
            )
            samples.append(sample)
        }

        return samples
    }

    private static func interfaceName(for index: UInt16) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))
        let resolved = buffer.withUnsafeMutableBufferPointer {
            if_indextoname(UInt32(index), $0.baseAddress)
        }
        guard resolved != nil else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else { return "" }
            return String(cString: baseAddress)
        }
    }

    struct InterfaceInfo: Equatable, Sendable {
        let type: AdapterType
        let displayName: String
    }

    static func interfaceInfo() -> [String: InterfaceInfo] {
        guard let list = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var map: [String: InterfaceInfo] = [:]
        for iface in list {
            guard let bsdName = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
            let type: AdapterType
            if let scType = SCNetworkInterfaceGetInterfaceType(iface) {
                if CFEqual(scType, kSCNetworkInterfaceTypeIEEE80211) {
                    type = .wifi
                } else if CFEqual(scType, kSCNetworkInterfaceTypeEthernet) {
                    type = .ethernet
                } else {
                    type = .other
                }
            } else {
                type = .other
            }
            let displayName = SCNetworkInterfaceGetLocalizedDisplayName(iface) as String? ?? bsdName
            map[bsdName] = InterfaceInfo(type: type, displayName: displayName)
        }
        return map
    }

    struct WifiInfo: Equatable, Sendable {
        let mode: String
        let txRate: Double
        let ssid: String?
        let detail: WifiDetail
    }

    static func wifiInfo() -> [String: WifiInfo] {
        let client = CWWiFiClient.shared()
        guard let interfaces = client.interfaces() else { return [:] }
        var map: [String: WifiInfo] = [:]
        for iface in interfaces {
            guard let name = iface.interfaceName else { continue }
            let mode = wifiModeString(for: iface)
            let rate = iface.transmitRate()
            let ssid = iface.ssid()
            let channel = iface.wlanChannel()
            let detail = WifiDetail(
                phyMode: phyModeString(iface.activePHYMode()),
                security: securityString(iface.security()),
                channelNumber: channel.map { Int($0.channelNumber) },
                channelWidth: channel.map { channelWidthString($0.channelWidth) },
                rssi: Int(iface.rssiValue()),
                noise: Int(iface.noiseMeasurement()),
                bssid: iface.bssid()
            )
            map[name] = WifiInfo(mode: mode, txRate: rate, ssid: ssid, detail: detail)
        }
        return map
    }

    static func wifiModeString(for iface: CWInterface) -> String {
        let band = iface.wlanChannel()?.channelBand
        switch band {
        case .band6GHz?: return "Wi-Fi (6 GHz)"
        case .band5GHz?: return "Wi-Fi (5 GHz)"
        case .band2GHz?: return "Wi-Fi (2.4 GHz)"
        default: return "Wi-Fi"
        }
    }

    private static func phyModeString(_ mode: CWPHYMode) -> String {
        switch mode.rawValue {
        case CWPHYMode.modeNone.rawValue: return "None"
        case CWPHYMode.mode11a.rawValue: return "802.11a"
        case CWPHYMode.mode11b.rawValue: return "802.11b"
        case CWPHYMode.mode11g.rawValue: return "802.11g"
        case CWPHYMode.mode11n.rawValue: return "Wi-Fi 4 (802.11n)"
        case CWPHYMode.mode11ac.rawValue: return "Wi-Fi 5 (802.11ac)"
        case CWPHYMode.mode11ax.rawValue: return "Wi-Fi 6 (802.11ax)"
        case 7: return "Wi-Fi 7 (802.11be)"
        default: return "Unknown"
        }
    }

    private static func securityString(_ security: CWSecurity) -> String {
        switch security {
        case .none: return "Open"
        case .WEP: return "WEP"
        case .wpaPersonal: return "WPA Personal"
        case .wpaPersonalMixed: return "WPA/WPA2 Personal"
        case .wpa2Personal: return "WPA2 Personal"
        case .personal: return "WPA3 Personal"
        case .wpa3Personal: return "WPA3 Personal"
        case .wpa3Transition: return "WPA2/WPA3 Personal"
        case .dynamicWEP: return "Dynamic WEP"
        case .wpaEnterprise: return "WPA Enterprise"
        case .wpaEnterpriseMixed: return "WPA/WPA2 Enterprise"
        case .wpa2Enterprise: return "WPA2 Enterprise"
        case .enterprise: return "WPA3 Enterprise"
        case .wpa3Enterprise: return "WPA3 Enterprise"
        case .OWE: return "OWE"
        case .oweTransition: return "OWE Transition"
        case .unknown: return "Unknown"
        @unknown default: return "Unknown"
        }
    }

    private static func channelWidthString(_ width: CWChannelWidth) -> String {
        switch width {
        case .width20MHz: return "20 MHz"
        case .width40MHz: return "40 MHz"
        case .width80MHz: return "80 MHz"
        case .width160MHz: return "160 MHz"
        case .widthUnknown: return "Unknown"
        @unknown default: return "Unknown"
        }
    }

    static func rate(current: UInt64, previous: UInt64?, deltaTime: Double) -> Double {
        guard let previous, deltaTime > 0 else { return 0 }
        let delta = current >= previous ? current - previous : 0
        let rate = Double(delta) / deltaTime
        // A reset counter gives 0 above; a jump this size can only be a glitch,
        // such as the 32-bit getifaddrs fallback answering for one sample.
        return rate <= maxPlausibleBytesPerSecond ? rate : 0
    }

    /// About 400 Gbit/s, well beyond any interface a Mac has.
    private static let maxPlausibleBytesPerSecond: Double = 50_000_000_000

    static func defaultGatewayIP(store: SCDynamicStore? = nil) -> String {
        let s = store ?? SCDynamicStoreCreate(nil, "NetFluss" as CFString, nil, nil)
        // IPv6-only networks have no IPv4 entity, and no gateway would read as a
        // dead link.
        for (entity, routerKey) in [(kSCEntNetIPv4, kSCPropNetIPv4Router), (kSCEntNetIPv6, kSCPropNetIPv6Router)] {
            let key = SCDynamicStoreKeyCreateNetworkGlobalEntity(nil, kSCDynamicStoreDomainState, entity)
            if let dict = SCDynamicStoreCopyValue(s, key) as? [String: Any],
               let router = dict[routerKey as String] as? String,
               !router.isEmpty {
                return router
            }
        }
        return "—"
    }

    /// The address of the interface carrying the traffic. `preferring` matters on
    /// a Mac with both Ethernet and Wi-Fi up, where `en0` is usually the idle one.
    static func primaryInternalIP(preferring preferred: String? = nil) -> String {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return "—" }
        defer { freeifaddrs(pointer) }

        var wifiDefault: String?
        var fallback: String?
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = current?.pointee {
            defer { current = entry.ifa_next }
            guard let sa = entry.ifa_addr,
                  sa.pointee.sa_family == UInt8(AF_INET),
                  (entry.ifa_flags & UInt32(IFF_UP)) != 0,
                  (entry.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len),
                              &hostname, socklen_t(NI_MAXHOST),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = hostname.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            guard !ip.isEmpty, ip != "0.0.0.0", !ip.hasPrefix("169.254") else { continue }
            let ifName = String(cString: entry.ifa_name)
            if ifName == preferred { return ip }
            if ifName == "en0" { wifiDefault = ip }
            if fallback == nil { fallback = ip }
        }
        return wifiDefault ?? fallback ?? "—"
    }
}
