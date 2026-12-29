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

import XCTest
@testable import Netfluss

final class StatisticsListTests: XCTestCase {
    private func row(_ name: String, _ download: UInt64, _ upload: UInt64) -> StatisticsRow {
        StatisticsRow(id: name, name: name, amounts: .init(downloadBytes: download, uploadBytes: upload))
    }

    func testTheRestAddsUpToTheWholeList() throws {
        let all = (1...300).map { row("app\($0)", UInt64($0), UInt64(301 - $0) * 3) }
        let list = StatisticsList(all)
        XCTAssertLessThanOrEqual(list.rows.count, 120, "thousands of apps must not reach the window")
        for sort in StatisticsSort.allCases {
            let (rows, rest) = list.top(lines: 11, by: sort)
            let expected = all.sorted { sort.bytes($0.amounts) > sort.bytes($1.amounts) }.prefix(10)
            XCTAssertEqual(rows.map(\.name), expected.map(\.name), "\(sort)")
            XCTAssertEqual(rest?.count, 290)
            let shown = rows.reduce(into: StatisticsTrafficAmounts()) { $0.merge($1.amounts) }
            XCTAssertEqual(shown.totalBytes + (try XCTUnwrap(rest)).amounts.totalBytes, all.reduce(0) { $0 + $1.amounts.totalBytes })
        }
    }

    func testEverythingShowsWhereItFits() {
        let list = StatisticsList((1...11).map { row("app\($0)", UInt64($0), 0) })
        XCTAssertEqual(list.top(lines: 11, by: .total).rows.count, 11)
        XCTAssertNil(list.top(lines: 11, by: .total).rest)
        XCTAssertEqual(list.top(lines: 10, by: .total).rows.count, 9)
        XCTAssertEqual(list.top(lines: 10, by: .total).rest?.count, 2)
    }

    func testMoreLinesThanTheListCarries() {
        let list = StatisticsList((1...90).map { row("app\($0)", UInt64($0), UInt64($0)) })
        XCTAssertEqual(list.top(lines: 70, by: .total).rows.count, 40)
        XCTAssertEqual(list.top(lines: 70, by: .total).rest?.count, 50)
        let nodes = StatisticsList((1...90).map { row("node\($0)", UInt64($0), 0) }, depth: .max)
        XCTAssertEqual(nodes.top(lines: .max, by: .total).rows.count, 90, "nodes are never cut short")
        XCTAssertTrue(StatisticsList([]).top(lines: 5, by: .total).rows.isEmpty)
    }
}

final class StatisticsChartTests: XCTestCase {
    func testBothDirectionsShareOneScaleAndStayInside() {
        for (down, up) in [(8_000, 2_000), (100, 90_000), (5, 5), (1_640_000_000, 6_380_000_000), (7, 0), (0, 7)] as [(UInt64, UInt64)] {
            let scale = StatisticsChartScale(peakDownload: down, peakUpload: up, height: 176)
            XCTAssertGreaterThanOrEqual(scale.baseline - scale.height(down), 0, "\(down) \(up)")
            XCTAssertLessThanOrEqual(scale.baseline + 1 + scale.height(up), 176, "\(down) \(up)")
            XCTAssertTrue(scale.lines.contains { $0.bytes == 0 && $0.y == scale.baseline })
            XCTAssertTrue(scale.lines.allSatisfy { $0.y >= 0 && $0.y <= 176 })
            XCTAssertLessThanOrEqual(scale.lines.count, 9)
        }
        XCTAssertEqual(StatisticsChartScale(peakDownload: 0, peakUpload: 0, height: 176).lines.count, 1)
    }

    func testLabelsKeepTheirDistance() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 19)))
        let hours = (0..<24).compactMap { calendar.date(byAdding: .hour, value: $0, to: start) }
        let dates = StatisticsDates(granularity: .hour, locale: Locale(identifier: "en_DE"), calendar: calendar)
        // 21:00, 00:00, 03:00 and so on
        XCTAssertEqual(dates.labelled(hours, slotWidth: 25), [2, 5, 8, 11, 14, 17, 20, 23])
        XCTAssertEqual(dates.moment(hours[23]).filter(\.isNumber), "1800", "a 24-hour clock stays one in English")

        let days = (0..<30).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        let labelled = StatisticsDates(granularity: .day, calendar: calendar).labelled(days, slotWidth: 20)
        XCTAssertEqual(labelled, [2, 5, 8, 11, 14, 17, 20, 23, 26, 29], "the last day always has one")
        XCTAssertEqual(StatisticsDates(granularity: .day).labelled([], slotWidth: 20), [])
    }

    func testShortByteCounts() {
        func digits(_ bytes: UInt64) -> String { ByteText.short(bytes).filter { $0.isNumber || $0 == "." || $0 == "," }.replacingOccurrences(of: ",", with: ".") }
        XCTAssertEqual(digits(563_040_000_000), "563")
        XCTAssertEqual(digits(43_798_000_000), "43.8")
        XCTAssertEqual(digits(1_664_000_000), "1.66")
        XCTAssertEqual(digits(999_600_000), "1", "rounds up into the next unit")
        XCTAssertEqual(digits(0), "0")
        XCTAssertFalse(ByteText.short(.max).isEmpty)
    }
}

