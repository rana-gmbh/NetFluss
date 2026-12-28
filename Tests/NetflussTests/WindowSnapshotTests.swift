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
import SwiftUI
import XCTest
@testable import Netfluss

/// Renders the windows with sample data into PNG files, to look at a layout in
/// light and dark, in every language, without running a second NetFluss:
///
///     NETFLUSS_SNAPSHOTS=/tmp/shots swift test --filter WindowSnapshotTests
///
/// Skipped otherwise. Settings go into the volatile argument domain and all
/// stores into a temporary folder, so nothing of the user's is read or written.
@MainActor
final class WindowSnapshotTests: XCTestCase {
    private var folder: URL!
    private var temporary: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["NETFLUSS_SNAPSHOTS"], !path.isEmpty else {
            throw XCTSkip("Set NETFLUSS_SNAPSHOTS to a folder to render the windows.")
        }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("netfluss-snapshots-\(UUID().uuidString)", isDirectory: true)
        for url in [folder!, temporary!] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
    }

    // MARK: - Main window

    func testInstrument() throws {
        try renderMainWindow("instrument-full", settings: SampleData.everything)
        try renderMainWindow("instrument-first-run", settings: [:])
        try renderMainWindow("instrument-two-columns", settings: ["showTopApps": true])
        try renderMainWindow("instrument-bits-list", settings: SampleData.everything.merging([
            "useBits": true, "connectionStatusMode": "list", "appLanguage": "de"
        ]) { $1 }, appearances: [.darkAqua])
        try renderMainWindow("instrument-narrow-screen", settings: SampleData.everything, availableWidth: 700, appearances: [.darkAqua])
        try renderMainWindow("instrument-low-screen", settings: SampleData.everything, screenHeight: 560, appearances: [.darkAqua])
    }

    func testClassic() throws {
        try renderMainWindow("classic", settings: SampleData.everything.merging([
            MainWindowStyle.defaultsKey: "classic"
        ]) { $1 })
    }

    private func renderMainWindow(
        _ name: String,
        settings: [String: Any],
        availableWidth: CGFloat = 1400,
        screenHeight: CGFloat = 1000,
        appearances: [NSAppearance.Name] = [.darkAqua, .aqua]
    ) throws {
        apply(settings)
        let sample = SampleData(temporary: temporary)
        // Lets the managers finish their first look at the system, then puts the
        // sample back over what they found.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        sample.fill()
        let view = MainWindowView(
            availableWidth: availableWidth,
            screenVisibleFrame: CGRect(x: 0, y: 0, width: availableWidth + 24, height: screenHeight),
            isPinned: false,
            actions: MainWindowActions()
        )
        .environmentObject(sample.monitor)
        .environmentObject(sample.statistics)
        .environmentObject(sample.wifi)
        .environmentObject(sample.vpn)
        .environment(\.locale, AppLanguage.selected.locale)
        // Classic relies on the popover's material.
        .background(Color(nsColor: .windowBackgroundColor))

        for appearance in appearances {
            try render(view, name: "\(name)-\(appearance == .aqua ? "light" : "dark")", appearance: appearance)
        }
    }

    // MARK: - Settings

    func testSettings() throws {
        for pane in PreferencePane.allCases {
            try renderSettings("settings-\(pane.rawValue)", pane: pane, settings: SampleData.everySetting, height: pane == .appearance ? 1700 : 1000)
        }
    }

    func testSettingsVariants() throws {
        try renderSettings("settings-statistics-proxy", pane: .statistics, settings: SampleData.everySetting.merging([
            "collectProxyNodeStatistics": true
        ]) { $1 }, height: 700, appearances: [.aqua])
        try render(PreferenceSearchResults(query: "menu bar") { _ in }, name: "settings-search-dark", appearance: .darkAqua, size: CGSize(width: 1032, height: 740))
        try renderSettings("settings-appearance-first-run", pane: .appearance, settings: [:], appearances: [.darkAqua])
        for pane in [PreferencePane.appearance, .router, .dns] {
            try renderSettings("settings-\(pane.rawValue)-german", pane: pane, settings: SampleData.everySetting.merging([
                "appLanguage": "de"
            ]) { $1 }, appearances: [.aqua])
            try renderSettings("settings-\(pane.rawValue)-narrow", pane: pane, settings: SampleData.everySetting, width: 720, height: 1500, appearances: [.darkAqua])
        }
    }

    private func renderSettings(
        _ name: String,
        pane: PreferencePane,
        settings: [String: Any],
        width: CGFloat = 1032,
        height: CGFloat = 1000,
        appearances: [NSAppearance.Name] = [.darkAqua, .aqua]
    ) throws {
        apply(settings)
        let sample = SampleData(temporary: temporary)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        sample.fill()
        // An address no real router answers to, and no stored password belongs to.
        sample.monitor.gatewayIP = "192.0.2.1"
        let view = PreferencesView(pane: pane)
            .environmentObject(PreferencesNetworkState(monitor: sample.monitor))
            .environmentObject(sample.vpn)
            .environment(\.locale, AppLanguage.selected.locale)
        for appearance in appearances {
            try render(view, name: "\(name)-\(appearance == .aqua ? "light" : "dark")", appearance: appearance, size: CGSize(width: width, height: height))
        }
    }

    // MARK: - Rendering

    private func apply(_ settings: [String: Any]) {
        var domain: [String: Any] = [
            "showTotalsHeader": true, "showAdapterList": true, "connectionStatusMode": "flow",
            "appLanguage": "en", "collectAppStatistics": false,
            "hiddenDNSPresets": DNSPreset.builtIn.filter(\.isEncrypted).map(\.id)
        ]
        domain.merge(settings) { $1 }
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    /// At its own size, or in a window of the given one.
    private func render(_ view: some View, name: String, appearance: NSAppearance.Name, size: CGSize? = nil) throws {
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        // Two passes: the content reports its height, the window then adopts it.
        for _ in 0..<3 {
            window.setContentSize(size ?? hosting.fittingSize)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        let bounds = hosting.bounds
        XCTAssertGreaterThan(bounds.height, 100, name)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = bounds.size
        hosting.cacheDisplay(in: bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("\(name).png"))
        print("snapshot \(name): \(Int(bounds.width)) × \(Int(bounds.height))")
        window.contentView = nil
        window.close()
    }
}

/// The network the design was drawn with: no real addresses or names.
@MainActor
private struct SampleData {
    static let everything: [String: Any] = [
        "showTopApps": true, "showDNSSwitcher": true, "showWifiSwitcher": true, "showVPN": true,
        "showUsageSummary": true, "collectStatistics": true, "showTrafficTimer": true, "unifiEnabled": true
    ]

    /// Every switch on, so that every row shows.
    static let everySetting = everything.merging([
        "collectAppStatistics": true, "topAppsGracePeriodEnabled": true, "adapterGracePeriodEnabled": true,
        "showOtherAdapters": true, "hiddenApps": ["mDNSResponder"], "dnsAutoSwitchEnabled": true, "menuBarShowResolver": true,
        "wifiLimitEnabled": true, "menuBarVPNIndicator": "shield", "menuBarShowCountryFlag": true, "menuBarLinkIndicator": true,
        "fritzBoxEnabled": true, "openWRTEnabled": true, "opnsenseEnabled": true
    ]) { $1 }

    let monitor = NetworkMonitor()
    let statistics: StatisticsManager
    let wifi = WifiManager()
    let vpn: VPNManager

    init(temporary: URL) {
        statistics = StatisticsManager(monitor: monitor, archiveURL: temporary.appendingPathComponent("statistics.json"))
        vpn = VPNManager(store: VPNProfileStore(baseDirectory: temporary.appendingPathComponent("VPN")))
    }

    func fill() {
        monitor.adapters = [
            AdapterStatus(
                id: "en7", displayName: "Thunderbolt Ethernet", type: .ethernet, isTunnelInterface: false, isUp: true,
                linkSpeedBps: 2_500_000_000, wifiMode: nil, wifiTxRateMbps: nil, wifiSSID: nil, wifiDetail: nil,
                rxBytes: 0, txBytes: 0, rxRateBps: 3_380_000, txRateBps: 478_000
            ),
            AdapterStatus(
                id: "en0", displayName: "Wi-Fi", type: .wifi, isTunnelInterface: false, isUp: true,
                linkSpeedBps: nil, wifiMode: "802.11ax (5 GHz)", wifiTxRateMbps: 1200, wifiSSID: "Studio",
                wifiDetail: WifiDetail(phyMode: "802.11ax", security: "WPA3", channelNumber: 44, channelWidth: "80 MHz", rssi: -48, noise: -92, bssid: nil),
                rxBytes: 0, txBytes: 0, rxRateBps: 41_200, txRateBps: 8_050
            ),
            AdapterStatus(
                id: "utun4", displayName: "utun4", type: .other, isTunnelInterface: true, isUp: true,
                linkSpeedBps: nil, wifiMode: nil, wifiTxRateMbps: nil, wifiSSID: nil, wifiDetail: nil,
                rxBytes: 0, txBytes: 0, rxRateBps: 0, txRateBps: 0
            )
        ]
        let everythingOn = UserDefaults.standard.bool(forKey: "showVPN")
        monitor.internalIP = "192.168.1.121"
        monitor.gatewayIP = "192.168.1.1"
        monitor.externalIP = "203.0.113.24"
        monitor.externalIPCountryCode = everythingOn ? "NL" : "DE"
        monitor.vpnTunnels = everythingOn ? ["utun4"] : []
        monitor.topApps = [
            AppTraffic(id: "1", name: "Safari", rxRateBps: 1_940_000, txRateBps: 62_000),
            AppTraffic(id: "2", name: "Dropbox", rxRateBps: 812_000, txRateBps: 318_000),
            AppTraffic(id: "3", name: "Mail", rxRateBps: 386_000, txRateBps: 24_100),
            AppTraffic(id: "4", name: "Music", rxRateBps: 214_000, txRateBps: 4_020),
            AppTraffic(id: "5", name: "softwareupdated", rxRateBps: 31_000, txRateBps: 1_100)
        ]
        monitor.recentAppNames = ["Safari", "Dropbox", "Mail", "Music", "softwareupdated"]
        monitor.activeDNSPresetID = "cloudflare"
        monitor.unifi = UniFiBandwidth(rxRateBps: 3_610_000, txRateBps: 522_000, maxDownstreamMbps: 1000, maxUpstreamMbps: 50)

        statistics.show(usageSummary: StatisticsUsageSummary(
            today: .init(downloadBytes: 6_180_000_000, uploadBytes: 1_240_000_000),
            month: .init(downloadBytes: 148_300_000_000, uploadBytes: 36_900_000_000)
        ))

        func network(_ ssid: String, _ band: String, _ rssi: Int, current: Bool = false, saved: Bool = false, pinned: Bool = false) -> WifiNetwork {
            WifiNetwork(
                id: ssid, ssid: ssid, bssid: nil, rssi: rssi, isSecured: true, security: "WPA3 Personal", channelNumber: 44,
                channelWidth: "80 MHz", band: band, isCurrent: current, isSaved: saved, isPinned: pinned, isAvailable: true
            )
        }
        wifi.show(networks: [
            network("Studio", "5 GHz", -48, current: true, pinned: true),
            network("Studio Guest", "5 GHz", -55, saved: true),
            network("Workshop", "2.4 GHz", -71, saved: true),
            network("Printer Setup", "2.4 GHz", -82)
        ])

        let office = VPNProfile(
            name: "Office", kind: .openVPN, configFileName: "office.ovpn",
            servers: ["Amsterdam", "Frankfurt", "Zurich"].map { VPNServerEndpoint(label: $0, host: "vpn.example.com") }
        )
        vpn.show(
            profiles: [office, VPNProfile(name: "Travel", kind: .wireGuard, configFileName: "travel.conf")],
            status: VPNRuntimeStatus(state: .connected, profileID: office.id, assignedIP: "10.8.0.6", tunnelInterface: "utun4")
        )

        TrafficTimer.shared.show(
            state: .running, elapsed: 785, download: 21_600_000, upload: 18_500_000,
            startedAt: Date(timeIntervalSince1970: 1_798_470_000)
        )

        // A plausible minute: slow swells plus a few bursts, the same every time.
        let now = Date()
        for second in 0...60 {
            let t = Double(second)
            let down = 1.6 + 0.9 * sin(t / 6) + 0.5 * sin(t / 2.3) + (second % 17 == 0 ? 1.2 : 0)
            let up = 0.32 + 0.12 * sin(t / 4 + 1) + (second % 23 == 0 ? 0.25 : 0)
            RateHistory.shared.record(
                RateTotals(rxRateBps: max(0.1, down) * 1_400_000, txRateBps: max(0.05, up) * 1_000_000),
                at: now.addingTimeInterval(t - 60)
            )
        }
    }
}
