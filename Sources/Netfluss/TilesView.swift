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

/// The main window as tiles: how things stand at a glance, and the long lists on
/// a page of their own.
struct TilesView: View {
    static let width: CGFloat = 404

    let width: CGFloat
    let screenVisibleFrame: CGRect
    let isPinned: Bool
    let actions: MainWindowActions

    @StateObject private var settings = SettingsChanges()
    /// The list that is open: DNS, Wi-Fi or VPN. nil = the tiles.
    @State var openPage: PopoverSection?
    @State private var selectedProfileID: UUID?

    private static let gap: CGFloat = 8

    var body: some View {
        let showsTotals = PopoverSection.totals.isEnabled()
        let layout = TilesLayout.current()
        // Its section may have been switched off in the settings meanwhile.
        let page = openPage.flatMap { $0.isEnabled() ? $0 : nil }

        MainWindowScaffold(
            style: .tiles,
            width: width,
            headerHeight: showsTotals ? 170 : 44,
            footerHeight: 58,
            screenVisibleFrame: screenVisibleFrame,
            isPinned: isPinned,
            page: page,
            sections: layout.rows.isEmpty ? nil : content(layout, page: page)
        ) {
            if showsTotals {
                TilesHeader(isPinned: isPinned, actions: actions)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                WindowButtons(
                    isPinned: isPinned,
                    actions: actions,
                    fill: Palette.Tiles.tile,
                    pinnedFill: Palette.Tiles.tile,
                    cornerRadius: 14
                )
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
        } footer: {
            StackedFooter(actions: actions, labelColor: Palette.ink, weight: .medium)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .background(Palette.Tiles.background.ignoresSafeArea())
        .fontDesign(.rounded)
        .environment(\.mainWindowLook, .tiles)
    }

    private func content(_ layout: TilesLayout, page: PopoverSection?) -> some View {
        Group {
            switch page {
            case .dns:
                TilesPage(section: .dns, onBack: closePage) { DNSPage() }
            case .wifi:
                TilesPage(section: .wifi, onBack: closePage) { WifiPage() }
            case .vpn:
                TilesPage(section: .vpn, onBack: closePage) { VPNPage(selectedProfileID: $selectedProfileID) }
            default:
                VStack(spacing: Self.gap) {
                    ForEach(layout.rows) { row in
                        HStack(alignment: .top, spacing: Self.gap) {
                            ForEach(row.tiles, id: \.self) { tile($0, isWide: row.tiles.count == 1) }
                        }
                        // Tiles in a row are as high as the highest one.
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, Self.gap)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func tile(_ tile: TilesLayout.Tile, isWide: Bool) -> some View {
        switch tile {
        case .router(let kind):
            Tile { RouterTile(kind: kind, isWide: isWide) }
        case .section(.adapters):
            AdapterTiles(gap: Self.gap)
        case .section(.connection):
            Tile { RouteTile() }
        case .section(.dns):
            Tile { DNSTile { openPage = .dns } }
        case .section(.wifi):
            Tile { WifiTile { openPage = .wifi } }
        case .section(.vpn):
            Tile { VPNTile(selectedProfileID: selectedProfileID) { openPage = .vpn } }
        case .section(.topApps):
            Tile { TopAppsTile() }
        case .section(.usage):
            Tile { UsageTable(isCompact: !isWide) }
        case .section(.timer):
            Tile { TimerTile() }
        case .section:
            EmptyView()   // the totals are on top, the routers have their own case
        }
    }

    private func closePage() { openPage = nil }
}

private struct Tile<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.Tiles.tile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct TilesHeader: View {
    let isPinned: Bool
    let actions: MainWindowActions
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false

    var body: some View {
        let totals = AdapterTotalsFilter.displayedTotals(
            from: monitor.adapters,
            graceDeadlines: monitor.adapterGraceDeadlines
        )
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                rate(totals.rxRateBps, isDownload: true)
                rate(totals.txRateBps, isDownload: false)
            }
            .padding(.leading, 16)
            .padding(.trailing, 74)
            .padding(.top, 12)
            RateGraph(
                useBits: useBits, above: 58, below: 26,
                gridColor: Palette.Tiles.headerLine, fillOpacity: 0.22, lineWidth: 1.8
            )
        }
        .background(Palette.Tiles.header)
        .overlay(alignment: .topTrailing) {
            WindowButtons(
                isPinned: isPinned,
                actions: actions,
                tint: .white,
                pinnedTint: Palette.Tiles.header,
                fill: Palette.Tiles.headerButton,
                pinnedFill: .white,
                cornerRadius: 14
            )
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .environment(\.appTheme, .tilesHeader)
        // The ground is dark in light mode as well, so colours the user picked
        // have to be the ones for a dark ground.
        .environment(\.colorScheme, .dark)
    }

    private func rate(_ value: Double, isDownload: Bool) -> some View {
        BigRate(
            isDownload: isDownload,
            rate: value,
            font: .system(size: 30, weight: .bold).monospacedDigit(),
            tracking: -0.6,
            numberColor: .white,
            secondary: Palette.Tiles.headerSecondary,
            labelWeight: .semibold,
            lineHeight: 36
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Tiles

private struct AdapterTiles: View {
    let gap: CGFloat
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        let adapters = monitor.listedAdapters
        VStack(spacing: gap) {
            if adapters.isEmpty {
                Tile { NoticeText(text: L10n.text("No active adapters")) }
            }
            // Two in a row; the last of an odd number gets the whole row.
            ForEach(Array(stride(from: 0, to: adapters.count, by: 2)), id: \.self) { index in
                HStack(alignment: .top, spacing: gap) {
                    if index + 1 < adapters.count {
                        Tile { small(adapters[index]) }
                        Tile { small(adapters[index + 1]) }
                    } else {
                        Tile { wide(adapters[index]) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func small(_ item: ListedAdapter) -> some View {
        let adapter = item.adapter
        let link = item.linkSummary(includingType: true)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Image(systemName: adapter.systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(adapter.isUp ? Palette.ink : Palette.marker)
                Spacer(minLength: 0)
                AdapterButtons(adapter: adapter).padding(.trailing, -5)
            }
            .frame(height: 24)
            Text(item.title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(adapter.isUp ? Palette.ink : Palette.secondary)
                .help(item.title)
                .frame(height: 17)
                .padding(.top, 3)
            // Keeps its line, so that the rates of two tiles are level.
            Text(link.isEmpty ? " " : link)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
                .frame(height: 15)
            HStack(spacing: 0) {
                RateLabel(rate: adapter.rxRateBps, isDownload: true, weight: .semibold)
                Spacer(minLength: 0)
                RateLabel(rate: adapter.txRateBps, isDownload: false, weight: .semibold)
            }
            .padding(.top, 6)
        }
        .lineLimit(1)
    }

    private func wide(_ item: ListedAdapter) -> some View {
        HStack(spacing: 10) {
            AdapterHeading(item: item)
            VStack(alignment: .trailing, spacing: 1) {
                RateLabel(rate: item.adapter.rxRateBps, isDownload: true, arrowLast: true, weight: .semibold)
                RateLabel(rate: item.adapter.txRateBps, isDownload: false, arrowLast: true, weight: .semibold)
            }
            AdapterButtons(adapter: item.adapter).padding(.trailing, -5)
        }
    }
}

private struct RouteTile: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("connectionStatusMode") private var mode = "flow"

    var body: some View {
        CenteredRoute(
            route: Route(monitor: monitor, asList: mode == "list"),
            background: Palette.Tiles.tile,
            lineColor: Palette.Tiles.route,
            dotSize: 12,
            labelWeight: .bold
        )
    }
}

/// The round symbol, name and state of a section, and with a click its page.
private struct TileOpener: View {
    let section: PopoverSection
    let summary: SectionSummary
    /// Fills the symbol: in use, as opposed to switched off.
    let isOn: Bool
    var showsChevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(summary.needsAttention || isOn ? Palette.onAccent : Palette.ink)
                    .frame(width: 30, height: 30)
                    .background(summary.needsAttention ? Palette.amber : isOn ? Palette.accent : Palette.Tiles.chipOff, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    LText(section.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                    Text(summary.text)
                        .font(.system(size: 13, weight: .bold))
                        .truncationMode(.middle)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .accessibilityLabel(L10n.text(section.displayName))
        .accessibilityValue(summary.text)
    }
}

private struct DNSTile: View {
    let onOpen: () -> Void
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        TileOpener(section: .dns, summary: monitor.dnsSummary, isOn: true, action: onOpen)
    }
}

private struct WifiTile: View {
    let onOpen: () -> Void
    @EnvironmentObject private var wifi: WifiManager

    var body: some View {
        let current = wifi.currentNetwork
        VStack(alignment: .leading, spacing: 11) {
            TileOpener(section: .wifi, summary: summary, isOn: current != nil, action: onOpen)
            HStack(spacing: 6) {
                if let current {
                    SignalBars(level: current.signalBars, color: Palette.accent)
                    Text(verbatim: [current.ssid, current.rssi.map { "\($0) dBm" }].compactMap { $0 }.joined(separator: ", "))
                } else {
                    Text(wifi.summary.text)
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
    }

    private var summary: SectionSummary {
        let inRange = wifi.networks.filter(\.isAvailable).count
        // Without a list there is something to say on the page.
        return SectionSummary(
            text: inRange > 0 ? L10n.format("%ld nearby", inRange) : "—",
            needsAttention: wifi.summary.needsAttention
        )
    }
}

private struct VPNTile: View {
    let selectedProfileID: UUID?
    let onOpen: () -> Void
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        let profile = vpn.shownProfile(selected: selectedProfileID)
        HStack(spacing: 6) {
            TileOpener(
                section: .vpn,
                summary: summary(for: profile),
                isOn: profile.map(vpn.isActive) ?? false,
                showsChevron: profile == nil,
                action: onOpen
            )
            if let profile { VPNSwitch(profile: profile) }
        }
    }

    private func summary(for profile: VPNProfile?) -> SectionSummary {
        guard let profile else { return SectionSummary(text: L10n.text("None")) }
        if vpn.isConnected(profile) { return SectionSummary(text: profile.name) }
        if vpn.isActive(profile) || vpn.hasFailed(profile) {
            return SectionSummary(text: vpn.statusText(for: profile), needsAttention: vpn.hasFailed(profile))
        }
        return SectionSummary(text: L10n.text("Off"))
    }
}

private struct VPNSwitch: View {
    let profile: VPNProfile
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        SettingsSwitch(name: "VPN", isOn: Binding(
            get: { vpn.isActive(profile) },
            set: { if $0 { vpn.connect(profile) } else { vpn.disconnect() } }
        ))
        .disabled(vpn.status.state.isBusy)
    }
}

private struct RouterTile: View {
    let kind: RouterKind
    let isWide: Bool

    var body: some View {
        RouterBlock(kind: kind) { down, up in
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 8))
            layout {
                RouterMeter(rate: down, isDownload: true, barHeight: 4, weight: .semibold)
                RouterMeter(rate: up, isDownload: false, barHeight: 4, weight: .semibold)
            }
        }
    }
}

private struct TopAppsTile: View {
    @Environment(\.mainWindowLook) private var look

    var body: some View {
        SectionBlock(title: L10n.text("Top Apps")) {
            TopAppsList(rowHeight: 26, outset: 4) { app, share in
                HStack(spacing: 0) {
                    AppName(app: app, weight: .semibold)
                    Spacer(minLength: 6)
                    RateLabel(rate: app.rxRateBps, isDownload: true, arrowLast: true)
                        .frame(width: 80, alignment: .trailing)
                    RateLabel(rate: app.txRateBps, isDownload: false, arrowLast: true)
                        .frame(width: 80, alignment: .trailing)
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(alignment: .leading) {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(look.selection)
                            .frame(width: max(4, geo.size.width * CGFloat(share)))
                    }
                }
            }
            .padding(.bottom, -4)
        }
    }
}

private struct TimerTile: View {
    var body: some View {
        // Some languages have no room for the name and the state on one line.
        ViewThatFits(in: .horizontal) {
            content(isDotOnly: false)
            content(isDotOnly: true)
        }
    }

    private func content(isDotOnly: Bool) -> some View {
        SectionBlock(title: L10n.text("Traffic Timer")) {
            TimerState(isDotOnly: isDotOnly)
        } content: {
            HStack(spacing: 6) {
                TimerClock(font: .system(size: 28, weight: .semibold).monospacedDigit(), tracking: -0.6)
                    .frame(height: 34)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimerButtons(size: 30, cornerRadius: 15, fill: Palette.Tiles.button, border: .clear)
            }
            VStack(spacing: 2) {
                TimerTraffic(isDownload: true, weight: .semibold)
                TimerTraffic(isDownload: false, weight: .semibold)
            }
            TimerShareBar(height: 4)
            TimerFootnotes(isStacked: true)
        }
    }
}

// MARK: - Pages

/// A section's list in place of the tiles, with the way back.
private struct TilesPage<Content: View>: View {
    let section: PopoverSection
    let onBack: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Palette.Tiles.button, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(BareButtonStyle())
                    .iconButton("Back")
                    LText(section.displayName)
                        .font(.system(size: 15, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.leading, -2)
                content.padding(.horizontal, 6)
            }
        }
    }
}

private struct DNSPage: View {
    var body: some View {
        DNSPresetList(rowHeight: 42, outset: 10, cornerRadius: 10) { state in
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 0) {
                    DNSPresetName(state: state, size: 13, weight: .medium).frame(height: 17)
                    Text(state.obstacle ?? state.address)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(state.isAwaitingUser ? Palette.amber : Palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(height: 14)
                }
                Spacer(minLength: 0)
                if state.isActive { ChosenMark() }
            }
        }
    }
}

private struct WifiPage: View {
    var body: some View {
        WifiNetworkList(rowHeight: 42, outset: 10, cornerRadius: 10) { network in
            HStack(spacing: 10) {
                SignalBars(level: network.signalBars, color: network.isCurrent ? Palette.accent : Palette.ink)
                WifiNetworkName(network: network, size: 13, weight: .medium)
                Spacer(minLength: 0)
                if network.isCurrent { ChosenMark() }
            }
        }
    }
}

private struct ChosenMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Palette.accent)
            .accessibilityHidden(true)
    }
}

private struct VPNPage: View {
    @Binding var selectedProfileID: UUID?
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.mainWindowLook) private var look

    var body: some View {
        if let profile = vpn.shownProfile(selected: selectedProfileID) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .font(.system(size: 13, weight: .bold))
                        Text(vpn.statusText(for: profile))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondary)
                        VPNExitPlace(profile: profile)
                        VPNTunnelAddress(profile: profile)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    VPNSwitch(profile: profile)
                }
                .padding(.bottom, 10)
                VPNFailure(profile: profile).padding(.bottom, vpn.hasFailed(profile) ? 10 : 0)
                if vpn.profiles.count > 1 {
                    choice("Profile") { VPNProfilePicker(profile: profile, selection: $selectedProfileID) }
                }
                if profile.servers.count > 1 {
                    choice("Server") { VPNServerPicker(profile: profile) }
                }
            }
        } else {
            NoticeText(text: L10n.text("No VPN profiles. Add one in Preferences → VPN."))
        }
    }

    private func choice(_ label: String, @ViewBuilder picker: () -> some View) -> some View {
        HStack {
            LText(label).font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 12)
            picker().frame(width: 180)
        }
        .frame(height: 42)
        .overlay(alignment: .top) { look.line.frame(height: 1) }
    }
}
