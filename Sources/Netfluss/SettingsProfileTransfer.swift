import Foundation

// What a settings profile exports and how an import applies it. The live wiring
// (Keychain, VPN store, statistics) sits behind `SettingsProfileContext`.

// MARK: - Settings keys

/// One exported preference: its `UserDefaults` key and what a valid value is.
struct ProfileSettingKey: Sendable {
    enum Kind: Sendable {
        case bool
        case double(ClosedRange<Double>)
        case int(Set<Int>)
        case intRange(ClosedRange<Int>)
        case string(Set<String>?)
        case hexColor
        case stringArray
    }

    let key: String
    let kind: Kind

    init(_ key: String, _ kind: Kind) {
        self.key = key
        self.kind = kind
    }

    static let colors: Set<String> = [
        "system", "custom", "green", "blue", "red", "orange", "yellow", "teal", "purple", "pink", "white", "black"
    ]
    /// The arrow colours can also follow the main window view.
    static let arrowColors = colors.union([automaticAccentID])

    /// Shared with Windows; see the table in docs/SETTINGS-PROFILE.md.
    static let shared: [ProfileSettingKey] = [
        .init("refreshInterval", .double(0.5...5)),
        .init("useBits", .bool),
        .init("lookUpPublicIP", .bool),
        .init("externalIPv6", .bool),
        .init("automaticUpdateChecksEnabled", .bool),
        .init("appLanguage", .string(Set(AppLanguage.allCases.map(\.rawValue)))),
        .init("showInactive", .bool),
        .init("showOtherAdapters", .bool),
        .init("totalsOnlyVisibleAdapters", .bool),
        .init("excludeTunnelAdaptersFromTotals", .bool),
        .init("adapterGracePeriodEnabled", .bool),
        .init("adapterGracePeriodSeconds", .double(1...60)),
        .init("showTopApps", .bool),
        .init("topAppsGracePeriodEnabled", .bool),
        .init("topAppsGracePeriodSeconds", .double(1...30)),
        .init("excludeLocalNetworkTraffic", .bool),
        .init("hiddenApps", .stringArray),
        .init("downloadColor", .string(arrowColors)),
        .init("downloadColorHex", .hexColor),
        .init("uploadColor", .string(arrowColors)),
        .init("uploadColorHex", .hexColor),
        .init("menuBarFontSize", .double(8...16)),
        .init("menuBarIconSymbol", .string(Set(MenuBarIconLibrary.options.map(\.id)))),
        .init("menuBarRateAlignment", .string(["left", "center", "right"])),
        .init("menuBarVPNIndicator", .string(["off", "dot", "shield", "globe", "bars"])),
        .init("menuBarVPNIndicatorColor", .string(colors)),
        .init("menuBarVPNIndicatorColorHex", .hexColor),
        .init("menuBarVPNShowWhenOff", .bool),
        .init("menuBarVPNIndicatorSize", .double(10...18)),
        .init("menuBarShowCountryFlag", .bool),
        .init("menuBarCountryFlagOnlyWithVPN", .bool),
        .init("menuBarLinkIndicator", .bool),
        .init("menuBarLinkCheckInternet", .bool),
        .init("menuBarLinkProbeURL", .string(nil)),
        .init("menuBarLinkColorOnline", .string(colors)),
        .init("menuBarLinkColorOnlineHex", .hexColor),
        .init("menuBarLinkColorLimited", .string(colors)),
        .init("menuBarLinkColorLimitedHex", .hexColor),
        .init("menuBarLinkColorOffline", .string(colors)),
        .init("menuBarLinkColorOfflineHex", .hexColor),
        .init("menuBarShowResolver", .bool),
        .init("menuBarResolverColor", .string(colors)),
        .init("menuBarResolverColorHex", .hexColor),
        .init("popoverSectionOrder", .stringArray),
        .init("showTotalsHeader", .bool),
        .init("showAdapterList", .bool),
        .init("showUsageSummary", .bool),
        .init("showTrafficTimer", .bool),
        .init("connectionStatusMode", .string(["flow", "list", "none"])),
        .init("lastConnectionStatusMode", .string(["flow", "list", "none"])),
        .init("collectStatistics", .bool),
        .init("collectAppStatistics", .bool),
        .init("collectProxyNodeStatistics", .bool),
        .init("clashAPIHost", .string(nil)),
        .init("speedTestProvider", .string(["mlab", "cloudflare"])),
        .init("showDNSSwitcher", .bool),
        .init("showWifiSwitcher", .bool),
        .init("wifiLimitEnabled", .bool),
        .init("wifiLimitCount", .intRange(1...50)),
        .init("pinnedWifiSSIDs", .stringArray),
        .init("showVPN", .bool),
        .init("fritzBoxEnabled", .bool),
        .init("fritzBoxHost", .string(nil)),
        .init("unifiEnabled", .bool),
        .init("unifiHost", .string(nil)),
        .init("unifiUseAPIKey", .bool),
        .init("openWRTEnabled", .bool),
        .init("openWRTHost", .string(nil)),
        .init("opnsenseEnabled", .bool),
        .init("opnsenseHost", .string(nil)),
        .init("networkSliceHostsLive", .bool),
        .init("networkSliceServicesLive", .bool),
        .init("networkSliceAppsLive", .bool)
    ]

