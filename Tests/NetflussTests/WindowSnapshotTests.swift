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

    func testQuiet() throws {
        let quiet: [String: Any] = [MainWindowStyle.defaultsKey: "quiet", "quietOpenSection": "dns"]
        let full = SampleData.everything.merging(quiet) { $1 }
        try renderMainWindow("quiet-full", settings: full, screenHeight: 1400)
        try renderMainWindow("quiet-first-run", settings: [MainWindowStyle.defaultsKey: "quiet"])
        try renderMainWindow("quiet-wifi", settings: full.merging(["quietOpenSection": "wifi"]) { $1 }, screenHeight: 1400, appearances: [.darkAqua])
        try renderMainWindow("quiet-bits-list", settings: full.merging([
            "useBits": true, "connectionStatusMode": "list", "appLanguage": "de", "quietOpenSection": "vpn"
        ]) { $1 }, screenHeight: 1400, appearances: [.aqua])
        try renderMainWindow("quiet-low-screen", settings: full, screenHeight: 700, appearances: [.aqua])
    }

    func testTiles() throws {
        let full = SampleData.everything.merging([MainWindowStyle.defaultsKey: "tiles"]) { $1 }
        try renderMainWindow("tiles-full", settings: full, screenHeight: 1400)
        try renderMainWindow("tiles-first-run", settings: [MainWindowStyle.defaultsKey: "tiles"])
        try renderMainWindow("tiles-bits-list", settings: full.merging([
            "useBits": true, "connectionStatusMode": "list", "appLanguage": "de"
        ]) { $1 }, screenHeight: 1400, appearances: [.aqua])
        for language in ["fr", "es", "zh-Hans"] {
            try renderMainWindow("tiles-\(language)", settings: full.merging(["appLanguage": language]) { $1 }, screenHeight: 1400, appearances: [.aqua])
        }
        try renderMainWindow("tiles-low-screen", settings: full, screenHeight: 700, appearances: [.darkAqua])
    }

    func testTilesPages() throws {
        let full = SampleData.everything.merging([MainWindowStyle.defaultsKey: "tiles"]) { $1 }
        for page in [PopoverSection.dns, .wifi, .vpn] {
            try renderMainWindow("tiles-page-\(page.rawValue)", settings: full, tilesPage: page)
        }
    }

    /// Nothing works: no router, a failed VPN and DNS change, no networks in range.
    func testTrouble() throws {
        for (style, page) in [("quiet", PopoverSection.vpn), ("tiles", .vpn), ("tiles", nil), ("instrument", nil)] as [(String, PopoverSection?)] {
            try renderMainWindow(
                "trouble-\(style)\(page.map { "-\($0.rawValue)" } ?? "")",
                settings: SampleData.everything.merging([MainWindowStyle.defaultsKey: style, "quietOpenSection": "vpn"]) { $1 },
                tilesPage: style == "tiles" ? page : nil,
                screenHeight: 1400,
                appearances: [.aqua]
            ) { $0.breakEverything() }
        }
    }

    func testClassic() throws {
        try renderMainWindow("classic", settings: SampleData.everything.merging([
            MainWindowStyle.defaultsKey: "classic"
        ]) { $1 })
    }

    private func renderMainWindow(
        _ name: String,
        settings: [String: Any],
        tilesPage: PopoverSection? = nil,
        availableWidth: CGFloat = 1400,
        screenHeight: CGFloat = 1000,
        appearances: [NSAppearance.Name] = [.darkAqua, .aqua],
        change: (SampleData) -> Void = { _ in }
    ) throws {
        apply(settings)
        let sample = SampleData(temporary: temporary)
        // Lets the managers finish their first look at the system, then puts the
        // sample back over what they found.
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        sample.fill()
        change(sample)
        let view = mainWindow(sample, tilesPage: tilesPage, availableWidth: availableWidth, screenHeight: screenHeight)
        for appearance in appearances {
            try render(view, name: "\(name)-\(appearance == .aqua ? "light" : "dark")", appearance: appearance)
        }
    }

    private func mainWindow(
        _ sample: SampleData,
        tilesPage: PopoverSection? = nil,
        availableWidth: CGFloat = 1400,
        screenHeight: CGFloat = 1400,
        actions: MainWindowActions = MainWindowActions()
    ) -> some View {
        let screen = CGRect(x: 0, y: 0, width: availableWidth + 24, height: screenHeight)
        return Group {
            if let tilesPage {
                TilesView(width: TilesView.width, screenVisibleFrame: screen, isPinned: false, actions: actions, openPage: tilesPage)
            } else {
                MainWindowView(availableWidth: availableWidth, screenVisibleFrame: screen, isPinned: false, actions: actions)
            }
        }
        .environmentObject(sample.monitor)
        .environmentObject(sample.statistics)
        .environmentObject(sample.wifi)
        .environmentObject(sample.vpn)
        .environment(\.locale, AppLanguage.selected.locale)
        // Classic relies on the popover's material.
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// Clicks where a person would: a picture can look right while something
    /// invisible lies on top of a button.
    func testClicks() throws {
        // Quiet: a line folds its list out and in again.
        try withMainWindow("quiet") { window, height in
            let closed = height()
            window.click(x: 100, y: 372)   // DNS
            XCTAssertGreaterThan(height(), closed + 100, "DNS folds out")
            window.click(x: 100, y: 372)
            XCTAssertEqual(height(), closed, accuracy: 1, "and in again")
        }
        // Tiles: a tile opens its page, the round button leads back.
        try withMainWindow("tiles") { window, height in
            let home = height()
            for (name, x, y) in [("DNS", 100.0, 389.0), ("Wi-Fi", 100, 452), ("VPN", 260, 389)] {
                window.click(x: x, y: y)
                XCTAssertLessThan(height(), home - 100, "\(name) opens")
                window.click(x: 35, y: 197)
                XCTAssertEqual(height(), home, accuracy: 1, "Back from \(name)")
            }
        }
        // The buttons on top and at the bottom of every view.
        for style in [MainWindowStyle.instrument, .quiet, .tiles] {
            var clicked: [String] = []
            let actions = MainWindowActions(
                togglePin: { clicked.append("pin") }, showMenu: { clicked.append("menu") },
                showStatistics: { clicked.append("statistics") }, showSpeedTest: { clicked.append("speed") },
                showNetworkSlice: { clicked.append("slice") }, showPreferences: { clicked.append("preferences") }
            )
            try withMainWindow(style.rawValue, actions: actions) { window, height in
                let width = MainWindowView.contentWidth(availableWidth: 1400)
                window.click(x: width - 54, y: 24)
                window.click(x: width - 24, y: 24)
                let bottom = height() - (style == .instrument ? 20 : 34)
                let xs = style == .instrument ? [50, 150, 270, width - 50] : (0..<4).map { width * (CGFloat($0) + 0.5) / 4 }
                for x in xs { window.click(x: x, y: bottom) }
            }
            XCTAssertEqual(clicked, ["menu", "pin", "statistics", "speed", "slice", "preferences"], style.rawValue)
        }
    }

    private func withMainWindow(
        _ style: String,
        actions: MainWindowActions = MainWindowActions(),
        _ body: (NSWindow, () -> CGFloat) throws -> Void
    ) throws {
        apply(SampleData.everything.merging([MainWindowStyle.defaultsKey: style]) { $1 })
        // What a click saves goes to the test's own domain, and is taken out again.
        defer { UserDefaults.standard.removeObject(forKey: "quietOpenSection") }
        let sample = SampleData(temporary: temporary)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        sample.fill()
        let hosting = NSHostingView(rootView: mainWindow(sample, actions: actions))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        // Buttons only react in a window that is on screen; this one is far off it.
        NSApplication.shared.setActivationPolicy(.accessory)
        window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        window.orderFrontRegardless()
        let height: () -> CGFloat = {
            for _ in 0..<3 {
                window.setContentSize(hosting.fittingSize)
                hosting.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            return hosting.bounds.height
        }
        _ = height()
        try body(window, height)
        window.contentView = nil
        window.close()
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

    // MARK: - Statistics

    func testStatistics() throws {
        let on: [String: Any] = ["collectStatistics": true, "collectAppStatistics": true]
        let nodes = on.merging(["collectProxyNodeStatistics": true]) { $1 }
        try renderStatistics("statistics-24h", settings: on)
        try renderStatistics("statistics-1h-few", settings: on, range: .lastHour, appearances: [.aqua]) { archive in
            archive.keep(adapters: ["en0", "utun3"], apps: ["Zoom", "Safari", "Slack", "Figma"])
        }
        try renderStatistics("statistics-1y-nodes", settings: nodes, range: .lastYear) { $0.addNodes(); $0.addManyApps() }
        try renderStatistics("statistics-1y-nodes-narrow", settings: nodes, range: .lastYear, width: 860, appearances: [.darkAqua]) { $0.addNodes(); $0.addManyApps() }
        try renderStatistics("statistics-30d-low-screen", settings: on, range: .last30Days, screenHeight: 560, appearances: [.aqua])
        try renderStatistics("statistics-30d-chosen-height", settings: on, range: .last30Days, chosenHeight: 860, width: 1200, appearances: [.darkAqua]) { $0.addManyApps() }
        try renderStatistics("statistics-7d-no-apps", settings: ["collectStatistics": true], range: .last7Days, appearances: [.aqua]) { $0.keep(apps: []) }
        try renderStatistics("statistics-off", settings: [:], appearances: [.aqua]) { $0 = .empty }
        try renderStatistics("statistics-quiet-colours", settings: on.merging([MainWindowStyle.defaultsKey: "quiet"]) { $1 })
        for language in ["de", "fr", "es", "zh-Hans", "zh-Hant"] {
            try renderStatistics("statistics-\(language)", settings: nodes.merging(["appLanguage": language]) { $1 }, appearances: [.aqua]) { $0.addNodes(); $0.addManyApps() }
        }
    }

    private func renderStatistics(
        _ name: String,
        settings: [String: Any],
        range: StatisticsRange = .last24Hours,
        screenHeight: CGFloat = 1000,
        chosenHeight: CGFloat? = nil,
        width: CGFloat = 960,
        appearances: [NSAppearance.Name] = [.darkAqua, .aqua],
        change: (inout StatisticsArchive) -> Void = { _ in }
    ) throws {
        apply(settings)
        let manager = try statistics(change)
        let height = StatisticsWindowHeight()
        height.limit = screenHeight
        height.isChosen = chosenHeight != nil
        var fitted: CGFloat = 0
        height.fit = { fitted = $0 }
        let view = StatisticsView(height: height, range: range).environmentObject(manager)
        // The first picture is only taken for the height the content asks for.
        let size = { CGSize(width: width, height: chosenHeight ?? (fitted > 0 ? min(fitted, screenHeight) : 640)) }
        for appearance in [appearances[0], appearances[0]] + appearances {
            try render(view, name: "\(name)-\(appearance == .aqua ? "light" : "dark")", appearance: appearance, size: size())
        }
        XCTAssertGreaterThan(fitted, 0, name)
    }

    /// The window follows the data until somebody sets its height.
    func testStatisticsWindowFollowsItsContent() throws {
        apply(["collectStatistics": true, "collectAppStatistics": true])
        var archive = StatisticsDemoData.makeArchive(now: Date())
        archive.adapterMinute = archive.adapterMinute.mapValues { $0.filter { $0.key == "en0" } }
        archive.appMinute = archive.appMinute.mapValues { $0.filter { $0.key == "Safari" } }
        let manager = try statistics { $0 = archive }
        let controller = StatisticsWindowController()
        let window = controller.makeWindow(manager: manager)
        window.setFrameOrigin(NSPoint(x: -9000, y: 200))
        NSApplication.shared.setActivationPolicy(.accessory)
        window.orderFrontRegardless()
        defer { window.close() }
        func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.7)) }
        wait()
        let day = window.frame
        XCTAssertGreaterThan(day.height, 560)
        XCTAssertLessThan(day.height, 720)

        window.click(x: window.frame.width - 415, y: 26)   // 1H
        wait()
        XCTAssertLessThan(window.frame.height, day.height - 80, "one app needs less room than ten")
        XCTAssertEqual(window.frame.maxY, day.maxY, accuracy: 1, "the top edge stays")

        window.setContentSize(NSSize(width: 960, height: 800))
        wait()
        manager.loadReport(for: .last24Hours)
        wait()
        XCTAssertEqual(window.frame.height, 800, accuracy: 1, "a chosen height stays")
    }

    /// The numbers of one bar, as they show while the pointer rests on it.
    func testStatisticsChartUnderThePointer() throws {
        apply([:])
        let hour = try XCTUnwrap(Calendar.current.dateInterval(of: .hour, for: Date())?.start)
        let points = (0..<24).map { (index: Int) -> StatisticsTimelinePoint in
            let amount: UInt64 = index == 9 ? 0 : UInt64(index) * 1_000_000
            return StatisticsTimelinePoint(
                id: "\(index)", date: hour.addingTimeInterval(Double(index - 23) * 3600),
                downloadBytes: amount * 31, uploadBytes: amount * 9, isRecorded: index != 9
            )
        }
        func chart(_ hovered: Int?) -> some View {
            StatisticsChart(
                title: "Last 24 Hours · Hourly Traffic", points: points, dates: StatisticsDates(granularity: .hour),
                downloadColor: .teal, uploadColor: .orange, hovered: hovered
            )
            .padding(20)
            .background(Palette.background)
        }
        try render(chart(17), name: "statistics-chart-hovered", appearance: .aqua, size: CGSize(width: 700, height: 260))
        try render(chart(9), name: "statistics-chart-hovered-gap", appearance: .darkAqua, size: CGSize(width: 700, height: 260))
    }

    /// Sorting and a custom range, as a user does it.
    func testStatisticsControls() throws {
        apply(["collectStatistics": true, "collectAppStatistics": true])
        let manager = try statistics { _ in }
        let controller = StatisticsWindowController()
        let window = controller.makeWindow(manager: manager)
        window.setFrameOrigin(NSPoint(x: -9000, y: 200))
        NSApplication.shared.setActivationPolicy(.accessory)
        window.orderFrontRegardless()
        defer { window.close() }
        func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.7)) }
        wait()
        let content = try XCTUnwrap(window.contentView)

        window.click(x: 850, y: 326)   // Apps: Up
        wait()
        try save(content, name: "statistics-window-sorted")

        XCTAssertEqual(manager.report?.range, .last24Hours)
        window.click(x: window.frame.width - 130, y: 26)   // Custom date range
        wait()
        let popover = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0 !== window && $0.className.contains("Popover") })
        try save(try XCTUnwrap(popover.contentView), name: "statistics-window-custom-range")
        let enter = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: popover.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        XCTAssertTrue(popover.performKeyEquivalent(with: enter))
        wait()
        XCTAssertEqual(manager.report?.timeline.count, 8, "from a week ago until today")
        try save(content, name: "statistics-window-custom-range-applied")
    }

    private func statistics(_ change: (inout StatisticsArchive) -> Void) throws -> StatisticsManager {
        var archive = StatisticsDemoData.makeArchive(now: Date())
        change(&archive)
        let url = temporary.appendingPathComponent("\(UUID().uuidString)/statistics.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(archive).write(to: url)
        return StatisticsManager(monitor: NetworkMonitor(), archiveURL: url)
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
        try save(hosting, name: name)
        window.contentView = nil
        window.close()
    }

    private func save(_ view: NSView, name: String) throws {
        let bounds = view.bounds
        XCTAssertGreaterThan(bounds.height, 100, name)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2), pixelsHigh: Int(bounds.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        bitmap.size = bounds.size
        view.cacheDisplay(in: bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: folder.appendingPathComponent("\(name).png"))
        print("snapshot \(name): \(Int(bounds.width)) × \(Int(bounds.height))")
    }
}

