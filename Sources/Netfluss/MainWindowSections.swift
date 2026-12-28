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

// The sections of the main window as far as the Instrument, Quiet and Tiles views
// share them: what a section shows, when it warns and what a click does.

// MARK: - Adapters

struct ListedAdapter: Identifiable {
    let adapter: AdapterStatus
    let title: String
    var id: String { adapter.id }

    /// "5 GHz · 1.2 Gb/s". `includingType` adds what an Ethernet adapter's name
    /// usually says already.
    func linkSummary(includingType: Bool) -> String {
        let parts = adapter.type == .ethernet && !includingType
            ? [adapter.linkText]
            : [adapter.modeText, adapter.linkText]
        return parts.filter { !$0.isEmpty && $0 != "—" }.joined(separator: " · ")
    }
}

extension NetworkMonitor {
    /// The adapters the main window lists, with the names they go by there.
    var listedAdapters: [ListedAdapter] {
        let names = AdapterStatus.customNames()
        return AdapterTotalsFilter
            .displayedAdapters(from: adapters, graceDeadlines: adapterGraceDeadlines)
            .map { ListedAdapter(adapter: $0, title: $0.title(customName: names[$0.id])) }
    }
}

/// Wi-Fi details and Reconnect, where the adapter has them.
struct AdapterButtons: View {
    let adapter: AdapterStatus
    @EnvironmentObject private var monitor: NetworkMonitor
    @State private var showsDetail = false

    var body: some View {
        HStack(spacing: 0) {
            if adapter.type == .wifi, let detail = adapter.wifiDetail {
                SmallIconButton(symbol: "info.circle", name: "Wi-Fi Details") { showsDetail.toggle() }
                    .popover(isPresented: $showsDetail) {
                        WifiDetailPopover(detail: detail, ssid: adapter.wifiSSID, txRate: adapter.wifiTxRateMbps)
                    }
            }
            if adapter.type != .other {
                if monitor.reconnectingAdapters.contains(adapter.id) {
                    ProgressView().controlSize(.small).frame(width: 24, height: 24)
                } else {
                    SmallIconButton(symbol: "arrow.triangle.2.circlepath", name: "Reconnect") {
                        monitor.reconnect(adapter: adapter)
                    }
                }
            }
        }
    }
}

/// Symbol, name and link of an adapter, for a row that has the full width.
struct AdapterHeading: View {
    let item: ListedAdapter