    /// Settings only the Mac has.
    static let macOnly: [ProfileSettingKey] = [
        .init("menuBarMode", .string(["rates", "unified", "dashboard", "dashboardBasic", "icon"])),
        .init("menuBarFontDesign", .string(["monospaced", "default", "rounded"])),
        .init("menuBarPinnedUnit", .string(["auto", "K", "M", "G"])),
        .init("menuBarDecimals", .int([0, 1, 2, 3, 10])),
        .init("menuBarUploadTextColor", .string(colors)),
        .init("menuBarUploadTextColorHex", .hexColor),
        .init("menuBarDownloadTextColor", .string(colors)),
        .init("menuBarDownloadTextColorHex", .hexColor),
        .init(MainWindowStyle.defaultsKey, .string(Set(MainWindowStyle.allCases.map(\.rawValue)))),
        .init("instrumentSectionOrder", .stringArray),
        .init("quietSectionOrder", .stringArray),
        .init("tilesSectionOrder", .stringArray)
    ]

    func read(from defaults: UserDefaults) -> ProfileValue {
        switch kind {
        case .bool: return .bool(defaults.bool(forKey: key))
        case .double: return .number(defaults.double(forKey: key))
        case .int, .intRange: return .number(Double(defaults.integer(forKey: key)))
        case .string, .hexColor: return .string(defaults.string(forKey: key) ?? "")
        case .stringArray: return .array((defaults.stringArray(forKey: key) ?? []).map(ProfileValue.string))
        }
    }

    /// Writes `value` if it fits; returns false (and leaves the setting alone)
    /// if it doesn't.
    @discardableResult
    func write(_ value: ProfileValue, to defaults: UserDefaults) -> Bool {
        switch (kind, value) {
        case (.bool, .bool(let flag)):
            defaults.set(flag, forKey: key)
        case (.double(let range), .number(let number)):
            guard number.isFinite else { return false }
            defaults.set(min(max(number, range.lowerBound), range.upperBound), forKey: key)
        case (.int(let allowed), .number(let number)):
            guard number.rounded() == number, allowed.contains(Int(number)) else { return false }
            defaults.set(Int(number), forKey: key)
        case (.intRange(let range), .number(let number)):
            guard number.isFinite, number.rounded() == number else { return false }
            defaults.set(min(max(Int(number), range.lowerBound), range.upperBound), forKey: key)
        case (.string(let allowed), .string(let string)):
            if let allowed, !allowed.contains(string) { return false }
            defaults.set(string, forKey: key)
        case (.hexColor, .string(let string)):
            let hex = string.hasPrefix("#") ? String(string.dropFirst()) : string
            guard hex.isEmpty || (hex.count == 6 && hex.allSatisfy(\.isHexDigit)) else { return false }
            defaults.set(hex.uppercased(), forKey: key)
        case (.stringArray, .array):
            guard let strings = value.stringArray else { return false }
            defaults.set(strings, forKey: key)
        default:
            return false
        }
        return true
    }
}

