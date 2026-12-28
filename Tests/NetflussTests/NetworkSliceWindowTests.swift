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

final class NetworkSliceLayoutTests: XCTestCase {
    private func layout(_ height: CGFloat, chosen: Bool = false, all: Bool = false, entries: Int = 100, connections: Int = 100) -> NetworkSliceLayout {
        NetworkSliceLayout(height: height, isHeightChosen: chosen, showsAll: all, entryCount: entries, connectionCount: connections)
    }

    func testEverythingFitsOnEveryScreen() {
        for height in stride(from: NetworkSliceLayout.minHeight, through: 2000, by: 7) {
            for chosen in [false, true] {
                for (entries, connections) in [(0, 0), (3, 5), (100, 4), (6, 200), (400, 2000)] {
                    let layout = layout(height, chosen: chosen, entries: entries, connections: connections)
                    XCTAssertLessThanOrEqual(layout.height, height, "\(height) \(chosen) \(entries) \(connections)")
                    XCTAssertGreaterThanOrEqual(layout.lists, min(max(entries, 1), 4))
                    XCTAssertGreaterThanOrEqual(layout.connections, min(max(connections, 1), 4))
                }
            }
        }
    }

    func testLinesFollowTheDataAndTheScreen() {
        XCTAssertEqual([layout(900).lists, layout(900).connections], [9, 10])
        XCTAssertEqual([layout(1300).lists, layout(1300).connections], [13, 14])
        XCTAssertLessThan(layout(900, entries: 3, connections: 5).height, 620, "little to show, a low window")
        XCTAssertGreaterThan(layout(1300, chosen: true).connections, 14, "a chosen height is filled")
        // One list leaves its room to the other.
        XCTAssertEqual(layout(700, entries: 4).lists, 4)
        XCTAssertEqual(layout(700, entries: 4).connections, 8)
        XCTAssertEqual(layout(700, connections: 4).lists, 8)
    }

    func testAllConnectionsDecideTheHeight() {
        XCTAssertEqual(layout(900, all: true, connections: 60).height - layout(900, all: true, connections: 20).height, 40 * 24)
    }
}

@MainActor
final class NetworkSliceDataTests: XCTestCase {
    private typealias Flow = NetworkStatisticsClient.FlowSample
    private let start = Date(timeIntervalSince1970: 1_798_470_000)

    private func flow(_ app: String, _ host: String, _ port: Int, rx: UInt64, tx: UInt64 = 0) -> Flow {
        Flow(
            id: "\(app)-\(host)-\(port)", appName: app, protocolName: "TCP",
            local: .init(host: "192.168.1.94", port: port), remote: .init(host: host, port: 443), rx: rx, tx: tx
        )
    }

    /// Nothing in here may be looked up.
    private func manager(hosts: [String]) -> NetworkSliceManager {
        let manager = NetworkSliceManager(monitor: NetworkMonitor())
        manager.reset(at: start)
        for host in hosts {
            manager.setHostname(nil, for: host)
            manager.setCountryCode(nil, for: host)
        }
        return manager
    }

    private func apply(_ flows: [Flow], to manager: NetworkSliceManager, after seconds: Double) {
        manager.apply(NetworkSliceSampler.aggregate(flows: flows), firstInterval: 1, at: start.addingTimeInterval(seconds))
    }

    func testRatesAreOfTheLastIntervalAndSumsOfAll() throws {
        let manager = manager(hosts: ["203.0.113.1", "203.0.113.2"])
        apply([flow("Safari", "203.0.113.1", 1, rx: 3_000, tx: 500), flow("Mail", "203.0.113.2", 2, rx: 800)], to: manager, after: 1)
        apply([flow("Safari", "203.0.113.1", 1, rx: 1_000)], to: manager, after: 3)

        let apps = manager.top(.app, lines: 9, by: .total).rows
        XCTAssertEqual(apps.map(\.id), ["Safari", "Mail"])
        XCTAssertEqual(apps[0].traffic, NetworkSliceTraffic(rxBytes: 4_000, txBytes: 500, rxRateBps: 500, txRateBps: 0))
        XCTAssertEqual(apps[1].traffic.totalBytes, 800)
        XCTAssertEqual(apps[1].traffic.rateBps, 0, "it moved nothing in the last interval")
        XCTAssertEqual(manager.session.totalBytes, 5_300 - 0, "all of it")

        let connections = manager.connections(of: nil, lines: 9, by: .now)
        XCTAssertEqual(connections.rows.map(\.traffic.rateBps), [500, 0])
        XCTAssertEqual(manager.connections(of: .init(kind: .host, id: "203.0.113.2"), lines: 9, by: .total).rows.map(\.processName), ["Mail"])

        apply([], to: manager, after: 4)
        XCTAssertEqual(manager.top(.host, lines: 9, by: .now).traffic.rateBps, 0)
        XCTAssertEqual(manager.connections(of: nil, lines: 9, by: .now).traffic.rateBps, 0)
        XCTAssertEqual(manager.connections(of: nil, lines: 9, by: .now).rows.map(\.processName), ["Safari", "Mail"], "then the sum decides")
    }