    var body: some View {
        let link = item.linkSummary(includingType: true)
        HStack(spacing: 10) {
            Image(systemName: item.adapter.systemImage)
                .font(.system(size: 13))
                .foregroundStyle(item.adapter.isUp ? Palette.ink : Palette.marker)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(item.adapter.isUp ? Palette.ink : Palette.secondary)
                    .help(item.title)
                if !link.isEmpty {
                    Text(link)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Route

/// One address on the way to the internet.
struct RouteStop {
    let label: String
    let detail: String
    var flag: String?
}

/// This Mac, the router, a VPN if there is one, and the public address. As a list
/// it leaves the VPN out: that step has no address of its own.
@MainActor
struct Route {
    let mac: RouteStop
    let router: RouteStop
    let external: RouteStop
    let vpnTunnels: [AdapterStatus]
    let asList: Bool

    init(monitor: NetworkMonitor, asList: Bool) {
        mac = RouteStop(label: L10n.text("Internal"), detail: monitor.internalIP)
        router = RouteStop(label: L10n.text("Router"), detail: monitor.gatewayIP)
        external = RouteStop(
            label: L10n.text("External"),
            detail: monitor.externalIP,
            flag: CountryFlag.emoji(for: monitor.externalIPCountryCode)
        )
        vpnTunnels = asList ? [] : AdapterStatus.activeVPNs(in: monitor.adapters, tunnels: monitor.vpnTunnels)
        self.asList = asList
    }

    var count: Int { vpnTunnels.isEmpty ? 3 : 4 }
}

/// The stops in their order, for a stack to line up.
struct RouteStops<Stop: View>: View {
    let route: Route
    @ViewBuilder let stop: (RouteStop) -> Stop

    var body: some View {
        stop(route.mac)
        stop(route.router)
        if !route.vpnTunnels.isEmpty {
            VPNStop(tunnels: route.vpnTunnels, stop: stop)
        }
        stop(route.external)
    }

    /// Its own view so that only this stop follows the VPN manager's frequent
    /// byte-count updates.
    private struct VPNStop: View {
        @EnvironmentObject private var vpn: VPNManager
        let tunnels: [AdapterStatus]
        let stop: (RouteStop) -> Stop

        var body: some View {
            let text = VPNRouteLabel.make(
                tunnels: tunnels.map { (id: $0.id, displayName: $0.displayName) },
                own: vpn.ownTunnel
            )
            stop(RouteStop(label: text.label, detail: text.detail))
        }
    }
}

/// Copies a stop's address; the label is told for a moment that it did.
struct CopyStopButton<Label: View>: View {
    let stop: RouteStop
    @ViewBuilder let label: (_ copied: Bool) -> Label
    @State private var copied = false

    var body: some View {
        Button {
            copyToPasteboard(stop.detail)
            withAnimation(.easeInOut(duration: 0.15)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                withAnimation(.easeInOut(duration: 0.15)) { copied = false }
            }
        } label: {
            label(copied).contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .disabled(stop.detail == "—")
        .help(stop.detail == "—" ? "" : "\(L10n.text("Copy")) \(stop.detail)")
        .accessibilityLabel(stop.label)
        .accessibilityValue(stop.detail)
    }
}

struct CopiedMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Palette.accent)
    }
}

/// The route of the narrow views: stops with their text centred below, or a list.
struct CenteredRoute: View {
    let route: Route
    /// What it is drawn on; leaves a gap in the line around each dot.
    let background: Color
    let lineColor: Color
    let dotSize: CGFloat
    var dotBorder: Color?
    var labelWeight: Font.Weight = .semibold

    var body: some View {
        if route.asList {
            VStack(spacing: 6) {
                RouteStops(route: route) { listRow($0) }
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                RouteStops(route: route) { node($0) }
            }
            .background(alignment: .top) {
                GeometryReader { geo in
                    lineColor
                        .frame(height: 2)
                        .padding(.horizontal, geo.size.width / CGFloat(2 * route.count))
                        .padding(.top, dotSize / 2 - 1)
                }
            }
        }
    }

    private func node(_ stop: RouteStop) -> some View {
        CopyStopButton(stop: stop) { copied in
            VStack(spacing: 2) {
                ZStack {
                    if copied {
                        CopiedMark()
                    } else {
                        Circle().fill(dotBorder ?? Palette.accent)
                        if dotBorder != nil { Circle().fill(Palette.accent).padding(3) }
                    }
                }
                .frame(width: dotSize, height: dotSize)
                .background(Circle().fill(background).padding(-3))
                .padding(.bottom, 5)
                HStack(spacing: 4) {
                    if let flag = stop.flag { Text(flag).font(.system(size: 11)) }
                    Text(stop.label).font(.system(size: 11.5, weight: labelWeight))
                }
                Text(stop.detail)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 2)
            .frame(minWidth: 0, maxWidth: .infinity)
        }
    }

    private func listRow(_ stop: RouteStop) -> some View {
        CopyStopButton(stop: stop) { copied in
            HStack(spacing: 6) {
                Text(stop.label).font(.system(size: 12, weight: labelWeight))
                Spacer(minLength: 0)
                if copied { CopiedMark() }
                if let flag = stop.flag { Text(flag).font(.system(size: 11)) }
                Text(stop.detail)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            .frame(height: 16)
        }
    }
}

// MARK: - Router

/// A router's name with its rates, or why there are none.
struct RouterBlock<Rates: View>: View {
    let kind: RouterKind
    @ViewBuilder let rates: (_ down: RouterReading.Rate, _ up: RouterReading.Rate) -> Rates
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        let reading = monitor.routerReading(kind)
        SectionBlock(title: reading.name) {
            if let current = reading.rates {
                rates(current.down, current.up)
            } else if reading.error == nil {
                NoticeText(text: L10n.text(reading.waitingText))
            }
            if let error = reading.error {
                NoticeText(text: error, isWarning: true)
            }
        }
    }
}

/// A router rate above a bar that shows how much of the line it takes.
struct RouterMeter: View {
    let rate: RouterReading.Rate
    let isDownload: Bool
    let barHeight: CGFloat
    var weight: Font.Weight = .regular
    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                RateLabel(rate: rate.bytesPerSecond, isDownload: isDownload, weight: weight)
                Spacer(minLength: 0)
                if rate.capacityBitsPerSecond > 0 {
                    Text(L10n.format("of %@", RateFormatter.formatCapacity(bitsPerSecond: rate.capacityBitsPerSecond, useBits: useBits)))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        // A height rounded down would shrink it although there is room.
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if rate.capacityBitsPerSecond > 0 {
                ThinBar(
                    fraction: rate.fraction,
                    color: isDownload ? downloadAccentColor(for: theme) : uploadAccentColor(for: theme),
                    height: barHeight
                )
            }
        }
    }
}

// MARK: - Top Apps

/// The busiest apps, each with its share of what the busiest one uses.
struct TopAppsList<Row: View>: View {
    let rowHeight: CGFloat
    /// How far the rows reach past the text on both sides.
    var outset: CGFloat = 0
    @ViewBuilder let row: (_ app: AppTraffic, _ share: Double) -> Row
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        let apps = monitor.topApps
        let busiest = apps.map { $0.rxRateBps + $0.txRateBps }.max() ?? 0
        VStack(spacing: 0) {
            if apps.isEmpty {
                NoticeText(text: L10n.text("Gathering data…"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(apps) { app in
                row(app, busiest > 0 ? (app.rxRateBps + app.txRateBps) / busiest : 0)
                    .frame(height: rowHeight)
                    .padding(.horizontal, -outset)
                    .accessibilityElement(children: .combine)
            }
        }
        // Room for five rows, so apps coming and going don't move the rest.
        .frame(height: 5 * rowHeight, alignment: .top)
        .padding(.horizontal, outset)
        .clipped()
        .padding(.horizontal, -outset)
    }
}

struct AppName: View {
    let app: AppTraffic
    var weight: Font.Weight = .regular

    var body: some View {
        Text(app.name)
            .font(.system(size: 12, weight: weight))
            .lineLimit(1)
            .truncationMode(.middle)
            .help(app.name)
    }
}

// MARK: - DNS

struct DNSPresetState {
    let preset: DNSPreset
    let isActive: Bool
    /// Chosen, but still off in System Settings.
    let isAwaitingUser: Bool
    /// Encrypted DNS in a build that lacks the entitlement.
    let isUnavailable: Bool

    var address: String {
        preset.transport?.endpoint
            ?? (preset.servers.isEmpty ? L10n.text("Automatic (DHCP)") : preset.servers.joined(separator: ", "))
    }

    /// What there is to say instead of the address.
    var obstacle: String? {
        if isAwaitingUser { return L10n.text("Switch on in System Settings") }
        return isUnavailable ? L10n.text("Needs the signed app") : nil
    }
}

/// The presets to choose from, and what stands in the way of the chosen one.
struct DNSPresetList<Label: View>: View {
    let rowHeight: CGFloat
    /// How far a row's highlight reaches past the text on both sides.
    var outset: CGFloat = 8
    var cornerRadius: CGFloat = 6
    @ViewBuilder let label: (DNSPresetState) -> Label
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 0) {
                ForEach(NetworkMonitor.allDNSPresets()) { preset in
                    row(state(of: preset))
                }
            }
            // Shown even when the configured preset is hidden here: a rule may
            // have picked it, and the switch in System Settings is still needed.
            if monitor.encryptedDNSStatus.awaitingUser != nil {
                NoticeText(
                    text: L10n.format("Switch on NetFluss in %@ to use encrypted DNS.", EncryptedDNSController.settingsPath),
                    isWarning: true
                )
                LinkButton(title: "Open System Settings") { EncryptedDNSController.openSystemSettings() }
            }
            if let error = monitor.dnsError, !error.isEmpty {
                NoticeText(text: error, isWarning: true)
            }
        }
    }

