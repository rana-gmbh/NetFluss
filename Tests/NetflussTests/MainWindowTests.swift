import SwiftUI
import XCTest
@testable import Netfluss

final class MainWindowStyleTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "MainWindowStyleTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testInstrumentIsTheDefaultAndUnknownViewsFallBackToIt() {
        XCTAssertEqual(MainWindowStyle.current(from: defaults), .instrument)
        defaults.set("classic", forKey: MainWindowStyle.defaultsKey)
        XCTAssertEqual(MainWindowStyle.current(from: defaults), .classic)
        defaults.set("from a later version", forKey: MainWindowStyle.defaultsKey)
        XCTAssertEqual(MainWindowStyle.current(from: defaults), .instrument)
    }

    /// Every section must stay reachable whatever order was saved.
    func testEachViewKeepsItsOwnOrderAndShowsEverySection() {
        defaults.set(["dns", "totals", "nonsense", "dns"], forKey: "popoverSectionOrder")
        XCTAssertEqual(MainWindowStyle.classic.sectionOrder(from: defaults).prefix(2), [.dns, .totals])
        XCTAssertEqual(MainWindowStyle.instrument.sectionOrder(from: defaults), MainWindowStyle.instrument.defaultSectionOrder)

        defaults.set(["vpn", "totals"], forKey: "instrumentSectionOrder")
        let instrument = MainWindowStyle.instrument.sectionOrder(from: defaults)
        XCTAssertEqual(Array(instrument.prefix(3)), MainWindowStyle.instrument.fixedSections + [.vpn])
        for style in MainWindowStyle.allCases {
            let order = style.sectionOrder(from: defaults)
            XCTAssertEqual(order.count, PopoverSection.allCases.count, "\(style)")
            XCTAssertEqual(Set(order), Set(PopoverSection.allCases), "\(style)")
        }
    }

    func testTheConnectionSectionComesBackAsItWas() {
        defaults.set("list", forKey: "connectionStatusMode")
        PopoverSection.connection.setEnabled(false, in: defaults)
        XCTAssertFalse(PopoverSection.connection.isEnabled(in: defaults))
        PopoverSection.connection.setEnabled(true, in: defaults)
        XCTAssertEqual(defaults.string(forKey: "connectionStatusMode"), "list")
    }

    func testSectionsThatDependOnAnotherSetting() {
        XCTAssertFalse(PopoverSection.router.canBeSwitched(in: defaults))
        XCTAssertFalse(PopoverSection.usage.canBeSwitched(in: defaults))
        defaults.set(true, forKey: "unifiEnabled")
        defaults.set(true, forKey: "collectStatistics")
        XCTAssertTrue(PopoverSection.router.canBeSwitched(in: defaults))
        XCTAssertTrue(PopoverSection.usage.canBeSwitched(in: defaults))
        PopoverSection.router.setEnabled(false, in: defaults)
        XCTAssertFalse(defaults.bool(forKey: "unifiEnabled"))
    }

    func testEveryViewSavesUnderItsOwnKeys() {
        let styles = MainWindowStyle.allCases
        XCTAssertEqual(Set(styles.map(\.sectionOrderKey)).count, styles.count)
        XCTAssertEqual(Set(styles.map(\.popoverHeightKey)).count, styles.count)
    }

    func testTilesPutsSmallTilesSideBySide() {
        let rows = TilesLayout(
            sections: [.adapters, .connection, .dns, .vpn, .wifi, .router, .topApps, .usage, .timer],
            routers: [.unifi]
        ).rows.map(\.tiles)
        XCTAssertEqual(rows, [
            [.section(.adapters)], [.section(.connection)],
            [.section(.dns), .section(.vpn)], [.section(.wifi), .router(.unifi)],
            [.section(.topApps)], [.section(.usage), .section(.timer)]
        ])
    }

    func testATileMovesUpIntoARowWithRoomAndALoneOneGetsAllOfIt() {
        // Top Apps between two small tiles; the timer is too high for either.
        let rows = TilesLayout(sections: [.dns, .topApps, .timer, .vpn, .router], routers: []).rows.map(\.tiles)
        XCTAssertEqual(rows, [[.section(.dns), .section(.vpn)], [.section(.topApps)], [.section(.timer)]])
        XCTAssertTrue(TilesLayout(sections: [], routers: [.unifi]).rows.isEmpty)
    }

    private struct Row: Identifiable { let id: String }

    @MainActor
    func testDraggingARow() {
        typealias List = SettingsReorderList<Row, EmptyView>
        XCTAssertEqual(List.destination(from: 1, translation: 70, rowHeight: 40, count: 5), 3)
        XCTAssertEqual(List.destination(from: 1, translation: -500, rowHeight: 40, count: 5), 0)
        XCTAssertEqual(List.destination(from: 1, translation: 500, rowHeight: 40, count: 5), 4)
        XCTAssertEqual(List.order(["a", "b", "c", "d"], moving: 0, to: 2), ["b", "c", "a", "d"])
        XCTAssertEqual(List.order(["a", "b", "c", "d"], moving: 3, to: 0), ["d", "a", "b", "c"])
    }
}

@MainActor
final class RateHistoryTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func rates(_ rx: Double) -> RateTotals { RateTotals(rxRateBps: rx, txRateBps: 0) }

    func testKeepsOneMinuteAndOneSampleBeyondIt() {
        let history = RateHistory()
        for second in 0...200 { history.record(rates(Double(second)), at: start.addingTimeInterval(Double(second))) }
        XCTAssertEqual(history.samples.count, 62)
        XCTAssertEqual(history.samples.first?.rxRateBps, 139)
        XCTAssertEqual(history.peak.rxRateBps, 200)
    }

    /// Unchanged rates aren't published, so a gap is a flat line and not a slope.
    func testAGapHoldsTheLastRate() {
        let history = RateHistory()
        history.record(rates(100), at: start)
        history.record(rates(900), at: start.addingTimeInterval(30))
        XCTAssertEqual(history.samples.map(\.rxRateBps), [100, 100, 900])
        XCTAssertEqual(history.samples[1].date, start.addingTimeInterval(29))
    }

    func testStartsOverWhenTheClockIsSetBack() {
        let history = RateHistory()
        history.record(rates(100), at: start)
        history.record(rates(200), at: start.addingTimeInterval(-3600))
        XCTAssertEqual(history.samples.map(\.rxRateBps), [200])
    }
}
