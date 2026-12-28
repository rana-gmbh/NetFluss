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

/// Where the baseline and the lines go when download stands on the baseline and
/// upload hangs below it. Both use the same scale, so their bars compare.
struct StatisticsChartScale: Equatable {
    struct Line: Equatable {
        let y: CGFloat
        let bytes: UInt64
    }

    let baseline: CGFloat
    let bytesPerPoint: Double
    let lines: [Line]

    init(peakDownload: UInt64, peakUpload: UInt64, height: CGFloat) {
        let down = Double(peakDownload), up = Double(peakUpload)
        // The smaller side keeps some room, or its bars would touch the edge.
        let share = down + up > 0 ? min(0.68, max(0.32, down / (down + up))) : 0.6
        baseline = ((height - 14) * share).rounded() + 7
        let bytesPerPoint = max(down / (baseline - 6), up / (height - baseline - 8), 1)
        self.bytesPerPoint = bytesPerPoint

        let span = bytesPerPoint * height
        let magnitude = pow(10, floor(log10(span / 4)))
        let step = [1, 2, 5, 10].map { $0 * magnitude }.first { span / $0 <= 8 } ?? span
        let count = Int(span / step) + 1
        let baseline = baseline
        lines = down + up > 0
            ? (-count...count).compactMap { index in
                let y = baseline - CGFloat(Double(index) * step / bytesPerPoint)
                return y >= 4 && y <= height - 4 ? Line(y: y, bytes: UInt64(abs(Double(index)) * step)) : nil
            }
            : [Line(y: baseline, bytes: 0)]
    }

    func height(_ bytes: UInt64) -> CGFloat {
        bytes == 0 ? 0 : max(1, CGFloat(Double(bytes) / bytesPerPoint))
    }
}

/// How the buckets of a timeline are worded.
struct StatisticsDates {
    let granularity: StatisticsTimelineGranularity
    var locale = AppLanguage.selected.regionalLocale
    var calendar = Calendar.autoupdatingCurrent

    func axis(_ date: Date) -> String {
        switch granularity {
        case .minute: return date.formatted(.dateTime.hour().minute().locale(locale))
        case .hour: return date.formatted(.dateTime.hour().locale(locale))
        case .day: return date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
        case .month: return date.formatted(.dateTime.month(.abbreviated).locale(locale))
        }
    }

    /// "at 18:00", "on 12 Dec", "in Oct"
    func moment(_ date: Date) -> String {
        switch granularity {
        case .minute, .hour: return L10n.format("at %@", time(date))
        case .day: return L10n.format("on %@", axis(date))
        case .month: return L10n.format("in %@", axis(date))
        }
    }

    /// The whole bucket: "18:24", "14:00 – 15:00", "Thu, 24 Dec", "October 2026"
    func bucket(_ date: Date) -> String {
        switch granularity {
        case .minute: return time(date)
        case .hour: return "\(time(date)) – \(time(calendar.date(byAdding: .hour, value: 1, to: date) ?? date))"
        case .day: return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(locale))
        case .month: return date.formatted(.dateTime.month(.wide).year().locale(locale))
        }
    }

    /// Which buckets get a label: full hours, every third hour and the like, and
    /// for days and months always the last one.
    func labelled(_ dates: [Date], slotWidth: CGFloat) -> [Int] {
        guard !dates.isEmpty, slotWidth > 0 else { return [] }
        let room: CGFloat, strides: [Int]
        switch granularity {
        case .minute: (room, strides) = (58, [1, 2, 5, 10, 15, 30, 60])
        case .hour: (room, strides) = (56, [1, 2, 3, 6, 12, 24])
        case .day: (room, strides) = (58, [1, 2, 3, 5, 7, 14, 30])
        case .month: (room, strides) = (44, [1, 2, 3, 6, 12])
        }
        let needed = Int((room / slotWidth).rounded(.up))
        let stride = strides.first { $0 >= needed } ?? needed
        return dates.indices.filter { index in
            switch granularity {
            case .minute: return calendar.component(.minute, from: dates[index]) % min(stride, 60) == 0
            case .hour: return calendar.component(.hour, from: dates[index]) % min(stride, 24) == 0
            case .day, .month: return (dates.count - 1 - index) % stride == 0
            }
        }
    }

    private func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(locale))
    }
}

/// Download above the baseline, upload below it, one pair of bars per bucket.
/// The heading shows the exact numbers of the bucket under the pointer.
struct StatisticsChart: View {
    let title: String
    let points: [StatisticsTimelinePoint]
    let dates: StatisticsDates
    let downloadColor: Color
    let uploadColor: Color

