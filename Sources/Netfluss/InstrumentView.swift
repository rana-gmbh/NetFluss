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

import AppKit
import SwiftUI

/// The default main window: rates and a one-minute graph on top, the route
/// across, and every other section in columns below.
struct InstrumentView: View {
    let availableWidth: CGFloat
    let screenVisibleFrame: CGRect
    let isPinned: Bool
    let actions: MainWindowActions

    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("connectionStatusMode") private var connectionStatusMode = "flow"

    /// The content is rebuilt on every open. Starting from the last height
    /// spares the popover opening at full screen height and collapsing to fit.
    private static var lastContentHeight: CGFloat = 0
    @State private var contentHeight = Self.lastContentHeight
    /// Height during a resize drag, saved once at its end. nil = no drag.
    @State private var liveDragHeight: CGFloat?
    /// Bumped on every settings change: the layout reads UserDefaults directly.
    @State private var settingsRevision = 0

    private static let headerHeight: CGFloat = 148
    private static let footerHeight: CGFloat = 41
    /// Popover arrow, title bar and some air, so the window stays on screen.
    private static let screenReserve: CGFloat = 60

    var body: some View {
        let _ = settingsRevision
        let layout = InstrumentLayout.current(availableWidth: availableWidth)
        let showsTotals = PopoverSection.totals.isEnabled()
        let showsConnection = PopoverSection.connection.isEnabled()
        let route = RouteStrip.Model(monitor: monitor, asList: connectionStatusMode == "list", width: layout.width)
        let chrome = (showsTotals ? Self.headerHeight : InstrumentToolbar.height)
            + (showsConnection ? route.height : 0)
            + Self.footerHeight
        let limit = heightLimit
        let columnsHeight = max(0, min(contentHeight > 0 ? contentHeight : limit, limit - chrome))

        VStack(spacing: 0) {
            if showsTotals {
                InstrumentHeader(isPinned: isPinned, actions: actions)
                    .frame(height: Self.headerHeight)
            } else {
                InstrumentToolbar(isPinned: isPinned, actions: actions)
            }
            if showsConnection {
                RouteStrip(model: route)
                    .frame(height: route.height)
            }
            if !layout.columns.isEmpty {
                columns(layout)
                    .frame(height: columnsHeight)
            }
            footer(currentHeight: chrome + columnsHeight)
                .frame(height: Self.footerHeight)
        }
        .frame(width: layout.width)
        .background(Palette.background.ignoresSafeArea())
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .environment(\.appTheme, .instrument)
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            settingsRevision &+= 1
        }
    }

    private var heightLimit: CGFloat {
        let screenMax = max(screenVisibleFrame.height - Self.screenReserve, 260)
        let saved = CGFloat(UserDefaults.standard.double(forKey: MainWindowStyle.instrument.popoverHeightKey))
        let wanted: CGFloat = liveDragHeight ?? saved
        return wanted > 0 ? min(wanted, screenMax) : screenMax
    }

    private func columns(_ layout: InstrumentLayout) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(layout.columns.enumerated()), id: \.offset) { index, sections in
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(sections) { section in
                            InstrumentSection(section: section, actions: actions)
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
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                }
            )
            // A scroll bar that takes up room covers the last column's margin
            // instead of pushing the columns to the left.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .onPreferenceChange(ContentHeightKey.self) { height in
            contentHeight = height
            Self.lastContentHeight = height
        }
    }

    private func footer(currentHeight: CGFloat) -> some View {
        InstrumentFooter(actions: actions)
            .overlay(alignment: .bottom) {
                if !isPinned {
                    PopoverResizeHandle(
                        liveHeight: $liveDragHeight,
                        heightKey: MainWindowStyle.instrument.popoverHeightKey,
                        currentHeight: currentHeight,
                        showsDivider: false
                    )
                    .frame(width: 90)
                }
            }
    }
}

// MARK: - Header