    func testTheRestAddsUpAndIsNeverASingleLine() throws {
        let hosts = (1...30).map { "203.0.113.\($0)" }
        let manager = manager(hosts: hosts)
        apply(hosts.enumerated().map { flow("App \($0.offset)", $0.element, $0.offset, rx: UInt64($0.offset + 1) * 100, tx: 7) }, to: manager, after: 1)
        for sort in NetworkSliceSort.allCases {
            let top = manager.connections(of: nil, lines: 10, by: sort)
            let rest = try XCTUnwrap(top.rest)
            XCTAssertEqual([top.rows.count, rest.count, top.count], [9, 21, 30])
            XCTAssertEqual(top.rows.reduce(rest.traffic.totalBytes) { $0 + $1.traffic.totalBytes }, top.traffic.totalBytes)
        }
        XCTAssertNil(manager.top(.host, lines: 30, by: .total).rest)
        XCTAssertEqual(manager.top(.host, lines: 29, by: .total).rest?.count, 2)
    }

    func testPeaksPausesAndTheGraph() throws {
        let manager = manager(hosts: [])
        for second in 0..<400 {
            manager.record(RateTotals(rxRateBps: second == 20 ? 9_000 : 1_000, txRateBps: Double(second)), at: start.addingTimeInterval(Double(second)))
        }
        XCTAssertEqual(manager.downloadPeak, NetworkSlicePeak(rateBps: 9_000, time: start.addingTimeInterval(20)), "also when it has left the graph")
        XCTAssertEqual(manager.uploadPeak?.rateBps, 399)
        XCTAssertLessThanOrEqual(manager.ratePoints.count, 242)

        manager.setPaused(true, at: start.addingTimeInterval(400))
        manager.record(RateTotals(rxRateBps: 99_000, txRateBps: 0), at: start.addingTimeInterval(410))
        XCTAssertEqual(manager.downloadPeak?.rateBps, 9_000)
        manager.setPaused(false, at: start.addingTimeInterval(430))
        manager.record(RateTotals(rxRateBps: 2_000, txRateBps: 0), at: start.addingTimeInterval(431))

        let timeline = NetworkSliceTimeline(points: manager.ratePoints, end: start.addingTimeInterval(435))
        XCTAssertEqual(timeline.segments.map(\.count).last, 1, "no line across the pause")
        XCTAssertEqual(timeline.segments.count, 2)
        XCTAssertNil(timeline.rate(at: start.addingTimeInterval(415)))
        XCTAssertEqual(timeline.rate(at: start.addingTimeInterval(434))?.rxRateBps, 2_000)
        XCTAssertNil(timeline.rate(at: start.addingTimeInterval(100)), "before what the graph still has")
        XCTAssertEqual(timeline.position(of: timeline.time(at: 0.25)), 0.25, accuracy: 0.0001)
        XCTAssertTrue((4...5).contains(timeline.minutes.count))
    }

    func testPortsAreNotGrouped() {
        XCTAssertTrue(NetworkSliceSampler.serviceDisplayName(for: "#48801").contains("48801"))
    }
}

final class ShortRateTests: XCTestCase {
    private func digits(_ rate: Double, bits: Bool = false, padded: Bool = false) -> String {
        let parts = RateFormatter.shortParts(rate, useBits: bits, isPadded: padded)
        return parts.number.replacingOccurrences(of: ",", with: ".") + " " + parts.unit
    }

    func testThreeDigitsAtMost() {
        XCTAssertEqual(digits(1_784_000), "1.78 MB/s")
        XCTAssertEqual(digits(12_340_000), "12.3 MB/s")
        XCTAssertEqual(digits(324_400), "324 KB/s")
        XCTAssertEqual(digits(999_600), "1 MB/s", "rounds up into the next unit")
        XCTAssertEqual(digits(3), "0.1 KB/s", "next to nothing is still something")
        XCTAssertEqual(digits(1_000_000, bits: true), "8 Mb/s")
        XCTAssertEqual(digits(2_100_000, padded: true), "2.10 MB/s")
        XCTAssertEqual(digits(0, padded: true), "0 KB/s")
        XCTAssertEqual(RateFormatter.short(0, useBits: false), "–")
    }
}
