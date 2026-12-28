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

/// How many lines the lists and the connections get, and how high the window is
/// with them.
///
/// Everything fits without scrolling: the lists get shorter on a low screen, and
/// longer on a high one or when the user makes the window higher.
struct NetworkSliceLayout: Equatable {
    static let minWidth: CGFloat = 920
    static let minHeight: CGFloat = 600
    static let headerHeight = PreferencesHeader.height
    static let margin = EdgeInsets(top: 16, leading: 20, bottom: 18, trailing: 20)
    static let columnSpacing: CGFloat = 30
    /// Between the parts, with the line in it.
    static let gap: CGFloat = 25

    /// Everything that isn't a line of a list.
    static let chrome = frame + NetworkSliceChart.height + gap + NetworkSliceList.headingHeight
    /// The same while all connections show instead of the lists.
    static let chromeOfAll = frame + NetworkSliceChart.compactHeight
    private static let frame = headerHeight + margin.top + gap
        + NetworkSliceConnections.titleHeight + NetworkSliceConnections.headingHeight + margin.bottom

    /// With the line that sums up the rest.
    private static let usual = (lists: 9, connections: 10)
    private static let most = (lists: 13, connections: 14)
    private static let fewest = 4
    /// From this height on a screen has room for more than the usual lines.
    private static let tallScreen: CGFloat = 1060

    let lists: Int
    let connections: Int
    /// What the window needs to show it all.
    let height: CGFloat

    /// `height`: of the window, or the most the screen has room for.
    /// `entryCount`: of the longest list.
    init(height: CGFloat, isHeightChosen: Bool, showsAll: Bool, entryCount: Int, connectionCount: Int) {
        let row = NetworkSliceConnections.rowHeight
        let limit = isHeightChosen ? (lists: Int.max, connections: Int.max) : (height >= Self.tallScreen ? Self.most : Self.usual)
        let wanted = (lists: min(max(entryCount, 1), limit.lists), connections: min(max(connectionCount, 1), limit.connections))
        let room = Int((height - Self.chrome) / row)
        if wanted.lists + wanted.connections <= room {
            (lists, connections) = wanted
        } else {
            lists = min(wanted.lists, max(Self.fewest, room * 45 / 100, room - wanted.connections))
            connections = min(wanted.connections, max(Self.fewest, room - lists))
        }
        self.height = showsAll
            ? Self.chromeOfAll + CGFloat(max(connectionCount, 1)) * row
            : Self.chrome + CGFloat(lists + connections) * row
    }
}

struct NetworkSliceView: View {
    @EnvironmentObject private var manager: NetworkSliceManager
    @ObservedObject var height: WindowHeight
    /// Redraws in the new colours when they are changed in the settings.
    @StateObject private var settings = SettingsChanges()
    @AppStorage("useBits") private var useBits = false
    @AppStorage("networkSliceHostsLive") private var sortsHostsByRate = false
    @AppStorage("networkSliceServicesLive") private var sortsServicesByRate = false
    @AppStorage("networkSliceAppsLive") private var sortsAppsByRate = false

    @State private var selection: NetworkSliceSelection?
    @State private var showsAll: Bool
    @State private var sort = NetworkSliceSort.total

    init(height: WindowHeight, selection: NetworkSliceSelection? = nil, showsAll: Bool = false) {
        self.height = height
        _selection = State(initialValue: selection)
        _showsAll = State(initialValue: showsAll)
    }

    private var look: NetworkSliceLook {
        NetworkSliceLook(useBits: useBits, downloadColor: legibleDownloadColor(), uploadColor: legibleUploadColor())
    }

    private func layout(height: CGFloat, isHeightChosen: Bool) -> NetworkSliceLayout {
        NetworkSliceLayout(
            height: height, isHeightChosen: isHeightChosen, showsAll: showsAll,
            entryCount: [NetworkSliceKind.host, .service, .app].map(manager.count).max() ?? 0,
            connectionCount: manager.connectionCount
        )
    }

    var body: some View {
        let needed = layout(height: height.limit, isHeightChosen: false).height
        VStack(spacing: 0) {
            NetworkSliceHeader()
                .zIndex(1)
            GeometryReader { window in
                page(
                    layout(
                        height: height.isChosen ? window.size.height + NetworkSliceLayout.headerHeight : height.limit,
                        isHeightChosen: height.isChosen
                    ),
                    width: window.size.width - NetworkSliceLayout.margin.leading - NetworkSliceLayout.margin.trailing
                )
            }
        }
        .frame(minWidth: NetworkSliceLayout.minWidth)
        .background(Palette.background)
        .ignoresSafeArea(edges: .top)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .environment(\.locale, AppLanguage.selected.regionalLocale)
        .onAppear { height.fit(needed) }
        .onChange(of: needed) { height.fit($0) }
    }

