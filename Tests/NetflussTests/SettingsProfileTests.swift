import XCTest
@testable import Netfluss

/// Stands in for the app: a throwaway UserDefaults suite plus in-memory VPN,
/// credential and history stores.
@MainActor
final class FakeProfileContext: SettingsProfileContext {
    let suiteName = "NetflussTests.profile.\(UUID().uuidString)"
    let defaults: UserDefaults
    let appVersion: String? = "9.9"

    var adapters: [ProfileAdapterInfo] = []
    var profiles: [VPNProfile] = []
    var files: [UUID: [VPNConfigImporter.ConfigFile]] = [:]
    var credentials: [UUID: VPNCredentialStore.Credentials] = [:]
    var routers: [ProfileCredentials.Router] = []
    var clashSecret: String?
    var statistics = ProfileHistory.Statistics()
    var importedIncludeApps: Bool?
    var speedTests: [SpeedTestResult] = []
    var failingProfileIDs: Set<UUID> = []

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        // removePersistentDomain leaves an empty plist behind in ~/Library/Preferences.
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(suiteName).plist")
        try? FileManager.default.removeItem(at: file)
    }

    func currentAdapters() -> [ProfileAdapterInfo] { adapters }
    func vpnProfiles() -> [VPNProfile] { profiles }
    func vpnFiles(for profile: VPNProfile) throws -> [VPNConfigImporter.ConfigFile] { files[profile.id] ?? [] }
    func vpnCredentials(for profile: VPNProfile) -> VPNCredentialStore.Credentials? { credentials[profile.id] }

    func storeImportedVPNProfile(_ profile: VPNProfile, files: [VPNConfigImporter.ConfigFile],
                                 credentials: VPNCredentialStore.Credentials?) throws {
        if failingProfileIDs.contains(profile.id) { throw VPNManager.VPNImportError.connected }
        self.files[profile.id] = files
        if let credentials { self.credentials[profile.id] = credentials }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
    }

    func routerCredentials() -> [ProfileCredentials.Router] { routers }
    func storeRouterCredential(_ credential: ProfileCredentials.Router) {
        routers.removeAll { $0.kind == credential.kind && $0.account == credential.account }
        routers.append(credential)
    }
    func clashAPISecret() -> String? { clashSecret }
    func storeClashAPISecret(_ secret: String) { clashSecret = secret }

    func exportStatistics() async -> ProfileHistory.Statistics { statistics }
    func importStatistics(_ imported: ProfileHistory.Statistics, includeApps: Bool) async {
        importedIncludeApps = includeApps
        StatisticsStore.mergeMax(imported.adapterDaily, into: &statistics.adapterDaily)
        StatisticsStore.mergeMax(imported.adapterHourly, into: &statistics.adapterHourly)
        if includeApps { StatisticsStore.mergeMax(imported.appDaily, into: &statistics.appDaily) }
    }
    func speedTestHistory() -> [SpeedTestResult] { speedTests }
    func importSpeedTests(_ results: [SpeedTestResult]) {
        let known = Set(speedTests.map(\.id))
        speedTests += results.filter { !known.contains($0.id) }
    }
}

@MainActor
final class SettingsProfileTests: XCTestCase {
    private var contexts: [FakeProfileContext] = []

    override func tearDown() async throws {
        for context in contexts { context.tearDown() }
        contexts = []
    }

    private func makeContext() -> FakeProfileContext {
        let context = FakeProfileContext()
        contexts.append(context)
        return context
    }

    /// Low iteration count: these tests are about the format, not PBKDF2 speed.
    private func write(_ payload: SettingsProfilePayload, _ sections: [SettingsProfileSection], password: String? = nil) throws -> Data {
        try SettingsProfileFile.write(payload, sections: sections, password: password, appVersion: "9.9", iterations: 100_000)
    }

    // MARK: Envelope and encryption

    func testPlainFileRoundTrip() async throws {
        let context = makeContext()
        context.defaults.set(true, forKey: "useBits")
        let payload = await SettingsProfileExporter.makePayload(sections: [.settings], context: context).payload
        let data = try write(payload, [.settings])
        let envelope = try SettingsProfileFile.readEnvelope(data)
        XCTAssertEqual(envelope.format, "netfluss-profile")
        XCTAssertEqual(envelope.platform, "macos")
        XCTAssertEqual(envelope.knownSections, [.settings])
        XCTAssertFalse(envelope.isEncrypted)
        XCTAssertEqual(try SettingsProfileFile.payload(of: envelope, password: nil), payload)
    }