    private func state(of preset: DNSPreset) -> DNSPresetState {
        DNSPresetState(
            preset: preset,
            isActive: monitor.activeDNSPresetID == preset.id,
            isAwaitingUser: monitor.encryptedDNSStatus.awaitingUser.map { $0.target == preset.target } ?? false,
            isUnavailable: preset.isEncrypted && monitor.encryptedDNSStatus == .unavailable
        )
    }

    private func row(_ state: DNSPresetState) -> some View {
        Button {
            if state.isAwaitingUser {
                EncryptedDNSController.openSystemSettings()
            } else {
                monitor.applyDNS(preset: state.preset)
            }
        } label: {
            label(state)
                .padding(.horizontal, outset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: rowHeight)
                .rowBackground(isOn: state.isActive, cornerRadius: cornerRadius)
                .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .disabled(state.isActive || monitor.dnsChanging || state.isUnavailable)
        .opacity(state.isUnavailable ? 0.55 : 1)
        .help(state.address)
        .accessibilityAddTraits(state.isActive ? .isSelected : [])
        .padding(.horizontal, -outset)
    }
}

/// A preset's name, with a lock where the lookups are encrypted.
struct DNSPresetName: View {
    let state: DNSPresetState
    var size: CGFloat = 12
    var weight: Font.Weight = .regular

