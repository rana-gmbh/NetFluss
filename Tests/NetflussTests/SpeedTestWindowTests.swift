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

final class SpeedTestLayoutTests: XCTestCase {
    private func layout(
        _ height: CGFloat, chosen: Bool = false, all: Bool = false, tests: Int = 30, facts: Bool = true, texts: [CGFloat] = [32]
    ) -> SpeedTestLayout {
        SpeedTestLayout(height: height, isHeightChosen: chosen, showsAll: all, testCount: tests, showsFacts: facts, texts: texts)
    }

    func testEverythingFitsOnEveryScreen() {
        for height in stride(from: CGFloat(680), through: 2000, by: 7) {
            for chosen in [false, true] {
                for tests in [0, 1, 4, 11, 30] {
                    for texts in [[CGFloat(32)], [74, 32]] {
                        let layout = layout(height, chosen: chosen, tests: tests, texts: texts)
                        XCTAssertLessThanOrEqual(layout.height, height, "\(height) \(chosen) \(tests)")
                        XCTAssertGreaterThanOrEqual(layout.lines, min(tests, 4))
                    }
                }
            }
        }
    }

    func testLinesFollowTheTestsAndTheScreen() {
        XCTAssertEqual(layout(900).lines, 11)
        XCTAssertEqual(layout(1300).lines, 16)
        XCTAssertEqual(layout(900, tests: 3).lines, 3)
        XCTAssertEqual(layout(1500, chosen: true).lines, 30, "a chosen height is filled")
        XCTAssertEqual(layout(900, tests: 5).height - layout(900, tests: 3).height, 48)
        XCTAssertLessThan(layout(900, tests: 0, facts: false).height, 400, "nothing to show, a low window")
        XCTAssertEqual(layout(900, all: true, tests: 30).lines, 31, "with the line that shows fewer again")
    }

    func testANoticeNeedsItsRoom() {
        XCTAssertEqual(layout(1000, texts: [74, 32]).height - layout(1000).height, 74 + SpeedTestLayout.gap)
    }
}