// MARK: - Context

struct ProfileAdapterInfo: Equatable, Sendable {
    let id: String
    let displayName: String
}

/// Everything an export reads and an import writes beyond `UserDefaults`.
@MainActor
protocol SettingsProfileContext: AnyObject {
    var defaults: UserDefaults { get }
    var appVersion: String? { get }

    /// Adapters present now (BSD name and display name).
    func currentAdapters() -> [ProfileAdapterInfo]

    func vpnProfiles() -> [VPNProfile]
    func vpnFiles(for profile: VPNProfile) throws -> [VPNConfigImporter.ConfigFile]
    func vpnCredentials(for profile: VPNProfile) -> VPNCredentialStore.Credentials?
    /// Adds the profile, or replaces the one with its id, files included.
    func storeImportedVPNProfile(_ profile: VPNProfile, files: [VPNConfigImporter.ConfigFile],
                                 credentials: VPNCredentialStore.Credentials?) throws

    func routerCredentials() -> [ProfileCredentials.Router]
    func storeRouterCredential(_ credential: ProfileCredentials.Router)
    func clashAPISecret() -> String?
    func storeClashAPISecret(_ secret: String)

    func exportStatistics() async -> ProfileHistory.Statistics
    func importStatistics(_ statistics: ProfileHistory.Statistics, includeApps: Bool) async
    func speedTestHistory() -> [SpeedTestResult]
    func importSpeedTests(_ results: [SpeedTestResult])
}

// MARK: - Export

@MainActor
enum SettingsProfileExporter {
    struct Result {
        let payload: SettingsProfilePayload
        let skipped: [String]
    }

    static func makePayload(sections: Set<SettingsProfileSection>, context: SettingsProfileContext) async -> Result {
        var payload = SettingsProfilePayload()
        var skipped: [String] = []
        let defaults = context.defaults

        if sections.contains(.settings) {
            payload.settings = Dictionary(uniqueKeysWithValues: ProfileSettingKey.shared.map { ($0.key, $0.read(from: defaults)) })
            payload.macos = Dictionary(uniqueKeysWithValues: ProfileSettingKey.macOnly.map { ($0.key, $0.read(from: defaults)) })
            payload.adapters = exportAdapters(context: context)
        }
        if sections.contains(.dns) {
            payload.dns = exportDNS(defaults: defaults)
        }
        if sections.contains(.vpn) {
            let (vpn, vpnSkipped) = exportVPN(context: context)
            payload.vpn = vpn
            skipped += vpnSkipped
            payload.credentials = ProfileCredentials(routers: context.routerCredentials(), clashApiSecret: context.clashAPISecret())
        }
        if sections.contains(.history) {
            payload.history = ProfileHistory(
                timeZone: TimeZone.current.identifier,
                statistics: await context.exportStatistics(),
                speedTests: context.speedTestHistory()
            )
        }
        return Result(payload: payload, skipped: skipped)
    }

    static func exportAdapters(context: SettingsProfileContext) -> ProfileAdapters {
        let defaults = context.defaults
        let names = SettingsProfileImporter.adapterCustomNames(defaults)
        let hidden = defaults.stringArray(forKey: "hiddenAdapters") ?? []
        let order = defaults.stringArray(forKey: "adapterOrder") ?? []
        let present = Dictionary(context.currentAdapters().map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })

        var ids: [String] = []
        for id in order + Array(names.keys).sorted() + hidden where !ids.contains(id) { ids.append(id) }
        let items = ids.map { id in
            ProfileAdapters.Item(id: id, displayName: present[id] ?? id, customName: names[id], hidden: hidden.contains(id))
        }
        return ProfileAdapters(platform: "macos", items: items, order: order)
    }

    static func exportDNS(defaults: UserDefaults) -> ProfileDNS {
        let presets = SettingsProfileImporter.customDNSPresets(defaults).map { preset -> ProfileDNS.Preset in
            switch preset.transport {
            case nil:
                return .init(id: preset.id, name: preset.name, servers: preset.servers, transport: nil, endpoint: nil)
            case .https(let url):
                return .init(id: preset.id, name: preset.name, servers: preset.servers, transport: "doh", endpoint: url)
            case .tls(let serverName):
                return .init(id: preset.id, name: preset.name, servers: preset.servers, transport: "dot", endpoint: serverName)
            }
        }
        let rules = SettingsProfileImporter.dnsRules(defaults).map {
            ProfileDNS.Rule(id: $0.id, ssid: $0.ssid, bssid: $0.bssid, presetId: $0.presetID, enabled: $0.enabled)
        }
        return ProfileDNS(
            customPresets: presets,
            presetNames: defaults.dictionary(forKey: "dnsPresetCustomNames") as? [String: String] ?? [:],
            hiddenPresets: defaults.stringArray(forKey: "hiddenDNSPresets") ?? [],
            presetOrder: defaults.stringArray(forKey: "dnsPresetOrder") ?? [],
            autoSwitchEnabled: defaults.bool(forKey: "dnsAutoSwitchEnabled"),
            rules: rules,
            fallbackPresetId: defaults.string(forKey: "dnsRuleFallbackPresetID") ?? ""
        )
    }

    static func exportVPN(context: SettingsProfileContext) -> (ProfileVPN, [String]) {
        var profiles: [ProfileVPN.Profile] = []
        var skipped: [String] = []
        for profile in context.vpnProfiles() {
            // A wrapper around a VPN service macOS already had: that service
            // doesn't exist on the other computer.
            if profile.nativeServiceName != nil {
                skipped.append(L10n.format("VPN profile “%@” uses a connection set up outside NetFluss and was not exported.", profile.name))
                continue
            }
            var files: [String: String] = [:]
            if profile.kind != .ikev2 {
                do {
                    for file in try context.vpnFiles(for: profile) {
                        files[file.name] = file.data.base64EncodedString()
                    }
                } catch {
                    skipped.append(L10n.format("VPN profile “%@”: %@", profile.name, error.localizedDescription))
                    continue
                }
            }
            let ikev2: ProfileVPN.IKEv2?
            if profile.kind == .ikev2 {
                ikev2 = .init(server: profile.ikev2Server ?? "", remoteId: profile.ikev2RemoteID ?? "", username: profile.ikev2Username ?? "")
            } else {
                ikev2 = nil
            }
            let stored = context.vpnCredentials(for: profile)
            let credentials = stored.map { ProfileVPN.Credentials(username: $0.username, password: $0.password) }
            profiles.append(ProfileVPN.Profile(
                id: profile.id.uuidString,
                name: profile.name,
                kind: kindName(profile.kind),
                configFileName: profile.configFileName,
                servers: profile.servers.map {
                    .init(id: $0.id.uuidString, label: $0.label, host: $0.host, port: $0.port,
                          transport: $0.transport, configFileName: $0.configFileName)
                },
                selectedServerIndex: profile.selectedServerIndex,
                requiresCredentials: profile.requiresCredentials,
                ikev2: ikev2,
                options: .init(
                    autoReconnect: profile.options.autoReconnect,
                    killSwitch: profile.options.killSwitch,
                    connectOnLaunch: profile.options.connectOnLaunch,
                    useProfileDNS: profile.options.useProfileDNS,
                    dnsPresetId: profile.options.dnsPresetID
                ),
                createdAt: profile.createdAt,
                files: files,
                credentials: credentials
            ))
        }
        return (ProfileVPN(profiles: profiles), skipped)
    }

    static func kindName(_ kind: VPNProtocolKind) -> String {
        switch kind {
        case .openVPN: return "openvpn"
        case .wireGuard: return "wireguard"
        case .ikev2: return "ikev2"
        }
    }
}