    var body: some View {
        HStack(spacing: 6) {
            Text(state.preset.name)
                .font(.system(size: size, weight: state.isActive ? .semibold : weight))
                .lineLimit(1)
            if let transport = state.preset.transport {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.75))
                    .foregroundStyle(Palette.secondary)
                    .accessibilityLabel(Text(transport.shortName))
            }
        }
    }
}

/// A preset on one line: mark, name, address.
struct DNSPresetLine: View {
    let state: DNSPresetState
    /// Every resolver and "Automatic (DHCP)", where there is room for it.
    var showsFullAddress = false

    var body: some View {
        HStack(spacing: 9) {
            SelectionMark(isOn: state.isActive, color: state.isAwaitingUser ? Palette.amber : Palette.marker)
            DNSPresetName(state: state).layoutPriority(1)
            Spacer(minLength: 0)
            Text(state.obstacle ?? address)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(state.isAwaitingUser ? Palette.amber : Palette.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var address: String {
        // The short form leaves out "Automatic (DHCP)" next to a preset of that name.
        showsFullAddress ? state.address : state.preset.servers.first ?? state.preset.transport?.endpoint ?? ""
    }
}

extension NetworkMonitor {
    var dnsSummary: SectionSummary {
        if encryptedDNSStatus.awaitingUser != nil {
            return SectionSummary(text: L10n.text("Switch on in System Settings"), needsAttention: true)
        }
        if let dnsError, !dnsError.isEmpty { return SectionSummary(text: L10n.text("Failed"), needsAttention: true) }
        if let preset = Self.allDNSPresets(includeHidden: true).first(where: { $0.id == activeDNSPresetID }) {
            return SectionSummary(text: preset.name)
        }
        return SectionSummary(text: currentDNSServers.isEmpty ? "—" : currentDNSServers.joined(separator: ", "))
    }
}

// MARK: - Wi-Fi

/// The networks in range, or why there are none to show.
struct WifiNetworkList<Label: View>: View {
    let rowHeight: CGFloat
    var outset: CGFloat = 8
    var cornerRadius: CGFloat = 6
    @ViewBuilder let label: (WifiNetwork) -> Label

    @EnvironmentObject private var wifi: WifiManager
    @AppStorage("wifiLimitEnabled") private var limitEnabled = false
    @AppStorage("wifiLimitCount") private var limitCount = 10
    @State private var detailNetworkID: String?
    @State private var showsAll = false

    /// Rows before "Show all", unless the user set a limit of their own.
    private let collapsedCount = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !wifi.hasWifi {
                NoticeText(text: L10n.text("No Wi-Fi adapter found."))
            } else if wifi.locationStatus == .denied {
                NoticeText(text: L10n.text("Location access is required to list nearby Wi-Fi networks. macOS uses the same restriction in System Settings → Wi-Fi."))
                LinkButton(title: "Open Location Settings…") { wifi.openLocationSettings() }
            } else if wifi.networks.isEmpty {
                NoticeText(text: L10n.text(wifi.locationStatus == .notDetermined ? "Waiting for Location permission…" : "Scanning for networks…"))
            } else {
                networks
            }
            if let error = wifi.lastError, !error.isEmpty {
                HStack(alignment: .top, spacing: 4) {
                    NoticeText(text: error, isWarning: true)
                    Spacer(minLength: 0)
                    SmallIconButton(symbol: "xmark", name: "Close") { wifi.clearError() }
                }
            }
        }
    }

    @ViewBuilder
    private var networks: some View {
        let all = WifiNetwork.displayed(wifi.networks, limitEnabled: limitEnabled, limit: limitCount)
        let collapsed = WifiNetwork.displayed(all, limitEnabled: true, limit: collapsedCount)
        let canCollapse = !limitEnabled && collapsed.count < all.count
        VStack(spacing: 0) {
            ForEach(canCollapse && !showsAll ? collapsed : all) { row($0) }
        }
        if canCollapse {
            Button {
                showsAll.toggle()
            } label: {
                Text(showsAll ? L10n.text("Show fewer") : L10n.format("Show all %ld networks", all.count))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.accent)
            }
            .buttonStyle(BareButtonStyle())
        }
    }

