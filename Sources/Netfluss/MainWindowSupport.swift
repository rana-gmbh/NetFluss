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

// What the main window views have in common: the wording and the rules, so a
// view only decides how things look.

/// What the buttons in the main window do. The status bar controller fills these
/// in, since most of them close the popover first.
struct MainWindowActions {
    var togglePin: () -> Void = {}
    var showMenu: () -> Void = {}
    var showStatistics: () -> Void = {}
    var showSpeedTest: () -> Void = {}
    var showNetworkSlice: () -> Void = {}
    var showPreferences: () -> Void = {}
}

/// The main window in the view the user selected.
struct MainWindowView: View {
    static let classicWidth: CGFloat = 340

    let availableWidth: CGFloat
    let screenVisibleFrame: CGRect
    let isPinned: Bool
    let actions: MainWindowActions

    @AppStorage(MainWindowStyle.defaultsKey) private var styleName = MainWindowStyle.instrument.rawValue

    var body: some View {
        switch MainWindowStyle(rawValue: styleName) ?? .instrument {
        case .instrument:
            InstrumentView(
                availableWidth: availableWidth,
                screenVisibleFrame: screenVisibleFrame,
                isPinned: isPinned,
                actions: actions
            )
        case .quiet:
            QuietView(
                width: min(QuietView.width, availableWidth),
                screenVisibleFrame: screenVisibleFrame,
                isPinned: isPinned,
                actions: actions
            )
        case .tiles:
            TilesView(
                width: min(TilesView.width, availableWidth),
                screenVisibleFrame: screenVisibleFrame,
                isPinned: isPinned,
                actions: actions
            )
        case .classic:
            MenuBarView(
                preferredWidth: min(Self.classicWidth, availableWidth),
                screenVisibleFrame: screenVisibleFrame,
                isPinned: isPinned,
                onTogglePin: actions.togglePin,
                onShowMenu: actions.showMenu
            )
        }
    }

    /// Width of the selected view with the current settings.
    @MainActor
    static func contentWidth(availableWidth: CGFloat) -> CGFloat {
        switch MainWindowStyle.current {
        case .instrument: return InstrumentLayout.current(availableWidth: availableWidth).width
        case .quiet: return min(QuietView.width, availableWidth)
        case .tiles: return min(TilesView.width, availableWidth)
        case .classic: return min(classicWidth, availableWidth)
        }
    }
}