// MARK: - Import

@MainActor
enum SettingsProfileImporter {
    static let maxVPNFiles = 2000
    static let maxVPNFileSize = 5 * 1024 * 1024

    struct Result: Equatable {
        var skipped: [String] = []
    }

    static func apply(_ payload: SettingsProfilePayload, from platform: String,
                      sections: Set<SettingsProfileSection>, context: SettingsProfileContext) async -> Result {
        var result = Result()
        let defaults = context.defaults
        let samePlatform = platform == "macos"

        // DNS first: settings, rules and VPN profiles may point at its presets.
        if sections.contains(.dns), let dns = payload.dns {
            result.skipped += applyDNS(dns, defaults: defaults)
        }
        if sections.contains(.settings) {
            for key in ProfileSettingKey.shared {
                if let value = payload.settings?[key.key] { key.write(value, to: defaults) }
            }
            if samePlatform {
                for key in ProfileSettingKey.macOnly {
                    if let value = payload.macos?[key.key] { key.write(value, to: defaults) }
                }
            }
            if let adapters = payload.adapters {
                result.skipped += applyAdapters(adapters, context: context)
            }
        }
        if sections.contains(.vpn) {
            if let vpn = payload.vpn {
                result.skipped += applyVPN(vpn, context: context)
            }
            if let credentials = payload.credentials {
                for router in credentials.routers where routerKinds.contains(router.kind) && !router.account.isEmpty {
                    context.storeRouterCredential(router)
                }
                if let secret = credentials.clashApiSecret, !secret.isEmpty {
                    context.storeClashAPISecret(secret)
                }
            }
        }
        if sections.contains(.history), let history = payload.history {
            if let statistics = history.statistics {
                await context.importStatistics(statistics, includeApps: samePlatform)
            }
            if let speedTests = history.speedTests, !speedTests.isEmpty {
                context.importSpeedTests(speedTests)
            }
        }
        return result
    }

    static let routerKinds: Set<String> = ["unifi", "unifiApiKey", "openwrt", "opnsense"]

    // MARK: Adapters

