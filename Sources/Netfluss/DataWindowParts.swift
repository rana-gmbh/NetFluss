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

// What the statistics window, the Network Slice and the speed test share.

/// One direction as a big number, with smaller ones below it.
struct TrafficFigure: View {
    let isDownload: Bool
    let number: String
    let unit: String
    let color: Color
    /// Each with `%@` where its number goes, which differs between languages.
    var details: [(text: String, number: String)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: isDownload ? "arrow.down" : "arrow.up")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(color)
                LText(isDownload ? "Download" : "Upload")
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(height: 16)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number)
                    .font(.system(size: 27, weight: .medium, design: .monospaced))
                    .tracking(-0.5)
                Text(unit)
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.secondary)
            }
            .frame(height: 34)
            ForEach(details.indices, id: \.self) { index in
                detail(details[index].text, details[index].number)
                    .frame(height: 17)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ text: String, _ number: String) -> some View {
        let parts = text.components(separatedBy: "%@")
        return (
            Text(parts[0])
                + Text(number).font(.system(size: 11.5, design: .monospaced)).foregroundColor(Palette.ink)
                + Text(parts.dropFirst().joined())
        )
        .font(.system(size: 11.5))
        .foregroundColor(Palette.secondary)
    }
}

/// An arrow in the colour of the direction, and a number.
struct TrafficValue: View {
    let isDownload: Bool
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isDownload ? "arrow.down" : "arrow.up")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(color)
                .accessibilityLabel(L10n.text(isDownload ? "Download" : "Upload"))
            Text(text)
                .font(.system(size: 11.5, design: .monospaced))
        }
    }
}

/// Download and upload as parts of one bar. Its length is both together.
struct TrafficBar: View {
    let download: Double
    let upload: Double
    let largest: Double
    let downloadColor: Color
    let uploadColor: Color
    /// What a list is sorted by comes first, so that those parts line up.
    var isUploadFirst = false

    var body: some View {
        GeometryReader { geometry in
            let room = Double(geometry.size.width - 1) / max(largest, 1)
            let parts = [(download, downloadColor), (upload, uploadColor)]
            HStack(spacing: 1) {
                ForEach(isUploadFirst ? [1, 0] : [0, 1], id: \.self) { index in
                    if parts[index].0 > 0 {
                        RoundedRectangle(cornerRadius: 1.5, style: .circular)
                            .fill(parts[index].1)
                            .frame(width: max(1, CGFloat(parts[index].0 * room)))
                    }
                }
            }
        }
        .frame(height: 7)
    }
}

/// A number in a column.
struct NumberCell: View {
    let text: String
    let width: CGFloat
    var isSorted = false
    /// For the line of the rest, and where there is nothing.
    var isFaint = false

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: isSorted ? .semibold : .regular, design: .monospaced))
            .foregroundStyle(isFaint ? Palette.secondary : Palette.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: width, alignment: .trailing)
    }
}

/// The heading of a column. A click sorts by it.
struct SortHeading: View {
    let title: String
    /// Where the title is too short to be read aloud.
    var name: String?
    /// Instead of "Sort by …".
    var help: String?
    /// The arrow in front of it.
    var direction: (isDownload: Bool, color: Color)?
    let isSelected: Bool
    let width: CGFloat
    let height: CGFloat
    /// Over numbers; text starts at the left.
    var alignment = Alignment.trailing
    let action: () -> Void

    var body: some View {
        let sortText = L10n.format("Sort by %@", L10n.text(name ?? title))
        Button(action: action) {
            HStack(spacing: 4) {
                if let direction {
                    Image(systemName: direction.isDownload ? "arrow.down" : "arrow.up")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(direction.color)
                }
                LText(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? Palette.ink : Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: width, height: height, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .help(help.map { L10n.text($0) } ?? sortText)
        .accessibilityLabel(sortText)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// "18 s", then "21 min", then "2 h, 5 min"
enum DurationText {
    static func short(_ seconds: TimeInterval) -> String {
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds < 60 ? [.seconds] : [.hours, .minutes]
        return Duration.seconds(max(0, seconds.rounded(.down))).formatted(
            Duration.UnitsFormatStyle(allowedUnits: units, width: .abbreviated, fractionalPart: .hide(rounded: .down))
                .locale(AppLanguage.selected.regionalLocale)
        )
    }
}

extension GraphicsContext {
    /// A number or a date beside a chart.
    func chartLabel(_ string: String) -> ResolvedText {
        resolve(Text(string).font(.system(size: 10.5, design: .monospaced)).foregroundColor(Palette.secondary))
    }

    /// Download above the baseline, upload below it, rounded at the far ends.
    func fillBars(x: CGFloat, width: CGFloat, baseline: CGFloat, down: CGFloat, up: CGFloat, downloadColor: Color, uploadColor: Color) {
        let round = min(2.5, width / 3)
        fill(
            Path(
                roundedRect: CGRect(x: x, y: baseline - down, width: width, height: down),
                cornerRadii: RectangleCornerRadii(topLeading: min(round, down), topTrailing: min(round, down))
            ),
            with: .color(downloadColor)
        )
        fill(
            Path(
                roundedRect: CGRect(x: x, y: baseline + 1, width: width, height: up),
                cornerRadii: RectangleCornerRadii(bottomLeading: min(round, up), bottomTrailing: min(round, up))
            ),
            with: .color(uploadColor)
        )
    }

    /// A line, and the area between it and the baseline.
    func strokeCurve(_ line: [CGPoint], baseline: CGFloat, color: Color) {
        guard let first = line.first, let last = line.last else { return }
        var path = Path()
        path.addLines(line)
        var area = path
        area.addLine(to: CGPoint(x: last.x, y: baseline))
        area.addLine(to: CGPoint(x: first.x, y: baseline))
        area.closeSubpath()
        fill(area, with: .color(color.opacity(0.16)))
        stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
    }
}

extension View {
    /// A line of a table, with the rule above it.
    func rowFrame(height: CGFloat, width: CGFloat) -> some View {
        frame(width: width, height: height, alignment: .leading)
            .overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }
}