private struct InstrumentHeader: View {
    let isPinned: Bool
    let actions: MainWindowActions

    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        let totals = AdapterTotalsFilter.displayedTotals(
            from: monitor.adapters,
            graceDeadlines: monitor.adapterGraceDeadlines
        )
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                InstrumentRate(icon: "arrow.down", label: "Download", rate: totals.rxRateBps, color: downloadAccentColor(for: theme), useBits: useBits)
                InstrumentRate(icon: "arrow.up", label: "Upload", rate: totals.txRateBps, color: uploadAccentColor(for: theme), useBits: useBits)
            }
            .padding(.top, 14)
            .padding(.leading, 18)
            .frame(width: 176, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .top)

            RateGraph(useBits: useBits)
                .frame(height: 126)
                .padding(.top, 14)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .topTrailing) {
            WindowButtons(isPinned: isPinned, actions: actions)
                .padding(10)
        }
    }
}

/// Stands in for the header when the user switched the total rates off.
private struct InstrumentToolbar: View {
    static let height: CGFloat = 44
    let isPinned: Bool
    let actions: MainWindowActions

    var body: some View {
        HStack {
            Spacer()
            WindowButtons(isPinned: isPinned, actions: actions)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
    }
}

private struct WindowButtons: View {
    let isPinned: Bool
    let actions: MainWindowActions

    var body: some View {
        HStack(spacing: 2) {
            button("ellipsis", name: "NetFluss menu", tint: Palette.ink, action: actions.showMenu)
            button(
                isPinned ? "pin.fill" : "pin",
                name: isPinned ? "Unpin window" : "Pin as window",
                tint: isPinned ? Palette.accent : Palette.ink,
                action: actions.togglePin
            )
        }
    }

    private func button(_ symbol: String, name: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(Palette.iconButton, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .iconButton(name)
    }
}

/// A total rate as a large number with a small unit.
private struct InstrumentRate: View {
    let icon: String
    let label: String
    let rate: Double
    let color: Color
    let useBits: Bool

    var body: some View {
        let text = RateFormatter.formatRate(rate, useBits: useBits)
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(color)
                LText(label)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
            }
            .frame(height: 16)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(parts.first ?? text)
                    .font(.system(size: 26, weight: .medium, design: .monospaced))
                    .tracking(-1)
                    .foregroundStyle(color)
                Text(parts.count > 1 ? parts[1] : "")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
            }
            .lineLimit(1)
            .frame(height: 32)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(label))
        .accessibilityValue(text)
    }
}

// MARK: - Graph

/// The last minute, download above the baseline and upload below it.
///
/// Each half has its own scale, because upload is usually so much smaller that a
/// shared one would leave it flat. The numbers are in the tooltip.
struct RateGraph: View {
    let useBits: Bool

    @ObservedObject private var history = RateHistory.shared
    @Environment(\.appTheme) private var theme

    private static let baseline: CGFloat = 86
    private static let downloadHeight: CGFloat = 80
    private static let uploadHeight: CGFloat = 36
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
                    height: -Self.downloadHeight, color: download, now: now, in: canvas, size: size
                )
                draw(
                    samples.map { ($0.date, $0.txRateBps) }, scale: max(peak.txRateBps, Self.smallestScale),
                    height: Self.uploadHeight, color: upload, now: now, in: canvas, size: size
                )
                var line = Path()
                line.move(to: CGPoint(x: 0, y: Self.baseline))
                line.addLine(to: CGPoint(x: size.width, y: Self.baseline))
                canvas.stroke(line, with: .color(Palette.graphLine), lineWidth: 1)
            }
        }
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
        for y in [CGFloat(1), 43, 106] {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: size.width, y: y))
            canvas.stroke(line, with: .color(Palette.graphLine), style: StrokeStyle(lineWidth: 1, dash: [1, 5]))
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
                y: Self.baseline + height * CGFloat(min(1, value.rate / scale))
            )
        }
        // Rates that don't change aren't published, so the last one still holds.
        points.append(CGPoint(x: size.width, y: Self.baseline + height * CGFloat(min(1, last.rate / scale))))

        let line = Self.smoothPath(through: points)
        var area = line
        area.addLine(to: CGPoint(x: size.width, y: Self.baseline))
        area.addLine(to: CGPoint(x: points[0].x, y: Self.baseline))
        area.closeSubpath()
        canvas.fill(area, with: .color(color.opacity(0.16)))
        canvas.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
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

// MARK: - Route

/// The way to the internet: this Mac, router, VPN if any, public address. In
/// list mode the same addresses without the line and the VPN step.
private struct RouteStrip: View {
    struct Model {
        let internalIP: String
        let gatewayIP: String
        let externalIP: String
        let flag: String?
        let vpnTunnels: [AdapterStatus]
        let asList: Bool
        /// Label and address on two lines, when a node is too narrow for one.
        let isStacked: Bool