    private func row(_ network: WifiNetwork) -> some View {
        HStack(spacing: 0) {
            Button { wifi.connect(to: network) } label: {
                HStack(spacing: 0) {
                    label(network)
                    if wifi.connectingTo == network.ssid { SmallSpinner().padding(.leading, 6) }
                }
                .padding(.horizontal, outset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: rowHeight)
                .rowBackground(isOn: network.isCurrent, cornerRadius: cornerRadius)
                .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .disabled(network.isCurrent || wifi.connectingTo != nil)
            .accessibilityAddTraits(network.isCurrent ? .isSelected : [])

            SmallIconButton(
                symbol: network.isPinned ? "pin.fill" : "pin",
                name: network.isPinned ? "Unpin" : "Pin to top",
                tint: network.isPinned ? Palette.accent : Palette.secondary
            ) { wifi.togglePin(network) }
            SmallIconButton(symbol: "info.circle", name: "Wi-Fi Details") {
                detailNetworkID = detailNetworkID == network.id ? nil : network.id
            }
            .popover(isPresented: Binding(
                get: { detailNetworkID == network.id },
                set: { detailNetworkID = $0 ? network.id : nil }
            )) {
                WifiScanDetailPopover(network: network)
            }
        }
        .padding(.leading, -outset)
        .padding(.trailing, -5)
    }
}

/// A network's name with its marks, and band and signal below.
struct WifiNetworkName: View {
    let network: WifiNetwork
    var size: CGFloat = 12
    var weight: Font.Weight = .regular

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(network.ssid)
                    .font(.system(size: size, weight: network.isCurrent ? .semibold : weight))
                    .foregroundStyle(network.isAvailable ? Palette.ink : Palette.secondary)
                if network.isSecured { mark("lock.fill") }
                if network.isSaved, !network.isCurrent { mark("star.fill") }
            }
            .frame(height: size + 3)
            Text(detail)
                .font(.system(size: size > 12 ? 11 : 10.5))
                .foregroundStyle(Palette.secondary)
                .frame(height: 13)
        }
        .lineLimit(1)
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 8.5)).foregroundStyle(Palette.secondary)
    }

    private var detail: String {
        guard network.isAvailable else { return L10n.text("Not available") }
        return [network.band, network.rssi.map { "\($0) dBm" }].compactMap { $0 }.joined(separator: " · ")
    }
}

