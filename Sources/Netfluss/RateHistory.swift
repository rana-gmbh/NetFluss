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

import Combine
import Foundation

/// The last minute of total download and upload rates, for the graph in the
/// main window. Filled in the background so the graph isn't empty when the
/// window opens; without a window nothing observes it, so a sample costs one
/// array append.
@MainActor
final class RateHistory: ObservableObject {
    struct Sample: Equatable {
        let date: Date
        let rxRateBps: Double
        let txRateBps: Double
    }

    static let shared = RateHistory()
    static let window: TimeInterval = 60
    /// Longer than the slowest refresh interval on offer.
    private static let longestTick: TimeInterval = 6

    @Published private(set) var samples: [Sample] = []
    private var cancellable: AnyCancellable?

    func attach(to monitor: NetworkMonitor) {
        cancellable = monitor.$adapters.sink { [weak self, weak monitor] adapters in
            guard let monitor else { return }
            self?.record(AdapterTotalsFilter.displayedTotals(
                from: adapters,
                graceDeadlines: monitor.adapterGraceDeadlines
            ))
        }
    }

    func record(_ totals: RateTotals, at date: Date = Date()) {
        // The clock was set back.
        if let last = samples.last, date < last.date { samples.removeAll(keepingCapacity: true) }
        // The monitor only publishes changes, so a gap means the rates stayed as
        // they were. Without this the graph would draw a slope across the gap.
        if let last = samples.last, date.timeIntervalSince(last.date) > Self.longestTick {
            samples.append(Sample(date: date.addingTimeInterval(-1), rxRateBps: last.rxRateBps, txRateBps: last.txRateBps))
        }
        let oldest = date.addingTimeInterval(-Self.window)
        // Keep one sample beyond the edge so the line reaches the border.
        if let firstInside = samples.firstIndex(where: { $0.date >= oldest }) {
            if firstInside > 1 { samples.removeFirst(firstInside - 1) }
        } else {
            samples.removeAll(keepingCapacity: true)
        }
        samples.append(Sample(date: date, rxRateBps: totals.rxRateBps, txRateBps: totals.txRateBps))
    }

    var peak: RateTotals {
        RateTotals(
            rxRateBps: samples.map(\.rxRateBps).max() ?? 0,
            txRateBps: samples.map(\.txRateBps).max() ?? 0
        )
    }
}