extension AdapterTotalsFilter {
    /// The adapters the main window lists, filtered and ordered by the settings.
    static func displayedAdapters(
        from adapters: [AdapterStatus],
        graceDeadlines: [String: Date],
        defaults: UserDefaults = .standard
    ) -> [AdapterStatus] {
        let visible = visibleAdapters(
            from: adapters,
            showOtherAdapters: defaults.bool(forKey: "showOtherAdapters"),
            showInactive: defaults.bool(forKey: "showInactive"),
            graceEnabled: defaults.bool(forKey: "adapterGracePeriodEnabled"),
            hidden: Set(defaults.stringArray(forKey: "hiddenAdapters") ?? []),
            graceDeadlines: graceDeadlines
        )
        let order = defaults.stringArray(forKey: "adapterOrder") ?? []
        guard !order.isEmpty else { return visible }
        let orderIndex = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return visible.sorted {
            let ai = orderIndex[$0.id] ?? Int.max
            let bi = orderIndex[$1.id] ?? Int.max
            return ai != bi ? ai < bi
                 : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// Total rates as the main window shows them.
    static func displayedTotals(
        from adapters: [AdapterStatus],
        graceDeadlines: [String: Date],
        defaults: UserDefaults = .standard
    ) -> RateTotals {
        totals(
            from: adapters,
            onlyVisible: defaults.bool(forKey: "totalsOnlyVisibleAdapters"),
            excludeTunnelAdapters: defaults.bool(forKey: "excludeTunnelAdaptersFromTotals"),
            showOtherAdapters: defaults.bool(forKey: "showOtherAdapters"),
            showInactive: defaults.bool(forKey: "showInactive"),
            graceEnabled: defaults.bool(forKey: "adapterGracePeriodEnabled"),
            hidden: Set(defaults.stringArray(forKey: "hiddenAdapters") ?? []),
            graceDeadlines: graceDeadlines
        )
    }
}

extension AdapterStatus {
    /// The user's own name, else the Wi-Fi network, else what macOS calls it.
    func title(customName: String?) -> String {
        if let customName, !customName.isEmpty { return customName }
        if type == .wifi, let wifiSSID, !wifiSSID.isEmpty { return wifiSSID }
        return displayName
    }

    var systemImage: String {
        switch type {
        case .wifi: return "wifi"
        case .ethernet: return "cable.connector"
        case .other: return "network"
        }
    }

    var linkText: String {
        switch type {
        case .wifi: return RateFormatter.formatMbps(wifiTxRateMbps)
        case .ethernet: return RateFormatter.formatLinkSpeed(linkSpeedBps, useBits: true)
        case .other: return ""
        }
    }

    var modeText: String {
        switch type {
        case .wifi:
            guard let wifiMode else { return "Wi-Fi" }
            if wifiMode.contains("6 GHz") { return "6 GHz" }
            if wifiMode.contains("5 GHz") { return "5 GHz" }
            if wifiMode.contains("2.4") { return "2.4 GHz" }
            return "Wi-Fi"
        case .ethernet:
            return "Ethernet"
        case .other:
            return ""
        }
    }

    static func customNames(in defaults: UserDefaults = .standard) -> [String: String] {
        guard let data = defaults.data(forKey: "adapterCustomNames") else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    /// Up tunnels that the VPN detector recognised as a VPN.
    static func activeVPNs(in adapters: [AdapterStatus], tunnels: Set<String>) -> [AdapterStatus] {
        adapters.filter { $0.type == .other && $0.isUp && $0.isTunnelInterface && tunnels.contains($0.id) }
    }
}

extension WifiNetwork {
    /// Applies the "show only X strongest" preference. Pinned and current rows
    /// always show; the limit caps the rest.
    static func displayed(_ networks: [WifiNetwork], limitEnabled: Bool, limit: Int) -> [WifiNetwork] {
        guard limitEnabled else { return networks }
        var remaining = max(1, limit)
        return networks.filter { network in
            if network.isPinned || network.isCurrent { return true }
            guard remaining > 0 else { return false }
            remaining -= 1
            return true
        }
    }

    /// 0…4 bars. RSSI is roughly -30 (excellent) to -90 (unusable).
    var signalBars: Int {
        guard isAvailable, let rssi else { return 0 }
        switch rssi {
        case (-52)...: return 4
        case (-67)...: return 3
        case (-77)...: return 2
        default: return 1
        }
    }
}

extension VPNManager {
    /// The profile the VPN section is about: the one picked there, else the one
    /// in use, else the first.
    func shownProfile(selected: UUID?) -> VPNProfile? {
        profiles.first { $0.id == selected }
            ?? profiles.first { $0.id == status.profileID }
            ?? profiles.first
    }

    /// Also true after a Disconnect that couldn't stop the tunnel, so the button
    /// stays Disconnect rather than starting a second connection.
    func isActive(_ profile: VPNProfile) -> Bool {
        status.profileID == profile.id && (status.state.isActive || stopFailed)
    }

    func statusText(for profile: VPNProfile) -> String {
        guard status.profileID == profile.id else { return L10n.text("Not connected") }
        switch status.state {
        case .idle: return L10n.text("Not connected")
        case .connecting: return L10n.text("Connecting…")
        case .reconnecting: return L10n.text("Reconnecting…")
        case .disconnecting: return L10n.text("Disconnecting…")
        case .connected: return L10n.text("Connected")
        case .failed: return L10n.text("Failed")
        }
    }

    /// NetFluss's own tunnel, for naming it in the route.
    var ownTunnel: (interface: String, name: String)? {
        guard status.state == .connected,
              let interface = status.tunnelInterface,
              let profile = profiles.first(where: { $0.id == status.profileID }) else { return nil }
        return (interface, profile.name)
    }
}

extension CountryFlag {
    static func countryName(for code: String) -> String? {
        guard code.count == 2 else { return nil }
        return AppLanguage.selected.locale.localizedString(forRegionCode: code.uppercased())
    }
}

/// Cumulative bytes, worded the same in every window.
enum ByteText {
    private static let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .decimal
        formatter.includesUnit = true
        formatter.isAdaptive = true
        formatter.zeroPadsFractionDigits = false
        return formatter
    }()

    static func string(_ bytes: UInt64) -> String {
        formatter.string(fromByteCount: Int64(clamping: bytes))
    }

    /// Three digits at most, for columns of numbers: 563 GB, 43.8 GB, 1.66 GB.
    static func short(_ bytes: UInt64) -> String {
        guard bytes > 0 else { return "0" }
        var unit: UInt64 = 1
        while bytes / unit >= 1000 { unit *= 10 }
        let (sum, overflow) = bytes.addingReportingOverflow(unit / 2)
        return string(overflow ? bytes : sum / unit * unit)
    }
}

/// One router's WAN traffic, whichever make it is.
struct RouterReading {
    struct Rate {
        let bytesPerSecond: Double
        /// 0 = unknown.
        let capacityBitsPerSecond: Double

        var fraction: Double {
            capacityBitsPerSecond > 0 ? min(1, bytesPerSecond * 8 / capacityBitsPerSecond) : 0
        }
    }

    let name: String
    let rates: (down: Rate, up: Rate)?
    let error: String?
    /// Shown while there are neither rates nor an error.
    let waitingText: String
}

extension NetworkMonitor {
    func routerReading(_ kind: RouterKind) -> RouterReading {
        func rates(_ rx: Double, _ tx: Double, _ down: Double, _ up: Double) -> (down: RouterReading.Rate, up: RouterReading.Rate) {
            (.init(bytesPerSecond: rx, capacityBitsPerSecond: down), .init(bytesPerSecond: tx, capacityBitsPerSecond: up))
        }
        let megabit = 1_000_000.0
        switch kind {
        case .fritzBox:
            return RouterReading(
                name: kind.name,
                rates: fritzBox.map { rates($0.rxRateBps, $0.txRateBps, Double(fritzBoxMaxDown), Double(fritzBoxMaxUp)) },
                error: fritzBoxError,
                waitingText: "Connecting…"
            )
        case .unifi:
            return RouterReading(
                name: kind.name,
                rates: unifi.map { rates($0.rxRateBps, $0.txRateBps, Double($0.maxDownstreamMbps) * megabit, Double($0.maxUpstreamMbps) * megabit) },
                error: unifiError,
                waitingText: "Connecting…"
            )
        case .openWRT:
            return RouterReading(
                name: kind.name,
                rates: openWRT.map { rates($0.rxRateBps, $0.txRateBps, Double($0.linkSpeedMbps) * megabit, Double($0.linkSpeedMbps) * megabit) },
                error: openWRTError,
                waitingText: "Gathering data…"
            )
        case .opnsense:
            return RouterReading(
                name: kind.name,
                rates: opnsense.map { rates($0.rxRateBps, $0.txRateBps, Double($0.linkSpeedMbps) * megabit, Double($0.linkSpeedMbps) * megabit) },
                error: opnsenseError,
                waitingText: "Gathering data…"
            )
        }
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
