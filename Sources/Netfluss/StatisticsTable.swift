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

/// Name, share, download, upload and total. Adapters, apps and proxy nodes all
/// use it, so that their numbers read the same way.
struct StatisticsTable: View {
    static let headingHeight: CGFloat = 26
    static let rowHeight: CGFloat = 25

    let title: String
    let list: StatisticsList
    /// How many lines there is room for, the one for the rest included.
    let lines: Int
    let width: CGFloat
    /// The part of the room beside the numbers that the bars get.
    let barShare: CGFloat
    let downloadColor: Color
    let uploadColor: Color
    let emptyText: String
    var name: (StatisticsRow) -> String = { $0.name }
    /// An explanation behind an info sign.
    var note: (StatisticsRow) -> String? = { _ in nil }

    @State private var sort = StatisticsSort.total

    private static let numberWidth: CGFloat = 70

    static func height(rows: Int) -> CGFloat {
        headingHeight + CGFloat(max(rows, 1)) * rowHeight
    }

    static func rows(in height: CGFloat) -> Int {
        Int((height - headingHeight) / rowHeight)
    }

    static func spoken(_ amounts: StatisticsTrafficAmounts) -> String {
        [
            "\(L10n.text("Download")) \(ByteText.string(amounts.downloadBytes))",
            "\(L10n.text("Upload")) \(ByteText.string(amounts.uploadBytes))"
        ].joined(separator: ", ")
    }

    var body: some View {
        let (rows, rest) = list.top(lines: lines, by: sort)
        let largest = max(rows.map(\.amounts.totalBytes).max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 0) {
            heading.frame(height: Self.headingHeight)
            if rows.isEmpty {
                LText(emptyText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .rowFrame(height: Self.rowHeight, width: width)
            }
            ForEach(rows) { row in
                line(name(row), row.amounts, isRest: false, note: note(row)) {
                    bar(row.amounts, largest: largest)
                }
            }
            if let rest {
                line(L10n.format("%@ more", rest.count.formatted(.number.locale(AppLanguage.selected.regionalLocale))), rest.amounts, isRest: true, note: nil) { Color.clear }
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text(title))
    }

    private var barWidth: CGFloat {
        ((width - 3 * Self.numberWidth) * barShare).rounded()
    }

    private var heading: some View {
        HStack(spacing: 0) {
            LText(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            sortButton(.download, title: "Down", name: "Download", symbol: "arrow.down", color: downloadColor)
            sortButton(.upload, title: "Up", name: "Upload", symbol: "arrow.up", color: uploadColor)
            sortButton(.total, title: "Total", name: "Total")
        }
    }

    private func sortButton(
        _ sort: StatisticsSort,
        title: String,
        name: String,
        symbol: String? = nil,
        color: Color = .clear
    ) -> some View {
        let isSelected = sort == self.sort
        return Button { self.sort = sort } label: {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(color)
                }
                LText(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? Palette.ink : Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: Self.numberWidth, height: Self.headingHeight, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .help(L10n.format("Sort by %@", L10n.text(name)))
        .accessibilityLabel(L10n.format("Sort by %@", L10n.text(name)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func line(
        _ name: String,
        _ amounts: StatisticsTrafficAmounts,
        isRest: Bool,
        note: String?,
        @ViewBuilder bar: () -> some View
    ) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                Text(name)
                    .font(.system(size: isRest ? 11.5 : 12.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                if let note {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                        .help(note)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            bar()
                .frame(width: max(0, barWidth - 12), height: 7)
                .padding(.leading, 8)
                .padding(.trailing, 4)
            number(amounts.downloadBytes)
            number(amounts.uploadBytes)
            number(amounts.totalBytes, weight: isRest ? .regular : .semibold)
        }
        .foregroundStyle(isRest ? Palette.secondary : Palette.ink)
        .rowFrame(height: Self.rowHeight, width: width)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(Self.spoken(amounts)), \(L10n.text("Total")) \(ByteText.string(amounts.totalBytes))")
        .accessibilityHint(note ?? "")
    }

    private func number(_ bytes: UInt64, weight: Font.Weight = .regular) -> some View {
        Text(ByteText.short(bytes))
            .font(.system(size: 11.5, weight: weight, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: Self.numberWidth, alignment: .trailing)
    }

    /// Its length is the total. What the list is sorted by comes first, so that
    /// those parts line up.
    private func bar(_ amounts: StatisticsTrafficAmounts, largest: UInt64) -> some View {
        GeometryReader { geometry in
            let room = Double(geometry.size.width - 1) / Double(largest)
            let parts = [(amounts.downloadBytes, downloadColor), (amounts.uploadBytes, uploadColor)]
            HStack(spacing: 1) {
                ForEach(sort == .upload ? [1, 0] : [0, 1], id: \.self) { index in
                    if parts[index].0 > 0 {
                        RoundedRectangle(cornerRadius: 1.5, style: .circular)
                            .fill(parts[index].1)
                            .frame(width: max(1, CGFloat(Double(parts[index].0) * room)))
                    }
                }
            }
        }
    }
}

private extension View {
    func rowFrame(height: CGFloat, width: CGFloat) -> some View {
        frame(width: width, height: height, alignment: .leading)
            .overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }
}