    static func applyAdapters(_ adapters: ProfileAdapters, context: SettingsProfileContext) -> [String] {
        let defaults = context.defaults
        let present = context.currentAdapters()
        let samePlatform = adapters.platform == "macos"
        var skipped: [String] = []

        func localID(for item: ProfileAdapters.Item) -> String? {
            if samePlatform { return item.id }
            let matches = present.filter { $0.displayName.caseInsensitiveCompare(item.displayName) == .orderedSame }
            return matches.count == 1 ? matches[0].id : nil
        }

        var names = adapterCustomNames(defaults)
        var hidden = defaults.stringArray(forKey: "hiddenAdapters") ?? []
        var mapped: [String: String] = [:]
        for item in adapters.items {
            guard let id = localID(for: item) else {
                skipped.append(L10n.format("Adapter “%@” was not found on this computer.", item.customName ?? item.displayName))
                continue
            }
            mapped[item.id] = id
            if let name = item.customName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
                names[id] = name
            } else {
                names.removeValue(forKey: id)
            }
            if item.hidden {
                if !hidden.contains(id) { hidden.append(id) }
            } else {
                hidden.removeAll { $0 == id }
            }
        }
        let importedOrder = adapters.order.compactMap { mapped[$0] }
        if !importedOrder.isEmpty {
            let localOrder = defaults.stringArray(forKey: "adapterOrder") ?? []
            defaults.set(importedOrder + localOrder.filter { !importedOrder.contains($0) }, forKey: "adapterOrder")
        }
        defaults.set(hidden, forKey: "hiddenAdapters")
        if let data = try? JSONEncoder().encode(names) {
            defaults.set(data, forKey: "adapterCustomNames")
        }
        return skipped
    }

    static func adapterCustomNames(_ defaults: UserDefaults) -> [String: String] {
        guard let data = defaults.data(forKey: "adapterCustomNames"),
              let names = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return names
    }

    // MARK: DNS

    static func customDNSPresets(_ defaults: UserDefaults) -> [DNSPreset] {
        guard let data = defaults.data(forKey: "customDNSPresets"),
              let presets = try? JSONDecoder().decode([DNSPreset].self, from: data) else { return [] }
        return presets
    }

    static func dnsRules(_ defaults: UserDefaults) -> [DNSRule] {
        guard let data = defaults.data(forKey: "dnsRules"),
              let rules = try? JSONDecoder().decode([DNSRule].self, from: data) else { return [] }
        return rules
    }

    /// The preset an entry describes, or nil if it isn't one the Add DNS panel
    /// would accept.
    static func preset(from entry: ProfileDNS.Preset) -> DNSPreset? {
        let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let servers = entry.servers.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !entry.id.isEmpty, !name.isEmpty,
              !DNSPreset.builtIn.contains(where: { $0.id == entry.id }) else { return nil }
        let transport: DNSTransport?
        switch entry.transport {
        case nil:
            guard !servers.isEmpty else { return nil }
            transport = nil
        case "doh":
            guard let url = DNSEntryValidator.normalizedDoHURL(entry.endpoint ?? "") else { return nil }
            transport = .https(url: url)
        case "dot":
            let serverName = (entry.endpoint ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            transport = .tls(serverName: serverName)
        default:
            return nil
        }
        let preset = DNSPreset(id: entry.id, name: name, servers: servers, isBuiltIn: false, transport: transport)
        return DNSEntryValidator.isValid(preset) ? preset : nil
    }

    static func applyDNS(_ dns: ProfileDNS, defaults: UserDefaults) -> [String] {
        var skipped: [String] = []
        var presets = customDNSPresets(defaults)
        for entry in dns.customPresets {
            guard var preset = preset(from: entry) else {
                skipped.append(L10n.format("DNS preset “%@” is not valid.", entry.name))
                continue
            }
            let others = presets.filter { $0.id != preset.id }.map { $0.name.lowercased() }
            if others.contains(preset.name.lowercased()) {
                var number = 2
                while others.contains("\(preset.name) (\(number))".lowercased()) { number += 1 }
                preset = preset.renamed("\(preset.name) (\(number))")
            }
            if let index = presets.firstIndex(where: { $0.id == preset.id }) {
                presets[index] = preset
            } else {
                presets.append(preset)
            }
        }
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: "customDNSPresets")
        }

        let known = Set(DNSPreset.builtIn.map(\.id) + presets.map(\.id))
        var rules = dnsRules(defaults)
        for entry in dns.rules where known.contains(entry.presetId) && !entry.ssid.isEmpty {
            let rule = DNSRule(id: entry.id.isEmpty ? UUID().uuidString : entry.id, ssid: entry.ssid,
                               bssid: entry.bssid, presetID: entry.presetId, enabled: entry.enabled)
            if let index = rules.firstIndex(where: { $0.id == rule.id }) {
                rules[index] = rule
            } else {
                rules.append(rule)
            }
        }
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: "dnsRules")
        }

        let builtInIDs = Set(DNSPreset.builtIn.map(\.id))
        defaults.set(dns.presetNames.filter { builtInIDs.contains($0.key) }, forKey: "dnsPresetCustomNames")
        defaults.set(dns.hiddenPresets, forKey: "hiddenDNSPresets")
        defaults.set(dns.presetOrder, forKey: "dnsPresetOrder")
        defaults.set(dns.autoSwitchEnabled, forKey: "dnsAutoSwitchEnabled")
        defaults.set(known.contains(dns.fallbackPresetId) ? dns.fallbackPresetId : "", forKey: "dnsRuleFallbackPresetID")
        // The file says which encrypted built-ins are hidden; don't hide them
        // again on the next launch as if they were new.
        defaults.set(DNSPreset.encryptedBuiltIn.map(\.id), forKey: "dnsSeenEncryptedBuiltIns")
        return skipped
    }

    // MARK: VPN

    static func kind(from name: String) -> VPNProtocolKind? {
        switch name {
        case "openvpn": return .openVPN
        case "wireguard": return .wireGuard
        case "ikev2": return .ikev2
        default: return nil
        }
    }

    /// A relative path that stays inside the profile's folder.
    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\"), !path.contains("\0") else {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    static func applyVPN(_ vpn: ProfileVPN, context: SettingsProfileContext) -> [String] {
        var skipped: [String] = []
        var someoneConnectsOnLaunch = context.vpnProfiles().contains { $0.options.connectOnLaunch }
        let importedIDs = Set(vpn.profiles.compactMap { UUID(uuidString: $0.id) })
        if context.vpnProfiles().filter({ $0.options.connectOnLaunch }).allSatisfy({ importedIDs.contains($0.id) }) {
            someoneConnectsOnLaunch = false
        }

        for entry in vpn.profiles {
            func skip(_ reason: String) {
                skipped.append(L10n.format("VPN profile “%@”: %@", entry.name, reason))
            }
            guard let kind = kind(from: entry.kind) else {
                skip(L10n.text("Unsupported profile type."))
                continue
            }
            let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }

            var files: [VPNConfigImporter.ConfigFile] = []
            var filesOK = entry.files.count <= maxVPNFiles
            for (path, base64) in entry.files.sorted(by: { $0.key < $1.key }) {
                guard isSafeRelativePath(path), let data = Data(base64Encoded: base64), data.count <= maxVPNFileSize else {
                    filesOK = false
                    break
                }
                files.append(.init(name: path, data: data))
            }
            if kind != .ikev2 {
                filesOK = filesOK && isSafeRelativePath(entry.configFileName)
                    && files.contains { $0.name == entry.configFileName }
                    && entry.servers.allSatisfy { server in
                        server.configFileName.map { name in files.contains { $0.name == name } } ?? true
                    }
            }
            guard filesOK else {
                skip(L10n.text("The profile's files are incomplete or unsafe."))
                continue
            }
            if kind == .ikev2 {
                guard let server = entry.ikev2?.server, !server.isEmpty else {
                    skip(L10n.text("The profile's files are incomplete or unsafe."))
                    continue
                }
                files = []
            }

            var options = VPNProfileOptions()
            options.autoReconnect = entry.options.autoReconnect
            options.killSwitch = entry.options.killSwitch ?? false
            options.useProfileDNS = entry.options.useProfileDNS
            options.dnsPresetID = entry.options.dnsPresetId
            options.connectOnLaunch = entry.options.connectOnLaunch && !someoneConnectsOnLaunch
            if options.connectOnLaunch { someoneConnectsOnLaunch = true }

            let servers = entry.servers.map {
                VPNServerEndpoint(id: UUID(uuidString: $0.id) ?? UUID(), label: $0.label, host: $0.host,
                                  port: $0.port, transport: $0.transport, configFileName: $0.configFileName)
            }
            let profile = VPNProfile(
                id: UUID(uuidString: entry.id) ?? UUID(),
                name: name,
                kind: kind,
                configFileName: kind == .ikev2 ? "" : entry.configFileName,
                servers: kind == .ikev2 ? [] : servers,
                selectedServerIndex: servers.indices.contains(entry.selectedServerIndex) ? entry.selectedServerIndex : 0,
                requiresCredentials: kind == .ikev2 ? true : entry.requiresCredentials,
                ikev2Server: entry.ikev2?.server,
                ikev2RemoteID: entry.ikev2?.remoteId,
                ikev2Username: entry.ikev2?.username,
                options: options,
                createdAt: entry.createdAt ?? Date()
            )
            let credentials = entry.credentials.flatMap { stored -> VPNCredentialStore.Credentials? in
                guard stored.username != nil || stored.password != nil else { return nil }
                return VPNCredentialStore.Credentials(username: stored.username, password: stored.password)
            }
            do {
                try context.storeImportedVPNProfile(profile, files: files, credentials: credentials)
            } catch {
                skip(error.localizedDescription)
            }
        }
        return skipped
    }
}