private extension NSWindow {
    /// A click at a point counted from the top left.
    func click(x: CGFloat, y: CGFloat) {
        let point = NSPoint(x: x, y: frame.height - y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { continue }
            sendEvent(event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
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

        fillHistory()
    }

    func breakEverything() {
        monitor.adapters[1] = AdapterStatus(
            id: "en0", displayName: "Wi-Fi", type: .wifi, isTunnelInterface: false, isUp: false,
            linkSpeedBps: nil, wifiMode: nil, wifiTxRateMbps: nil, wifiSSID: nil, wifiDetail: nil,
            rxBytes: 0, txBytes: 0, rxRateBps: 0, txRateBps: 0
        )
        monitor.adapters[2] = AdapterStatus(
            id: "en9", displayName: "USB 10/100/1000 LAN with a rather long name", type: .ethernet, isTunnelInterface: false, isUp: true,
            linkSpeedBps: 1_000_000_000, wifiMode: nil, wifiTxRateMbps: nil, wifiSSID: nil, wifiDetail: nil,
            rxBytes: 0, txBytes: 0, rxRateBps: 1_240, txRateBps: 0
        )
        monitor.externalIP = "—"
        monitor.externalIPCountryCode = ""
        monitor.vpnTunnels = []
        monitor.topApps = []
        monitor.dnsError = "The DNS servers could not be changed."
        monitor.unifi = nil
        monitor.unifiError = "UniFi: the certificate changed. Check it in Preferences → Router."
        wifi.show(networks: [])
        let office = VPNProfile(name: "Office with a long profile name", kind: .openVPN, configFileName: "office.ovpn", servers: [VPNServerEndpoint(label: "Amsterdam", host: "vpn.example.com")])
        vpn.show(profiles: [office], status: VPNRuntimeStatus(state: .failed("The server did not answer within 30 seconds."), profileID: office.id))
        TrafficTimer.shared.show(state: .paused, elapsed: 36_785, download: 0, upload: 0, startedAt: Date(timeIntervalSince1970: 1_798_470_000))
    }

    private func fillHistory() {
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

private extension StatisticsArchive {
    typealias Buckets = [String: [String: StatisticsTrafficAmounts]]

    mutating func keep(adapters: [String]? = nil, apps: [String]? = nil) {
        func only(_ names: [String]?, _ buckets: inout Buckets) {
            guard let names else { return }
            buckets = buckets.mapValues { $0.filter { names.contains($0.key) } }
        }
        for path in [\StatisticsArchive.adapterMinute, \.adapterHourly, \.adapterDaily] { only(adapters, &self[keyPath: path]) }
        for path in [\StatisticsArchive.appMinute, \.appHourly, \.appDaily] { only(apps, &self[keyPath: path]) }
    }

    mutating func addNodes() {
        let shares = [
            "Frankfurt 1": 0.4, "Amsterdam 2": 0.24, "Paris 1": 0.15, "New York 3": 0.08, "Tokyo 1": 0.03,
            ClashNodeAccumulator.unattributedKey: 0.02
        ]
        func nodes(_ adapters: Buckets) -> Buckets {
            adapters.mapValues { bucket in
                let sum = bucket.values.reduce(into: StatisticsTrafficAmounts()) { $0.merge($1) }
                return shares.mapValues { share in
                    StatisticsTrafficAmounts(
                        downloadBytes: UInt64(Double(sum.downloadBytes) * share), uploadBytes: UInt64(Double(sum.uploadBytes) * share)
                    )
                }
            }
        }
        nodeMinute = nodes(adapterMinute)
        nodeHourly = nodes(adapterHourly)
        nodeDaily = nodes(adapterDaily)
    }

    /// As many as a year really holds, among them one with a long name.
    mutating func addManyApps() {
        for path in [\StatisticsArchive.appHourly, \.appDaily] {
            guard let day = self[keyPath: path].keys.max() else { continue }
            self[keyPath: path][day]?["A helper process with a rather long name"] = .init(downloadBytes: 48_000_000_000, uploadBytes: 900_000_000)
            for number in 1...4000 {
                self[keyPath: path][day]?["process \(number)"] = .init(downloadBytes: UInt64(number) * 900, uploadBytes: 40_000)
            }
        }
    }
}
