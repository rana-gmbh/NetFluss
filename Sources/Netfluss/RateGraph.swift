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

import SwiftUI

/// The last minute, download above the baseline and upload below it.
///
/// Each half has its own scale, because upload is usually so much smaller that a
/// shared one would leave it flat. The numbers are in the tooltip.
struct RateGraph: View {
    let useBits: Bool
    /// Room for download above the baseline, and for upload below it.
    var above: CGFloat = 86
    var below: CGFloat = 40
    /// Heights of the dotted lines, from the top.
    var grid: [CGFloat] = []
    var gridColor = Palette.graphLine
    var fillOpacity = 0.16
    var lineWidth: CGFloat = 1.6

    @ObservedObject private var history = RateHistory.shared
    @Environment(\.appTheme) private var theme

    /// Full scale never drops below this, or an idle line's background chatter
    /// would look like heavy traffic.
    private static let smallestScale: Double = 50_000

    var body: some View {
        let samples = history.samples
        let peak = history.peak
        let download = downloadAccentColor(for: theme)
        let upload = uploadAccentColor(for: theme)

        TimelineView(.periodic(from: .now, by: 1)) { context in
            Canvas { canvas, size in
                drawGrid(in: canvas, size: size)
                // Samples can be newer than the timeline's last tick.
                let now = max(context.date, samples.last?.date ?? context.date)
                draw(
                    samples.map { ($0.date, $0.rxRateBps) }, scale: max(peak.rxRateBps, Self.smallestScale),
                    height: -(above - 6), color: download, now: now, in: canvas, size: size
                )
                draw(
                    samples.map { ($0.date, $0.txRateBps) }, scale: max(peak.txRateBps, Self.smallestScale),
                    height: below - 4, color: upload, now: now, in: canvas, size: size
                )
                var line = Path()
                line.move(to: CGPoint(x: 0, y: above))
                line.addLine(to: CGPoint(x: size.width, y: above))
                canvas.stroke(line, with: .color(gridColor), lineWidth: 1)
            }
        }
        .frame(height: above + below)
        .help(peakText(peak))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Last 60 seconds"))
        .accessibilityValue(peakText(peak))
    }

    private func peakText(_ peak: RateTotals) -> String {
        L10n.format(
            "Last 60 seconds, peak ↓ %@ ↑ %@",
            RateFormatter.formatRate(peak.rxRateBps, useBits: useBits),
            RateFormatter.formatRate(peak.txRateBps, useBits: useBits)
        )
    }

    private func drawGrid(in canvas: GraphicsContext, size: CGSize) {
        for y in grid {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            canvas.stroke(line, with: .color(gridColor), style: StrokeStyle(lineWidth: 1, dash: [1, 5]))
        }
    }

    private func draw(
        _ values: [(date: Date, rate: Double)],
        scale: Double,
        height: CGFloat,
        color: Color,
        now: Date,
        in canvas: GraphicsContext,
        size: CGSize
    ) {
        guard let last = values.last else { return }
        var points = values.map { value in
            let age = now.timeIntervalSince(value.date) / RateHistory.window
            return CGPoint(
                x: size.width * CGFloat(1 - age),
                y: above + height * CGFloat(min(1, value.rate / scale))
            )
        }
        // Rates that don't change aren't published, so the last one still holds.
        points.append(CGPoint(x: size.width, y: above + height * CGFloat(min(1, last.rate / scale))))

        let line = Self.smoothPath(through: points)
        var area = line
        area.addLine(to: CGPoint(x: size.width, y: above))
        area.addLine(to: CGPoint(x: points[0].x, y: above))
        area.closeSubpath()
        canvas.fill(area, with: .color(color.opacity(fillOpacity)))
        canvas.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }

    /// Rounds the corners between samples without overshooting them.
    private static func smoothPath(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for (previous, next) in zip(points, points.dropFirst()) {
            let middle = (previous.x + next.x) / 2
            path.addCurve(
                to: next,
                control1: CGPoint(x: middle, y: previous.y),
                control2: CGPoint(x: middle, y: next.y)
            )
        }
        return path
    }
}
