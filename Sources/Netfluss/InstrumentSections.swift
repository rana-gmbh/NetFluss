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

/// One section in the Instrument view's columns.
struct InstrumentSection: View {
    let section: PopoverSection
    let actions: MainWindowActions

    var body: some View {
        switch section {
        case .adapters: AdaptersBlock()
        case .router: RouterBlock()
        case .topApps: TopAppsBlock()
        case .dns: DNSBlock()
        case .wifi: WifiBlock()
        case .vpn: VPNBlock()
        case .usage: UsageBlock()
        case .timer: TimerBlock()
        case .totals, .connection: EmptyView()   // across the top, see InstrumentView
        }
    }
}

// MARK: - Building blocks

private struct SectionBlock<Accessory: View, Content: View>: View {
    let title: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                accessory
            }
            .frame(minHeight: 16)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SectionBlock where Accessory == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

private struct RateArrow: View {
    let isDownload: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        Image(systemName: isDownload ? "arrow.down" : "arrow.up")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(isDownload ? downloadAccentColor(for: theme) : uploadAccentColor(for: theme))
            .frame(width: 10)
            .accessibilityLabel(L10n.text(isDownload ? "Download" : "Upload"))
    }
}

/// Draws the label and nothing else. `.plain` also fades a disabled button,
/// which would dim the selected row of a list.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct SmallIconButton: View {
    let symbol: String
    let name: String
    var tint: Color = Palette.secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .iconButton(name)
    }
}

private struct NoticeText: View {
    let text: String
    var isWarning = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if isWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.amber)
            }
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LinkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LText(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.accent)
        }
        .buttonStyle(QuietButtonStyle())
    }
}

private struct ThinBar: View {
    let fraction: Double
    let color: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private extension View {
    func rateFont(_ size: CGFloat = 11) -> some View {
        font(.system(size: size, design: .monospaced)).lineLimit(1)
    }

    /// Lets a row's highlight reach past the text column on both sides.
    func rowBackground(isOn: Bool) -> some View {
        background(
            isOn ? Palette.selection : .clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
    }
}

// MARK: - Adapters

private struct AdaptersBlock: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false

    var body: some View {
        let adapters = AdapterTotalsFilter.displayedAdapters(
            from: monitor.adapters,
            graceDeadlines: monitor.adapterGraceDeadlines
        )
        let names = AdapterStatus.customNames()
        SectionBlock(title: L10n.text("Adapters")) {
            if adapters.isEmpty {
                NoticeText(text: L10n.text("No active adapters"))
            } else {
                VStack(spacing: 0) {
                    ForEach(adapters) { adapter in
                        AdapterLine(
                            adapter: adapter,
                            title: adapter.title(customName: names[adapter.id]),
                            useBits: useBits,
                            isReconnecting: monitor.reconnectingAdapters.contains(adapter.id),
                            onReconnect: adapter.type != .other ? { monitor.reconnect(adapter: adapter) } : nil
                        )
                    }
                }
            }
        }
    }
}

private struct AdapterLine: View {
    let adapter: AdapterStatus
    let title: String
    let useBits: Bool
    let isReconnecting: Bool
    let onReconnect: (() -> Void)?

    @State private var showsDetail = false

    private var linkDescription: String {
        // "Ethernet" next to an Ethernet adapter's name says nothing new.
        let parts = adapter.type == .ethernet ? [adapter.linkText] : [adapter.modeText, adapter.linkText]
        return parts.filter { !$0.isEmpty && $0 != "—" }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: adapter.systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(adapter.isUp ? Palette.ink : Palette.marker)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(adapter.isUp ? Palette.ink : Palette.secondary)
                    .lineLimit(1)
                    .help(title)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    if adapter.type == .wifi, let detail = adapter.wifiDetail {
                        SmallIconButton(symbol: "info.circle", name: "Wi-Fi Details") { showsDetail.toggle() }
                            .popover(isPresented: $showsDetail) {
                                WifiDetailPopover(detail: detail, ssid: adapter.wifiSSID, txRate: adapter.wifiTxRateMbps)
                            }
                    }
                    if let onReconnect {
                        if isReconnecting {
                            ProgressView().controlSize(.small).frame(width: 24, height: 24)
                        } else {
                            SmallIconButton(symbol: "arrow.triangle.2.circlepath", name: "Reconnect", action: onReconnect)
                        }
                    }
                }
                .padding(.trailing, -5)
            }
            .frame(height: 24)
            HStack(spacing: 9) {
                rate(adapter.rxRateBps, isDownload: true)
                rate(adapter.txRateBps, isDownload: false)
                Spacer(minLength: 0)
                Text(linkDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(height: 16)
        }
        .padding(.top, 3)
        .padding(.bottom, 7)
    }

