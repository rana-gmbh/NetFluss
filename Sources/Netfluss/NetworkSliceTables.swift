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

/// What the tables of the Network Slice are drawn with.
struct NetworkSliceLook {
    let useBits: Bool
    let downloadColor: Color
    let uploadColor: Color

    func rate(_ bytesPerSecond: Double) -> String {
        RateFormatter.short(bytesPerSecond, useBits: useBits)
    }

    func spoken(_ traffic: NetworkSliceTraffic) -> String {
        [
            "\(L10n.text("Now")) \(rate(traffic.rateBps))",
            "\(L10n.text("Download")) \(ByteText.string(traffic.rxBytes))",
            "\(L10n.text("Upload")) \(ByteText.string(traffic.txBytes))"
        ].joined(separator: ", ")
    }

    static func count(_ count: Int) -> String {
        count.formatted(.number.locale(AppLanguage.selected.regionalLocale))
    }
}

/// A flag, or a house for the own network, and the name.
struct NetworkSliceHostLabel: View {
    let host: NetworkSliceEntry
    var size: CGFloat = 12.5

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if host.isPrivateHost {
                    Image(systemName: "house").accessibilityHidden(true)
                } else if let flag = host.flagEmoji {
                    Text(flag).font(.system(size: 13)).accessibilityLabel(host.countryCode ?? "")
                } else {
                    Image(systemName: "globe").accessibilityHidden(true)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Palette.secondary)
            .frame(width: 17)
            Text(host.label)
                .font(.system(size: size))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// Hosts, services or apps: name, share, rate and sum. A click on one filters
/// the connections below.
struct NetworkSliceList: View {
    static let headingHeight: CGFloat = 26
    static let rowHeight: CGFloat = 24

    let kind: NetworkSliceKind
    let top: NetworkSliceTop<NetworkSliceEntry>
    let hasSample: Bool
    let width: CGFloat
    let look: NetworkSliceLook
    @Binding var sortsByRate: Bool
    @Binding var selection: NetworkSliceSelection?

    @State private var hovered: String?

    private static let rateWidth: CGFloat = 70
    private static let totalWidth: CGFloat = 62

    private var title: String {
        switch kind {
        case .host: return "Network Hosts"
        case .service: return "Services"
        case .app: return "Apps"
        }
    }

    private var restText: String {
        switch kind {
        case .host: return "%@ more hosts"
        case .service: return "%@ more services"
        case .app: return "%@ more apps"
        }
    }

    private var barWidth: CGFloat {
        let share: CGFloat
        switch kind {
        case .host: share = 0.25
        case .service: share = 0.36
        case .app: share = 0.29
        }
        return ((width - Self.rateWidth - Self.totalWidth) * share).rounded()
    }

