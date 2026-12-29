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
        let height = WindowHeight()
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
        let zoom = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        XCTAssertGreaterThan(
            PreferencesHeader.titleLeading, zoom.convert(zoom.bounds, to: nil).maxX + 10,
            "the title keeps clear of the window buttons"
        )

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

    // MARK: - Network Slice

    func testNetworkSlice() throws {
        let safari = NetworkSliceSelection(kind: .app, id: "Safari")
        let nas = NetworkSliceSelection(kind: .host, id: "192.168.1.20")
        try renderSlice("slice")
        try renderSlice("slice-app", selection: safari, appearances: [.darkAqua])
        try renderSlice("slice-host", selection: nas, appearances: [.aqua])
        try renderSlice("slice-all", showsAll: true, appearances: [.aqua]) { $0.setPaused(true, at: SliceData.now) }
        try renderSlice("slice-all-selected", selection: safari, showsAll: true, appearances: [.darkAqua])
        try renderSlice("slice-by-rate-bits", settings: [
            "networkSliceHostsLive": true, "networkSliceServicesLive": true, "networkSliceAppsLive": true, "useBits": true
        ], appearances: [.aqua])
        try renderSlice("slice-just-opened", appearances: [.aqua]) { SliceData.fill($0, seconds: 18, flows: SliceData.few) }
        try renderSlice("slice-empty", appearances: [.aqua]) { $0.reset(at: Date()) }
    }

    func testNetworkSliceSizes() throws {
        try renderSlice("slice-busy", screenHeight: 1400, appearances: [.aqua]) { SliceData.addMore(to: $0) }
        try renderSlice("slice-busy-all", showsAll: true, appearances: [.aqua]) { SliceData.addMore(to: $0) }
        try renderSlice("slice-low-screen", screenHeight: 640, appearances: [.aqua]) { SliceData.addMore(to: $0) }
        try renderSlice("slice-chosen-height", chosenHeight: 1200, width: 1300, appearances: [.darkAqua]) { SliceData.addMore(to: $0) }
        try renderSlice("slice-narrow", settings: ["appLanguage": "de"], width: 920, appearances: [.aqua]) { SliceData.addMore(to: $0) }
    }

    func testNetworkSliceLanguagesAndColours() throws {
        let nas = NetworkSliceSelection(kind: .host, id: "192.168.1.20")
        try renderSlice("slice-quiet-colours", settings: [MainWindowStyle.defaultsKey: "quiet"], appearances: [.darkAqua])
        for language in ["de", "fr", "es", "zh-Hans", "zh-Hant"] {
            try renderSlice("slice-\(language)", settings: ["appLanguage": language], selection: language == "de" ? nil : nas, appearances: [.aqua])
        }
    }

    private func renderSlice(
        _ name: String,
        settings: [String: Any] = [:],
        selection: NetworkSliceSelection? = nil,
        showsAll: Bool = false,
        screenHeight: CGFloat = 1000,
        chosenHeight: CGFloat? = nil,
        width: CGFloat = 1040,
        appearances: [NSAppearance.Name] = [.darkAqua, .aqua],
        change: (NetworkSliceManager) -> Void = { _ in }
    ) throws {
        apply(settings)
        let manager = NetworkSliceManager(monitor: NetworkMonitor())
        SliceData.fill(manager)
        change(manager)
        let height = WindowHeight()
        height.limit = screenHeight
        height.isChosen = chosenHeight != nil
        var fitted: CGFloat = 0
        height.fit = { fitted = $0 }
        let view = NetworkSliceView(height: height, selection: selection, showsAll: showsAll).environmentObject(manager)
        // The first picture is only taken for the height the content asks for.
        for appearance in [appearances[0]] + appearances {
            let size = CGSize(width: width, height: chosenHeight ?? min(max(fitted, NetworkSliceLayout.minHeight), screenHeight))
            try render(view, name: "\(name)-\(appearance == .aqua ? "light" : "dark")", appearance: appearance, size: size)
        }
        XCTAssertGreaterThan(fitted, 0, name)
    }

    /// The rates of one moment, as they show while the pointer rests on it.
    func testNetworkSliceChartUnderThePointer() throws {
        apply([:])
        let manager = NetworkSliceManager(monitor: NetworkMonitor())
        SliceData.fill(manager)
        let chart = NetworkSliceChart(
            points: manager.ratePoints, pausedAt: SliceData.now, useBits: false, downloadColor: .teal, uploadColor: .orange, pointer: 0.62
        )
        .padding(20)
        .background(Palette.background)
        try render(chart, name: "slice-chart-hovered", appearance: .aqua, size: CGSize(width: 740, height: 216))
    }

    /// Selecting, sorting, showing everything and pausing, as a user does it.
    func testNetworkSliceControls() throws {
        apply(["networkSliceHostsLive": false])
        defer { UserDefaults.standard.removeObject(forKey: "networkSliceHostsLive") }
        let manager = NetworkSliceManager(monitor: NetworkMonitor())
        SliceData.fill(manager)
        let window = NetworkSliceWindowController().makeWindow(manager: manager)
        window.setFrameOrigin(NSPoint(x: -9000, y: 0))
        NSApplication.shared.setActivationPolicy(.accessory)
        window.orderFrontRegardless()
        defer { window.close() }
        func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
        let content = try XCTUnwrap(window.contentView)
        func look(_ name: String) throws -> Data {
            wait()
            try save(content, name: name)
            return try Data(contentsOf: folder.appendingPathComponent("\(name).png"))
        }
        let before = try look("slice-window")
        let height = window.frame.height
        XCTAssertGreaterThan(height, 780, "as high as its content")

        window.click(x: 900, y: 320)   // the first app
        XCTAssertNotEqual(try look("slice-window-selected"), before)
        XCTAssertEqual(window.frame.height, height, "and stays that high with fewer connections")
        window.click(x: 900, y: 320)
        wait()

        window.click(x: 86, y: height - 18 - 12)   // Show all
        _ = try look("slice-window-all")
        XCTAssertLessThan(window.frame.height, height, "22 connections need less room than the lists did")
        window.click(x: 1000, y: 52 + 16 + 68 + 25 + 14)   // Show lists
        wait()
        XCTAssertEqual(window.frame.height, height)

        window.click(x: 980, y: 26)
        XCTAssertTrue(manager.isPaused)
        window.click(x: 980, y: 26)
        XCTAssertFalse(manager.isPaused)
    }

    // MARK: - Speed test

    func testSpeedTest() throws {
        let older = SpeedData.results[3].id
        try renderSpeedTest("speed")
        try renderSpeedTest("speed-older", selection: older, edit: .init(id: older, isInTable: true), appearances: [.darkAqua])
        try renderSpeedTest("speed-running", appearances: [.aqua, .darkAqua]) { SpeedData.run($0) }
        try renderSpeedTest("speed-running-older", selection: older, appearances: [.aqua]) { SpeedData.run($0) }
        try renderSpeedTest("speed-failed", appearances: [.darkAqua]) {
            SpeedData.run($0, isUploading: false)
            $0.receive(["type": "error", "runId": $0.activeRunID, "message": "The M-Lab upload phase timed out."], at: Date())
        }
    }

    func testSpeedTestFirstRun() throws {
        try renderSpeedTest("speed-consent", results: [], appearances: [.aqua]) { XCTAssertFalse($0.prepare(provider: .mlab, bypassConsent: false)) }
        try renderSpeedTest("speed-consent-de", settings: ["appLanguage": "de"], results: [], appearances: [.darkAqua]) {
            XCTAssertFalse($0.prepare(provider: .mlab, bypassConsent: false))
        }
        try renderSpeedTest("speed-empty", settings: ["speedTestProvider": "cloudflare"], results: [], appearances: [.aqua])
        try renderSpeedTest("speed-first-run", results: [], appearances: [.aqua]) { SpeedData.run($0) }
        try renderSpeedTest("speed-one", results: Array(SpeedData.results.prefix(1)), appearances: [.aqua])
    }

    func testSpeedTestSizes() throws {
        try renderSpeedTest("speed-many", results: SpeedData.many, screenHeight: 1400, appearances: [.aqua])
        try renderSpeedTest("speed-all", results: SpeedData.many, showsAll: true, screenHeight: 1400, appearances: [.darkAqua])
        try renderSpeedTest("speed-all-low-screen", results: SpeedData.many, showsAll: true, appearances: [.aqua])
        try renderSpeedTest("speed-low-screen", screenHeight: 640, appearances: [.aqua])
        try renderSpeedTest("speed-narrow", settings: ["appLanguage": "de"], width: 900, appearances: [.aqua])
        try renderSpeedTest("speed-narrow-running-fr", settings: ["appLanguage": "fr"], width: 900, appearances: [.aqua]) { SpeedData.run($0) }
        try renderSpeedTest("speed-chosen-low", chosenHeight: 420, appearances: [.aqua])
    }

    func testSpeedTestLanguagesAndColours() throws {
        try renderSpeedTest("speed-quiet-colours", settings: [MainWindowStyle.defaultsKey: "quiet"], appearances: [.darkAqua])
        for language in ["de", "fr", "es", "zh-Hans", "zh-Hant"] {
            try renderSpeedTest("speed-\(language)", settings: ["appLanguage": language], appearances: [.aqua])
        }
    }

    private func speedTestManager(_ results: [SpeedTestResult]) throws -> SpeedTestManager {
        let suite = "netfluss-snapshots-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let manager = SpeedTestManager(monitor: NetworkMonitor(), defaults: defaults)
        manager.importHistory(results)
        return manager
    }

    private func renderSpeedTest(
        _ name: String,
        settings: [String: Any] = [:],
        results: [SpeedTestResult] = SpeedData.results,
        selection: UUID? = nil,
        edit: SpeedTestNoteEdit? = nil,
        showsAll: Bool = false,
        screenHeight: CGFloat = 1000,
        chosenHeight: CGFloat? = nil,
        width: CGFloat = 1040,
        appearances: [NSAppearance.Name] = [.darkAqua, .aqua],
        change: (SpeedTestManager) -> Void = { _ in }
    ) throws {
        apply(["speedTestProvider": "mlab"].merging(settings) { $1 })
        let manager = try speedTestManager(results)
        change(manager)
        let height = WindowHeight()
        height.limit = screenHeight
        height.isChosen = chosenHeight != nil
        var fitted: CGFloat = 0
        height.fit = { fitted = $0 }
        let view = SpeedTestView(height: height, selection: selection, showsAll: showsAll, edit: edit).environmentObject(manager)
        // The first picture is only taken for the height the content asks for.
        for appearance in [appearances[0]] + appearances {
            let size = CGSize(width: width, height: chosenHeight ?? min(max(fitted, SpeedTestLayout.minHeight), screenHeight))
            try render(view, name: "\(name)-\(appearance == .aqua ? "light" : "dark")", appearance: appearance, size: size)
        }
        XCTAssertGreaterThan(fitted, 0, name)
    }

    /// The numbers of one test, as they show while the pointer rests on it.
    func testSpeedTestChartUnderThePointer() throws {
        apply([:])
        let chart = SpeedTestChart(
            results: SpeedData.results, shown: SpeedData.results[0].id, run: nil,
            downloadColor: .teal, uploadColor: .orange, select: { _ in }, hovered: 6
        )
        .padding(20)
        .background(Palette.background)
        try render(chart, name: "speed-chart-hovered", appearance: .aqua, size: CGSize(width: 800, height: 274))
    }

    /// Selecting, sorting, writing a note and showing everything, as a user does it.
    func testSpeedTestControls() throws {
        apply(["speedTestProvider": "mlab"])
        defer { UserDefaults.standard.removeObject(forKey: "speedTestProvider") }
        let manager = try speedTestManager(SpeedData.many)
        let window = SpeedTestWindowController().makeWindow(manager: manager)
        window.setFrameOrigin(NSPoint(x: -9000, y: 0))
        NSApplication.shared.setActivationPolicy(.accessory)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func wait() { RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
        let content = try XCTUnwrap(window.contentView)
        func look(_ name: String) throws -> Data {
            wait()
            try save(content, name: name)
            return try Data(contentsOf: folder.appendingPathComponent("\(name).png"))
        }
        let newest = try look("speed-window")
        let height = window.frame.height
        let firstRow = SpeedTestLayout.headerHeight + 16 + 234 + 16 + 50 + 16 + SpeedTestTable.headingHeight + 12
        let lines = ((height - firstRow + 12 - 16 - 30 - 18) / 24).rounded()
        XCTAssertTrue([11, 16].contains(lines), "as high as its content on this screen: \(height)")

        window.click(x: 100, y: firstRow + 3 * 24)
        let older = try look("speed-window-older")
        XCTAssertNotEqual(older, newest, "the fourth test shows at the top")
        window.click(x: 100, y: firstRow + 3 * 24)
        XCTAssertEqual(try look("speed-window-newest"), newest, "a second click goes back")
        window.click(x: 244 + 8 + 26.5 * (1000 - 208 - 24 - 66) / 30, y: 200)   // the same test in the chart
        XCTAssertEqual(try look("speed-window-by-chart"), older)

        let id = SpeedData.results[0].id
        window.click(x: 420, y: firstRow)   // Add note
        wait()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the note is a text field now")
        editor.insertText("Balcony", replacementRange: NSRange(location: 0, length: 0))
        _ = try look("speed-window-note")
        XCTAssertEqual(manager.note(for: id), "Balcony")
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        wait()
        XCTAssertEqual(manager.note(for: id), "", "Escape brings back what was there")

        window.click(x: 960, y: firstRow - 26)   // Down
        XCTAssertNotEqual(try look("speed-window-by-download"), older)
        window.click(x: 86, y: firstRow + (lines - 1) * 24)   // Show all
        _ = try look("speed-window-all")
        let screen = try XCTUnwrap(window.screen ?? NSScreen.main).visibleFrame.height
        XCTAssertEqual(window.frame.height, min(height + (31 - lines) * 24, screen), accuracy: 1, "30 tests and the line that shows fewer")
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

/// The traffic the design was drawn with: documentation addresses and made-up names.
@MainActor
private enum SpeedData {
    typealias Test = (hours: Double, isCloudflare: Bool, host: String, place: String, down: Double, up: Double, latency: Double, jitter: Double, note: String)

    private static let edge = ("Cloudflare edge", "Auto-selected nearby edge")
    private static let tests: [Test] = [
        (0.1, false, "mlab1-fra05", "Frankfurt, DE", 312, 48.6, 11, 1.8, ""), (0.3, true, edge.0, edge.1, 388, 51.2, 9.4, 1.1, "Desk, USB-C Ethernet"),
        (46, false, "mlab3-fra07", "Frankfurt, DE", 96, 22.4, 24, 6.2, "Living room, movie night"), (125, false, "mlab2-ams08", "Amsterdam, NL", 41, 11.8, 38, 9.5, "Hotel Wi-Fi, 4th floor"),
        (125.1, true, edge.0, edge.1, 47, 12.3, 29, 7.7, "Hotel Wi-Fi, lobby"), (201, false, "mlab1-fra05", "Frankfurt, DE", 298, 47.9, 12, 2.1, ""),
        (264, false, "mlab1-muc02", "Munich, DE", 184, 39.5, 16, 3.4, "Kitchen, 5 GHz"), (394, true, edge.0, edge.1, 412, 52.7, 8.8, 0.9, "New router"),
        (407, false, "mlab3-fra07", "Frankfurt, DE", 143, 31, 19, 4.8, "Old router, last test"), (588, false, "mlab1-fra05", "Frankfurt, DE", 151, 33.6, 18, 4.1, ""),
        (724, false, "mlab2-par04", "Paris, FR", 68, 9.4, 31, 8, "Train, phone hotspot"), (943, false, "mlab1-fra05", "Frankfurt, DE", 147, 32.2, 18, 3.9, ""),
        (1201, true, edge.0, edge.1, 162, 34.8, 15, 3, ""), (1353, false, "mlab1-fra05", "Frankfurt, DE", 139, 30.7, 19, 4.4, "First test")
    ]

    static let results: [SpeedTestResult] = tests.map { test in
        let finishedAt = Date().addingTimeInterval(-test.hours * 3600)
        var result = SpeedTestResult(
            provider: test.isCloudflare ? .cloudflare : .mlab,
            startedAt: finishedAt.addingTimeInterval(test.isCloudflare ? -31 : -22), finishedAt: finishedAt,
            downloadMbps: test.down, uploadMbps: test.up, latencyMs: test.latency, jitterMs: test.jitter,
            serverName: test.host, serverLocation: test.place
        )
        result.note = test.note.isEmpty ? nil : test.note
        return result
    }

    /// As many as are kept.
    static let many: [SpeedTestResult] = results + (0..<16).map { index in
        let finishedAt = Date().addingTimeInterval(-Double(1400 + index * 53) * 3600)
        return SpeedTestResult(
            provider: .mlab, startedAt: finishedAt.addingTimeInterval(-22), finishedAt: finishedAt,
            downloadMbps: 1240 / Double(index + 3), uploadMbps: 52 - Double(index), latencyMs: 12 + Double(index), jitterMs: nil,
            serverName: "mlab1-fra05", serverLocation: "Frankfurt, DE"
        )
    }

    /// What the test page reports in the first 17 seconds.
    static func run(_ manager: SpeedTestManager, isUploading: Bool = true) {
        let start = Date().addingTimeInterval(-17)
        guard manager.prepare(provider: .mlab, bypassConsent: true, at: start) else { return }
        func send(_ type: String, _ seconds: Double, _ payload: [String: Any]) {
            manager.receive(payload.merging(["type": type, "runId": manager.activeRunID]) { $1 }, at: start.addingTimeInterval(seconds))
        }
        send("phase", 1, ["phase": "discoveringServer", "serverName": "mlab1-fra05", "serverLocation": "Frankfurt, DE"])
        for step in 0...40 {
            let seconds = Double(step) / 4
            let ramp = 1 - 0.86 * exp(-seconds / 1.5), wave = 0.05 * sin(seconds * 2.1 + 1) * exp(-seconds / 6)
            send("progress", 2.8 + seconds, [
                "phase": "download", "detail": "Testing download speed...", "latencyMs": 11, "downloadMbps": 304 * (ramp + wave)
            ])
        }
        guard isUploading else { return }
        for step in 0...16 {
            let seconds = Double(step) / 4
            let mbps = 46 * (1 - 0.8 * exp(-seconds / 1.4))
            send("progress", 13 + seconds, ["phase": "upload", "detail": "Testing upload speed...", "uploadMbps": mbps])
        }
    }
}

@MainActor
private enum SliceData {
    typealias Flow = (app: String, host: String, transport: String, local: Int, remote: Int, down: Double, up: Double, rate: Double)

    static let now = Date()

    /// Megabytes, and KB/s in the last interval.
    static let flows: [Flow] = [
        ("Safari", "203.0.113.12", "TCP", 62114, 443, 412, 9.4, 1280), ("Zoom", "203.0.113.7", "UDP", 54120, 48801, 164, 142, 1150),
        ("Spotify", "203.0.113.44", "TCP", 61877, 443, 186, 2.1, 324), ("Dropbox", "203.0.113.90", "TCP", 62203, 443, 38, 121, 470),
        ("Safari", "203.0.113.12", "TCP", 62118, 443, 96, 2.8, 498), ("Finder", "192.168.1.20", "TCP", 60981, 445, 74, 22, 0),
        ("Safari", "203.0.113.61", "TCP", 62240, 443, 58, 1.6, 221), ("GitHub Desktop", "198.51.100.14", "TCP", 61902, 443, 46, 8.2, 0),
        ("Slack", "198.51.100.30", "TCP", 61544, 443, 18, 6.9, 36), ("Safari", "203.0.113.77", "TCP", 62251, 443, 21, 0.7, 100),
        ("Mail", "198.51.100.52", "TCP", 61320, 993, 16, 1.2, 0), ("softwareupdated", "198.51.100.71", "TCP", 62012, 443, 14, 0.3, 0),
        ("Zoom", "203.0.113.7", "TCP", 54133, 443, 4.6, 2.2, 13), ("Slack", "198.51.100.30", "TCP", 61546, 443, 4.1, 1.8, 3),
        ("Safari", "198.51.100.88", "TCP", 62260, 443, 4.4, 0.9, 0), ("Terminal", "192.168.1.20", "TCP", 62299, 22, 2.8, 1.1, 3),
        ("Spotify", "198.51.100.233", "TCP", 61880, 4070, 2.1, 0.6, 4), ("mDNSResponder", "192.168.1.1", "UDP", 53901, 53, 1.1, 0.6, 6),
        ("Finder", "192.168.1.20", "TCP", 60990, 548, 0.9, 0.3, 0), ("apsd", "198.51.100.140", "TCP", 60412, 5223, 0.4, 0.3, 0),
        ("mDNSResponder", "*", "UDP", 5353, 0, 0.2, 0.2, 2), ("timed", "198.51.100.160", "UDP", 49320, 123, 0.01, 0.01, 0)
    ]
    static let few = [flows[0], flows[10], flows[5], flows[17], flows[19]]

    private static let names: [String: (String, String?)] = [
        "203.0.113.12": ("edge-12.cdn.example.net", "NL"), "203.0.113.7": ("meet-07.video.example", "DE"),
        "203.0.113.44": ("media-4.stream.example", "SE"), "203.0.113.90": ("sync.files.example.com", "IE"),
        "203.0.113.61": ("img.news.example", "FR"), "198.51.100.14": ("git.code.example", "US"),
        "198.51.100.30": ("api.chat.example", "US"), "203.0.113.77": ("tiles.maps.example", "NL"),
        "198.51.100.52": ("imap.mail.example.org", "DE"), "198.51.100.71": ("updates.example.net", "US"),
        "198.51.100.88": ("search.example.com", "IE"), "198.51.100.140": ("push.example.com", "US"),
        "198.51.100.160": ("time.example.net", "SE"), "192.168.1.20": ("nas.local", nil), "192.168.1.1": ("router.local", nil)
    ]

    static func fill(_ manager: NetworkSliceManager, seconds: Int = 1260, flows: [Flow]? = nil) {
        let flows = flows ?? Self.flows
        manager.reset(at: now.addingTimeInterval(-Double(seconds)))
        for second in 0...min(seconds, 250) {
            let t = Double(second)
            func hump(_ center: Double, _ width: Double) -> Double { exp(-pow((t - center) / width, 2)) }
            let down = 1.1 + 0.5 * sin(t / 5) + 0.3 * sin(t / 1.7) + 4.6 * hump(72, 9) + 4 * hump(130, 6) + 2.6 * hump(180, 12) + 2 * hump(251, 8)
            let up = 0.35 + 0.15 * sin(t / 4 + 1) + 1.8 * hump(121, 7) + 0.8 * hump(38, 9) + 0.6 * hump(248, 8)
            manager.record(
                RateTotals(rxRateBps: max(0.1, down) * 1_000_000, txRateBps: max(0.05, up) * 1_000_000),
                at: now.addingTimeInterval(t - Double(min(seconds, 250)))
            )
        }
        // The names come first, so that none of these addresses is looked up.
        for flow in flows where flow.host != "*" {
            let (name, country) = names[flow.host] ?? (nil, nil) as (String?, String?)
            manager.setHostname(name, for: flow.host)
            manager.setCountryCode(country, for: flow.host)
        }
        apply(flows, megabytes: { ($0.down, $0.up) }, to: manager, at: now.addingTimeInterval(-1))
        apply(flows.filter { $0.rate > 0 }, megabytes: { flow in
            let share = flow.down / (flow.down + flow.up)
            return (flow.rate / 1000 * share, flow.rate / 1000 * (1 - share))
        }, to: manager, at: now)
    }

    /// Ninety more of each, as after an hour of browsing.
    static func addMore(to manager: NetworkSliceManager) {
        let more = (1...90).map { number -> Flow in
            ("Helper \(number)", "192.0.2.\(number)", "TCP", 50000 + number, 7000 + number, 9 / Double(number), 2 / Double(number), 0)
        }
        for flow in more {
            manager.setHostname(flow.local % 3 == 0 ? "a-rather-long-name-of-a-host-\(flow.local).region.cloud.example.com" : nil, for: flow.host)
            manager.setCountryCode(nil, for: flow.host)
        }
        apply(more, megabytes: { ($0.down, $0.up) }, to: manager, at: now.addingTimeInterval(1))
        apply(flows.filter { $0.rate > 0 }, megabytes: { ($0.rate / 2000, $0.rate / 2000) }, to: manager, at: now.addingTimeInterval(2))
    }

    private static func apply(_ flows: [Flow], megabytes: (Flow) -> (Double, Double), to manager: NetworkSliceManager, at date: Date) {
        let samples = flows.map { flow -> NetworkStatisticsClient.FlowSample in
            let (down, up) = megabytes(flow)
            return .init(
                id: "\(flow.app)-\(flow.local)", appName: flow.app, protocolName: flow.transport,
                local: .init(host: "192.168.1.94", port: flow.local),
                remote: flow.host == "*" ? nil : .init(host: flow.host, port: flow.remote),
                rx: UInt64(down * 1_000_000), tx: UInt64(up * 1_000_000)
            )
        }
        manager.apply(NetworkSliceSampler.aggregate(flows: samples), firstInterval: 1, at: date)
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
