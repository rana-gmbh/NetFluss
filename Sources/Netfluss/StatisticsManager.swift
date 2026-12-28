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

import AppKit
import Combine
import Foundation

@MainActor
final class StatisticsManager: ObservableObject {
    private enum Constants {
        // App bytes come from the kernel-statistics client, which adds them up
        // continuously; this is how often they are collected and stored. Only
        // when the client is unavailable does a sample spawn `netstat` and parse
        // its (~185 KB) output. These are historical rollups, not live data.
        static let appSamplingInterval: TimeInterval = 20
        static let lowPowerAppSamplingInterval: TimeInterval = 60
        /// Skip an app sample unless at least this many bytes moved since the last
        /// one, so idle periods spawn no netstat and write nothing. The client
        /// keeps adding up meanwhile, so skipped bytes are collected later.
        static let appSampleByteThreshold: UInt64 = 256 * 1024
        /// Clash API poll cadence (issue #61). Short, because a connection that
        /// opens and closes between two polls can only be counted in the
        /// unattributed bucket, never against the node that carried it. This is
        /// an HTTP GET to a loopback port, not a process spawn, so it is far
        /// cheaper than the app sampler above.
        static let nodeSamplingInterval: TimeInterval = 3
        static let lowPowerNodeSamplingInterval: TimeInterval = 10
        /// More than any interface NetFluss can sit on moves in a second (about
        /// 400 Gbit/s). A larger jump is a counter glitch, and counting it would
        /// sit in the history for good.
        static let maxPlausibleBytesPerSecond: Double = 50_000_000_000
    }

    @Published private(set) var report: StatisticsReport?
    @Published private(set) var isLoading = false
    @Published private(set) var isShowingSampleData = false
    @Published private(set) var usageSummary: StatisticsUsageSummary = .empty
    /// Localized reason the last Clash API poll failed, or nil while it works.
    @Published private(set) var proxyNodeError: String?

    private let monitor: NetworkMonitor
    private let store: StatisticsStore
    private var sampleStore: StatisticsStore?
    private var cancellables: Set<AnyCancellable> = []
    private var previousAdapterSnapshot: [String: (downloadBytes: UInt64, uploadBytes: UInt64)] = [:]
    private var previousAdapterSnapshotAt: Date?
    private var previousAppSnapshot: [String: ProcessConnectionSnapshot] = [:]
    private var previousAppSampleTime: Date?
    /// Adapter bytes seen since the last app sample; gates the netstat spawn.
    private var bytesSinceLastAppSample: UInt64 = 0
    private let appSamplingQueue = DispatchQueue(label: "com.local.netfluss.statistics.apps", qos: .utility)
    private var appSamplingTimer: DispatchSourceTimer?
    private var appSamplingInFlight = false
    private var nodeSamplingTimer: DispatchSourceTimer?
    private var nodeSamplingInFlight = false
    private var nodeAccumulator = ClashNodeAccumulator()
    private var nodeSamplingHost: String?
    /// The controller secret is read from the Keychain, which is a synchronous
    /// call; at a 3-second cadence it has no business running on every tick.
    /// Cleared whenever the credential may have changed, so the next poll
    /// re-reads it.
    private var cachedProxyNodeSecret: String?
    private let nodeSamplingQueue = DispatchQueue(label: "com.local.netfluss.statistics.nodes", qos: .utility)
    private var currentRange: StatisticsRange = .last24Hours
    private var currentCustomStart: Date?
    private var currentCustomEnd: Date?
    private var reportToken = 0

    /// `archiveURL` is for tests, which must not open the user's statistics.
    init(monitor: NetworkMonitor, archiveURL: URL? = nil) {
        self.monitor = monitor
        self.store = StatisticsStore(url: archiveURL ?? Self.storageURL())

        monitor.$adapters
            .receive(on: DispatchQueue.main)
            .sink { [weak self] adapters in
                self?.ingestAdapterSnapshot(adapters)
            }
            .store(in: &cancellables)

        // A Mac that never wakes (flat battery, forced restart) would otherwise
        // lose whatever accumulated since the last timed save.
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [store] _ in
                Task.detached(priority: .utility) { await store.flush(force: true) }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .routerCredentialsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.cachedProxyNodeSecret = nil
            }
            .store(in: &cancellables)

        applyPreferences()