    static let height: CGFloat = 220
    private static let headingHeight: CGFloat = 18
    private static let plotHeight: CGFloat = 176
    private static let scaleWidth: CGFloat = 54

    @State var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading.frame(height: Self.headingHeight)
            GeometryReader { geometry in
                let slot = max(1, (geometry.size.width - Self.scaleWidth) / CGFloat(max(points.count, 1)))
                Canvas { canvas, size in draw(in: canvas, width: size.width - Self.scaleWidth, slot: slot) }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        let index: Int?
                        if case .active(let location) = phase { index = Int(location.x / slot) } else { index = nil }
                        let next = index.flatMap { points.indices.contains($0) ? $0 : nil }
                        if next != hovered { hovered = next }
                    }
            }
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityChildren {
            ForEach(points.filter(\.isRecorded)) { point in
                Rectangle()
                    .accessibilityLabel(dates.bucket(point.date))
                    .accessibilityValue(StatisticsTable.spoken(StatisticsTrafficAmounts(
                        downloadBytes: point.downloadBytes, uploadBytes: point.uploadBytes
                    )))
            }
        }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            Text(title)
                .foregroundStyle(Palette.secondary)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            // Fewer points than before, while the pointer rests on the chart.
            if let hovered, points.indices.contains(hovered) {
                let point = points[hovered]
                HStack(spacing: 10) {
                    Text(dates.bucket(point.date)).fontWeight(.semibold)
                    value(point.downloadBytes, symbol: "arrow.down", color: downloadColor, isRecorded: point.isRecorded)
                    value(point.uploadBytes, symbol: "arrow.up", color: uploadColor, isRecorded: point.isRecorded)
                }
                .foregroundStyle(Palette.ink)
                .fixedSize()
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
    }

    private func value(_ bytes: UInt64, symbol: String, color: Color, isRecorded: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(color)
            Text(isRecorded ? ByteText.short(bytes) : "—")
                .font(.system(size: 11.5, design: .monospaced))
        }
    }

    private func draw(in canvas: GraphicsContext, width: CGFloat, slot: CGFloat) {
        let scale = StatisticsChartScale(
            peakDownload: points.map(\.downloadBytes).max() ?? 0,
            peakUpload: points.map(\.uploadBytes).max() ?? 0,
            height: Self.plotHeight
        )
        func text(_ string: String) -> GraphicsContext.ResolvedText {
            canvas.resolve(Text(string).font(.system(size: 10.5, design: .monospaced)).foregroundColor(Palette.secondary))
        }

        if let hovered, points.indices.contains(hovered) {
            let column = CGRect(x: CGFloat(hovered) * slot, y: 0, width: slot, height: Self.plotHeight)
            canvas.fill(Path(roundedRect: column, cornerRadius: min(3, slot / 2)), with: .color(Palette.selection))
        }
        for line in scale.lines {
            let rule = CGRect(x: 0, y: line.y, width: width, height: 1)
            canvas.fill(Path(rule), with: .color(line.bytes == 0 ? Palette.graphLine : Palette.line))
            canvas.draw(text(ByteText.short(line.bytes)), at: CGPoint(x: width + 7, y: line.y + 0.5), anchor: .leading)
        }

        let barWidth = min(30, max(1, slot * 0.84))
        for (index, point) in points.enumerated() {
            let x = (CGFloat(index) + 0.5) * slot - barWidth / 2
            let down = scale.height(point.downloadBytes), up = scale.height(point.uploadBytes)
            let round = min(2.5, barWidth / 3)
            canvas.fill(
                Path(
                    roundedRect: CGRect(x: x, y: scale.baseline - down, width: barWidth, height: down),
                    cornerRadii: RectangleCornerRadii(topLeading: min(round, down), topTrailing: min(round, down))
                ),
                with: .color(downloadColor)
            )
            canvas.fill(
                Path(
                    roundedRect: CGRect(x: x, y: scale.baseline + 1, width: barWidth, height: up),
                    cornerRadii: RectangleCornerRadii(bottomLeading: min(round, up), bottomTrailing: min(round, up))
                ),
                with: .color(uploadColor)
            )
        }

        for index in dates.labelled(points.map(\.date), slotWidth: slot) {
            let label = text(dates.axis(points[index].date))
            let half = label.measure(in: CGSize(width: 200, height: 20)).width / 2
            let x = min(max((CGFloat(index) + 0.5) * slot, half), width + Self.scaleWidth - half)
            canvas.draw(label, at: CGPoint(x: x, y: Self.plotHeight + 12), anchor: .center)
        }
    }
}
