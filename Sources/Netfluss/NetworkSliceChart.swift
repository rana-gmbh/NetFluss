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

/// The part of the measured rates that the chart shows, and where in it a moment is.
struct NetworkSliceTimeline {
    let points: [NetworkSliceRatePoint]
    let end: Date

    private var start: Date { end.addingTimeInterval(-NetworkSliceManager.rateWindow) }

    /// 0 at the left edge, 1 at the right one.
    func position(of time: Date) -> Double {
        time.timeIntervalSince(start) / NetworkSliceManager.rateWindow
    }

    func time(at position: Double) -> Date {
        start.addingTimeInterval(position * NetworkSliceManager.rateWindow)
    }

    /// Without a line across the pauses.
    var segments: [[NetworkSliceRatePoint]] {
        points.reduce(into: []) { segments, point in
            if point.isAfterPause || segments.isEmpty { segments.append([]) }
            segments[segments.count - 1].append(point)
        }
    }

    /// nil where nothing was measured. A rate that doesn't change isn't reported
    /// again, so the last one holds.
    func rate(at time: Date) -> NetworkSliceRatePoint? {
        guard time <= end, let index = points.lastIndex(where: { $0.time <= time }) else { return nil }
        let isBeforePause = points.indices.contains(index + 1) && points[index + 1].isAfterPause
        return isBeforePause && time.timeIntervalSince(points[index].time) > 2 ? nil : points[index]
    }

    /// The full minutes.
    var minutes: [Date] {
        let first = (start.timeIntervalSinceReferenceDate / 60).rounded(.up) * 60
        return stride(from: first, through: end.timeIntervalSinceReferenceDate, by: 60).map(Date.init(timeIntervalSinceReferenceDate:))
    }
}

/// Download above the baseline, upload below it, on the same scale. The heading
/// shows the rates at the moment under the pointer.
struct NetworkSliceChart: View {
    let points: [NetworkSliceRatePoint]
    let pausedAt: Date?
    let useBits: Bool
    let downloadColor: Color
    let uploadColor: Color
    /// Only the curve, while the table needs the room.
    var isCompact = false

    /// Of the plot's width. The pointer rests while the curve moves on.
    @State var pointer: Double?

    static let height: CGFloat = 176
    static let compactHeight: CGFloat = 68
    private static let headingHeight: CGFloat = 18
    private static let scaleWidth: CGFloat = 66
    private static var locale: Locale { AppLanguage.selected.regionalLocale }

    /// An idle line's background chatter should not look like heavy traffic.
    private static let smallestPeak: Double = 50_000

    private var plotHeight: CGFloat { isCompact ? 44 : 134 }