        @MainActor
        init(monitor: NetworkMonitor, asList: Bool, width: CGFloat) {
            internalIP = monitor.internalIP
            gatewayIP = monitor.gatewayIP
            externalIP = monitor.externalIP
            flag = CountryFlag.emoji(for: monitor.externalIPCountryCode)
            vpnTunnels = asList ? [] : AdapterStatus.activeVPNs(in: monitor.adapters, tunnels: monitor.vpnTunnels)
            self.asList = asList
            let nodes: CGFloat = vpnTunnels.isEmpty ? 3 : 4
            isStacked = (width - 36) / nodes < 185
        }

        var height: CGFloat { (isStacked ? 73 : 58) - (asList ? 15 : 0) }
    }

    let model: Model

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            node("Internal", model.internalIP)
            node("Router", model.gatewayIP)
            if !model.vpnTunnels.isEmpty {
                VPNNode(tunnels: model.vpnTunnels, isStacked: model.isStacked)
            }
            node("External", model.externalIP, flag: model.flag)
        }
        .background(alignment: .topLeading) {
            if !model.asList {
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

    private func node(_ label: String, _ address: String, flag: String? = nil) -> some View {
        RouteNode(label: L10n.text(label), detail: address, flag: flag, showsDot: !model.asList, isStacked: model.isStacked)
    }

    /// Its own view so that only this node follows the VPN manager's frequent
    /// byte-count updates.
    private struct VPNNode: View {
        @EnvironmentObject private var vpn: VPNManager
        let tunnels: [AdapterStatus]
        let isStacked: Bool

        var body: some View {
            let text = VPNRouteLabel.make(
                tunnels: tunnels.map { (id: $0.id, displayName: $0.displayName) },
                own: vpn.ownTunnel
            )
            RouteNode(label: text.label, detail: text.detail, flag: nil, showsDot: true, isStacked: isStacked)
        }
    }
}

private struct RouteNode: View {
    let label: String
    let detail: String
    let flag: String?
    let showsDot: Bool
    let isStacked: Bool

    @State private var copied = false

    var body: some View {
        Button {
            copyToPasteboard(detail)
            withAnimation(.easeInOut(duration: 0.15)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                withAnimation(.easeInOut(duration: 0.15)) { copied = false }
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                if showsDot { dot }
                let layout = isStacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
                    : AnyLayout(HStackLayout(spacing: 7))
                layout {
                    HStack(spacing: 6) {
                        Text(label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        if let flag { Text(flag).font(.system(size: 12)) }
                        if copied, !showsDot { checkmark }
                    }
                    .layoutPriority(1)
                    Text(detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.secondary)
                        .truncationMode(.middle)
                }
                .lineLimit(1)
            }
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .disabled(detail == "—")
        .help(detail == "—" ? "" : "\(L10n.text("Copy")) \(detail)")
        .accessibilityLabel(label)
        .accessibilityValue(detail)
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Palette.accent)
    }

    private var dot: some View {
        ZStack {
            Circle().fill(Palette.background).frame(width: 16, height: 16)
            if copied {
                checkmark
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
        HStack(spacing: 4) {
            FooterButton(symbol: "chart.bar.xaxis", name: "Statistics", padding: padding, showsLabel: showsLabels, action: actions.showStatistics)
            FooterButton(symbol: "speedometer", name: "Speed Test", padding: padding, showsLabel: showsLabels, action: actions.showSpeedTest)
            FooterButton(symbol: "waveform.path.ecg", name: "Network Slice", padding: padding, showsLabel: showsLabels, action: actions.showNetworkSlice)
            Spacer(minLength: 0)
            FooterButton(symbol: "gearshape", name: "Preferences", padding: padding, showsLabel: showsLabels, action: actions.showPreferences)
        }
    }

    private struct FooterButton: View {
        let symbol: String
        let name: String
        let padding: CGFloat
        let showsLabel: Bool
        let action: () -> Void
        @State private var isHovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                    if showsLabel {
                        LText(name)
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
            .buttonStyle(QuietButtonStyle())
            .onHover { isHovering = $0 }
            .iconButton(name)
        }
    }
}
