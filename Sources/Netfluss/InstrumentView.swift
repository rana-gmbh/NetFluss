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

/// The default main window: rates and a one-minute graph on top, the route
/// across, and every other section in columns below.
struct InstrumentView: View {
    let availableWidth: CGFloat
    let screenVisibleFrame: CGRect
    let isPinned: Bool
    let actions: MainWindowActions

    @EnvironmentObject private var monitor: NetworkMonitor
    @StateObject private var settings = SettingsChanges()
    @AppStorage("connectionStatusMode") private var connectionStatusMode = "flow"

    var body: some View {
        let layout = InstrumentLayout.current(availableWidth: availableWidth)
        let showsTotals = PopoverSection.totals.isEnabled()
        let ratesHeight: CGFloat = showsTotals ? 148 : 44
        let route = PopoverSection.connection.isEnabled()
            ? RouteStrip(route: Route(monitor: monitor, asList: connectionStatusMode == "list"), width: layout.width)
            : nil

        MainWindowScaffold(
            style: .instrument,
            width: layout.width,
            headerHeight: ratesHeight + (route?.height ?? 0),
            footerHeight: 41,
            screenVisibleFrame: screenVisibleFrame,
            isPinned: isPinned,
            sections: layout.columns.isEmpty ? nil : columns(layout)
        ) {
            VStack(spacing: 0) {
                Group {
                    if showsTotals { InstrumentRates() } else { Color.clear }
                }
                .frame(height: ratesHeight)
                .overlay(alignment: .topTrailing) {
                    WindowButtons(isPinned: isPinned, actions: actions)
                        .padding(showsTotals ? 10 : 8)
                }
                if let route { route.frame(height: route.height) }
            }
        } footer: {
            InstrumentFooter(actions: actions)
        }
        .background(Palette.background.ignoresSafeArea())
        .environment(\.mainWindowLook, .instrument)
    }

    private func columns(_ layout: InstrumentLayout) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(layout.columns.enumerated()), id: \.offset) { index, sections in
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(sections) { section in
                        InstrumentSection(section: section)
                    }
                }
                .padding(.leading, 16)
                // 17 pt: the width of a scroll bar that is always visible.
                .padding(.trailing, index == layout.columns.count - 1 ? 17 : 16)
                .padding(.vertical, 14)
                .frame(width: layout.width(ofColumn: index), alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .leading) {
                    if index > 0 { Palette.line.frame(width: 1) }
                }
            }
        }
    }
}

// MARK: - Rates

private struct InstrumentRates: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false

    var body: some View {
        let totals = AdapterTotalsFilter.displayedTotals(
            from: monitor.adapters,
            graceDeadlines: monitor.adapterGraceDeadlines
        )
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                rate(totals.rxRateBps, isDownload: true)
                rate(totals.txRateBps, isDownload: false)
            }
            .padding(.leading, 18)
            .frame(width: 176, alignment: .leading)
            RateGraph(useBits: useBits, grid: [1, 43, 106])
        }
        .padding(.top, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func rate(_ value: Double, isDownload: Bool) -> some View {
        BigRate(
            isDownload: isDownload,
            rate: value,
            font: .system(size: 26, weight: .medium, design: .monospaced),
            tracking: -1
        )
    }
}

// MARK: - Route

/// The route across the window. In list mode the same addresses without the line
/// and the VPN step.
private struct RouteStrip: View {
    let route: Route
    let width: CGFloat

    /// Label and address on two lines, when a stop is too narrow for one.
    private var isStacked: Bool { (width - 36) / CGFloat(route.count) < 185 }

    var height: CGFloat { (isStacked ? 73 : 58) - (route.asList ? 15 : 0) }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            RouteStops(route: route) { stop in
                CopyStopButton(stop: stop) { node(stop, copied: $0) }
            }
        }
        .background(alignment: .topLeading) {
            if !route.asList {
                Palette.route
                    .frame(height: 2)
                    .padding(.top, 5)
                    .padding(.leading, 6)
                    .padding(.trailing, -18)
            }
        }
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .clipped()
    }

    private func node(_ stop: RouteStop, copied: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if !route.asList { dot(copied: copied) }
            let layout = isStacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
                : AnyLayout(HStackLayout(spacing: 7))
            layout {
                HStack(spacing: 6) {
                    Text(stop.label)
                        .font(.system(size: 12, weight: .semibold))
                    if let flag = stop.flag { Text(flag).font(.system(size: 12)) }
                    if copied, route.asList { CopiedMark() }
                }
                .layoutPriority(1)
                Text(stop.detail)
                    .numberFont()
                    .foregroundStyle(Palette.secondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
        }
        .padding(.trailing, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dot(copied: Bool) -> some View {
        ZStack {
            Circle().fill(Palette.background).frame(width: 16, height: 16)
            if copied {
                CopiedMark()
            } else {
                Circle().strokeBorder(Palette.accent, lineWidth: 2).frame(width: 8, height: 8)
            }
        }
        .frame(width: 8, height: 8)
        .padding(.top, 2)
        .frame(height: 12, alignment: .top)
    }
}

// MARK: - Footer

private struct InstrumentFooter: View {
    let actions: MainWindowActions

    var body: some View {
        // Longer translations and the narrow window need a tighter fit.
        ViewThatFits(in: .horizontal) {
            row(padding: 10, showsLabels: true)
            row(padding: 5, showsLabels: true)
            row(padding: 10, showsLabels: false)
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background(Palette.bar)
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }

    private func row(padding: CGFloat, showsLabels: Bool) -> some View {
        let items = FooterItem.all(actions)
        return HStack(spacing: 4) {
            ForEach(items.dropLast()) { FooterButton(item: $0, padding: padding, showsLabel: showsLabels) }
            Spacer(minLength: 0)
            if let last = items.last { FooterButton(item: last, padding: padding, showsLabel: showsLabels) }
        }
    }

    private struct FooterButton: View {
        let item: FooterItem
        let padding: CGFloat
        let showsLabel: Bool
        @State private var isHovering = false

        var body: some View {
            Button(action: item.action) {
                HStack(spacing: 7) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                    if showsLabel {
                        LText(item.name)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, padding)
                .frame(height: 28)
                .background(isHovering ? Palette.track : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .onHover { isHovering = $0 }
            .iconButton(item.name)
        }
    }
}