final class StatisticsLayoutTests: XCTestCase {
    private let notes: CGFloat = 60

    func testTheWindowShowsTenAppsAndFewerOnALowScreen() {
        let usual = StatisticsLayout(height: 1000, isHeightChosen: false, adapterCount: 6, below: notes)
        XCTAssertEqual(usual.apps, 11)
        XCTAssertEqual(usual.adapters, 7)
        let low = StatisticsLayout(height: 560, isHeightChosen: false, adapterCount: 6, below: notes)
        XCTAssertLessThan(low.apps, 11)
        XCTAssertLessThanOrEqual(StatisticsLayout.chrome + StatisticsTable.height(rows: low.apps), 560)
        XCTAssertLessThanOrEqual(StatisticsLayout.chrome + StatisticsTable.height(rows: low.adapters) + notes, 560)
        XCTAssertEqual(StatisticsLayout(height: 200, isHeightChosen: false, adapterCount: 6, below: notes).apps, 5)
    }

    func testAppsFillTheRoomBesideOtherLists() {
        let nodes = notes + StatisticsTable.height(rows: 8)
        let layout = StatisticsLayout(height: 1000, isHeightChosen: false, adapterCount: 6, below: nodes)
        XCTAssertGreaterThan(layout.apps, 11)
        XCTAssertLessThanOrEqual(StatisticsTable.height(rows: layout.apps), StatisticsTable.height(rows: 6) + nodes)
    }

    func testListsFillAChosenHeight() {
        let tall = StatisticsLayout(height: 1100, isHeightChosen: true, adapterCount: 20, below: notes)
        XCTAssertGreaterThan(tall.apps, 25)
        XCTAssertGreaterThan(tall.adapters, 20)
        XCTAssertLessThan(StatisticsLayout(height: 560, isHeightChosen: true, adapterCount: 20, below: notes).apps, 11)
    }
}

final class StatisticsReportTests: XCTestCase {
    func testAppsCarryBothDirectionsAndGapsStayGaps() async throws {
        let store = StatisticsStore(archive: .empty)
        let now = Date()
        let earlier = now.addingTimeInterval(-5 * 3600)
        await store.recordAppDeltas([
            StatisticsAppDelta(name: "Safari", downloadBytes: 900, uploadBytes: 100),
            StatisticsAppDelta(name: "Zoom", downloadBytes: 300, uploadBytes: 600),
            StatisticsAppDelta(name: "Hidden", downloadBytes: 5000, uploadBytes: 5000)
        ], at: earlier)
        await store.recordAdapterDeltas([
            StatisticsAdapterDelta(id: "en0", displayName: "Wi-Fi", downloadBytes: 1200, uploadBytes: 700)
        ], at: earlier)
        let report = await store.report(for: .last24Hours, now: now, customAdapterNames: ["en0": "Desk"], hiddenApps: ["Hidden"], excludeTunnels: false)
        XCTAssertEqual(report.apps.count, 2)
        XCTAssertEqual(report.apps.total, StatisticsTrafficAmounts(downloadBytes: 1200, uploadBytes: 700))
        XCTAssertEqual(report.apps.top(lines: 5, by: .upload).rows.first?.name, "Zoom")
        XCTAssertEqual(report.adapters.rows.map(\.name), ["Desk"])
        XCTAssertEqual(report.timeline.count, 24, "one bar per hour, also where nothing was recorded")
        XCTAssertEqual(report.timeline.filter(\.isRecorded).map(\.downloadBytes), [1200])
        XCTAssertTrue(report.hasAdapterData)

        let empty = await StatisticsStore(archive: .empty).report(for: .lastYear, now: now, customAdapterNames: [:], hiddenApps: [], excludeTunnels: false)
        XCTAssertFalse(empty.hasAdapterData)
        XCTAssertGreaterThanOrEqual(empty.timeline.count, 12)
    }
}