@MainActor
final class SpeedTestDataTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_470_000)
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "netfluss-speed-test-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func result(_ hours: Double, down: Double?, up: Double?, latency: Double? = nil, jitter: Double? = nil) -> SpeedTestResult {
        let date = start.addingTimeInterval(-hours * 3600)
        return SpeedTestResult(
            provider: .mlab, startedAt: date.addingTimeInterval(-22), finishedAt: date,
            downloadMbps: down, uploadMbps: up, latencyMs: latency, jitterMs: jitter,
            serverName: "mlab1-fra05", serverLocation: "Frankfurt, DE"
        )
    }

    /// Nothing in here loads a test page.
    private func manager(_ results: [SpeedTestResult] = []) -> SpeedTestManager {
        let manager = SpeedTestManager(monitor: NetworkMonitor(), defaults: defaults)
        manager.importHistory(results)
        return manager
    }

    private func send(_ manager: SpeedTestManager, _ type: String, after seconds: Double = 0, run: Int? = nil, _ payload: [String: Any] = [:]) {
        manager.receive(payload.merging(["type": type, "runId": run ?? manager.activeRunID]) { $1 }, at: start.addingTimeInterval(seconds))
    }

    func testARunBecomesACurveAndThenAResult() throws {
        let manager = manager([result(5, down: 90, up: 20)])
        XCTAssertTrue(manager.prepare(provider: .mlab, bypassConsent: true, at: start))
        XCTAssertEqual(SpeedTestSubject(manager, selection: nil)?.isRunning, true)
        XCTAssertNil(SpeedTestSubject(manager, selection: nil)?.downloadMbps, "not the numbers of the last test")

        send(manager, "phase", after: 1, ["phase": "discoveringServer", "serverName": "mlab1-fra05", "serverLocation": "Frankfurt, DE"])
        send(manager, "progress", after: 3, ["phase": "download", "downloadMbps": 120.0])
        send(manager, "progress", after: 4, ["phase": "download", "downloadMbps": 300.0, "latencyMs": 11.0])
        send(manager, "progress", after: 13, ["phase": "upload", "downloadMbps": 300.0, "uploadMbps": 40.0])
        XCTAssertEqual(manager.samples, [
            SpeedTestSample(seconds: 3, isDownload: true, mbps: 120),
            SpeedTestSample(seconds: 4, isDownload: true, mbps: 300),
            SpeedTestSample(seconds: 13, isDownload: false, mbps: 40)
        ])
        let progress = manager.progress
        send(manager, "progress", after: 14, ["phase": "download", "downloadMbps": 310.0])
        XCTAssertEqual(manager.progress, progress, "what is done stays done")

        send(manager, "result", ["provider": "mlab", "downloadMbps": 312.0, "uploadMbps": 48.6, "latencyMs": 11.0])
        XCTAssertEqual(manager.history.count, 2)
        let subject = try XCTUnwrap(SpeedTestSubject(manager, selection: nil))
        XCTAssertEqual(subject.result?.id, manager.result?.id)
        XCTAssertEqual(subject.downloadMbps, 312)
        XCTAssertFalse(subject.isRunning)
        XCTAssertEqual(SpeedTestManager(monitor: NetworkMonitor(), defaults: defaults).history.count, 2, "saved")

        XCTAssertTrue(manager.prepare(provider: .cloudflare, bypassConsent: false))
        XCTAssertTrue(manager.samples.isEmpty)
        manager.cancel()
    }

    func testAFailedRunKeepsWhatItMeasured() {
        let manager = manager([result(5, down: 90, up: 20)])
        XCTAssertTrue(manager.prepare(provider: .mlab, bypassConsent: true, at: start))
        send(manager, "progress", after: 4, ["phase": "download", "downloadMbps": 304.0])
        let run = manager.activeRunID
        send(manager, "error", ["message": "The M-Lab upload phase timed out."])
        XCTAssertEqual(manager.phase, .failed)
        XCTAssertNotNil(manager.lastErrorMessage)
        var subject = SpeedTestSubject(manager, selection: nil)
        XCTAssertEqual(subject?.downloadMbps, 304)
        XCTAssertNil(subject?.result)
        XCTAssertEqual(subject?.isRunning, false)
        subject = SpeedTestSubject(manager, selection: manager.history[0].id)
        XCTAssertEqual(subject?.downloadMbps, 90, "a click on another test shows that one")

        send(manager, "progress", after: 5, run: run, ["phase": "upload", "uploadMbps": 9.0])
        XCTAssertEqual(manager.phase, .failed, "a late report of a finished run")
        XCTAssertEqual(manager.history.count, 1)
    }

    func testAStoppedRunWithoutNumbersShowsTheNewestTest() {
        let manager = manager([result(5, down: 90, up: 20)])
        XCTAssertTrue(manager.prepare(provider: .cloudflare, bypassConsent: false, at: start))
        manager.cancel()
        XCTAssertEqual(SpeedTestSubject(manager, selection: nil)?.result?.id, manager.history[0].id)
        XCTAssertNil(SpeedTestSubject(self.manager(), selection: nil).flatMap { $0.result?.note })
    }

    func testNotes() {
        let manager = manager([result(1, down: 90, up: 20)])
        let id = manager.history[0].id
        manager.updateNote("Kitchen", for: id)
        XCTAssertEqual(SpeedTestSubject(manager, selection: nil)?.result?.note, "Kitchen")
        XCTAssertEqual(SpeedTestManager(monitor: NetworkMonitor(), defaults: defaults).note(for: id), "Kitchen")
        manager.updateNote("  ", for: id)
        XCTAssertNil(manager.history[0].note)
    }

    func testSorting() {
        let results = [
            result(1, down: 96, up: 22, latency: 24, jitter: 6), result(2, down: 412, up: 52, latency: 9, jitter: nil),
            result(3, down: nil, up: 60, latency: nil, jitter: 2)
        ]
        func order(_ sort: SpeedTestSort) -> [Int] {
            sort.sorted(results.reversed()).map { sorted in results.firstIndex { $0.id == sorted.id }! }
        }
        XCTAssertEqual(order(.time), [0, 1, 2])
        XCTAssertEqual(order(.latency), [1, 0, 2], "the shortest first, and last what wasn't measured")
        XCTAssertEqual(order(.jitter), [2, 0, 1])
        XCTAssertEqual(order(.download), [1, 0, 2])
        XCTAssertEqual(order(.upload), [2, 1, 0])
    }

    func testNumbers() {
        UserDefaults.standard.setVolatileDomain(["appLanguage": "en"], forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain) }
        func comma(_ text: String) -> String { text.replacingOccurrences(of: ",", with: ".") }
        XCTAssertEqual(comma(SpeedTestText.speed(312.4)), "312 Mb/s")
        XCTAssertEqual(comma(SpeedTestText.speed(48.6)), "48.6 Mb/s")
        XCTAssertEqual(comma(SpeedTestText.speed(2341)), "2.34 Gb/s")
        XCTAssertEqual(SpeedTestText.speed(nil), "–")
        XCTAssertEqual(comma(SpeedTestText.milliseconds(1.84)), "1.8 ms")
        XCTAssertEqual(SpeedTestText.milliseconds(23.7), "24 ms")
        let cloudflare = SpeedTestResult(
            provider: .cloudflare, startedAt: start, finishedAt: start, downloadMbps: 1, uploadMbps: 1, latencyMs: 1, jitterMs: 1,
            serverName: "Cloudflare edge", serverLocation: "Auto-selected nearby edge"
        )
        XCTAssertEqual(SpeedTestText.place(cloudflare), "Cloudflare edge")
        XCTAssertEqual(SpeedTestText.place(result(0, down: 1, up: 1)), "Frankfurt, DE")
    }
}