    private func rate(_ value: Double, isDownload: Bool) -> some View {
        HStack(spacing: 4) {
            RateArrow(isDownload: isDownload)
            Text(RateFormatter.formatRate(value, useBits: useBits)).rateFont()
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Router

private struct RouterBlock: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            ForEach(RouterKind.enabled()) { kind in
                let reading = monitor.routerReading(kind)
                SectionBlock(title: reading.name) {
                    if let rates = reading.rates {
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 0) {
                            meter(rates.down, isDownload: true)
                            meter(rates.up, isDownload: false)
                        }
                    } else if reading.error == nil {
                        NoticeText(text: L10n.text(reading.waitingText))
                    }
                    if let error = reading.error {
                        NoticeText(text: error, isWarning: true)
                    }
                }
            }
        }
    }

    private func meter(_ rate: RouterReading.Rate, isDownload: Bool) -> some View {
        GridRow {
            RateArrow(isDownload: isDownload)
            Text(RateFormatter.formatRate(rate.bytesPerSecond, useBits: useBits))
                .rateFont()
                .frame(width: 70, alignment: .leading)
            if rate.capacityBitsPerSecond > 0 {
                ThinBar(
                    fraction: rate.fraction,
                    color: isDownload ? downloadAccentColor(for: theme) : uploadAccentColor(for: theme),
                    height: 3
                )
                Text(RateFormatter.formatCapacity(bitsPerSecond: rate.capacityBitsPerSecond, useBits: useBits))
                    .rateFont()
                    .foregroundStyle(Palette.secondary)
                    .gridColumnAlignment(.trailing)
            }
        }
        .frame(height: 20)
    }
}

// MARK: - Top Apps