struct SignalBars: View {
    let level: Int
    let color: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<4, id: \.self) { index in
                RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                    .fill(index < level ? color : Palette.faint)
                    .frame(width: 2.5, height: 4 + CGFloat(index) * 3)
            }
        }
        .frame(width: 15, height: 14, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

extension WifiManager {
    var currentNetwork: WifiNetwork? { networks.first(where: \.isCurrent) }

    var summary: SectionSummary {
        if let lastError, !lastError.isEmpty { return SectionSummary(text: L10n.text("Failed"), needsAttention: true) }
        guard hasWifi else { return SectionSummary(text: L10n.text("Not available")) }
        if connectingTo != nil { return SectionSummary(text: L10n.text("Connecting…")) }
        return SectionSummary(text: currentNetwork?.ssid ?? L10n.text("Not connected"))
    }
}

// MARK: - VPN

/// Profile, server, state and the button that connects.
struct VPNControls: View {
    @Binding var selectedProfileID: UUID?
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        if let profile = vpn.shownProfile(selected: selectedProfileID) {
            controls(for: profile)
        } else {
            NoticeText(text: L10n.text("No VPN profiles. Add one in Preferences → VPN."))
        }
    }

    @ViewBuilder
    private func controls(for profile: VPNProfile) -> some View {
        let isActive = vpn.isActive(profile)
        let hasChoice = vpn.profiles.count > 1 || profile.servers.count > 1

        if hasChoice {
            HStack(spacing: 6) {
                if vpn.profiles.count > 1 { VPNProfilePicker(profile: profile, selection: $selectedProfileID) }
                if profile.servers.count > 1 { VPNServerPicker(profile: profile) }
            }
        }

        HStack(spacing: 8) {
            Circle().fill(vpn.statusColor(for: profile)).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 0) {
                Text(hasChoice ? vpn.statusText(for: profile) : "\(profile.name) · \(vpn.statusText(for: profile))")
                    .font(.system(size: 12))
                    .foregroundStyle(isActive ? Palette.ink : Palette.secondary)
                VPNTunnelAddress(profile: profile)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                if isActive { vpn.disconnect() } else { vpn.connect(profile) }
            } label: {
                LText(isActive ? "Disconnect" : "Connect")
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .controlBox()
            }
            .buttonStyle(BareButtonStyle())
            .disabled(vpn.status.state.isBusy)
            .opacity(vpn.status.state.isBusy ? 0.5 : 1)
        }
        .frame(minHeight: 34)

        VPNExitPlace(profile: profile)
        VPNFailure(profile: profile)
    }
}

struct VPNProfilePicker: View {
    let profile: VPNProfile
    @Binding var selection: UUID?
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        SelectBox(name: "Profiles", title: profile.name) {
            Picker("", selection: Binding(get: { profile.id }, set: { selection = $0 })) {
                ForEach(vpn.profiles) { Text($0.name).tag($0.id) }
            }
        }
    }
}

struct VPNServerPicker: View {
    let profile: VPNProfile
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        let index = profile.selectedServerIndex
        SelectBox(name: "Server", title: profile.servers.indices.contains(index) ? profile.servers[index].label : "") {
            Picker("", selection: Binding(get: { index }, set: { vpn.selectServer($0, for: profile) })) {
                ForEach(Array(profile.servers.enumerated()), id: \.offset) { offset, server in
                    Text(server.label).tag(offset)
                }
            }
        }
        .disabled(vpn.isActive(profile))
    }
}

struct VPNTunnelAddress: View {
    let profile: VPNProfile
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        if vpn.isConnected(profile), let address = vpn.status.assignedIP {
            Text(L10n.format("Tunnel %@", address))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
        }
    }
}

