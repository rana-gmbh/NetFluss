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

/// The calm main window: one narrow column, colour for download only, and the
/// long lists folded into a line that says how things stand.
struct QuietView: View {
    static let width: CGFloat = 360

    let width: CGFloat
    let screenVisibleFrame: CGRect
    let isPinned: Bool
    let actions: MainWindowActions

    @StateObject private var settings = SettingsChanges()

    var body: some View {
        let showsTotals = PopoverSection.totals.isEnabled()
        let sections = MainWindowStyle.quiet.sectionOrder().filter { $0 != .totals && $0.isEnabled() }

        MainWindowScaffold(
            style: .quiet,
            width: width,
            headerHeight: showsTotals ? 178 : 42,
            footerHeight: isPinned ? 53 : 60,
            screenVisibleFrame: screenVisibleFrame,
            isPinned: isPinned,
            sections: sections.isEmpty ? nil : column(sections, routers: RouterKind.enabled())
        ) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Text(verbatim: "NetFluss")
                        .font(.system(size: 13, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    WindowButtons(
                        isPinned: isPinned,
                        actions: actions,
                        tint: Palette.secondary,
                        fill: .clear,
                        pinnedFill: Palette.selection
                    )
                }
                .padding(.leading, 16)
                .padding(.trailing, 10)
                .padding(.top, 10)
                .padding(.bottom, 4)
                if showsTotals { QuietRates() }
            }
        } footer: {
            StackedFooter(actions: actions)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Palette.bar)
                .overlay(alignment: .top) { Palette.line.frame(height: 1) }
        }
        .background(Palette.background.ignoresSafeArea())
        .environment(\.mainWindowLook, .quiet)
    }

    private func column(_ sections: [PopoverSection], routers: [RouterKind]) -> some View {
        VStack(spacing: 0) {
            ForEach(sections) { section in
                switch section {
                case .adapters: QuietAdapters()
                case .connection: QuietRoute()
                case .dns: QuietDNS()
                case .wifi: QuietWifi()
                case .vpn: QuietVPN()
                case .router: ForEach(routers) { QuietRouter(kind: $0) }
                case .topApps: QuietTopApps()
                case .usage: UsageTable().quietSection(top: 7, bottom: 7)
                case .timer: QuietTimer()
                case .totals: EmptyView()   // on top
                }
            }
        }
    }
}

private extension View {
    /// The margins of a section, and the line that divides it from the one above.
    func quietSection(top: CGFloat = 11, bottom: CGFloat = 12) -> some View {
        padding(.top, top)
            .padding(.bottom, bottom)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }
}

private struct QuietRates: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false

    var body: some View {
        let totals = AdapterTotalsFilter.displayedTotals(
            from: monitor.adapters,
            graceDeadlines: monitor.adapterGraceDeadlines
        )
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                rate(totals.rxRateBps, isDownload: true)
                rate(totals.txRateBps, isDownload: false)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 6)
            RateGraph(useBits: useBits, above: 52, below: 24, fillOpacity: 0.13)
        }
    }

    private func rate(_ value: Double, isDownload: Bool) -> some View {
        BigRate(
            isDownload: isDownload,
            rate: value,
            font: .system(size: 27, weight: .semibold).monospacedDigit(),
            tracking: -0.7,
            numberColor: Palette.ink,
            lineHeight: 34
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct QuietAdapters: View {
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        let adapters = monitor.listedAdapters
        if adapters.isEmpty {
            NoticeText(text: L10n.text("No active adapters")).quietSection()
        }
        ForEach(adapters) { item in
            HStack(spacing: 10) {
                AdapterHeading(item: item)
                VStack(alignment: .trailing, spacing: 1) {
                    RateLabel(rate: item.adapter.rxRateBps, isDownload: true, arrowLast: true)
                    RateLabel(rate: item.adapter.txRateBps, isDownload: false, arrowLast: true)
                }
                AdapterButtons(adapter: item.adapter)
                    .frame(width: 48, alignment: .trailing)
                    .padding(.trailing, -6)
            }
            .quietSection(top: 9, bottom: 9)
        }
    }
}

private struct QuietRoute: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("connectionStatusMode") private var mode = "flow"

    var body: some View {
        let route = Route(monitor: monitor, asList: mode == "list")
        CenteredRoute(
            route: route,
            background: Palette.background,
            lineColor: Palette.ink,
            dotSize: 16,
            dotBorder: Palette.ink
        )
        // The stops are centred, so they can use the margins.
        .padding(.horizontal, route.asList ? 0 : -8)
        .quietSection(top: route.asList ? 11 : 13)
    }
}

// MARK: - Lists that fold away

/// A list behind one line with its name and how things stand. One list is open
/// at a time, and it is still open the next time the window is.
private struct QuietDisclosure<Content: View>: View {
    let section: PopoverSection
    let summary: SectionSummary
    var isBusy = false
    @ViewBuilder let content: Content