private struct TopAppsBlock: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    private static let rateWidth: CGFloat = 68

    var body: some View {
        let apps = monitor.topApps
        let busiest = apps.map { $0.rxRateBps + $0.txRateBps }.max() ?? 0
        SectionBlock(title: L10n.text("Top Apps")) {
            if !apps.isEmpty {
                HStack(spacing: 0) {
                    RateArrow(isDownload: true).frame(width: Self.rateWidth, alignment: .trailing)
                    RateArrow(isDownload: false).frame(width: Self.rateWidth, alignment: .trailing)
                }
            }
        } content: {
            VStack(spacing: 0) {
                if apps.isEmpty {
                    NoticeText(text: L10n.text("Gathering data…"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(apps) { app in
                    HStack(spacing: 0) {
                        Text(app.name)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(app.name)
                        Spacer(minLength: 6)
                        Text(RateFormatter.formatRate(app.rxRateBps, useBits: useBits))
                            .rateFont()
                            .frame(width: Self.rateWidth, alignment: .trailing)
                        Text(RateFormatter.formatRate(app.txRateBps, useBits: useBits))
                            .rateFont()
                            .frame(width: Self.rateWidth, alignment: .trailing)
                    }
                    .frame(height: 23)
                    .accessibilityElement(children: .combine)
                    ThinBar(
                        fraction: busiest > 0 ? (app.rxRateBps + app.txRateBps) / busiest : 0,
                        color: downloadAccentColor(for: theme),
                        height: 2
                    )
                }
            }
            // Room for five rows, so apps coming and going don't move the rest.
            .frame(height: 125, alignment: .top)
            .clipped()
        }
    }
}

// MARK: - DNS

private struct DNSBlock: View {
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        SectionBlock(title: L10n.text("DNS")) {
            if monitor.dnsChanging {
                ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 16, height: 16)
            }
        } content: {
            VStack(spacing: 0) {
                ForEach(NetworkMonitor.allDNSPresets()) { preset in
                    row(preset)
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

    private func isAwaitingUser(_ preset: DNSPreset) -> Bool {
        guard let pending = monitor.encryptedDNSStatus.awaitingUser else { return false }
        return preset.target == pending.target
    }

    private func row(_ preset: DNSPreset) -> some View {
        let isActive = monitor.activeDNSPresetID == preset.id
        let isAwaiting = isAwaitingUser(preset)
        let isUnavailable = preset.isEncrypted && monitor.encryptedDNSStatus == .unavailable
        let address = preset.transport?.endpoint
            ?? (preset.servers.isEmpty ? L10n.text("Automatic (DHCP)") : preset.servers.joined(separator: ", "))

        return Button {
            if isAwaiting {
                EncryptedDNSController.openSystemSettings()
            } else {
                monitor.applyDNS(preset: preset)
            }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    if isActive {
                        Circle().fill(Palette.accent)
                    } else {
                        Circle().strokeBorder(isAwaiting ? Palette.amber : Palette.marker, lineWidth: 1.5)
                    }
                }
                .frame(width: 10, height: 10)
                .padding(.horizontal, 2)
                Text(preset.name)
                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                    .lineLimit(1)
                    .layoutPriority(1)
                if let transport = preset.transport {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(Palette.secondary)
                        .accessibilityLabel(Text(transport.shortName))
                }
                Spacer(minLength: 0)
                Group {
                    if isAwaiting {
                        LText("Switch on in System Settings").foregroundStyle(Palette.amber)
                    } else if isUnavailable {
                        LText("Needs the signed app")
                    } else {
                        // "Automatic (DHCP)" next to a preset of that name.
                        Text(preset.servers.first ?? preset.transport?.endpoint ?? "")
                            .truncationMode(.middle)
                    }
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .rowBackground(isOn: isActive)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .disabled(isActive || monitor.dnsChanging || isUnavailable)
        .opacity(isUnavailable ? 0.55 : 1)
        .help(address)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .padding(.horizontal, -8)
    }
}

// MARK: - Wi-Fi

private struct WifiBlock: View {
    @EnvironmentObject private var wifi: WifiManager
    @AppStorage("wifiLimitEnabled") private var limitEnabled = false
    @AppStorage("wifiLimitCount") private var limitCount = 10
    @State private var detailNetworkID: String?
    @State private var showsAll = false

    /// Rows before "Show all", unless the user set a limit of their own.
    private static let collapsedCount = 6

    var body: some View {
        SectionBlock(title: L10n.text("Wi-Fi Networks")) {
            if wifi.connectingTo != nil {
                ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 16, height: 16)
            }
        } content: {
            if !wifi.hasWifi {
                NoticeText(text: L10n.text("No Wi-Fi adapter found."))
            } else if wifi.locationStatus == .denied {
                NoticeText(text: L10n.text("Location access is required to list nearby Wi-Fi networks. macOS uses the same restriction in System Settings → Wi-Fi."))
                LinkButton(title: "Open Location Settings…") { wifi.openLocationSettings() }
            } else if wifi.networks.isEmpty {
                NoticeText(text: L10n.text(wifi.locationStatus == .notDetermined ? "Waiting for Location permission…" : "Scanning for networks…"))
            } else {
                networkList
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
    private var networkList: some View {
        let all = WifiNetwork.displayed(wifi.networks, limitEnabled: limitEnabled, limit: limitCount)
        let collapsed = WifiNetwork.displayed(all, limitEnabled: true, limit: Self.collapsedCount)
        let canCollapse = !limitEnabled && collapsed.count < all.count
        VStack(spacing: 0) {
            ForEach(canCollapse && !showsAll ? collapsed : all) { network in
                WifiLine(
                    network: network,
                    isConnecting: wifi.connectingTo == network.ssid,
                    isAnyConnecting: wifi.connectingTo != nil,
                    isDetailShown: Binding(
                        get: { detailNetworkID == network.id },
                        set: { detailNetworkID = $0 ? network.id : nil }
                    ),
                    onSelect: { wifi.connect(to: network) },
                    onTogglePin: { wifi.togglePin(network) }
                )
            }
        }
        if canCollapse {
            Button {
                showsAll.toggle()
            } label: {
                Text(showsAll ? L10n.text("Show fewer") : L10n.format("Show all %ld networks", all.count))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.accent)
            }
            .buttonStyle(QuietButtonStyle())
        }
    }
}

private struct WifiLine: View {
    let network: WifiNetwork
    let isConnecting: Bool
    let isAnyConnecting: Bool
    @Binding var isDetailShown: Bool
    let onSelect: () -> Void
    let onTogglePin: () -> Void

    private var detail: String {
        guard network.isAvailable else { return L10n.text("Not available") }
        return [network.band, network.rssi.map { "\($0) dBm" }].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onSelect) {
                HStack(spacing: 9) {
                    SignalBars(level: network.signalBars, color: network.isCurrent ? Palette.accent : Palette.ink)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 5) {
                            Text(network.ssid)
                                .font(.system(size: 12, weight: network.isCurrent ? .semibold : .regular))
                                .foregroundStyle(network.isAvailable ? Palette.ink : Palette.secondary)
                                .lineLimit(1)
                            if network.isSecured {
                                Image(systemName: "lock.fill").font(.system(size: 8.5)).foregroundStyle(Palette.secondary)
                            }
                            if network.isSaved, !network.isCurrent {
                                Image(systemName: "star.fill").font(.system(size: 8.5)).foregroundStyle(Palette.secondary)
                            }
                        }
                        .frame(height: 15)
                        Text(detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                            .frame(height: 13)
                    }
                    Spacer(minLength: 0)
                    if isConnecting {
                        ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 14, height: 14)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 35)
                .rowBackground(isOn: network.isCurrent)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .disabled(network.isCurrent || isAnyConnecting)
            .accessibilityAddTraits(network.isCurrent ? .isSelected : [])

            SmallIconButton(
                symbol: network.isPinned ? "pin.fill" : "pin",
                name: network.isPinned ? "Unpin" : "Pin to top",
                tint: network.isPinned ? Palette.accent : Palette.secondary,
                action: onTogglePin
            )
            SmallIconButton(symbol: "info.circle", name: "Wi-Fi Details") { isDetailShown.toggle() }
                .popover(isPresented: $isDetailShown) {
                    WifiScanDetailPopover(network: network)
                }
        }
        .padding(.leading, -8)
        .padding(.trailing, -5)
    }
}

private struct SignalBars: View {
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

// MARK: - VPN

private struct VPNBlock: View {
    @EnvironmentObject private var vpn: VPNManager
    @EnvironmentObject private var monitor: NetworkMonitor
    @State private var selectedProfileID: UUID?

    var body: some View {
        SectionBlock(title: "VPN") {
            if let profile = vpn.shownProfile(selected: selectedProfileID) {
                content(for: profile)
            } else {
                NoticeText(text: L10n.text("No VPN profiles. Add one in Preferences → VPN."))
            }
        }
    }

    @ViewBuilder
    private func content(for profile: VPNProfile) -> some View {
        let isActive = vpn.isActive(profile)
        let isConnected = isActive && vpn.status.state == .connected

        if vpn.profiles.count > 1 || profile.servers.count > 1 {
            HStack(spacing: 6) {
                if vpn.profiles.count > 1 {
                    SelectBox(name: "Profiles", title: profile.name) {
                        Picker("", selection: Binding(get: { profile.id }, set: { selectedProfileID = $0 })) {
                            ForEach(vpn.profiles) { Text($0.name).tag($0.id) }
                        }
                    }
                }
                if profile.servers.count > 1 {
                    let index = profile.selectedServerIndex
                    SelectBox(name: "Server", title: profile.servers.indices.contains(index) ? profile.servers[index].label : "") {
                        Picker("", selection: Binding(get: { index }, set: { vpn.selectServer($0, for: profile) })) {
                            ForEach(Array(profile.servers.enumerated()), id: \.offset) { offset, server in
                                Text(server.label).tag(offset)
                            }
                        }
                    }
                    .disabled(isActive)
                }
            }
        }

        HStack(spacing: 8) {
            Circle().fill(statusColor(for: profile)).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 0) {
                Text(vpn.profiles.count > 1 || profile.servers.count > 1
                    ? vpn.statusText(for: profile)
                    : "\(profile.name) · \(vpn.statusText(for: profile))")
                    .font(.system(size: 12))
                    .foregroundStyle(isActive ? Palette.ink : Palette.secondary)
                if isConnected, let address = vpn.status.assignedIP {
                    Text(L10n.format("Tunnel %@", address))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.secondary)
                }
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
            .buttonStyle(QuietButtonStyle())
            .disabled(vpn.status.state.isBusy)
            .opacity(vpn.status.state.isBusy ? 0.5 : 1)
        }
        .frame(minHeight: 34)

        if isConnected {
            // Exit location, from the public address lookup made on connect.
            let place = [
                CountryFlag.emoji(for: monitor.externalIPCountryCode),
                CountryFlag.countryName(for: monitor.externalIPCountryCode),
                monitor.externalIP == "—" ? nil : monitor.externalIP
            ].compactMap { $0 }.joined(separator: "  ")
            if !place.isEmpty {
                Text(place)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        if vpn.status.profileID == profile.id, case .failed(let message) = vpn.status.state {
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(Palette.red)
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func statusColor(for profile: VPNProfile) -> Color {
        guard vpn.status.profileID == profile.id else { return Palette.marker }
        switch vpn.status.state {
        case .connected: return Palette.accent
        case .connecting, .reconnecting, .disconnecting: return Palette.amber
        case .failed: return Palette.red
        case .idle: return Palette.marker
        }
    }
}

extension View {
    /// The raised box of buttons and pop-up menus.
    func controlBox() -> some View {
        background(Palette.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Palette.controlBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
    }
}

/// A pop-up menu that takes the width it is given.
struct SelectBox<Choices: View>: View {
    let name: String
    let title: String
    @ViewBuilder let choices: Choices
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            choices
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.leading, 9)
            .padding(.trailing, 7)
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .controlBox()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(L10n.text(name))
        .accessibilityValue(title)
    }
}

// MARK: - Data Usage

private struct UsageBlock: View {
    @EnvironmentObject private var statistics: StatisticsManager

    var body: some View {
        let summary = statistics.usageSummary
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 0) {
            GridRow {
                LText("Data Usage")
                    .font(.system(size: 11, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LText("Today").font(.system(size: 11, weight: .medium))
                LText("This Month").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            .frame(height: 22)
            row("Download", isDownload: true, today: summary.today.downloadBytes, month: summary.month.downloadBytes)
            row("Upload", isDownload: false, today: summary.today.uploadBytes, month: summary.month.uploadBytes)
            Palette.line
                .frame(height: 1)
                .gridCellUnsizedAxes(.horizontal)
            row("Total", isDownload: nil, today: summary.today.totalBytes, month: summary.month.totalBytes)
        }
    }

    private func row(_ title: String, isDownload: Bool?, today: UInt64, month: UInt64) -> some View {
        let weight: Font.Weight = isDownload == nil ? .semibold : .regular
        return GridRow {
            HStack(spacing: 6) {
                if let isDownload { RateArrow(isDownload: isDownload) }
                LText(title).font(.system(size: 12, weight: weight))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(ByteText.string(today)).font(.system(size: 11, weight: weight, design: .monospaced))
            Text(ByteText.string(month)).font(.system(size: 11, weight: weight, design: .monospaced))
        }
        .lineLimit(1)
        .frame(height: 22)
    }
}

// MARK: - Traffic Timer

private struct TimerBlock: View {
    @ObservedObject private var timer = TrafficTimer.shared
    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        SectionBlock(title: L10n.text("Traffic Timer")) {
            if timer.state != .idle {
                HStack(spacing: 5) {
                    Circle()
                        .fill(timer.state == .running ? Palette.accent : Palette.amber)
                        .frame(width: 6, height: 6)
                    LText(timer.state == .running ? "Running" : "Paused")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.secondary)
                }
            }
        } content: {
            HStack(spacing: 8) {
                clock.frame(maxWidth: .infinity, alignment: .leading)
                Button(action: timer.reset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 13))
                        .frame(width: 32, height: 32)
                        .controlBox()
                }
                .buttonStyle(QuietButtonStyle())
                .iconButton("Reset")
                .disabled(timer.state == .idle)
                .opacity(timer.state == .idle ? 0.45 : 1)
                Button(action: timer.toggle) {
                    Image(systemName: timer.state == .running ? "pause.fill" : "play.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.onAccent)
                        .frame(width: 32, height: 32)
                        .background(Palette.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle())
                .iconButton(timer.state == .running ? "Pause" : timer.state == .paused ? "Resume" : "Start")
            }
            traffic.padding(.top, 2)
            shareBar.padding(.vertical, 2)
            footnotes
        }
    }

    @ViewBuilder
    private var clock: some View {
        if let since = timer.runningSince {
            // Tick on whole elapsed seconds, counting the fraction banked before
            // a pause, so the display never skips one.
            let fraction = timer.accumulated.truncatingRemainder(dividingBy: 1)
            TimelineView(.periodic(from: since.addingTimeInterval(1 - fraction), by: 1)) { context in
                clockText(timer.elapsed(at: context.date))
            }
        } else {
            clockText(timer.elapsed())
        }
    }

    private func clockText(_ elapsed: TimeInterval) -> some View {
        Text(TrafficTimerSection.clockText(elapsed))
            .font(.system(size: 30, design: .monospaced))
            .tracking(-1.2)
            .foregroundStyle(timer.state == .running ? Palette.ink : Palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(height: 38)
    }

    private var traffic: some View {
        let seconds = timer.elapsed()
        func row(_ bytes: UInt64, isDownload: Bool) -> some View {
            HStack(spacing: 6) {
                RateArrow(isDownload: isDownload)
                Text(ByteText.string(bytes)).rateFont()
                Spacer(minLength: 0)
                Text("⌀ \(RateFormatter.formatRate(seconds >= 1 ? Double(bytes) / seconds : 0, useBits: useBits))")
                    .rateFont()
                    .foregroundStyle(Palette.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        return VStack(spacing: 3) {
            row(timer.downloadBytes, isDownload: true)
            row(timer.uploadBytes, isDownload: false)
        }
    }

    private var shareBar: some View {
        let total = Double(timer.downloadBytes) + Double(timer.uploadBytes)
        let share = total > 0 ? Double(timer.downloadBytes) / total : 0
        return GeometryReader { geo in
            let gap: CGFloat = share > 0 && share < 1 ? 2 : 0
            let usable = max(geo.size.width - gap, 0)
            HStack(spacing: gap) {
                if total > 0 {
                    downloadAccentColor(for: theme).frame(width: usable * CGFloat(share))
                    uploadAccentColor(for: theme).frame(width: usable * CGFloat(1 - share))
                } else {
                    Palette.track
                }
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private var footnotes: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 8) {
                Text("\(L10n.text("Total")) \(ByteText.string(timer.downloadBytes &+ timer.uploadBytes))")
                Spacer(minLength: 0)
                if let startedAt = timer.startedAt {
                    Text(L10n.format("Since %@", Self.dateText(startedAt)))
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