        if Self.sampleDataEnabledForLaunch {
            enableSampleData()
        }
    }

    var monitoredNetwork: NetworkMonitor { monitor }
    var sampleDataControlsEnabled: Bool { Self.sampleDataEnabledForLaunch }

    func applyPreferences() {
        let collectApps = statisticsEnabled && appStatisticsEnabled
        monitor.flowStatistics.setDemand(.statistics, collectApps)
        if collectApps {
            startAppSampling()
        } else {
            stopAppSampling()
        }

        // A changed controller address invalidates the carried connection state:
        // ids from the old instance would read as brand-new connections and
        // their whole cumulative counters would be billed to a node at once.
        if nodeSamplingHost != proxyNodeHost {
            nodeSamplingHost = proxyNodeHost
            nodeAccumulator.reset()
            cachedProxyNodeSecret = nil
        }
        if statisticsEnabled && proxyNodeStatisticsEnabled {
            startNodeSampling()
        } else {
            stopNodeSampling()
        }

        if !statisticsEnabled {
            previousAdapterSnapshot = snapshotMap(from: monitor.adapters)
            usageSummary = .empty
        }
        if !appStatisticsEnabled {
            previousAppSnapshot = [:]
            previousAppSampleTime = nil
        }

        if usageSummaryLive {
            refreshUsageSummary()
        }
    }

    func loadReport(for range: StatisticsRange) {
        currentRange = range
        currentCustomStart = nil
        currentCustomEnd = nil
        isLoading = true
        reportToken &+= 1
        let token = reportToken

        let customAdapterNames = Self.loadAdapterNames()
        let hiddenApps = Set(UserDefaults.standard.stringArray(forKey: "hiddenApps") ?? [])
        let activeStore = isShowingSampleData ? (sampleStore ?? store) : store
        let excludeTunnels = excludeTunnelsFromTotals

        Task { [activeStore] in
            let report = await activeStore.report(
                for: range,
                now: Date(),
                customAdapterNames: customAdapterNames,
                hiddenApps: hiddenApps,
                excludeTunnels: excludeTunnels
            )
            await MainActor.run {
                // Another range may have been chosen meanwhile.
                guard token == self.reportToken else { return }
                self.report = report
                self.isLoading = false
            }
        }
    }

    func loadReport(customStart: Date, customEnd: Date) {
        currentCustomStart = customStart
        currentCustomEnd = customEnd
        isLoading = true
        reportToken &+= 1
        let token = reportToken

        let customAdapterNames = Self.loadAdapterNames()
        let hiddenApps = Set(UserDefaults.standard.stringArray(forKey: "hiddenApps") ?? [])
        let activeStore = isShowingSampleData ? (sampleStore ?? store) : store
        let excludeTunnels = excludeTunnelsFromTotals

        Task { [activeStore] in
            let report = await activeStore.report(
                customStart: customStart,
                customEnd: customEnd,
                now: Date(),
                customAdapterNames: customAdapterNames,
                hiddenApps: hiddenApps,
                excludeTunnels: excludeTunnels
            )
            await MainActor.run {
                // Another range may have been chosen meanwhile.
                guard token == self.reportToken else { return }
                self.report = report
                self.isLoading = false
            }
        }
    }

    func refreshCurrentReport() {
        if let currentCustomStart, let currentCustomEnd {
            loadReport(customStart: currentCustomStart, customEnd: currentCustomEnd)
        } else {
            loadReport(for: currentRange)
        }
    }

    /// Recompute the popover "Data Usage" summary from the live store (never the
    /// sample-data preview). Token-guarded so an older async result can't clobber a
    /// newer one. Resets to empty when collection is off.
    func refreshUsageSummary() {
        guard statisticsEnabled else {
            usageSummary = .empty
            return
        }
        usageSummaryToken &+= 1
        let token = usageSummaryToken
        let excludeTunnels = excludeTunnelsFromTotals
        Task { [store, weak self] in
            let summary = await store.usageSummary(now: Date(), excludeTunnels: excludeTunnels)
            await MainActor.run {
                guard let self, token == self.usageSummaryToken else { return }
                self.usageSummary = summary
            }
        }
    }

    func enableSampleData() {
        sampleStore = StatisticsStore(archive: StatisticsDemoData.makeArchive(now: Date()))
        isShowingSampleData = true
        refreshCurrentReport()
    }

    func disableSampleData() {
        sampleStore = nil
        isShowingSampleData = false
        refreshCurrentReport()
    }

    func profileStatistics() async -> ProfileHistory.Statistics {
        await store.profileStatistics()
    }

    func importProfileStatistics(_ statistics: ProfileHistory.Statistics, includeApps: Bool) async {
        await store.importProfileStatistics(statistics, includeApps: includeApps)
        refreshCurrentReport()
        refreshUsageSummary()
    }

    func flushSynchronously() {
        let group = DispatchGroup()
        group.enter()
        Task.detached { [store] in
            await store.flush(force: true)
            group.leave()
        }
        _ = group.wait(timeout: .now() + 2.0)
    }

    private var statisticsEnabled: Bool {
        UserDefaults.standard.bool(forKey: "collectStatistics")
    }

    private var appStatisticsEnabled: Bool {
        statisticsEnabled && UserDefaults.standard.bool(forKey: "collectAppStatistics")
    }

    private var proxyNodeStatisticsEnabled: Bool {
        statisticsEnabled && UserDefaults.standard.bool(forKey: "collectProxyNodeStatistics")
    }

    private var proxyNodeHost: String {
        let host = UserDefaults.standard.string(forKey: "clashAPIHost") ?? ""
        return host.isEmpty ? "127.0.0.1:\(ClashAPIMonitor.defaultPort)" : host
    }

    /// Whether the popover section is currently on screen (popover shown or
    /// pinned window visible). Set from `StatusBarController.updateDetailMonitoring`.
    private var liveSummaryActive = false

    /// Monotonic token so a slow async recompute can't overwrite a newer summary.
    private var usageSummaryToken = 0

    /// True only while the Data Usage section is on screen AND history collection
    /// is on AND the section is enabled — gates the per-tick recompute so a hidden
    /// or closed section costs nothing.
    private var usageSummaryLive: Bool {
        liveSummaryActive && statisticsEnabled && UserDefaults.standard.bool(forKey: "showUsageSummary")
    }

    /// Whether tunnel/VPN adapters are excluded from totals — mirrors the live
    /// Download/Upload totals so the popover's figures agree.
    private var excludeTunnelsFromTotals: Bool {
        UserDefaults.standard.bool(forKey: "excludeTunnelAdaptersFromTotals")
    }

    /// Called when the popover / pinned window becomes visible or hidden. On
    /// becoming visible, refresh immediately so the numbers are current.
    func setLiveSummaryActive(_ active: Bool) {
        guard active != liveSummaryActive else { return }
        liveSummaryActive = active
        if active { refreshUsageSummary() }
    }

    private func ingestAdapterSnapshot(_ adapters: [AdapterStatus]) {
        let currentSnapshot = snapshotMap(from: adapters)
        let now = Date()
        let elapsed = max(now.timeIntervalSince(previousAdapterSnapshotAt ?? now), 1)
        defer { previousAdapterSnapshotAt = now }
        guard statisticsEnabled else {
            previousAdapterSnapshot = currentSnapshot
            return
        }
        guard !previousAdapterSnapshot.isEmpty else {
            previousAdapterSnapshot = currentSnapshot
            return
        }

        let deltas = adapters.compactMap { adapter -> StatisticsAdapterDelta? in
            let previous = previousAdapterSnapshot[adapter.id]
            let downloadDelta = delta(current: adapter.rxBytes, previous: previous?.downloadBytes, elapsed: elapsed)
            let uploadDelta = delta(current: adapter.txBytes, previous: previous?.uploadBytes, elapsed: elapsed)
            guard downloadDelta > 0 || uploadDelta > 0 else { return nil }
            return StatisticsAdapterDelta(
                id: adapter.id,
                displayName: adapter.displayName,
                downloadBytes: downloadDelta,
                uploadBytes: uploadDelta
            )
        }

        previousAdapterSnapshot = currentSnapshot
        bytesSinceLastAppSample &+= deltas.reduce(UInt64(0)) { $0 &+ $1.downloadBytes &+ $1.uploadBytes }
        guard !deltas.isEmpty else { return }

        // History collection runs continuously regardless of visibility; the
        // on-screen Data Usage summary is refreshed separately (visibility-gated).
        Task.detached(priority: .utility) { [store] in
            await store.recordAdapterDeltas(deltas, at: Date())
        }
        if usageSummaryLive {
            refreshUsageSummary()
        }
    }

    private func startAppSampling() {
        guard appSamplingTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: appSamplingQueue)
        let interval = ProcessInfo.processInfo.isLowPowerModeEnabled
            ? Constants.lowPowerAppSamplingInterval
            : Constants.appSamplingInterval
        let leeway = DispatchTimeInterval.seconds(Int(interval / 6))
        timer.schedule(deadline: .now() + 5.0, repeating: interval, leeway: leeway)
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.runAppSampleIfNeeded()
            }
        }
        timer.resume()
        appSamplingTimer = timer
    }

    // MARK: - Proxy node sampling (Clash API, issue #61)

    private func startNodeSampling() {
        guard nodeSamplingTimer == nil else { return }

        let timer = DispatchSource.makeTimerSource(queue: nodeSamplingQueue)
        let interval = ProcessInfo.processInfo.isLowPowerModeEnabled
            ? Constants.lowPowerNodeSamplingInterval
            : Constants.nodeSamplingInterval
        timer.schedule(deadline: .now() + 1.0, repeating: interval, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.runNodeSampleIfNeeded()
            }
        }
        timer.resume()
        nodeSamplingTimer = timer
    }

    private func stopNodeSampling() {
        nodeSamplingTimer?.cancel()
        nodeSamplingTimer = nil
        nodeSamplingInFlight = false
        nodeAccumulator.reset()
        cachedProxyNodeSecret = nil
        if proxyNodeError != nil { proxyNodeError = nil }
    }

    private func runNodeSampleIfNeeded() {
        guard proxyNodeStatisticsEnabled, !nodeSamplingInFlight else { return }
        nodeSamplingInFlight = true

        let host = proxyNodeHost
        let secret: String
        if let cached = cachedProxyNodeSecret {
            secret = cached
        } else {
            secret = Self.loadProxyNodeSecret()
            cachedProxyNodeSecret = secret
        }

        Task { [weak self] in
            let sampleTime = Date()
            let result: Result<ClashConnectionsSnapshot, Error>
            do {
                result = .success(try await ClashAPIMonitor.fetchConnections(host: host, secret: secret))
            } catch {
                result = .failure(error)
            }

            guard let self else { return }
            self.nodeSamplingInFlight = false
            guard self.proxyNodeStatisticsEnabled else { return }

            switch result {
            case .failure(let error):
                // A failed poll leaves a hole of unknown length. Dropping the
                // carried state means the next success re-baselines instead of
                // billing the whole gap to whichever connections survived it.
                self.nodeAccumulator.reset()
                // A rejected secret is the one failure a user fixes while this
                // is running, so drop the cached copy and pick up the new one.
                if case ClashAPIError.authFailed = error {
                    self.cachedProxyNodeSecret = nil
                }
                self.setProxyNodeError(Self.describe(error))

            case .success(let snapshot):
                if self.proxyNodeError != nil { self.proxyNodeError = nil }
                let deltas = self.nodeAccumulator.consume(snapshot)
                guard !deltas.isEmpty else { return }
                Task.detached(priority: .utility) { [store] in
                    await store.recordNodeDeltas(deltas, at: sampleTime)
                }
            }
        }
    }

    private func setProxyNodeError(_ message: String) {
        if proxyNodeError != message { proxyNodeError = message }
    }

    private static func loadProxyNodeSecret() -> String {
        VPNCredentialStore().load(account: Self.proxyNodeSecretAccount)?.password ?? ""
    }

    static let proxyNodeSecretAccount = "clash-api-secret"

    static func describe(_ error: Error) -> String {
        guard let apiError = error as? ClashAPIError else {
            return L10n.text("Could not read the proxy controller.")
        }
        switch apiError {
        case .invalidURL:
            return L10n.text("The controller address is not valid.")
        case .authFailed:
            return L10n.text("The controller rejected the secret.")
        case .httpStatus(let code):
            return L10n.format("The controller answered with HTTP %d.", code)
        case .requestFailed(let urlError):
            if let urlError, urlError.code == .cannotConnectToHost || urlError.code == .networkConnectionLost {
                return L10n.text("No proxy controller is listening at that address.")
            }
            if let urlError, urlError.code == .timedOut {
                return L10n.text("The controller did not answer in time.")
            }
            return L10n.text("Could not reach the proxy controller.")
        case .parseError:
            return L10n.text("The controller's answer was not in the expected format.")
        }
    }

    private func stopAppSampling() {
        appSamplingTimer?.cancel()
        appSamplingTimer = nil
        appSamplingInFlight = false
        previousAppSnapshot = [:]
        previousAppSampleTime = nil
    }

    private func runAppSampleIfNeeded() {
        guard appStatisticsEnabled, !appSamplingInFlight else { return }
        // Skip the netstat-spawning sample when traffic since the last one was
        // negligible — idle periods then cost nothing. The counter accumulates
        // across skips, so a quiet stretch still samples once it adds up.
        guard bytesSinceLastAppSample >= Constants.appSampleByteThreshold else { return }
        bytesSinceLastAppSample = 0
        appSamplingInFlight = true

        // On macOS 27.2.1 netstat reports TCP downloads at twice their size,
        // so it only stands in when the kernel-statistics client can't
        // attribute flows to apps.
        let client = monitor.flowStatistics
        let useClient = client.canAttributeApps
        Task { [weak self] in
            let sampleTime = Date()
            let sample: ProcessStatisticsSample = await ProcessRunner.offloaded {
                if useClient {
                    return .directDeltas(client.takeAppTotals().mapValues { (rx: $0.rx, tx: $0.tx) })
                }
                return ProcessNetworkSampler.sampleStatisticsAppTraffic()
            }

            guard let self else { return }
            self.appSamplingInFlight = false
            guard self.appStatisticsEnabled else {
                self.previousAppSnapshot = [:]
                self.previousAppSampleTime = sampleTime
                return
            }

            switch sample {
            case .directDeltas(let totalsByName):
                let deltas = totalsByName.compactMap { name, totals -> StatisticsAppDelta? in
                    guard totals.rx > 0 || totals.tx > 0 else { return nil }
                    return StatisticsAppDelta(
                        name: name,
                        downloadBytes: totals.rx,
                        uploadBytes: totals.tx
                    )
                }

                if !deltas.isEmpty {
                    Task.detached(priority: .utility) { [store] in
                        await store.recordAppDeltas(deltas, at: sampleTime)
                    }
                }

                self.previousAppSnapshot = [:]
                self.previousAppSampleTime = sampleTime

            case .snapshot(let snapshot):
                let previousSnapshot = self.previousAppSnapshot
                let previousTime = self.previousAppSampleTime

                if let previousTime, !previousSnapshot.isEmpty, sampleTime.timeIntervalSince(previousTime) >= 1 {
                    let excludeLocal = UserDefaults.standard.bool(forKey: "excludeLocalNetworkTraffic")
                        ? LocalNetworkClassifier.shared
                        : nil
                    let deltas = ProcessNetworkSampler.appDeltas(
                        current: snapshot,
                        previous: previousSnapshot,
                        excludeLocal: excludeLocal
                    ).compactMap {
                        name, totals -> StatisticsAppDelta? in
                        guard totals.rx > 0 || totals.tx > 0 else { return nil }
                        return StatisticsAppDelta(
                            name: name,
                            downloadBytes: totals.rx,
                            uploadBytes: totals.tx
                        )
                    }

                    if !deltas.isEmpty {
                        Task.detached(priority: .utility) { [store] in
                            await store.recordAppDeltas(deltas, at: sampleTime)
                        }
                    }
                }

                self.previousAppSnapshot = snapshot
                self.previousAppSampleTime = sampleTime
            }
        }
    }

    private func snapshotMap(from adapters: [AdapterStatus]) -> [String: (downloadBytes: UInt64, uploadBytes: UInt64)] {
        Dictionary(
            adapters.map { ($0.id, (downloadBytes: $0.rxBytes, uploadBytes: $0.txBytes)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func delta(current: UInt64, previous: UInt64?, elapsed: TimeInterval) -> UInt64 {
        guard let previous else { return 0 }
        // Interface counters can reset when macOS recreates an adapter after
        // sleep, reboot, dock reconnects, or link changes. Treat that as a new
        // baseline; adding `current` here would duplicate traffic and inflate
        // adapter history.
        guard current >= previous else { return 0 }
        let moved = current - previous
        return Double(moved) / elapsed <= Constants.maxPlausibleBytesPerSecond ? moved : 0
    }

    private static func storageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("NetFluss", isDirectory: true)
            .appendingPathComponent("statistics.json", isDirectory: false)
    }

    private static func loadAdapterNames() -> [String: String] {
        guard
            let data = UserDefaults.standard.data(forKey: "adapterCustomNames"),
            let names = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        return names
    }

    static var appSamplingIntervalDescription: String {
        let interval = ProcessInfo.processInfo.isLowPowerModeEnabled
            ? Constants.lowPowerAppSamplingInterval
            : Constants.appSamplingInterval
        return "\(Int(interval)) s"
    }

    private static var sampleDataEnabledForLaunch: Bool {
        ProcessInfo.processInfo.environment["NETFLUSS_SAMPLE_STATISTICS"] == "1"
    }
}

#if DEBUG
extension StatisticsManager {
    /// Puts sample data on screen for the window snapshots.
    func show(usageSummary: StatisticsUsageSummary) {
        self.usageSummary = usageSummary
    }
}
#endif