    @AppStorage("quietOpenSection") private var openSection = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isOpen = Binding(
            get: { openSection == section.rawValue },
            set: { openSection = $0 ? section.rawValue : "" }
        )
        VStack(alignment: .leading, spacing: 0) {
            Button { isOpen.wrappedValue.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: section.systemImage)
                        .font(.system(size: 13))
                        .frame(width: 18)
                    LText(section.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    if isBusy { SmallSpinner() }
                    Text(summary.text)
                        .font(.system(size: 12))
                        .foregroundStyle(summary.needsAttention ? Palette.amber : Palette.secondary)
                        .truncationMode(.middle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                        .rotationEffect(.degrees(isOpen.wrappedValue ? 180 : 0))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isOpen.wrappedValue)
                        .frame(width: 14)
                }
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .accessibilityRepresentation {
                DisclosureGroup(isExpanded: isOpen) { EmptyView() } label: {
                    Text(verbatim: "\(L10n.text(section.displayName)), \(summary.text)")
                }
            }
            if isOpen.wrappedValue {
                VStack(alignment: .leading, spacing: 8) { content }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
        }
        .overlay(alignment: .top) { Palette.line.frame(height: 1) }
    }
}

private struct QuietDNS: View {
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        QuietDisclosure(section: .dns, summary: monitor.dnsSummary, isBusy: monitor.dnsChanging) {
            DNSPresetList(rowHeight: 28) { DNSPresetLine(state: $0, showsFullAddress: true) }
        }
    }
}

private struct QuietWifi: View {
    @EnvironmentObject private var wifi: WifiManager

    var body: some View {
        QuietDisclosure(section: .wifi, summary: wifi.summary, isBusy: wifi.connectingTo != nil) {
            WifiNetworkList(rowHeight: 36) { network in
                HStack(spacing: 9) {
                    SelectionMark(isOn: network.isCurrent)
                    WifiNetworkName(network: network)
                    Spacer(minLength: 0)
                    SignalBars(level: network.signalBars, color: Palette.ink)
                }
            }
        }
    }
}

private struct QuietVPN: View {
    @EnvironmentObject private var vpn: VPNManager
    @State private var selectedProfileID: UUID?

    var body: some View {
        QuietDisclosure(section: .vpn, summary: summary, isBusy: vpn.status.state.isBusy) {
            VPNControls(selectedProfileID: $selectedProfileID)
        }
    }

    private var summary: SectionSummary {
        guard let profile = vpn.shownProfile(selected: selectedProfileID) else {
            return SectionSummary(text: L10n.text("None"))
        }
        let state = vpn.statusText(for: profile)
        return SectionSummary(
            text: vpn.isActive(profile) || vpn.hasFailed(profile) ? "\(profile.name) · \(state)" : state,
            needsAttention: vpn.hasFailed(profile)
        )
    }
}

// MARK: - The other sections

private struct QuietRouter: View {
    let kind: RouterKind

    var body: some View {
        RouterBlock(kind: kind) { down, up in
            HStack(spacing: 20) {
                RouterMeter(rate: down, isDownload: true, barHeight: 3)
                RouterMeter(rate: up, isDownload: false, barHeight: 3)
            }
        }
        .quietSection()
    }
}

private struct QuietTopApps: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        SectionBlock(title: L10n.text("Top Apps")) {
            TopAppsList(rowHeight: 27) { app, share in
                VStack(spacing: 4) {
                    HStack(spacing: 0) {
                        AppName(app: app)
                        Spacer(minLength: 6)
                        RateLabel(rate: app.rxRateBps, isDownload: true, arrowLast: true)
                            .frame(width: 80, alignment: .trailing)
                        RateLabel(rate: app.txRateBps, isDownload: false, arrowLast: true)
                            .frame(width: 80, alignment: .trailing)
                    }
                    ThinBar(fraction: share, color: downloadAccentColor(for: theme), height: 2)
                }
            }
        }
        .quietSection(bottom: 9)
    }
}

private struct QuietTimer: View {
    var body: some View {
        SectionBlock(title: L10n.text("Traffic Timer")) {
            TimerState()
        } content: {
            HStack(spacing: 8) {
                TimerClock(font: .system(size: 34, weight: .light).monospacedDigit(), tracking: -0.7)
                    .frame(height: 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimerButtons(size: 34, cornerRadius: 17)
            }
            HStack(spacing: 8) {
                TimerTraffic(isDownload: true, isSpread: false)
                Spacer(minLength: 0)
                TimerTraffic(isDownload: false, isMirrored: true)
            }
            TimerShareBar(height: 3)
            TimerFootnotes()
        }
        .quietSection()
    }
}