    func testEncryptedFileNeedsTheRightPassword() throws {
        let payload = SettingsProfilePayload(settings: ["useBits": .bool(true)])
        let data = try write(payload, [.settings, .vpn], password: "correct horse")
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("useBits"), "settings must not be readable in an encrypted file")
        let envelope = try SettingsProfileFile.readEnvelope(data)
        XCTAssertTrue(envelope.isEncrypted)
        XCTAssertEqual(envelope.knownSections, [.settings, .vpn])
        XCTAssertThrowsError(try SettingsProfileFile.payload(of: envelope, password: nil)) {
            XCTAssertEqual($0 as? SettingsProfileError, .passwordRequired)
        }
        XCTAssertThrowsError(try SettingsProfileFile.payload(of: envelope, password: "wrong horse")) {
            XCTAssertEqual($0 as? SettingsProfileError, .wrongPassword)
        }
        XCTAssertEqual(try SettingsProfileFile.payload(of: envelope, password: "correct horse"), payload)
    }

    func testTamperedCiphertextIsRejected() throws {
        let data = try write(SettingsProfilePayload(settings: ["useBits": .bool(true)]), [.settings], password: "correct horse")
        var envelope = try SettingsProfileFile.readEnvelope(data)
        var bytes = Data(base64Encoded: envelope.ciphertext!)!
        bytes[0] ^= 0x01
        envelope.ciphertext = bytes.base64EncodedString()
        XCTAssertThrowsError(try SettingsProfileFile.payload(of: envelope, password: "correct horse")) {
            XCTAssertEqual($0 as? SettingsProfileError, .wrongPassword)
        }
    }

    func testIterationCountsOutsideTheRangeAreRefused() throws {
        let data = try write(SettingsProfilePayload(), [.settings], password: "correct horse")
        var envelope = try SettingsProfileFile.readEnvelope(data)
        envelope.encryption?.iterations = 50_000_000
        XCTAssertThrowsError(try SettingsProfileFile.payload(of: envelope, password: "correct horse")) {
            XCTAssertEqual($0 as? SettingsProfileError, .unsupportedEncryption)
        }
    }

    func testWithoutPasswordTheVPNSectionIsDropped() throws {
        var payload = SettingsProfilePayload()
        payload.vpn = ProfileVPN(profiles: [])
        payload.credentials = ProfileCredentials(routers: [], clashApiSecret: "secret")
        let envelope = try SettingsProfileFile.readEnvelope(try write(payload, [.settings, .vpn], password: nil))
        XCTAssertEqual(envelope.knownSections, [.settings])
        XCTAssertNil(envelope.payload?.vpn)
        XCTAssertNil(envelope.payload?.credentials)
    }

    func testOtherFilesAreNotProfiles() {
        XCTAssertThrowsError(try SettingsProfileFile.readEnvelope(Data("{\"hello\":1}".utf8))) {
            XCTAssertEqual($0 as? SettingsProfileError, .notAProfile)
        }
        let newer = #"{"format":"netfluss-profile","version":2,"createdAt":"2026-12-08T10:00:00Z","platform":"macos","sections":[],"payload":{}}"#
        XCTAssertThrowsError(try SettingsProfileFile.readEnvelope(Data(newer.utf8))) {
            XCTAssertEqual($0 as? SettingsProfileError, .newerVersion)
        }
    }

    func testDatesAreWholeSecondsInUTC() throws {
        let date = Date(timeIntervalSince1970: 1_765_188_930.987)
        XCTAssertEqual(SettingsProfileCoding.formatDate(date), "2025-12-08T10:15:30Z")
        // What .NET writes by default: seven fractional digits and an offset.
        let parsed = try XCTUnwrap(SettingsProfileCoding.parseDate("2025-12-08T11:15:30.1234567+01:00"))
        XCTAssertEqual(parsed.timeIntervalSince1970, 1_765_188_930.123, accuracy: 0.001)
        XCTAssertNotNil(SettingsProfileCoding.parseDate("2025-12-08T10:15:30Z"))
    }

    // MARK: Settings

    func testSettingsCarryOverAndBadValuesAreIgnored() async throws {
        let source = makeContext()
        source.defaults.set(2.5, forKey: "refreshInterval")
        source.defaults.set("de", forKey: "appLanguage")
        source.defaults.set(["dns", "totals"], forKey: "popoverSectionOrder")
        source.defaults.set("dashboard", forKey: "menuBarMode")
        source.defaults.set(3, forKey: "menuBarDecimals")
        source.defaults.set("classic", forKey: "mainWindowStyle")
        source.defaults.set(["dns", "vpn"], forKey: "instrumentSectionOrder")
        source.defaults.set(["vpn", "timer"], forKey: "quietSectionOrder")
        source.defaults.set(["timer", "dns"], forKey: "tilesSectionOrder")
        source.defaults.set("automatic", forKey: "uploadColor")
        source.defaults.set(700, forKey: "instrumentPopoverHeight")
        let payload = await SettingsProfileExporter.makePayload(sections: [.settings], context: source).payload
        XCTAssertEqual(payload.settings?["refreshInterval"], .number(2.5))
        XCTAssertNil(payload.settings?["speedTestMLabConsentAccepted"], "consent is given per machine")
        XCTAssertNil(payload.settings?["popoverHeight"])
        XCTAssertNil(payload.macos?["instrumentPopoverHeight"])
        XCTAssertNil(payload.settings?["mainWindowStyle"], "Windows has no such setting")

        let target = makeContext()
        _ = await SettingsProfileImporter.apply(payload, from: "macos", sections: [.settings], context: target)
        XCTAssertEqual(target.defaults.double(forKey: "refreshInterval"), 2.5)
        XCTAssertEqual(target.defaults.string(forKey: "appLanguage"), "de")
        XCTAssertEqual(target.defaults.stringArray(forKey: "popoverSectionOrder"), ["dns", "totals"])
        XCTAssertEqual(target.defaults.string(forKey: "menuBarMode"), "dashboard")
        XCTAssertEqual(target.defaults.integer(forKey: "menuBarDecimals"), 3)
        XCTAssertEqual(target.defaults.string(forKey: "mainWindowStyle"), "classic")
        XCTAssertEqual(target.defaults.stringArray(forKey: "instrumentSectionOrder"), ["dns", "vpn"])
        XCTAssertEqual(target.defaults.stringArray(forKey: "quietSectionOrder"), ["vpn", "timer"])
        XCTAssertEqual(target.defaults.stringArray(forKey: "tilesSectionOrder"), ["timer", "dns"])
        XCTAssertEqual(target.defaults.string(forKey: "uploadColor"), "automatic")

        var bad = SettingsProfilePayload()
        bad.settings = [
            "refreshInterval": .number(60),           // clamped
            "appLanguage": .string("klingon"),        // ignored
            "useBits": .string("yes"),                // wrong type, ignored
            "downloadColorHex": .string("#12abef"),   // normalised
            "uploadColorHex": .string("nope")         // ignored
        ]
        bad.macos = ["menuBarMode": .string("icon")]
        let other = makeContext()
        other.defaults.set(true, forKey: "useBits")
        _ = await SettingsProfileImporter.apply(bad, from: "windows", sections: [.settings], context: other)
        XCTAssertEqual(other.defaults.double(forKey: "refreshInterval"), 5)
        XCTAssertNil(other.defaults.string(forKey: "appLanguage"))
        XCTAssertTrue(other.defaults.bool(forKey: "useBits"))
        XCTAssertEqual(other.defaults.string(forKey: "downloadColorHex"), "12ABEF")
        XCTAssertNil(other.defaults.string(forKey: "uploadColorHex"))
        XCTAssertNil(other.defaults.string(forKey: "menuBarMode"), "Mac-only keys only apply from a Mac file")
    }

    func testAdaptersMatchByIDOnTheSamePlatformAndByNameAcross() async throws {
        let source = makeContext()
        source.adapters = [.init(id: "en0", displayName: "Wi-Fi"), .init(id: "en7", displayName: "Ethernet")]
        source.defaults.set(try JSONEncoder().encode(["en0": "Home Wi-Fi"]), forKey: "adapterCustomNames")
        source.defaults.set(["en7"], forKey: "hiddenAdapters")
        source.defaults.set(["en7", "en0"], forKey: "adapterOrder")
        let adapters = SettingsProfileExporter.exportAdapters(context: source)
        XCTAssertEqual(adapters.items.map(\.id), ["en7", "en0"])

        let mac = makeContext()
        XCTAssertTrue(SettingsProfileImporter.applyAdapters(adapters, context: mac).isEmpty)
        XCTAssertEqual(SettingsProfileImporter.adapterCustomNames(mac.defaults), ["en0": "Home Wi-Fi"])
        XCTAssertEqual(mac.defaults.stringArray(forKey: "hiddenAdapters"), ["en7"])

        let fromWindows = ProfileAdapters(platform: "windows", items: [
            .init(id: "{A}", displayName: "Wi-Fi", customName: "Laptop Wi-Fi", hidden: false),
            .init(id: "{B}", displayName: "Hyper-V Switch", customName: nil, hidden: true)
        ], order: ["{B}", "{A}"])
        let target = makeContext()
        target.adapters = [.init(id: "en0", displayName: "Wi-Fi")]
        let skipped = SettingsProfileImporter.applyAdapters(fromWindows, context: target)
        XCTAssertEqual(skipped.count, 1)
        XCTAssertEqual(SettingsProfileImporter.adapterCustomNames(target.defaults), ["en0": "Laptop Wi-Fi"])
        XCTAssertEqual(target.defaults.stringArray(forKey: "adapterOrder"), ["en0"])
        XCTAssertEqual(target.defaults.stringArray(forKey: "hiddenAdapters"), [])
    }

    // MARK: DNS

    func testDNSPresetsAreValidatedRenamedAndKeepTheirIDs() async throws {
        let target = makeContext()
        let local = DNSPreset(id: "local-1", name: "Home", servers: ["192.168.1.2"], isBuiltIn: false)
        target.defaults.set(try JSONEncoder().encode([local]), forKey: "customDNSPresets")
        target.defaults.set(["cloudflare-doh"], forKey: "dnsSeenEncryptedBuiltIns")

        let dns = ProfileDNS(
            customPresets: [
                .init(id: "custom-abc", name: "home", servers: ["10.0.0.53"], transport: nil, endpoint: nil),
                .init(id: "custom-doh", name: "NextDNS", servers: ["45.90.28.0"], transport: "doh", endpoint: "https://dns.nextdns.io/abc"),
                .init(id: "custom-dot", name: "Quad9 TLS", servers: ["9.9.9.9"], transport: "dot", endpoint: "DNS.Quad9.net"),
                .init(id: "bad-1", name: "Broken", servers: ["not an ip"], transport: nil, endpoint: nil),
                .init(id: "bad-2", name: "Plain HTTP", servers: ["1.1.1.1"], transport: "doh", endpoint: "http://x.example/dns-query"),
                .init(id: "bad-3", name: "DoT without bootstrap", servers: [], transport: "dot", endpoint: "dns.example"),
                .init(id: "cloudflare", name: "Hijack", servers: ["6.6.6.6"], transport: nil, endpoint: nil)
            ],
            presetNames: ["cloudflare": "Work DNS", "custom-abc": "ignored"],
            hiddenPresets: ["opendns"],
            presetOrder: ["custom-doh", "cloudflare"],
            autoSwitchEnabled: true,
            rules: [
                .init(id: "r1", ssid: "Home", bssid: nil, presetId: "custom-abc", enabled: true),
                .init(id: "r2", ssid: "Cafe", bssid: nil, presetId: "does-not-exist", enabled: true)
            ],
            fallbackPresetId: "does-not-exist"
        )
        let skipped = SettingsProfileImporter.applyDNS(dns, defaults: target.defaults)
        XCTAssertEqual(skipped.count, 4)

        let presets = SettingsProfileImporter.customDNSPresets(target.defaults)
        XCTAssertEqual(presets.map(\.id), ["local-1", "custom-abc", "custom-doh", "custom-dot"])
        XCTAssertEqual(presets[1].name, "home (2)")
        XCTAssertEqual(presets[2].transport, .https(url: "https://dns.nextdns.io/abc"))
        XCTAssertEqual(presets[3].transport, .tls(serverName: "dns.quad9.net"))
        XCTAssertEqual(SettingsProfileImporter.dnsRules(target.defaults).map(\.id), ["r1"])
        XCTAssertEqual(target.defaults.dictionary(forKey: "dnsPresetCustomNames") as? [String: String], ["cloudflare": "Work DNS"])
        XCTAssertEqual(target.defaults.string(forKey: "dnsRuleFallbackPresetID"), "")
        XCTAssertTrue(target.defaults.bool(forKey: "dnsAutoSwitchEnabled"))
        XCTAssertEqual(Set(target.defaults.stringArray(forKey: "dnsSeenEncryptedBuiltIns") ?? []),
                       Set(DNSPreset.encryptedBuiltIn.map(\.id)))

        // Importing again replaces by id instead of duplicating.
        _ = SettingsProfileImporter.applyDNS(dns, defaults: target.defaults)
        XCTAssertEqual(SettingsProfileImporter.customDNSPresets(target.defaults).count, 4)
    }

    func testDNSExportUsesTheNeutralTransportNames() throws {
        let context = makeContext()
        let presets = [
            DNSPreset(id: "a", name: "A", servers: ["1.1.1.1"], isBuiltIn: false, transport: .https(url: "https://a.example/dns-query")),
            DNSPreset(id: "b", name: "B", servers: ["1.1.1.1"], isBuiltIn: false, transport: .tls(serverName: "b.example"))
        ]
        context.defaults.set(try JSONEncoder().encode(presets), forKey: "customDNSPresets")
        let dns = SettingsProfileExporter.exportDNS(defaults: context.defaults)
        XCTAssertEqual(dns.customPresets.map(\.transport), ["doh", "dot"])
        XCTAssertEqual(dns.customPresets.map(\.endpoint), ["https://a.example/dns-query", "b.example"])
    }

    // MARK: VPN

    func testVPNProfilesTravelWithFilesAndCredentials() async throws {
        let source = makeContext()
        let wireGuard = VPNProfile(name: "Home", kind: .wireGuard, configFileName: "home.conf",
                                   servers: [VPNServerEndpoint(label: "home", host: "vpn.example", port: 51820, transport: "udp")])
        var ikev2 = VPNProfile(name: "Office", kind: .ikev2, configFileName: "", requiresCredentials: true,
                               ikev2Server: "office.example", ikev2RemoteID: "office.example", ikev2Username: "rob")
        ikev2.options.connectOnLaunch = true
        let system = VPNProfile(name: "System", kind: .ikev2, configFileName: "", nativeServiceName: "Corp VPN")
        source.profiles = [wireGuard, ikev2, system]
        source.files[wireGuard.id] = [.init(name: "home.conf", data: Data("[Interface]\nPrivateKey = abc\n".utf8))]
        source.credentials[ikev2.id] = .init(username: "rob", password: "hunter2")
        source.routers = [.init(kind: "openwrt", account: "192.168.1.1", username: "root", password: "pw")]
        source.clashSecret = "clash"

        let export = await SettingsProfileExporter.makePayload(sections: [.vpn], context: source)
        XCTAssertEqual(export.skipped.count, 1, "the system connection is not exported")
        XCTAssertEqual(export.payload.vpn?.profiles.map(\.kind), ["wireguard", "ikev2"])

        let target = makeContext()
        var localAutoConnect = VPNProfile(name: "Local", kind: .wireGuard, configFileName: "l.conf")
        localAutoConnect.options.connectOnLaunch = true
        target.profiles = [localAutoConnect]
        let result = await SettingsProfileImporter.apply(export.payload, from: "macos", sections: [.vpn], context: target)
        XCTAssertTrue(result.skipped.isEmpty, "\(result.skipped)")
        XCTAssertEqual(target.profiles.map(\.name), ["Local", "Home", "Office"])
        XCTAssertEqual(target.profiles[1].id, wireGuard.id)
        XCTAssertEqual(target.files[wireGuard.id]?.first?.data, Data("[Interface]\nPrivateKey = abc\n".utf8))
        XCTAssertEqual(target.credentials[ikev2.id]?.password, "hunter2")
        XCTAssertFalse(target.profiles[2].options.connectOnLaunch, "only one profile connects on launch")
        XCTAssertEqual(target.routers.first?.password, "pw")
        XCTAssertEqual(target.clashSecret, "clash")
    }

    func testUnsafeVPNFilePathsAreRefused() async throws {
        for path in ["/etc/passwd", "../escape.conf", "a/../../b.conf", "a//b.conf", "~/x.conf", "a\\b.conf", ""] {
            XCTAssertFalse(SettingsProfileImporter.isSafeRelativePath(path), path)
        }
        XCTAssertTrue(SettingsProfileImporter.isSafeRelativePath("certs/ca.crt"))

        let profile = ProfileVPN.Profile(
            id: UUID().uuidString, name: "Evil", kind: "openvpn", configFileName: "../evil.ovpn",
            servers: [], selectedServerIndex: 0, requiresCredentials: false, ikev2: nil,
            options: .init(autoReconnect: false, killSwitch: nil, connectOnLaunch: false, useProfileDNS: false, dnsPresetId: nil),
            createdAt: nil, files: ["../evil.ovpn": Data("remote x".utf8).base64EncodedString()], credentials: nil
        )
        let target = makeContext()
        let skipped = SettingsProfileImporter.applyVPN(ProfileVPN(profiles: [profile]), context: target)
        XCTAssertEqual(skipped.count, 1)
        XCTAssertTrue(target.profiles.isEmpty)
    }

    // MARK: History

    func testHistoryMergeKeepsTheLargerValueAndIsIdempotent() {
        var local: ProfileHistory.Statistics.Buckets = [
            "2026-12-01": ["en0": .init(downloadBytes: 100, uploadBytes: 50)]
        ]
        let imported: ProfileHistory.Statistics.Buckets = [
            "2026-12-01": ["en0": .init(downloadBytes: 80, uploadBytes: 70), "en7": .init(downloadBytes: 5, uploadBytes: 5)],
            "2026-11-30": ["en0": .init(downloadBytes: 1, uploadBytes: 2)]
        ]
        StatisticsStore.mergeMax(imported, into: &local)
        let once = local
        StatisticsStore.mergeMax(imported, into: &local)
        XCTAssertEqual(local, once)
        XCTAssertEqual(local["2026-12-01"]?["en0"], .init(downloadBytes: 100, uploadBytes: 70))
        XCTAssertEqual(local["2026-12-01"]?["en7"], .init(downloadBytes: 5, uploadBytes: 5))
        XCTAssertEqual(local["2026-11-30"]?["en0"], .init(downloadBytes: 1, uploadBytes: 2))
    }

    func testAppHistoryOnlyComesFromTheSamePlatform() async {
        var payload = SettingsProfilePayload()
        payload.history = ProfileHistory(
            timeZone: "Europe/Berlin",
            statistics: .init(appDaily: ["2026-12-01": ["chrome": .init(downloadBytes: 9, uploadBytes: 9)]]),
            speedTests: []
        )
        let fromWindows = makeContext()
        _ = await SettingsProfileImporter.apply(payload, from: "windows", sections: [.history], context: fromWindows)
        XCTAssertEqual(fromWindows.importedIncludeApps, false)
        XCTAssertTrue(fromWindows.statistics.appDaily.isEmpty)

        let fromMac = makeContext()
        _ = await SettingsProfileImporter.apply(payload, from: "macos", sections: [.history], context: fromMac)
        XCTAssertEqual(fromMac.importedIncludeApps, true)
        XCTAssertFalse(fromMac.statistics.appDaily.isEmpty)
    }

    func testOnlyCheckedSectionsAreApplied() async throws {
        var payload = SettingsProfilePayload()
        payload.settings = ["useBits": .bool(true)]
        payload.dns = ProfileDNS(customPresets: [], presetNames: [:], hiddenPresets: [], presetOrder: [],
                                 autoSwitchEnabled: true, rules: [], fallbackPresetId: "")
        let target = makeContext()
        _ = await SettingsProfileImporter.apply(payload, from: "macos", sections: [.dns], context: target)
        XCTAssertFalse(target.defaults.bool(forKey: "useBits"))
        XCTAssertTrue(target.defaults.bool(forKey: "dnsAutoSwitchEnabled"))
    }

    // MARK: Fixtures shared with Windows

    static let fixturePassword = "netfluss-fixture"

    static var fixtureDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/SettingsProfile", isDirectory: true)
    }

    /// Every fixture, from either platform, must open and apply cleanly.
    func testEveryFixtureOpensAndApplies() async throws {
        let urls = (try? FileManager.default.contentsOfDirectory(at: Self.fixtureDirectory, includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "netfluss" } ?? []
        XCTAssertTrue(urls.contains { $0.lastPathComponent.hasPrefix("macos-") }, "the Mac fixtures are missing")
        for url in urls {
            let envelope = try SettingsProfileFile.readEnvelope(Data(contentsOf: url))
            let payload = try SettingsProfileFile.payload(of: envelope, password: envelope.isEncrypted ? Self.fixturePassword : nil)
            let target = makeContext()
            target.adapters = [.init(id: "en0", displayName: "Wi-Fi")]
            let result = await SettingsProfileImporter.apply(payload, from: envelope.platform,
                                                             sections: Set(envelope.knownSections), context: target)
            let name = url.lastPathComponent
            XCTAssertNotNil(payload.settings, name)
            XCTAssertEqual(target.defaults.double(forKey: "refreshInterval"), 2, name)
            XCTAssertFalse(SettingsProfileImporter.customDNSPresets(target.defaults).isEmpty, name)
            XCTAssertFalse(target.speedTests.isEmpty, name)
            if envelope.isEncrypted {
                XCTAssertFalse(target.profiles.isEmpty, name)
                XCTAssertTrue(result.skipped.allSatisfy { !$0.contains("VPN") }, "\(name): \(result.skipped)")
            }
        }
    }

    /// Writes the Mac fixtures. Run with NETFLUSS_WRITE_FIXTURES=1 when the
    /// format changes, and commit the files.
    func testWriteMacFixtures() async throws {
        guard ProcessInfo.processInfo.environment["NETFLUSS_WRITE_FIXTURES"] == "1" else {
            throw XCTSkip("Set NETFLUSS_WRITE_FIXTURES=1 to rewrite the Mac fixtures")
        }
        let source = makeContext()
        let d = source.defaults
        d.set(2.0, forKey: "refreshInterval")
        d.set(true, forKey: "useBits")
        d.set("de", forKey: "appLanguage")
        d.set("custom", forKey: "downloadColor")
        d.set("FF8800", forKey: "downloadColorHex")
        d.set("arrow.up.arrow.down", forKey: "menuBarIconSymbol")
        d.set("list", forKey: "connectionStatusMode")
        d.set(["totals", "dns", "adapters", "connection", "router", "wifi", "vpn", "topApps", "usage", "timer"], forKey: "popoverSectionOrder")
        d.set(true, forKey: "showDNSSwitcher")
        d.set(["Home", "Office"], forKey: "pinnedWifiSSIDs")
        d.set("dashboard", forKey: "menuBarMode")
        source.adapters = [.init(id: "en0", displayName: "Wi-Fi"), .init(id: "en7", displayName: "USB 10/100/1000 LAN")]
        d.set(try JSONEncoder().encode(["en0": "Home Wi-Fi"]), forKey: "adapterCustomNames")
        d.set(["en7"], forKey: "hiddenAdapters")
        d.set(["en0", "en7"], forKey: "adapterOrder")
        let presets = [
            DNSPreset(id: "5C3A1C2E-0000-4000-8000-000000000001", name: "Pi-hole", servers: ["192.168.1.2"], isBuiltIn: false),
            DNSPreset(id: "5C3A1C2E-0000-4000-8000-000000000002", name: "NextDNS", servers: ["45.90.28.0", "2a07:a8c0::"],
                      isBuiltIn: false, transport: .https(url: "https://dns.nextdns.io/abc123")),
            DNSPreset(id: "5C3A1C2E-0000-4000-8000-000000000003", name: "Quad9 TLS", servers: ["9.9.9.9"],
                      isBuiltIn: false, transport: .tls(serverName: "dns.quad9.net"))
        ]
        d.set(try JSONEncoder().encode(presets), forKey: "customDNSPresets")
        d.set(["cloudflare": "Work DNS"], forKey: "dnsPresetCustomNames")
        d.set(["opendns", "google-dot"], forKey: "hiddenDNSPresets")
        d.set(["5C3A1C2E-0000-4000-8000-000000000001", "cloudflare"], forKey: "dnsPresetOrder")
        d.set(true, forKey: "dnsAutoSwitchEnabled")
        d.set(try JSONEncoder().encode([
            DNSRule(id: "9E1F0000-0000-4000-8000-000000000001", ssid: "Home", presetID: "5C3A1C2E-0000-4000-8000-000000000001"),
            DNSRule(id: "9E1F0000-0000-4000-8000-000000000002", ssid: "Office", bssid: "aa:bb:cc:dd:ee:ff", presetID: "quad9-doh", enabled: false)
        ]), forKey: "dnsRules")
        d.set("cloudflare", forKey: "dnsRuleFallbackPresetID")

        let created = Date(timeIntervalSince1970: 1_762_074_000)
        var openVPN = VPNProfile(id: UUID(uuidString: "0B1E0000-0000-4000-8000-000000000001")!, name: "Office OpenVPN", kind: .openVPN,
                                 configFileName: "office.ovpn",
                                 servers: [VPNServerEndpoint(id: UUID(uuidString: "0B1E0000-0000-4000-8000-0000000000A1")!,
                                                             label: "office", host: "vpn.example.com", port: 1194,
                                                             transport: "udp", configFileName: "office.ovpn")],
                                 requiresCredentials: true, createdAt: created)
        openVPN.options.autoReconnect = true
        let wireGuard = VPNProfile(id: UUID(uuidString: "0B1E0000-0000-4000-8000-000000000002")!, name: "Home WireGuard",
                                   kind: .wireGuard, configFileName: "home.conf",
                                   servers: [VPNServerEndpoint(id: UUID(uuidString: "0B1E0000-0000-4000-8000-0000000000A2")!,
                                                               label: "home", host: "home.example.com", port: 51820,
                                                               transport: "udp", configFileName: "home.conf")],
                                   createdAt: created)
        let ikev2 = VPNProfile(id: UUID(uuidString: "0B1E0000-0000-4000-8000-000000000003")!, name: "Office IKEv2", kind: .ikev2,
                               configFileName: "", requiresCredentials: true, ikev2Server: "ikev2.example.com",
                               ikev2RemoteID: "ikev2.example.com", ikev2Username: "fixture", createdAt: created)
        source.profiles = [openVPN, wireGuard, ikev2]
        source.files[openVPN.id] = [
            .init(name: "office.ovpn", data: Data("client\ndev tun\nproto udp\nremote vpn.example.com 1194\nca certs/ca.crt\nauth-user-pass\n".utf8)),
            .init(name: "certs/ca.crt", data: Data("-----BEGIN CERTIFICATE-----\nZml4dHVyZQ==\n-----END CERTIFICATE-----\n".utf8))
        ]
        source.files[wireGuard.id] = [
            .init(name: "home.conf", data: Data("[Interface]\nPrivateKey = aGVsbG8gZml4dHVyZSBwcml2YXRlIGtleSAxMjM0NTY=\nAddress = 10.0.0.2/32\n\n[Peer]\nPublicKey = cHVibGljIGtleSBmb3IgdGhlIGZpeHR1cmUgMTIzNDU=\nEndpoint = home.example.com:51820\nAllowedIPs = 0.0.0.0/0\n".utf8))
        ]
        source.credentials[openVPN.id] = .init(username: "fixture", password: "openvpn-password")
        source.credentials[ikev2.id] = .init(username: "fixture", password: "ikev2-password")
        source.routers = [
            .init(kind: "openwrt", account: "192.168.1.1", username: "root", password: "router-password"),
            .init(kind: "unifiApiKey", account: "unifi.local", username: nil, password: "unifi-api-key")
        ]
        source.clashSecret = "clash-secret"
        source.statistics = ProfileHistory.Statistics(
            adapterDisplayNames: ["en0": "Wi-Fi", "en7": "USB 10/100/1000 LAN"],
            adapterHourly: ["2026-12-07-09": ["en0": .init(downloadBytes: 1_000_000, uploadBytes: 200_000)]],
            adapterDaily: ["2026-12-06": ["en0": .init(downloadBytes: 5_000_000_000, uploadBytes: 400_000_000)],
                           "2026-12-07": ["en0": .init(downloadBytes: 3_000_000_000, uploadBytes: 100_000_000),
                                          "en7": .init(downloadBytes: 10_000, uploadBytes: 5_000)]],
            appHourly: ["2026-12-07-09": ["Safari": .init(downloadBytes: 800_000, uploadBytes: 50_000)]],
            appDaily: ["2026-12-07": ["Safari": .init(downloadBytes: 2_000_000_000, uploadBytes: 50_000_000)]],
            nodeHourly: [:],
            nodeDaily: ["2026-12-07": ["HK 01": .init(downloadBytes: 1_234, uploadBytes: 567)]]
        )
        source.speedTests = [
            SpeedTestResult(id: UUID(uuidString: "5EED0000-0000-4000-8000-000000000001")!, provider: .mlab,
                            startedAt: Date(timeIntervalSince1970: 1_765_100_000), finishedAt: Date(timeIntervalSince1970: 1_765_100_030),
                            downloadMbps: 512.3, uploadMbps: 48.1, latencyMs: 12, jitterMs: 1.5,
                            serverName: "mlab1-fra05", serverLocation: "Frankfurt", note: "Fixture"),
            SpeedTestResult(id: UUID(uuidString: "5EED0000-0000-4000-8000-000000000002")!, provider: .cloudflare,
                            startedAt: Date(timeIntervalSince1970: 1_765_000_000), finishedAt: Date(timeIntervalSince1970: 1_765_000_020),
                            downloadMbps: 300, uploadMbps: nil, latencyMs: nil, jitterMs: nil,
                            serverName: nil, serverLocation: nil)
        ]

        let now = Date(timeIntervalSince1970: 1_765_188_930)
        try FileManager.default.createDirectory(at: Self.fixtureDirectory, withIntermediateDirectories: true)
        let plain = await SettingsProfileExporter.makePayload(sections: [.settings, .dns, .history], context: source).payload
        try SettingsProfileFile.write(plain, sections: [.settings, .dns, .history], password: nil, appVersion: "2.9", now: now)
            .write(to: Self.fixtureDirectory.appendingPathComponent("macos-plain.netfluss"))
        let full = await SettingsProfileExporter.makePayload(sections: Set(SettingsProfileSection.allCases), context: source).payload
        try SettingsProfileFile.write(full, sections: SettingsProfileSection.allCases, password: Self.fixturePassword,
                                      appVersion: "2.9", now: now)
            .write(to: Self.fixtureDirectory.appendingPathComponent("macos-encrypted.netfluss"))
    }
}
