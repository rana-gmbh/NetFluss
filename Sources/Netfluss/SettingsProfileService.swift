import Foundation

extension Notification.Name {
    /// Posted after a settings import, so open windows reload what they cached.
    static let settingsProfileImported = Notification.Name("NetFlussSettingsProfileImported")
}

/// The app's side of a settings export or import: UserDefaults, the Keychain,
/// the VPN store, statistics and speed tests. Attached once in `AppState`.
@MainActor
final class SettingsProfileService: SettingsProfileContext {
    static let shared = SettingsProfileService()

    private weak var monitor: NetworkMonitor?
    private weak var statisticsManager: StatisticsManager?
    private weak var speedTestManager: SpeedTestManager?
    private var vpn: VPNManager { VPNManager.shared }

    let defaults = UserDefaults.standard

    var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    func attach(monitor: NetworkMonitor, statisticsManager: StatisticsManager, speedTestManager: SpeedTestManager) {
        self.monitor = monitor
        self.statisticsManager = statisticsManager
        self.speedTestManager = speedTestManager
    }

    // MARK: Export and import

    func export(sections: Set<SettingsProfileSection>, password: String?) async throws -> (data: Data, skipped: [String]) {
        let result = await SettingsProfileExporter.makePayload(sections: sections, context: self)
        let payload = result.payload
        let appVersion = self.appVersion
        // PBKDF2 with 600 000 rounds takes a moment; keep it off the main thread.
        let data = try await Task.detached(priority: .userInitiated) {
            try SettingsProfileFile.write(payload, sections: Array(sections), password: password, appVersion: appVersion)
        }.value
        return (data, result.skipped)
    }

    func decrypt(_ envelope: SettingsProfileEnvelope, password: String?) async throws -> SettingsProfilePayload {
        try await Task.detached(priority: .userInitiated) {
            try SettingsProfileFile.payload(of: envelope, password: password)
        }.value
    }

    func apply(_ payload: SettingsProfilePayload, from platform: String,
               sections: Set<SettingsProfileSection>) async -> SettingsProfileImporter.Result {
        let result = await SettingsProfileImporter.apply(payload, from: platform, sections: sections, context: self)
        if sections.contains(.dns) {
            monitor?.refreshDNSPresetSelection()
        }
        NotificationCenter.default.post(name: .settingsProfileImported, object: nil)
        return result
    }

    // MARK: SettingsProfileContext

    func currentAdapters() -> [ProfileAdapterInfo] {
        (monitor?.adapters ?? []).map { ProfileAdapterInfo(id: $0.id, displayName: $0.displayName) }
    }

    func vpnProfiles() -> [VPNProfile] { vpn.profiles }

    func vpnFiles(for profile: VPNProfile) throws -> [VPNConfigImporter.ConfigFile] {
        try vpn.configFiles(for: profile)
    }

    func vpnCredentials(for profile: VPNProfile) -> VPNCredentialStore.Credentials? {
        vpn.storedCredentials(for: profile)
    }

    func storeImportedVPNProfile(_ profile: VPNProfile, files: [VPNConfigImporter.ConfigFile],
                                 credentials: VPNCredentialStore.Credentials?) throws {
        try vpn.storeImportedProfile(profile, files: files, credentials: credentials)
    }

    /// The host a router's secret is stored under: the configured address, or
    /// the gateway when it is left empty (as the monitors do).
    private func routerAccount(hostKey: String) -> String? {
        let host = (defaults.string(forKey: hostKey) ?? "").trimmingCharacters(in: .whitespaces)
        if !host.isEmpty { return host }
        guard let gateway = monitor?.gatewayIP, gateway != "—", !gateway.isEmpty else { return nil }
        return gateway
    }

    func routerCredentials() -> [ProfileCredentials.Router] {
        var routers: [ProfileCredentials.Router] = []
        if let account = routerAccount(hostKey: "unifiHost") {
            if let login = UniFiMonitor.loadCredentials(host: account) {
                routers.append(.init(kind: "unifi", account: account, username: login.username, password: login.password))
            }
            if let key = UniFiMonitor.loadAPIKey(host: account) {
                routers.append(.init(kind: "unifiApiKey", account: account, username: nil, password: key))
            }
        }
        if let account = routerAccount(hostKey: "openWRTHost"), let login = OpenWRTMonitor.loadCredentials(host: account) {
            routers.append(.init(kind: "openwrt", account: account, username: login.username, password: login.password))
        }
        if let account = routerAccount(hostKey: "opnsenseHost"), let key = OPNsenseMonitor.loadCredentials(host: account) {
            routers.append(.init(kind: "opnsense", account: account, username: key.apiKey, password: key.apiSecret))
        }
        return routers
    }

    func storeRouterCredential(_ credential: ProfileCredentials.Router) {
        let username = credential.username ?? ""
        let password = credential.password ?? ""
        switch credential.kind {
        case "unifi":
            UniFiMonitor.saveCredentials(host: credential.account, username: username, password: password)
        case "unifiApiKey":
            guard !password.isEmpty else { return }
            UniFiMonitor.saveAPIKey(host: credential.account, apiKey: password)
        case "openwrt":
            OpenWRTMonitor.saveCredentials(host: credential.account, username: username, password: password)
        case "opnsense":
            guard !username.isEmpty, !password.isEmpty else { return }
            OPNsenseMonitor.saveCredentials(host: credential.account, apiKey: username, apiSecret: password)
        default:
            return
        }
    }

    func clashAPISecret() -> String? {
        let secret = VPNCredentialStore().load(account: StatisticsManager.proxyNodeSecretAccount)?.password ?? ""
        return secret.isEmpty ? nil : secret
    }

    func storeClashAPISecret(_ secret: String) {
        VPNCredentialStore().save(account: StatisticsManager.proxyNodeSecretAccount, username: nil, password: secret)
    }

    func exportStatistics() async -> ProfileHistory.Statistics {
        await statisticsManager?.profileStatistics() ?? ProfileHistory.Statistics()
    }

    func importStatistics(_ statistics: ProfileHistory.Statistics, includeApps: Bool) async {
        await statisticsManager?.importProfileStatistics(statistics, includeApps: includeApps)
    }

    func speedTestHistory() -> [SpeedTestResult] {
        speedTestManager?.history ?? []
    }

    func importSpeedTests(_ results: [SpeedTestResult]) {
        speedTestManager?.importHistory(results)
    }
}