    var body: some View {
        // The curve moves on while nothing changes.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let timeline = NetworkSliceTimeline(points: points, end: pausedAt ?? max(context.date, points.last?.time ?? context.date))
            VStack(alignment: .leading, spacing: 6) {
                heading(timeline).frame(height: Self.headingHeight)
                GeometryReader { geometry in
                    let width = max(1, geometry.size.width - Self.scaleWidth)
                    Canvas { canvas, _ in draw(timeline, in: canvas, width: width) }
                        .opacity(pausedAt == nil ? 1 : 0.55)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let location) = phase, location.x <= width {
                                pointer = location.x / width
                            } else {
                                pointer = nil
                            }
                        }
                }
                .overlay {
                    if points.isEmpty {
                        LText("Gathering data…")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondary)
                    }
                }
            }
        }
        .frame(height: isCompact ? Self.compactHeight : Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Traffic rate, last 4 minutes"))
        .accessibilityValue(points.last.map { last in
            "\(L10n.text("Download")) \(rate(last.rxRateBps)), \(L10n.text("Upload")) \(rate(last.txRateBps))"
        } ?? "")
    }

    private func rate(_ bytesPerSecond: Double) -> String {
        RateFormatter.short(bytesPerSecond, useBits: useBits)
    }

    private func heading(_ timeline: NetworkSliceTimeline) -> some View {
        HStack(spacing: 12) {
            LText("Traffic rate, last 4 minutes")
                .foregroundStyle(Palette.secondary)
            Spacer(minLength: 0)
            if let pointer {
                let time = timeline.time(at: pointer)
                let point = timeline.rate(at: time)
                HStack(spacing: 10) {
                    Text(time.formatted(.dateTime.hour().minute().second().locale(Self.locale)))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                    TrafficValue(isDownload: true, text: point.map { rate($0.rxRateBps) } ?? "—", color: downloadColor)
                    TrafficValue(isDownload: false, text: point.map { rate($0.txRateBps) } ?? "—", color: uploadColor)
                }
                .foregroundStyle(Palette.ink)
                .fixedSize()
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
    }

    private func draw(_ timeline: NetworkSliceTimeline, in canvas: GraphicsContext, width: CGFloat) {
        // Round numbers of what is shown, bits or bytes.
        let factor: Double = useBits ? 8 : 1
        func scaled(_ rate: Double) -> UInt64 { UInt64(max(0, rate) * factor) }
        let peak = (down: points.map(\.rxRateBps).max() ?? 0, up: points.map(\.txRateBps).max() ?? 0)
        let scale = StatisticsChartScale(
            peakDownload: scaled(peak.up > Self.smallestPeak ? peak.down : max(peak.down, Self.smallestPeak)),
            peakUpload: scaled(peak.up),
            height: plotHeight, mostLines: 5.5
        )

        for line in scale.lines where !isCompact || line.bytes == 0 {
            canvas.fill(Path(CGRect(x: 0, y: line.y, width: width, height: 1)), with: .color(line.bytes == 0 ? Palette.graphLine : Palette.line))
            canvas.draw(
                canvas.chartLabel(line.bytes == 0 ? "0" : rate(Double(line.bytes) / factor)),
                at: CGPoint(x: width + 7, y: line.y + 0.5), anchor: .leading
            )
        }

        var plot = canvas
        plot.clip(to: Path(CGRect(x: 0, y: 0, width: width, height: plotHeight)))
        let segments = timeline.segments
        for (index, segment) in segments.enumerated() {
            var moments = segment.map { ($0.time, $0) }
            if index == segments.count - 1, let last = segment.last { moments.append((timeline.end, last)) }
            for isDownload in [true, false] {
                let line = moments.map { time, point -> CGPoint in
                    let height = scale.height(scaled(isDownload ? point.rxRateBps : point.txRateBps))
                    return CGPoint(
                        x: timeline.position(of: time) * width,
                        y: isDownload ? scale.baseline - height : scale.baseline + 1 + height
                    )
                }
                plot.strokeCurve(line, baseline: isDownload ? scale.baseline : scale.baseline + 1, color: isDownload ? downloadColor : uploadColor)
            }
        }

        if let pointer {
            let x = pointer * width
            plot.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: plotHeight)), with: .color(Palette.marker))
            if let point = timeline.rate(at: timeline.time(at: pointer)) {
                for (y, color) in [
                    (scale.baseline - scale.height(scaled(point.rxRateBps)), downloadColor),
                    (scale.baseline + 1 + scale.height(scaled(point.txRateBps)), uploadColor)
                ] {
                    plot.fill(Path(ellipseIn: CGRect(x: x - 4.5, y: y - 4.5, width: 9, height: 9)), with: .color(Palette.background))
                    plot.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(color))
                }
            }
        }

        guard !isCompact else { return }
        for minute in timeline.minutes {
            let label = canvas.chartLabel(minute.formatted(.dateTime.hour().minute().locale(Self.locale)))
            let half = label.measure(in: CGSize(width: 200, height: 20)).width / 2
            let x = min(max(timeline.position(of: minute) * width, half), width + Self.scaleWidth - half)
            canvas.draw(label, at: CGPoint(x: x, y: plotHeight + 12), anchor: .center)
        }
    }
}