    private func page(_ layout: NetworkSliceLayout, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            rule
            if !showsAll {
                lists(lines: layout.lists, width: width - 2 * NetworkSliceLayout.columnSpacing)
                    .frame(height: NetworkSliceList.headingHeight + CGFloat(layout.lists) * NetworkSliceList.rowHeight, alignment: .top)
                rule
            }
            NetworkSliceConnections(
                top: manager.connections(of: selection, lines: showsAll ? .max : layout.connections, by: sort),
                hasSample: manager.hasSample, width: width, look: look,
                host: { manager.entry(.host, $0) },
                selected: selection.map { manager.entry($0.kind, $0.id) },
                selection: $selection, sort: $sort, showsAll: $showsAll
            )
        }
        .padding(.top, NetworkSliceLayout.margin.top)
        .padding(.horizontal, NetworkSliceLayout.margin.leading)
        .padding(.bottom, showsAll ? 0 : NetworkSliceLayout.margin.bottom)
    }

    private var rule: some View {
        Palette.line.frame(height: 1).padding(.vertical, (NetworkSliceLayout.gap - 1) / 2)
    }

    // MARK: - Rates

    private var top: some View {
        let look = look
        let figures = [
            figure(isDownload: true, rate: manager.currentTotals.rxRateBps, bytes: manager.session.rxBytes, peak: manager.downloadPeak, color: look.downloadColor),
            figure(isDownload: false, rate: manager.currentTotals.txRateBps, bytes: manager.session.txBytes, peak: manager.uploadPeak, color: look.uploadColor)
        ]
        return HStack(alignment: .top, spacing: 24) {
            if showsAll {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(0..<2, id: \.self) { figures[$0].frame(maxWidth: .infinity, alignment: .leading) }
                }
                .frame(width: 290)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    figures[0]
                    Spacer(minLength: 0)
                    figures[1]
                }
                .frame(width: 208, alignment: .leading)
            }
            NetworkSliceChart(
                points: manager.ratePoints, pausedAt: manager.pausedAt, useBits: useBits,
                downloadColor: look.downloadColor, uploadColor: look.uploadColor, isCompact: showsAll
            )
        }
        .frame(height: showsAll ? NetworkSliceChart.compactHeight : NetworkSliceChart.height, alignment: .top)
    }

    private func figure(isDownload: Bool, rate: Double, bytes: UInt64, peak: NetworkSlicePeak?, color: Color) -> TrafficFigure {
        let (number, unit) = RateFormatter.shortParts(rate, useBits: useBits, isPadded: true)
        var details: [(text: String, number: String)] = []
        if !showsAll {
            details.append((L10n.text("Since opening %@"), ByteText.short(bytes)))
            if let peak {
                let time = peak.time.formatted(.dateTime.hour().minute().second().locale(AppLanguage.selected.regionalLocale))
                details.append((L10n.text("Peak") + " %@ " + L10n.format("at %@", time), RateFormatter.short(peak.rateBps, useBits: useBits)))
            }
        }
        return TrafficFigure(isDownload: isDownload, number: number, unit: unit, color: color, details: details)
    }

    // MARK: - Lists

    private func lists(lines: Int, width: CGFloat) -> some View {
        let hosts = (width * 0.412).rounded(), services = (width * 0.276).rounded()
        return HStack(alignment: .top, spacing: NetworkSliceLayout.columnSpacing) {
            list(.host, lines: lines, width: hosts, sortsByRate: $sortsHostsByRate)
            list(.service, lines: lines, width: services, sortsByRate: $sortsServicesByRate)
            list(.app, lines: lines, width: width - hosts - services, sortsByRate: $sortsAppsByRate)
        }
    }

    private func list(_ kind: NetworkSliceKind, lines: Int, width: CGFloat, sortsByRate: Binding<Bool>) -> some View {
        NetworkSliceList(
            kind: kind, top: manager.top(kind, lines: lines, by: sortsByRate.wrappedValue ? .now : .total),
            hasSample: manager.hasSample, width: width, look: look, sortsByRate: sortsByRate, selection: $selection
        )
    }
}

// MARK: - Header

/// Sits in the title bar, to the right of the window buttons.
private struct NetworkSliceHeader: View {
    @EnvironmentObject private var manager: NetworkSliceManager

    var body: some View {
        HStack(spacing: 12) {
            LText("Network Slice")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            HStack(spacing: 7) {
                if manager.isPaused {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Palette.amber)
                        .accessibilityHidden(true)
                } else {
                    Circle().fill(Palette.accent).frame(width: 7, height: 7)
                }
                Text(state).monospacedDigit()
            }
            .font(.system(size: 12))
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            Button {
                manager.setPaused(!manager.isPaused)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: manager.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 9))
                        .accessibilityHidden(true)
                    LText(manager.isPaused ? "Resume" : "Pause")
                }
                .frame(minWidth: 60)
            }
            .buttonStyle(SettingsButtonStyle())
        }
        .padding(.leading, PreferencesHeader.windowButtonsWidth)
        .padding(.trailing, 14)
        .frame(height: NetworkSliceLayout.headerHeight)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
    }

    private var state: String {
        let locale = AppLanguage.selected.regionalLocale
        if let pausedAt = manager.pausedAt {
            return L10n.format("Paused at %@", pausedAt.formatted(.dateTime.hour().minute().second().locale(locale)))
        }
        return L10n.format(
            "Measuring since %1$@ (%2$@)",
            manager.startedAt.formatted(.dateTime.hour().minute().locale(locale)),
            DurationText.short(Date().timeIntervalSince(manager.startedAt))
        )
    }
}
