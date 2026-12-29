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

/// How the numbers of a speed test are worded.
enum SpeedTestText {
    private static var locale: Locale { AppLanguage.selected.regionalLocale }

    /// Speed tests are always given in bits.
    static func speedParts(_ mbps: Double?, isPadded: Bool = false) -> (number: String, unit: String) {
        guard let mbps else { return ("–", "") }
        return RateFormatter.shortParts(mbps * 1_000_000 / 8, useBits: true, isPadded: isPadded)
    }

    static func speed(_ mbps: Double?) -> String {
        let (number, unit) = speedParts(mbps)
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    static func milliseconds(_ value: Double?) -> String {
        guard let value else { return "–" }
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...(value < 9.95 ? 1 : 0))).grouping(.never)
        return "\(value.formatted(style.locale(locale))) ms"
    }

    /// "Today" or "23 Dec"; with the year where it is another one.
    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(date, inSameDayAs: now) { return L10n.text("Today") }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year(.twoDigits))
    }

    static func moment(_ date: Date, now: Date = Date()) -> String {
        "\(day(date, now: now)), \(date.formatted(.dateTime.hour().minute().locale(locale)))"
    }

    static func full(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(locale))
    }

    /// "mlab1-fra05, Frankfurt, DE". Cloudflare reports a fixed English label, which
    /// is translated here and not when it is saved.
    static func server(name: String?, location: String?) -> String? {
        let parts = [name, location].compactMap { $0 }.filter { !$0.isEmpty }.map { L10n.text($0) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// What tells the servers in a list apart.
    static func place(_ result: SpeedTestResult) -> String {
        let choices = result.provider == .cloudflare
            ? [result.serverName, result.serverLocation]
            : [result.serverLocation, result.serverName]
        return choices.compactMap { $0 }.first { !$0.isEmpty }.map { L10n.text($0) } ?? "–"
    }

    static func spoken(_ result: SpeedTestResult) -> String {
        [
            "\(L10n.text("Download")) \(speed(result.downloadMbps))",
            "\(L10n.text("Upload")) \(speed(result.uploadMbps))",
            "\(L10n.text("Latency")) \(milliseconds(result.latencyMs))"
        ].joined(separator: ", ")
    }
}

/// The saved tests side by side, the newest at the right, or the curve of the
/// running one. Download stands on the baseline and upload hangs below it.
struct SpeedTestChart: View {
    /// The newest first, as they are saved.
    let results: [SpeedTestResult]
    /// Its bars stand out.
    let shown: UUID?
    /// The running test, instead of the saved ones.
    let run: Run?
    let downloadColor: Color
    let uploadColor: Color
    let select: (UUID) -> Void

    @State var hovered: Int?

    struct Run {
        let startedAt: Date
        let samples: [SpeedTestSample]
    }

    static let height: CGFloat = 234
    private static let headingHeight: CGFloat = 18
    private static let plotHeight: CGFloat = 188
    private static let scaleWidth: CGFloat = 66
    /// A few tests should not look like a wall.
    private static let fewestSlots = 12
    /// What M-Lab needs. Cloudflare takes longer.
    private static let usualSeconds: Double = 24

    private var bars: [SpeedTestResult] { results.reversed() }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading.frame(height: Self.headingHeight)
            if results.isEmpty && run == nil {
                VStack(spacing: 6) {
                    LText("No speed tests yet")
                        .font(.system(size: 14, weight: .semibold))
                    LText("Run a speed test when you want and NetFluss will keep the recent results here.")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            } else {
                plot
            }
        }
        .frame(height: Self.height)
    }

    private var plot: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - Self.scaleWidth)
            let bars = bars
            let slot = width / CGFloat(max(bars.count, Self.fewestSlots))
            Canvas { canvas, _ in
                if let run {
                    draw(run, in: canvas, width: width)
                } else {
                    draw(bars, in: canvas, width: width, slot: slot)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(L10n.text("Speed Test"))
            .accessibilityHidden(run == nil)
            .overlay(alignment: .topLeading) {
                if run == nil {
                    HStack(spacing: 0) {
                        ForEach(bars) { button($0).frame(width: slot, height: Self.plotHeight) }
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                var next: Int?
                if case .active(let location) = phase, run == nil { next = index(at: location.x, slot: slot) }
                if next != hovered { hovered = next }
            }
        }
    }

    /// The whole height, or a slow test would hardly be hit.
    private func button(_ result: SpeedTestResult) -> some View {
        Button { select(result.id) } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(BareButtonStyle())
            .accessibilityLabel("\(SpeedTestText.full(result.finishedAt)), \(result.provider.displayName)")
            .accessibilityValue(SpeedTestText.spoken(result))
            .accessibilityAddTraits(result.id == shown ? .isSelected : [])
    }

    private func index(at x: CGFloat, slot: CGFloat) -> Int? {
        let index = Int((x / slot).rounded(.down))
        return results.indices.contains(index) ? index : nil
    }

    private var heading: some View {
        HStack(spacing: 12) {
            if let run {
                TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
                    Text(L10n.format("This test, %@", DurationText.short(context.date.timeIntervalSince(run.startedAt))))
                        .monospacedDigit()
                }
                .foregroundStyle(Palette.secondary)
            } else if !results.isEmpty {
                Text(results.count == 1 ? L10n.text("Last test") : L10n.format("Last %@ tests", "\(results.count)"))
                    .foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 0)
            if run == nil, let hovered, bars.indices.contains(hovered) {
                let result = bars[hovered]
                HStack(spacing: 10) {
                    Text("\(SpeedTestText.moment(result.finishedAt)) · \(result.provider.displayName)").fontWeight(.semibold)
                    TrafficValue(isDownload: true, text: SpeedTestText.speed(result.downloadMbps), color: downloadColor)
                    TrafficValue(isDownload: false, text: SpeedTestText.speed(result.uploadMbps), color: uploadColor)
                }
                .foregroundStyle(Palette.ink)
                .fixedSize()
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
    }

    // MARK: - Drawing

    private static func bits(_ mbps: Double?) -> UInt64 {
        UInt64(min(max(0, mbps ?? 0), 1e9) * 1_000_000)
    }

    private func drawScale(download: [Double?], upload: [Double?], in canvas: GraphicsContext, width: CGFloat) -> StatisticsChartScale {
        let scale = StatisticsChartScale(
            peakDownload: download.map(Self.bits).max() ?? 0, peakUpload: upload.map(Self.bits).max() ?? 0,
            height: Self.plotHeight, mostLines: 7
        )
        for line in scale.lines {
            canvas.fill(
                Path(CGRect(x: 0, y: line.y, width: width, height: 1)),
                with: .color(line.bytes == 0 ? Palette.graphLine : Palette.line)
            )
            canvas.draw(
                canvas.chartLabel(line.bytes == 0 ? "0" : SpeedTestText.speed(Double(line.bytes) / 1_000_000)),
                at: CGPoint(x: width + 7, y: line.y + 0.5), anchor: .leading
            )
        }
        return scale
    }

    private func draw(_ bars: [SpeedTestResult], in canvas: GraphicsContext, width: CGFloat, slot: CGFloat) {
        for (index, bar) in bars.enumerated() where bar.id == shown || index == hovered {
            let column = CGRect(x: CGFloat(index) * slot, y: 0, width: slot, height: Self.plotHeight)
            canvas.fill(Path(roundedRect: column, cornerRadius: min(4, slot / 2)), with: .color(Palette.selection))
        }
        let scale = drawScale(download: bars.map(\.downloadMbps), upload: bars.map(\.uploadMbps), in: canvas, width: width)

        let barWidth = min(34, slot * 0.68)
        var labelEnd = -CGFloat.infinity
        var labelledDay: String?
        for (index, bar) in bars.enumerated() {
            let middle = (CGFloat(index) + 0.5) * slot
            var layer = canvas
            layer.opacity = shown == nil || bar.id == shown || index == hovered ? 1 : 0.42
            layer.fillBars(
                x: middle - barWidth / 2, width: barWidth, baseline: scale.baseline,
                down: scale.height(Self.bits(bar.downloadMbps)), up: scale.height(Self.bits(bar.uploadMbps)),
                downloadColor: downloadColor, uploadColor: uploadColor
            )

            // Only the first test of a day, and only where there is room.
            let day = SpeedTestText.day(bar.finishedAt)
            guard day != labelledDay else { continue }
            let label = canvas.chartLabel(day)
            let half = label.measure(in: CGSize(width: 200, height: 20)).width / 2
            let x = min(max(middle, half), width + Self.scaleWidth - half)
            guard x - half > labelEnd + 8 else { continue }
            canvas.draw(label, at: CGPoint(x: x, y: Self.plotHeight + 12), anchor: .center)
            labelEnd = x + half
            labelledDay = day
        }
    }

    private func draw(_ run: Run, in canvas: GraphicsContext, width: CGFloat) {
        let samples = run.samples
        let scale = drawScale(
            download: samples.filter(\.isDownload).map(\.mbps), upload: samples.filter { !$0.isDownload }.map(\.mbps),
            in: canvas, width: width
        )
        let span = max(Self.usualSeconds, (samples.last?.seconds ?? 0) * 1.1)
        for isDownload in [true, false] {
            let baseline = isDownload ? scale.baseline : scale.baseline + 1
            let line = samples.filter { $0.isDownload == isDownload }.map { sample -> CGPoint in
                let height = scale.height(Self.bits(sample.mbps))
                return CGPoint(x: sample.seconds / span * width, y: isDownload ? baseline - height : baseline + height)
            }
            canvas.strokeCurve(line, baseline: baseline, color: isDownload ? downloadColor : uploadColor)
        }
        let step = [5, 10, 15, 30, 60].first { span / $0 <= 7 } ?? 120
        for second in stride(from: 0, through: span, by: step) {
            let label = canvas.chartLabel(DurationText.short(second))
            let half = label.measure(in: CGSize(width: 200, height: 20)).width / 2
            canvas.draw(label, at: CGPoint(x: max(second / span * width, half), y: Self.plotHeight + 12), anchor: .center)
        }
    }
}