    var body: some View {
        let largest = top.rows.map(amount).max() ?? 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                LText(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                SortHeading(
                    title: "Now", help: "Live view — traffic from the last few seconds.", isSelected: sortsByRate,
                    width: Self.rateWidth, height: Self.headingHeight
                ) { sortsByRate = true }
                SortHeading(
                    title: "Total", help: "Accumulated view — total traffic since this window was opened.", isSelected: !sortsByRate,
                    width: Self.totalWidth, height: Self.headingHeight
                ) { sortsByRate = false }
            }
            .frame(height: Self.headingHeight)
            if top.rows.isEmpty {
                LText(hasSample ? "No traffic captured yet." : "Gathering data…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .rowFrame(height: Self.rowHeight, width: width)
            }
            ForEach(top.rows) { row($0, largest: largest) }
            if let rest = top.rest {
                HStack(spacing: 0) {
                    Text(L10n.format(restText, NetworkSliceLook.count(rest.count)))
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    NumberCell(text: look.rate(rest.traffic.rateBps), width: Self.rateWidth, isFaint: true)
                    NumberCell(text: ByteText.short(rest.traffic.totalBytes), width: Self.totalWidth, isFaint: true)
                }
                .foregroundStyle(Palette.secondary)
                .rowFrame(height: Self.rowHeight, width: width)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text(title))
    }

    private func amount(_ entry: NetworkSliceEntry) -> Double {
        sortsByRate ? entry.traffic.rateBps : Double(entry.traffic.totalBytes)
    }

    private func row(_ entry: NetworkSliceEntry, largest: Double) -> some View {
        let traffic = entry.traffic
        let isSelected = selection == NetworkSliceSelection(kind: kind, id: entry.id)
        return Button {
            selection = isSelected ? nil : NetworkSliceSelection(kind: kind, id: entry.id)
        } label: {
            HStack(spacing: 0) {
                Group {
                    if kind == .host {
                        NetworkSliceHostLabel(host: entry)
                    } else {
                        Text(entry.label)
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                TrafficBar(
                    download: sortsByRate ? traffic.rxRateBps : Double(traffic.rxBytes),
                    upload: sortsByRate ? traffic.txRateBps : Double(traffic.txBytes),
                    largest: largest, downloadColor: look.downloadColor, uploadColor: look.uploadColor
                )
                .frame(width: max(0, barWidth - 12))
                .padding(.leading, 8)
                .padding(.trailing, 4)
                NumberCell(text: look.rate(traffic.rateBps), width: Self.rateWidth, isSorted: sortsByRate && traffic.rateBps > 0, isFaint: traffic.rateBps == 0)
                NumberCell(text: ByteText.short(traffic.totalBytes), width: Self.totalWidth, isSorted: !sortsByRate)
            }
            .rowFrame(height: Self.rowHeight, width: width)
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isSelected ? Palette.selection : (hovered == entry.id ? Palette.bar : .clear))
                    .padding(.horizontal, -6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .onHover { isInside in
            if isInside { hovered = entry.id } else if hovered == entry.id { hovered = nil }
        }
        .help(entry.detail.map { "\(entry.label)\n\($0)" } ?? entry.label)
        .accessibilityLabel(entry.label)
        .accessibilityValue(look.spoken(traffic))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Every connection, or those of one host, service or app.
struct NetworkSliceConnections: View {
    static let titleHeight: CGFloat = 28
    static let headingHeight: CGFloat = 24
    static let rowHeight: CGFloat = 24

    let top: NetworkSliceTop<NetworkSliceConnectionRow>
    let hasSample: Bool
    let width: CGFloat
    let look: NetworkSliceLook
    /// How the manager names a host, and whether it knows its country.
    let host: (String) -> NetworkSliceEntry
    let selected: NetworkSliceEntry?
    @Binding var selection: NetworkSliceSelection?
    @Binding var sort: NetworkSliceSort
    @Binding var showsAll: Bool

    private enum Column: CaseIterable {
        case app, host, service, transport, localPort, remotePort, now, download, upload, total

        var share: CGFloat {
            switch self {
            case .app: return 0.14
            case .host: return 0.205
            case .transport: return 0.07
            case .localPort, .upload: return 0.08
            case .service, .remotePort, .now, .download, .total: return 0.085
            }
        }
    }

    private func width(_ column: Column) -> CGFloat {
        guard column == .total else { return (width * column.share).rounded(.down) }
        // What rounding left over, so that the numbers end at the margin.
        return Column.allCases.dropLast().reduce(width) { $0 - width($1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            title.frame(width: width, height: Self.titleHeight)
            heading.frame(width: width, height: Self.headingHeight)
            if top.rows.isEmpty {
                LText(hasSample ? "No traffic captured yet." : "Gathering data…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.secondary)
                    .rowFrame(height: Self.rowHeight, width: width)
            }
            if showsAll {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(top.rows) { row($0) }
                    }
                    .padding(.leading, NetworkSliceLayout.margin.leading)
                }
                // Over the margins, so that a scroll bar has room beside the table.
                .padding(.leading, -NetworkSliceLayout.margin.leading)
                .padding(.trailing, -NetworkSliceLayout.margin.trailing)
            } else {
                ForEach(top.rows) { row($0) }
                if let rest = top.rest { restRow(rest) }
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Connections"))
    }

    // MARK: - Title

    private var title: some View {
        HStack(spacing: 10) {
            LText("Connections")
                .font(.system(size: 13, weight: .semibold))
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            if let selection, let selected {
                chip(selection, selected)
            } else if !showsAll, !top.rows.isEmpty {
                LText("Click a host, service or app to see only its connections")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 12)
            if !top.rows.isEmpty {
                HStack(spacing: 14) {
                    Text(countText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.secondary)
                    TrafficValue(isDownload: true, text: ByteText.short(top.traffic.rxBytes), color: look.downloadColor)
                    TrafficValue(isDownload: false, text: ByteText.short(top.traffic.txBytes), color: look.uploadColor)
                }
                .fixedSize()
            }
            if showsAll {
                Button { showsAll = false } label: { LText("Show lists") }
                    .buttonStyle(SettingsButtonStyle())
            }
        }
    }

    private var countText: String {
        let isOne = top.count == 1
        let key: String
        switch selection?.kind {
        case nil: key = isOne ? "1 connection" : "%@ connections"
        case .host: key = isOne ? "1 connection of this host" : "%@ connections of this host"
        case .service: key = isOne ? "1 connection of this service" : "%@ connections of this service"
        case .app: key = isOne ? "1 connection of this app" : "%@ connections of this app"
        }
        return isOne ? L10n.text(key) : L10n.format(key, NetworkSliceLook.count(top.count))
    }

    private func chip(_ selection: NetworkSliceSelection, _ entry: NetworkSliceEntry) -> some View {
        HStack(spacing: 8) {
            if selection.kind == .host {
                NetworkSliceHostLabel(host: entry, size: 12)
                if let address = entry.detail {
                    Text(address)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            } else {
                Text(entry.label)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Button { self.selection = nil } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 22, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .iconButton("Show all connections")
        }
        .padding(.leading, 9)
        .padding(.trailing, 2)
        .frame(height: 24)
        .background(Palette.selection, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .layoutPriority(-1)
    }

    // MARK: - Lines

    private var heading: some View {
        HStack(spacing: 0) {
            name("App", .app)
            name("Host", .host)
            name("Service", .service)
            name("Protocol", .transport)
            name("Local Port", .localPort, alignment: .trailing)
            name("Remote Port", .remotePort, alignment: .trailing)
            sortHeading(.now, "Now", .now)
            sortHeading(.download, "Down", .download, name: "Download", direction: (true, look.downloadColor))
            sortHeading(.upload, "Up", .upload, name: "Upload", direction: (false, look.uploadColor))
            sortHeading(.total, "Total", .total)
        }
    }

    private func name(_ title: String, _ column: Column, alignment: Alignment = .leading) -> some View {
        LText(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: width(column), alignment: alignment)
    }

    private func sortHeading(
        _ sort: NetworkSliceSort,
        _ title: String,
        _ column: Column,
        name: String? = nil,
        direction: (isDownload: Bool, color: Color)? = nil
    ) -> some View {
        SortHeading(
            title: title, name: name, direction: direction, isSelected: sort == self.sort,
            width: width(column), height: Self.headingHeight
        ) { self.sort = sort }
    }

    private func row(_ row: NetworkSliceConnectionRow) -> some View {
        let isConnected = row.host != "*"
        return HStack(spacing: 0) {
            text(row.processName, .app)
            Group {
                if isConnected {
                    NetworkSliceHostLabel(host: host(row.host))
                } else {
                    Text("–").foregroundStyle(Palette.secondary).padding(.leading, 23)
                }
            }
            .padding(.trailing, 10)
            .frame(width: width(.host), alignment: .leading)
            text(row.serviceKey.map(NetworkSliceSampler.serviceDisplayName) ?? "–", .service)
            text(row.protocolName, .transport).foregroundStyle(Palette.secondary)
            port(row.localPort, .localPort)
            port(row.remotePort, .remotePort)
            NumberCell(text: look.rate(row.traffic.rateBps), width: width(.now), isSorted: sort == .now && row.traffic.rateBps > 0, isFaint: row.traffic.rateBps == 0)
            NumberCell(text: ByteText.short(row.traffic.rxBytes), width: width(.download), isSorted: sort == .download)
            NumberCell(text: ByteText.short(row.traffic.txBytes), width: width(.upload), isSorted: sort == .upload)
            NumberCell(text: ByteText.short(row.traffic.totalBytes), width: width(.total), isSorted: sort == .total)
        }
        .rowFrame(height: Self.rowHeight, width: width)
        .contentShape(Rectangle())
        .help("\(row.localAddress):\(row.localPort.map(String.init) ?? "–") → \(row.host):\(row.remotePort.map(String.init) ?? "–")")
        .accessibilityElement(children: .combine)
    }

    private func text(_ text: String, _ column: Column) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.trailing, 10)
            .frame(width: width(column), alignment: .leading)
    }

    private func port(_ port: Int?, _ column: Column) -> some View {
        NumberCell(text: port.map(String.init) ?? "–", width: width(column), isFaint: port == nil)
    }

    private func restRow(_ rest: NetworkSliceTop<NetworkSliceConnectionRow>.Rest) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(L10n.format("%@ more", NetworkSliceLook.count(rest.count)))
                Button { showsAll = true } label: {
                    LText("Show all")
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.accent)
                        .frame(height: Self.rowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BareButtonStyle())
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
            .frame(width: Column.allCases.prefix(6).reduce(0) { $0 + width($1) }, alignment: .leading)
            NumberCell(text: look.rate(rest.traffic.rateBps), width: width(.now), isFaint: true)
            NumberCell(text: ByteText.short(rest.traffic.rxBytes), width: width(.download), isFaint: true)
            NumberCell(text: ByteText.short(rest.traffic.txBytes), width: width(.upload), isFaint: true)
            NumberCell(text: ByteText.short(rest.traffic.totalBytes), width: width(.total), isFaint: true)
        }
        .foregroundStyle(Palette.secondary)
        .rowFrame(height: Self.rowHeight, width: width)
    }
}