/// Exit location, from the public address lookup made on connect.
struct VPNExitPlace: View {
    let profile: VPNProfile
    @EnvironmentObject private var vpn: VPNManager
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        let place = [
            CountryFlag.emoji(for: monitor.externalIPCountryCode),
            CountryFlag.countryName(for: monitor.externalIPCountryCode),
            monitor.externalIP == "—" ? nil : monitor.externalIP
        ].compactMap { $0 }.joined(separator: "  ")
        if vpn.isConnected(profile), !place.isEmpty {
            Text(place)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

struct VPNFailure: View {
    let profile: VPNProfile
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        if vpn.status.profileID == profile.id, case .failed(let message) = vpn.status.state {
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(Palette.red)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

extension VPNManager {
    func isConnected(_ profile: VPNProfile) -> Bool {
        isActive(profile) && status.state == .connected
    }

    func statusColor(for profile: VPNProfile) -> Color {
        guard status.profileID == profile.id else { return Palette.marker }
        switch status.state {
        case .connected: return Palette.accent
        case .connecting, .reconnecting, .disconnecting: return Palette.amber
        case .failed: return Palette.red
        case .idle: return Palette.marker
        }
    }

    func hasFailed(_ profile: VPNProfile) -> Bool {
        guard status.profileID == profile.id, case .failed = status.state else { return false }
        return true
    }
}

// MARK: - Data Usage

struct UsageTable: View {
    /// Heading on a line of its own and arrows instead of words, for a tile.
    var isCompact = false
    @EnvironmentObject private var statistics: StatisticsManager
    @Environment(\.mainWindowLook) private var look

    var body: some View {
        if isCompact {
            VStack(alignment: .leading, spacing: 0) {
                heading.frame(height: 16)
                // Some languages need more room than a tile has.
                ViewThatFits(in: .horizontal) {
                    table(monthTitle: "This Month")
                    table(monthTitle: "Month")
                }
            }
        } else {
            table(monthTitle: "This Month")
        }
    }

    private func table(monthTitle: String) -> some View {
        let summary = statistics.usageSummary
        return Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 0) {
            GridRow {
                Group {
                    if isCompact { Color.clear.frame(width: 1, height: 1) } else { heading }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                LText("Today").font(.system(size: 11, weight: .medium)).fixedSize(horizontal: isCompact, vertical: false)
                LText(monthTitle).font(.system(size: 11, weight: .medium)).fixedSize(horizontal: isCompact, vertical: false)
            }
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(height: 22)
            row("Download", isDownload: true, today: summary.today.downloadBytes, month: summary.month.downloadBytes)
            row("Upload", isDownload: false, today: summary.today.uploadBytes, month: summary.month.uploadBytes)
            look.line
                .frame(height: 1)
                .gridCellUnsizedAxes(.horizontal)
            row("Total", isDownload: nil, today: summary.today.totalBytes, month: summary.month.totalBytes)
        }
    }

    private var heading: some View {
        LText("Data Usage")
            .font(.system(size: look.titleSize, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ title: String, isDownload: Bool?, today: UInt64, month: UInt64) -> some View {
        let weight: Font.Weight = isDownload == nil ? .semibold : .regular
        return GridRow {
            HStack(spacing: 6) {
                if let isDownload { RateArrow(isDownload: isDownload) }
                if !isCompact || isDownload == nil {
                    LText(title).font(.system(size: 12, weight: weight))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(ByteText.string(today)).numberFont(weight: weight).fixedSize(horizontal: isCompact, vertical: false)
            Text(ByteText.string(month)).numberFont(weight: weight).fixedSize(horizontal: isCompact, vertical: false)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: 22)
    }
}

// MARK: - Traffic Timer

struct TimerState: View {
    /// Only the coloured dot, where there is no room for the word.
    var isDotOnly = false
    @ObservedObject private var timer = TrafficTimer.shared

    var body: some View {
        if timer.state != .idle {
            HStack(spacing: 5) {
                Circle()
                    .fill(timer.state == .running ? Palette.accent : Palette.amber)
                    .frame(width: 6, height: 6)
                if !isDotOnly {
                    LText(timer.state == .running ? "Running" : "Paused")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.text(timer.state == .running ? "Running" : "Paused"))
        }
    }
}

struct TimerClock: View {
    let font: Font
    var tracking: CGFloat = 0
    @ObservedObject private var timer = TrafficTimer.shared

    var body: some View {
        if let since = timer.runningSince {
            // Tick on whole elapsed seconds, counting the fraction banked before
            // a pause, so the display never skips one.
            let fraction = timer.accumulated.truncatingRemainder(dividingBy: 1)
            TimelineView(.periodic(from: since.addingTimeInterval(1 - fraction), by: 1)) { context in
                text(timer.elapsed(at: context.date))
            }
        } else {
            text(timer.elapsed())
        }
    }

    private func text(_ elapsed: TimeInterval) -> some View {
        Text(TrafficTimerSection.clockText(elapsed))
            .font(font)
            .tracking(tracking)
            .foregroundStyle(timer.state == .running ? Palette.ink : Palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

struct TimerButtons: View {
    let size: CGFloat
    let cornerRadius: CGFloat
    /// The reset button; the border is only for a fill that needs one.
    var fill = Palette.control
    var border = Palette.controlBorder
    @ObservedObject private var timer = TrafficTimer.shared

    var body: some View {
        // A continuous corner of half the size leaves stray lines on a circle.
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: cornerRadius * 2 < size ? .continuous : .circular)
        HStack(spacing: 8) {
            Button(action: timer.reset) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 13))
                    .frame(width: size, height: size)
                    .background(fill, in: shape)
                    .overlay(shape.strokeBorder(border, lineWidth: 1))
                    .contentShape(shape)
            }
            .buttonStyle(BareButtonStyle())
            .iconButton("Reset")
            .disabled(timer.state == .idle)
            .opacity(timer.state == .idle ? 0.45 : 1)
            Button(action: timer.toggle) {
                Image(systemName: timer.state == .running ? "pause.fill" : "play.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.onAccent)
                    .frame(width: size, height: size)
                    .background(Palette.accent, in: shape)
                    .contentShape(shape)
            }
            .buttonStyle(BareButtonStyle())
            .iconButton(timer.state == .running ? "Pause" : timer.state == .paused ? "Resume" : "Start")
        }
    }
}

/// What went through while the timer ran, and the average rate.
struct TimerTraffic: View {
    let isDownload: Bool
    var weight: Font.Weight = .regular
    /// Mirrors the line and closes it up, for the right half of a row.
    var isMirrored = false
    /// Total left, average right, across the whole width.
    var isSpread = true
    @ObservedObject private var timer = TrafficTimer.shared
    @AppStorage("useBits") private var useBits = false

    var body: some View {
        let bytes = isDownload ? timer.downloadBytes : timer.uploadBytes
        let seconds = timer.elapsed()
        let total = Text(ByteText.string(bytes)).numberFont(weight: weight)
        let average = Text("⌀ \(RateFormatter.formatRate(seconds >= 1 ? Double(bytes) / seconds : 0, useBits: useBits))")
            .numberFont(size: 11)
            .foregroundStyle(Palette.secondary)
        HStack(spacing: 6) {
            if isMirrored {
                average
                total
                RateArrow(isDownload: isDownload)
            } else {
                RateArrow(isDownload: isDownload)
                total.layoutPriority(1)
                if isSpread { Spacer(minLength: 0) }
                average.layoutPriority(1)
            }
        }
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

/// Download and upload as parts of one bar.
struct TimerShareBar: View {
    let height: CGFloat
    @ObservedObject private var timer = TrafficTimer.shared
    @Environment(\.appTheme) private var theme
    @Environment(\.mainWindowLook) private var look

    var body: some View {
        let total = Double(timer.downloadBytes) + Double(timer.uploadBytes)
        let share = total > 0 ? Double(timer.downloadBytes) / total : 0
        GeometryReader { geo in
            let gap: CGFloat = share > 0 && share < 1 ? 2 : 0
            let usable = max(geo.size.width - gap, 0)
            HStack(spacing: gap) {
                if total > 0 {
                    downloadAccentColor(for: theme).frame(width: usable * CGFloat(share))
                    uploadAccentColor(for: theme).frame(width: usable * CGFloat(1 - share))
                } else {
                    look.track
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct TimerFootnotes: View {
    /// One below the other, for a tile.
    var isStacked = false
    @ObservedObject private var timer = TrafficTimer.shared

    var body: some View {
        let total = Text("\(L10n.text("Total")) \(ByteText.string(timer.downloadBytes &+ timer.uploadBytes))")
        let start = timer.startedAt.map { Text(L10n.format("Since %@", Self.dateText($0))) }
        VStack(alignment: isStacked ? .leading : .trailing, spacing: 2) {
            if isStacked {
                total
                start
            } else {
                HStack(spacing: 8) {
                    total
                    Spacer(minLength: 0)
                    start
                }
            }
            if timer.state == .paused, let pausedAt = timer.pausedAt {
                Text("\(L10n.text("Paused at")) \(Self.dateText(pausedAt))")
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(Palette.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    private static func dateText(_ date: Date) -> String {
        dateFormatter.locale = AppLanguage.selected.locale
        return dateFormatter.string(from: date)
    }
}
