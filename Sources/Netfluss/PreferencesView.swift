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
import ServiceManagement
import SwiftUI

private let colorOptions: [(id: String, label: String)] = [
    ("system", "System default"),
    ("green", "Green"), ("blue", "Blue"), ("orange", "Orange"),
    ("teal", "Teal"), ("purple", "Purple"), ("pink", "Pink"), ("white", "White"), ("black", "Black")
]

private let appearanceControlWidth: CGFloat = 340

private func swatchColor(_ name: String) -> Color {
    switch name {
    case "green":  return .green
    case "blue":   return .blue
    case "orange": return .orange
    case "yellow": return .yellow
    case "teal":   return .teal
    case "purple": return .purple
    case "pink":   return .pink
    case "white":  return Color(.white)
    case "black":  return Color(.black)
    case "system": return Color(nsColor: .labelColor)
    default:       return .primary
    }
}

struct ColorSwatchPicker: View {
    @Binding var selection: String
    @Binding var customHex: String
    @State private var isShowingCustomPicker = false

    private var customColorBinding: Binding<Color> {
        Binding(
            get: {
                if let color = NSColor(hex: customHex) {
                    return Color(nsColor: color)
                }
                return swatchColor(selection)
            },
            set: { newColor in
                guard let hex = NSColor(newColor).usingColorSpace(.deviceRGB)?.rgbHexString else { return }
                customHex = hex
                selection = "custom"
            }
        )
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(colorOptions, id: \.id) { option in
                Button {
                    selection = option.id
                } label: {
                    ZStack {
                        if option.id == "system" {
                            // Transparent swatch with a grey border + an "auto"
                            // glyph, so it is not mistaken for the Black option.
                            Circle()
                                .fill(Color.clear)
                                .frame(width: 18, height: 18)
                            Circle()
                                .strokeBorder(.secondary.opacity(0.5), lineWidth: 1)
                                .frame(width: 18, height: 18)
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        } else {
                            Circle()
                                .fill(swatchColor(option.id))
                                .frame(width: 18, height: 18)
                        }
                        if selection == option.id {
                            Circle()
                                .strokeBorder(.white.opacity(0.9), lineWidth: 2)
                                .frame(width: 18, height: 18)
                            Circle()
                                .strokeBorder(.primary.opacity(0.3), lineWidth: 0.5)
                                .frame(width: 18, height: 18)
                        }
                    }
                }
                .buttonStyle(.borderless)
                .help(L10n.text(option.label))
            }

            Button {
                isShowingCustomPicker = true
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            AngularGradient(
                                colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red],
                                center: .center
                            )
                        )
                        .frame(width: 18, height: 18)
                    Circle()
                        .strokeBorder(selection == "custom" ? .white.opacity(0.9) : .primary.opacity(0.18), lineWidth: selection == "custom" ? 2 : 1)
                        .frame(width: 18, height: 18)
                    if selection == "custom" {
                        Circle()
                            .strokeBorder(.primary.opacity(0.3), lineWidth: 0.5)
                            .frame(width: 18, height: 18)
                    }
                }
            }
            .buttonStyle(.borderless)
            .help("Custom color")
            .popover(isPresented: $isShowingCustomPicker, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Custom Color")
                        .font(.headline)
                    ColorPicker("Choose color", selection: customColorBinding, supportsOpacity: false)
                    HStack {
                        Spacer()
                        Button("Done") {
                            isShowingCustomPicker = false
                        }
                    }
                }
                .padding(12)
                .frame(width: 190)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct TrailingPreferenceControl<Content: View>: View {
    let width: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 12)
            content()
                .frame(width: width, alignment: .trailing)
        }
    }
}

struct ThemeChip: View {
    let theme: AppTheme
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 3) {
                Circle()
                    .fill(theme.downloadColor)
                    .frame(width: 8, height: 8)
                Circle()
                    .fill(theme.uploadColor)
                    .frame(width: 8, height: 8)
            }
            Text(theme.displayName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.textPrimary ?? .primary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(theme.backgroundColor ?? Color(NSColor.windowBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isSelected ? 2 : 1)
        )
    }
}

enum PreferencePane: String, CaseIterable, Identifiable {
    case general
    case adapters
    case statistics
    case appearance
    case topApps
    case dns
    case wifi
    case vpn
    case router

    var id: Self { self }

    var title: String {
        switch self {
        case .general:
            return "General"
        case .adapters:
            return "Adapters"
        case .statistics:
            return "Statistics"
        case .appearance:
            return "Appearance"
        case .topApps:
            return "Top Apps"
        case .dns:
            return "DNS"
        case .wifi:
            return "Wi-Fi"
        case .vpn:
            return "VPN"
        case .router:
            return "Router"
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape"
        case .adapters:
            return "network"
        case .statistics:
            return "chart.bar.xaxis"
        case .appearance:
            return "paintpalette"
        case .topApps:
            return "list.number"
        case .dns:
            return "server.rack"
        case .wifi:
            return "wifi"
        case .vpn:
            return "lock.shield"
        case .router:
            return "wifi.router"
        }
    }
}

/// Explanatory text under a preference row.
///
/// These are plain `Text` inside a `Form`, which truncates to a single line
/// instead of wrapping — several explanations were being cut off mid-sentence
/// with an ellipsis. `fixedSize` lets the text claim the height it needs, and
/// the tooltip covers what a narrow window or a longer translation can still
/// clip.
private struct PreferenceNote: View {
    @AppStorage("appLanguage") private var appLanguage: String = AppLanguage.system.rawValue
    private let key: String

    init(_ key: String) {
        self.key = key
    }

    var body: some View {
        let language = AppLanguage.current(from: appLanguage)
        let text = NSLocalizedString(key, bundle: language.bundle, value: key, comment: "")
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(text)
    }
}

private extension View {
    /// Same treatment for status and error lines, whose text is computed rather
    /// than looked up — those are exactly the ones that run long.
    func preferenceNote(fullText: String) -> some View {
        fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(fullText)
    }
}

struct PreferencesView: View {
    @AppStorage("refreshInterval") private var refreshInterval: Double = 1.0
    @AppStorage("showInactive") private var showInactive: Bool = false
    @AppStorage("showOtherAdapters") private var showOtherAdapters: Bool = false
    @AppStorage("useBits") private var useBits: Bool = false
    @AppStorage("showTopApps") private var showTopApps: Bool = false
    @AppStorage("uploadColor") private var uploadColor: String = "green"
    @AppStorage("uploadColorHex") private var uploadColorHex: String = ""
    @AppStorage("downloadColor") private var downloadColor: String = "blue"
    @AppStorage("downloadColorHex") private var downloadColorHex: String = ""
    @AppStorage("menuBarUploadTextColor") private var menuBarUploadTextColor: String = "green"
    @AppStorage("menuBarUploadTextColorHex") private var menuBarUploadTextColorHex: String = ""
    @AppStorage("menuBarDownloadTextColor") private var menuBarDownloadTextColor: String = "blue"
    @AppStorage("menuBarDownloadTextColorHex") private var menuBarDownloadTextColorHex: String = ""
    @AppStorage("menuBarFontSize") private var menuBarFontSize: Double = 10.0
    @AppStorage("menuBarFontDesign") private var menuBarFontDesign: String = "monospaced"
    @AppStorage("menuBarMode") private var menuBarMode: String = "rates"
    @AppStorage("menuBarIconSymbol") private var menuBarIconSymbol: String = "network"
    @AppStorage("menuBarPinnedUnit") private var menuBarPinnedUnit: String = "auto"
    @AppStorage("menuBarDecimals") private var menuBarDecimals: Int = 0
    @AppStorage("menuBarVPNIndicator") private var menuBarVPNIndicator: String = "off"
    @AppStorage("menuBarVPNIndicatorColor") private var menuBarVPNIndicatorColor: String = "green"
    @AppStorage("menuBarVPNIndicatorColorHex") private var menuBarVPNIndicatorColorHex: String = ""
    @AppStorage("menuBarVPNShowWhenOff") private var menuBarVPNShowWhenOff: Bool = true
    @AppStorage("menuBarVPNIndicatorSize") private var menuBarVPNIndicatorSize: Double = 14
    @AppStorage("menuBarRateAlignment") private var menuBarRateAlignment: String = "center"
    @AppStorage("menuBarShowCountryFlag") private var menuBarShowCountryFlag: Bool = false
    @AppStorage("menuBarLinkIndicator") private var menuBarLinkIndicator: Bool = false
    @AppStorage("menuBarLinkCheckInternet") private var menuBarLinkCheckInternet: Bool = true
    @AppStorage("menuBarLinkProbeURL") private var menuBarLinkProbeURL: String = ""
    @AppStorage("menuBarLinkColorOnline") private var menuBarLinkColorOnline: String = "green"
    @AppStorage("menuBarLinkColorOnlineHex") private var menuBarLinkColorOnlineHex: String = ""
    @AppStorage("menuBarLinkColorLimited") private var menuBarLinkColorLimited: String = "orange"
    @AppStorage("menuBarLinkColorLimitedHex") private var menuBarLinkColorLimitedHex: String = ""
    @AppStorage("menuBarLinkColorOffline") private var menuBarLinkColorOffline: String = "red"
    @AppStorage("menuBarLinkColorOfflineHex") private var menuBarLinkColorOfflineHex: String = ""
    @AppStorage("menuBarCountryFlagOnlyWithVPN") private var menuBarCountryFlagOnlyWithVPN: Bool = false
    @AppStorage("connectionStatusMode") private var connectionStatusMode: String = "flow"
    @AppStorage("totalsOnlyVisibleAdapters") private var totalsOnlyVisibleAdapters: Bool = false
    @AppStorage("excludeTunnelAdaptersFromTotals") private var excludeTunnelAdaptersFromTotals: Bool = false
    @AppStorage("adapterGracePeriodEnabled") private var adapterGracePeriodEnabled: Bool = false
    @AppStorage("adapterGracePeriodSeconds") private var adapterGracePeriodSeconds: Double = 3.0
    @AppStorage("topAppsGracePeriodEnabled") private var topAppsGracePeriodEnabled: Bool = false
    @AppStorage("topAppsGracePeriodSeconds") private var topAppsGracePeriodSeconds: Double = 3.0
    @AppStorage("excludeLocalNetworkTraffic") private var excludeLocalNetworkTraffic: Bool = false
    @AppStorage("collectStatistics") private var collectStatistics: Bool = false
    @AppStorage("collectAppStatistics") private var collectAppStatistics: Bool = true
    @AppStorage("collectProxyNodeStatistics") private var collectProxyNodeStatistics: Bool = false
    @AppStorage("clashAPIHost") private var clashAPIHost: String = ""
    @AppStorage("showUsageSummary") private var showUsageSummary: Bool = false
    @AppStorage("externalIPv6") private var externalIPv6: Bool = false
    @AppStorage("showDNSSwitcher") private var showDNSSwitcher: Bool = false
    @AppStorage("menuBarResolverColor") private var menuBarResolverColor: String = "system"
    @AppStorage("menuBarResolverColorHex") private var menuBarResolverColorHex: String = ""
    @AppStorage("dnsAutoSwitchEnabled") private var dnsAutoSwitchEnabled: Bool = false
    @AppStorage("dnsRuleFallbackPresetID") private var dnsRuleFallbackPresetID: String = ""
    @AppStorage("menuBarShowResolver") private var menuBarShowResolver: Bool = false
    @AppStorage("showWifiSwitcher") private var showWifiSwitcher: Bool = false
    @AppStorage("wifiLimitEnabled") private var wifiLimitEnabled: Bool = false
    @AppStorage("wifiLimitCount") private var wifiLimitCount: Int = 10
    @AppStorage("fritzBoxEnabled") private var fritzBoxEnabled: Bool = false
    @AppStorage("fritzBoxHost") private var fritzBoxHost: String = ""
    @AppStorage("unifiEnabled") private var unifiEnabled: Bool = false
    @AppStorage("unifiHost") private var unifiHost: String = ""
    @AppStorage("unifiUseAPIKey") private var unifiUseAPIKey: Bool = false
    @AppStorage("openWRTEnabled") private var openWRTEnabled: Bool = false
    @AppStorage("openWRTHost") private var openWRTHost: String = ""
    @AppStorage("opnsenseEnabled") private var opnsenseEnabled: Bool = false
    @AppStorage("opnsenseHost") private var opnsenseHost: String = ""
    @AppStorage("lookUpPublicIP") private var lookUpPublicIP: Bool = true
    @AppStorage("automaticUpdateChecksEnabled") private var automaticUpdateChecksEnabled: Bool = true
    @AppStorage("appLanguage") private var appLanguage: String = AppLanguage.system.rawValue
    @State private var hiddenAdapters: Set<String> = []
    @State private var adapterNames: [String: String] = [:]
    @State private var adapterOrder: [String] = []
    @State private var draggingID: String? = nil
    @State private var dragBaseOrder: [String] = []
    @State private var renamingAdapter: AdapterStatus? = nil
    @State private var launchAtLoginState: LaunchAtLoginState = .off
    @State private var launchAtLoginError: String?
    @State private var hiddenApps: [String] = []
    @State private var showHiddenAppsSheet = false
    @State private var customDNSPresets: [DNSPreset] = []
    @State private var dnsRules: [DNSRule] = []
    /// Bumped after a built-in is renamed; the names live in UserDefaults, not
    /// in @State, so the list needs a nudge to redraw.
    @State private var dnsPresetRenameTick: UInt = 0
    @State private var hiddenDNSPresets: Set<String> = []
    @State private var dnsPresetOrder: [String] = []
    @State private var dnsDraggingID: String? = nil
    @State private var dnsDragBaseOrder: [String] = []
    @State private var selectedPane: PreferencePane = .general
    @State private var searchText = ""
    // "Credentials configured?" flags — cached in state so the keychain
    // (SecItemCopyMatching, a disk+securityd hit) isn't queried in `body`, which
    // re-evaluates every monitor tick while Preferences is open.
    @State private var unifiConfigured = false
    @State private var openWRTConfigured = false
    @State private var clashSecretConfigured = false
    @State private var clashTestInFlight = false
    @State private var clashTestStatus: String?
    @State private var clashTestSucceeded = false
    @State private var opnsenseConfigured = false

    @EnvironmentObject private var monitor: PreferencesNetworkState

    var body: some View {
        VStack(spacing: 0) {
            preferencesToolbar
            Divider()
            Form {
                if selectedPane == .general {
                    Section {
                        launchAtLoginControls
                    } header: {
                        LText("Launch")
                    }
                    Section {
                        SystemAccessControls()
                    } header: {
                        LText("System access")
                    }

                    Section {
                Picker(selection: $appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language.rawValue)
                    }
                } label: {
                    LText("Language")
                }
                PreferenceNote("System Default follows the language selected in macOS.")
            } header: {
                LText("Language")
            }

                    Section {
                Toggle(isOn: $useBits) {
                    LText("Display rates in bits per second")
                }
            } header: {
                LText("Units")
            }

                    Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Slider(value: $refreshInterval, in: 0.5...5.0, step: 0.5)
                            .frame(minWidth: 100)
                        Text("\(refreshInterval, specifier: "%.1f") s")
                            .monospacedDigit()
                            .frame(width: 42, alignment: .trailing)
                    }
                } label: {
                    LText("Refresh interval")
                }
            } header: {
                LText("Refresh")
            }

                    Section {
                Toggle(isOn: $automaticUpdateChecksEnabled) {
                    LText("Check for updates automatically")
                }
                PreferenceNote("Once a day, NetFluss looks for a new version on GitHub and asks whether to download and install it. You can also check any time from the menu bar icon's right-click menu or in About.")
            } header: {
                LText("Update")
            }

                    Section {
                Toggle(isOn: $lookUpPublicIP) {
                    LText("Look up public IP addresses and countries")
                }
                PreferenceNote("Asks ipify and ipwho.is for your public IP address and its country, and api.country.is for the countries in Network Slice. With this off, NetFluss shows no external IP, country or flag.")
            } header: {
                LText("Privacy")
            }

                    Section {
                        SettingsTransferControls()
                    } header: {
                        LText("Transfer Settings")
                    }
                }

                if selectedPane == .adapters {
                    Section {
                Toggle(isOn: $showInactive) {
                    LText("Show inactive adapters")
                }
                Toggle(isOn: $showOtherAdapters) {
                    LText("Show other adapters (VPN, virtual)")
                }
                Toggle(isOn: $adapterGracePeriodEnabled) {
                    LText("Hide adapters after inactivity")
                }
                if adapterGracePeriodEnabled {
                    LabeledContent {
                        Picker("", selection: $adapterGracePeriodSeconds) {
                            Text("3 s").tag(3.0)
                            Text("5 s").tag(5.0)
                            Text("10 s").tag(10.0)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 160)
                    } label: {
                        LText("Hide after")
                    }
                }
            } header: {
                LText("Adapter Visibility")
            }

                    Section {
                if sortedAdapterRows.isEmpty {
                    LText("No adapters match current filters.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sortedAdapterRows, id: \.id) { adapter in
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .frame(width: 16)
                            Toggle("", isOn: bindingFor(adapter.id)).labelsHidden()
                            Text(adapterDisplayLabel(for: adapter))
                                .lineLimit(1)
                            Spacer()
                            Text(adapter.id)
                                .font(.caption2).foregroundStyle(.tertiary)
                            Button {
                                renamingAdapter = adapter
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.borderless)
                            .help("Rename")
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor.opacity(draggingID == adapter.id ? 0.12 : 0))
                        )
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                                .onChanged { value in
                                    if draggingID != adapter.id {
                                        draggingID = adapter.id
                                        dragBaseOrder = sortedAdapterRows.map(\.id)
                                    }
                                    let rowH: CGFloat = 36
                                    let shift = Int((value.translation.height / rowH).rounded())
                                    guard let src = dragBaseOrder.firstIndex(of: adapter.id) else { return }
                                    let dst = max(0, min(dragBaseOrder.count - 1, src + shift))
                                    var newOrder = dragBaseOrder
                                    newOrder.move(fromOffsets: IndexSet(integer: src),
                                                  toOffset: dst > src ? dst + 1 : dst)
                                    if adapterOrder != newOrder { adapterOrder = newOrder }
                                }
                                .onEnded { _ in
                                    UserDefaults.standard.set(adapterOrder, forKey: "adapterOrder")
                                    draggingID = nil
                                }
                        )
                    }
                }

                Toggle(isOn: $totalsOnlyVisibleAdapters) {
                    LText("Only include visible adapters in totals")
                }
                Toggle(isOn: $excludeTunnelAdaptersFromTotals) {
                    LText("Exclude VPN/tunnel adapters from totals")
                }
                PreferenceNote("When enabled, the Download/Upload summary and menu bar use only adapters that are visible here.")
                PreferenceNote("When enabled, VPN/tunnel adapters (utun, tun, tap, ipsec, ppp) are excluded from totals. Loopback and AirDrop are always excluded, since they never carry internet traffic. All adapters remain visible in the adapter list.")
            } header: {
                LText("Adapters")
            }
                }

                if selectedPane == .statistics {
                    Section {
                Toggle(isOn: $collectStatistics) {
                    LText("Collect historical statistics")
                }
                PreferenceNote("Disabled by default to avoid extra background work and energy use. When enabled, NetFluss keeps hourly and daily rollups for adapters and optional app traffic analysis.")

                Toggle(isOn: $showUsageSummary) {
                    LText("Display usage summary on popover")
                }
                .disabled(!collectStatistics)
                PreferenceNote("Shows today's and this month's upload, download, and total data in the popover. Requires historical statistics collection.")

                if collectStatistics {
                    Toggle(isOn: $collectAppStatistics) {
                        LText("Collect app statistics")
                    }
                    PreferenceNote("App statistics are on by default and may increase energy consumption because NetFluss periodically samples per-app network usage in the background.")

                    Toggle(isOn: $collectProxyNodeStatistics) {
                        LText("Collect proxy node statistics")
                    }
                    PreferenceNote("Records how much traffic each outbound node carried, for clients that expose the Clash API — sing-box, mihomo, Clash Verge and others. Useful with a metered subscription.")

                    if collectProxyNodeStatistics {
                        proxyNodeSettings
                    }
                }
            } header: {
                LText("Statistics")
            }
                }

                if selectedPane == .appearance {
                    Section {
                LabeledContent {
                    TrailingPreferenceControl(width: appearanceControlWidth) {
                        ColorSwatchPicker(selection: $uploadColor, customHex: $uploadColorHex)
                    }
                } label: {
                    LText("Upload arrow ↑")
                }
                LabeledContent {
                    TrailingPreferenceControl(width: appearanceControlWidth) {
                        ColorSwatchPicker(selection: $downloadColor, customHex: $downloadColorHex)
                    }
                } label: {
                    LText("Download arrow ↓")
                }
                LabeledContent {
                    TrailingPreferenceControl(width: appearanceControlWidth) {
                        ColorSwatchPicker(selection: $menuBarUploadTextColor, customHex: $menuBarUploadTextColorHex)
                    }
                } label: {
                    LText("Upload number ↑")
                }
                LabeledContent {
                    TrailingPreferenceControl(width: appearanceControlWidth) {
                        ColorSwatchPicker(selection: $menuBarDownloadTextColor, customHex: $menuBarDownloadTextColorHex)
                    }
                } label: {
                    LText("Download number ↓")
                }
                LabeledContent {
                    TrailingPreferenceControl(width: appearanceControlWidth) {
                        Picker("", selection: $menuBarMode) {
                            LText("Standard").tag("rates")
                            LText("Unified pill").tag("unified")
                            LText("Dashboard").tag("dashboard")
                            LText("Dashboard (basic)").tag("dashboardBasic")
                            LText("Icon").tag("icon")
                        }
                        .frame(width: 180)
                    }
                } label: {
                    LText("Menu bar icon style")
                }
                if menuBarMode == "icon" {
                    LabeledContent {
                        TrailingPreferenceControl(width: appearanceControlWidth) {
                            Picker("", selection: $menuBarIconSymbol) {
                                ForEach(MenuBarIconLibrary.options) { option in
                                    HStack(spacing: 8) {
                                        if let image = MenuBarIconLibrary.image(for: option.id, pointSize: 14) {
                                            Image(nsImage: image)
                                                .renderingMode(.template)
                                        }
                                        Text(L10n.text(option.label))
                                    }
                                    .tag(option.id)
                                }
                            }
                            .frame(width: 180)
                        }
                    } label: {
                        LText("Menu bar icon")
                    }
                } else {
                    LabeledContent {
                        TrailingPreferenceControl(width: appearanceControlWidth) {
                            HStack(spacing: 8) {
                                Text("\(Int(menuBarFontSize)) pt")
                                    .monospacedDigit()
                                    .frame(width: 36, alignment: .trailing)
                                Stepper("", value: $menuBarFontSize, in: 8...16, step: 1)
                                    .labelsHidden()
                            }
                        }
                    } label: {
                        LText("Menu bar size")
                    }
                    LabeledContent {
                        TrailingPreferenceControl(width: appearanceControlWidth) {
                            Picker("", selection: $menuBarFontDesign) {
                                LText("Monospaced").tag("monospaced")
                                LText("System").tag("default")
                                LText("Rounded").tag("rounded")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 300)
                        }
                    } label: {
                        LText("Menu bar font")
                    }
                    LabeledContent {
                        TrailingPreferenceControl(width: appearanceControlWidth) {
                            Picker("", selection: $menuBarRateAlignment) {
                                LText("Centered").tag("center")
                                LText("Left").tag("left")
                                LText("Right").tag("right")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 230)
                        }
                    } label: {
                        LText("Rate alignment")
                    }
                    PreferenceNote("Left and Right keep the arrows in place while the numbers change. Right also lines the numbers up like a column.")
                    LabeledContent {
                        TrailingPreferenceControl(width: appearanceControlWidth) {
                            Picker("", selection: $menuBarPinnedUnit) {
                                LText("Auto").tag("auto")
                                Text(useBits ? "Kb/s" : "KB/s").tag("K")
                                Text(useBits ? "Mb/s" : "MB/s").tag("M")
                                Text(useBits ? "Gb/s" : "GB/s").tag("G")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 280)
                        }
                    } label: {
                        LText("Menu bar unit")
                    }
                    LabeledContent {
                        TrailingPreferenceControl(width: appearanceControlWidth) {
                            Picker("", selection: $menuBarDecimals) {
                                LText("Auto").tag(0)
                                Text("0").tag(10)
                                Text("1").tag(1)
                                Text("2").tag(2)
                                Text("3").tag(3)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 260)
                        }
                    } label: {
                        LText("Decimals")
                    }
                    LabeledContent {
                        TrailingPreferenceControl(width: appearanceControlWidth) {
                            Picker("", selection: $menuBarVPNIndicator) {
                                LText("Off").tag("off")
                                LText("Dot").tag("dot")
                                LText("Shield").tag("shield")
                                LText("Globe").tag("globe")
                                LText("Bars").tag("bars")
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 340)
                        }
                    } label: {
                        LText("VPN indicator")
                    }
                    if menuBarVPNIndicator != "off" {
                        LabeledContent {
                            TrailingPreferenceControl(width: appearanceControlWidth) {
                                ColorSwatchPicker(selection: $menuBarVPNIndicatorColor, customHex: $menuBarVPNIndicatorColorHex)
                            }
                        } label: {
                            LText("VPN indicator color")
                        }
                        Toggle(isOn: $menuBarVPNShowWhenOff) {
                            LText("Show when VPN is off")
                        }
                    }
                    Toggle(isOn: $menuBarLinkIndicator) {
                        LText("Link indicator")
                    }
                    PreferenceNote("A Wi-Fi or cable symbol right of the rates, in the colour of the connection's state: connected, connected without internet, or not connected. The symbol follows whichever interface carries the traffic.")
                    if menuBarLinkIndicator {
                        linkIndicatorSettings
                    }
                    if menuBarVPNIndicator != "off" || menuBarShowCountryFlag || menuBarLinkIndicator {
                        LabeledContent {
                            TrailingPreferenceControl(width: appearanceControlWidth) {
                                HStack(spacing: 8) {
                                    Text("\(Int(menuBarVPNIndicatorSize)) pt")
                                        .monospacedDigit()
                                        .frame(width: 36, alignment: .trailing)
                                    Stepper("", value: $menuBarVPNIndicatorSize, in: 10...18, step: 1)
                                        .labelsHidden()
                                }
                            }
                        } label: {
                            LText("Indicator size")
                        }
                    }
                    if menuBarShowResolver {
                        LabeledContent {
                            TrailingPreferenceControl(width: appearanceControlWidth) {
                                ColorSwatchPicker(selection: $menuBarResolverColor, customHex: $menuBarResolverColorHex)
                            }
                        } label: {
                            LText("Resolver name colour")
                        }
                    }
                    Toggle(isOn: $menuBarShowCountryFlag) {
                        LText("Country flag")
                    }
                    if menuBarShowCountryFlag {
                        Toggle(isOn: $menuBarCountryFlagOnlyWithVPN) {
                            LText("Show flag only while a VPN is active")
                        }
                    }
                    if menuBarVPNIndicator != "off" || menuBarShowCountryFlag {
                        PreferenceNote("Shown to the right of the rates. The VPN indicator also detects VPNs started by other apps. The country flag shows where your public IP is located (looked up via ipify.org and ipwho.is).")
                    }
                }
                PreferenceNote("Dashboard uses router-wide traffic when Fritz!Box, UniFi, OpenWRT, or OPNsense bandwidth is enabled and available.")
            } header: {
                LText("Appearance")
            }

                    Section {
                LabeledContent {
                    TrailingPreferenceControl(width: appearanceControlWidth) {
                        Picker("", selection: $connectionStatusMode) {
                            LText("List").tag("list")
                            LText("Flow").tag("flow")
                            LText("None").tag("none")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 230)
                    }
                } label: {
                    LText("IP display")
                }
                LabeledContent {
                    TrailingPreferenceControl(width: appearanceControlWidth) {
                        Picker("", selection: $externalIPv6) {
                            Text("IPv4").tag(false)
                            Text("IPv6").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 160)
                    }
                } label: {
                    LText("External IP")
                }
            } header: {
                LText("IP addresses")
            }

                    Section {
                        PopoverSectionsReorderEditor()
                        PreferenceNote("Drag to reorder sections in the popover. Toggling a row mirrors the corresponding pref in DNS, Wi-Fi, Router, or Top Apps panels.")
                    } header: {
                        LText("Popover sections")
                    }
                }

                if selectedPane == .topApps {
                    Section {
                Toggle(isOn: $showTopApps) {
                    LText("Show top apps by network usage")
                }
                if showTopApps {
                    PreferenceNote("Shows the top 5 processes ranked by current network traffic.")
                    Toggle(isOn: $topAppsGracePeriodEnabled) {
                        LText("Keep apps visible after traffic stops")
                    }
                    if topAppsGracePeriodEnabled {
                        LabeledContent {
                            Picker("", selection: $topAppsGracePeriodSeconds) {
                                Text("3 s").tag(3.0)
                                Text("5 s").tag(5.0)
                                Text("10 s").tag(10.0)
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 160)
                        } label: {
                            LText("Visible for")
                        }
                    }
                    HStack {
                        Button(hiddenAppsButtonTitle) {
                            showHiddenAppsSheet = true
                        }
                    }
                }
                Toggle(isOn: $excludeLocalNetworkTraffic) {
                    LText("Exclude local network traffic")
                }
                PreferenceNote("Traffic to devices on your local network (NAS, home server, printer) is excluded from Top Apps and app statistics. Adapter totals and existing history are not changed; applies from now on.")
            } header: {
                LText("Top Apps")
            }
                }

                if selectedPane == .dns {
                    Section {
                Toggle(isOn: $showDNSSwitcher) {
                    LText("Show DNS switcher in popover")
                }
                if showDNSSwitcher {
                    PreferenceNote("DNS changes and Ethernet reconnects install a privileged helper the first time. macOS may ask for administrator approval and, on some systems, additional approval in System Settings.")

                    ForEach(sortedDNSPresets) { preset in
                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .frame(width: 16)
                            Toggle("", isOn: dnsBindingFor(preset.id)).labelsHidden()
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(preset.name)
                                        .lineLimit(1)
                                    if let transport = preset.transport, !preset.name.contains(transport.shortName) {
                                        DNSTransportBadge(transport: transport)
                                    }
                                }
                                if let transport = preset.transport {
                                    Text(transport.endpoint)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                } else if !preset.servers.isEmpty {
                                    Text(preset.servers.joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                            if preset.isBuiltIn {
                                Button {
                                    AddDNSWindowController.shared.showRename(preset: preset) { [self] updated in
                                        NetworkMonitor.setDNSPresetName(updated.name, for: preset.id)
                                        dnsPresetRenameTick &+= 1
                                    }
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.borderless)
                                .help("Rename")
                            }
                            if !preset.isBuiltIn {
                                Button {
                                    AddDNSWindowController.shared.showEdit(preset: preset) { [self] updated in
                                        if let idx = customDNSPresets.firstIndex(where: { $0.id == updated.id }) {
                                            customDNSPresets[idx] = updated
                                        }
                                        saveCustomDNSPresets()
                                    }
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.borderless)
                                .help("Edit")
                                Button {
                                    customDNSPresets.removeAll { $0.id == preset.id }
                                    saveCustomDNSPresets()
                                    dnsPresetOrder.removeAll { $0 == preset.id }
                                    UserDefaults.standard.set(dnsPresetOrder, forKey: "dnsPresetOrder")
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                                .help("Delete")
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor.opacity(dnsDraggingID == preset.id ? 0.12 : 0))
                        )
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                                .onChanged { value in
                                    if dnsDraggingID != preset.id {
                                        dnsDraggingID = preset.id
                                        dnsDragBaseOrder = sortedDNSPresets.map(\.id)
                                    }
                                    let rowH: CGFloat = 36
                                    let shift = Int((value.translation.height / rowH).rounded())
                                    guard let src = dnsDragBaseOrder.firstIndex(of: preset.id) else { return }
                                    let dst = max(0, min(dnsDragBaseOrder.count - 1, src + shift))
                                    var newOrder = dnsDragBaseOrder
                                    newOrder.move(fromOffsets: IndexSet(integer: src),
                                                  toOffset: dst > src ? dst + 1 : dst)
                                    if dnsPresetOrder != newOrder { dnsPresetOrder = newOrder }
                                }
                                .onEnded { _ in
                                    UserDefaults.standard.set(dnsPresetOrder, forKey: "dnsPresetOrder")
                                    dnsDraggingID = nil
                                }
                        )
                    }

                    Button("Add Custom DNS…") {
                        AddDNSWindowController.shared.show { [self] preset in
                            customDNSPresets.append(preset)
                            saveCustomDNSPresets()
                            // Add to order so it appears at the end
                            if !dnsPresetOrder.contains(preset.id) {
                                dnsPresetOrder.append(preset.id)
                                UserDefaults.standard.set(dnsPresetOrder, forKey: "dnsPresetOrder")
                            }
                        }
                    }
                }
            } header: {
                LText("DNS Switcher")
            }

                    Section {
                encryptedDNSSettings
            } header: {
                LText("Encrypted DNS")
            }

                    Section {
                Toggle(isOn: $dnsAutoSwitchEnabled) {
                    LText("Switch DNS automatically by network")
                }
                PreferenceNote("Picks a resolver from the Wi-Fi network you join — one for home, another for public networks. Needs the privileged helper, otherwise every switch would ask for your password.")
                if dnsAutoSwitchEnabled {
                    dnsRuleSettings
                }
            } header: {
                LText("Automatic DNS")
            }
                }

                if selectedPane == .wifi {
                    Section {
                Toggle(isOn: $showWifiSwitcher) {
                    LText("Show Wi-Fi networks in popover")
                }
                if showWifiSwitcher {
                    PreferenceNote("Lists nearby Wi-Fi networks from the system's cached scan. Tap a row to join — saved networks reconnect immediately, new secured networks prompt for a password.")

                    Toggle(isOn: $wifiLimitEnabled) {
                        LText("Only show the strongest networks")
                    }
                    if wifiLimitEnabled {
                        LabeledContent {
                            Stepper(value: $wifiLimitCount, in: 1...30) {
                                Text("\(wifiLimitCount)")
                                    .frame(minWidth: 28, alignment: .trailing)
                                    .monospacedDigit()
                            }
                            .frame(maxWidth: 120)
                        } label: {
                            LText("Maximum networks shown")
                        }
                        PreferenceNote("Pinned networks and the currently-connected network always appear regardless of this limit.")
                    }
                }
            } header: {
                LText("Wi-Fi Switcher")
            }
                }

                if selectedPane == .vpn {
                    VPNPreferencesContent()
                }

                if selectedPane == .router {
                    Section {
                Toggle(isOn: $fritzBoxEnabled) {
                    LText("Show Fritz!Box bandwidth in popover")
                }
                if fritzBoxEnabled {
                    LabeledContent {
                        HStack(spacing: 6) {
                            if fritzBoxHost.isEmpty {
                                Text(monitor.gatewayIP)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                LText("(auto)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text(fritzBoxHost)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary)
                            }
                            Button("Edit…") {
                                EditFritzBoxHostController.shared.show(currentHost: fritzBoxHost) { newHost in
                                    fritzBoxHost = newHost
                                }
                            }
                        }
                    } label: {
                        LText("Router address")
                    }
                    PreferenceNote("Queries your Fritz!Box via TR-064 (no authentication needed for bandwidth data). Auto uses the current default gateway. Set a fixed address if your Fritz!Box is reachable at a different IP. Port 49000 must be reachable.")
                    if let error = monitor.fritzBoxError {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.system(size: 11))
                            Text(error)
                                .foregroundStyle(.secondary)
                                .font(.caption)
                                .preferenceNote(fullText: error)
                        }
                    }
                }
            } header: {
                LText("Fritz!Box Bandwidth")
            }
                }

                if selectedPane == .router {
                    Section {
                Toggle(isOn: $unifiEnabled) {
                    LText("Show UniFi bandwidth in popover")
                }
                if unifiEnabled {
                    LabeledContent {
                        HStack(spacing: 6) {
                            if unifiHost.isEmpty {
                                Text(monitor.gatewayIP)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                LText("(auto)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text(unifiHost)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary)
                            }
                            Button("Edit…") {
                                EditRouterHostController.shared.show(
                                    title: "UniFi Address",
                                    placeholder: "Router IP (auto-detect)",
                                    currentHost: unifiHost
                                ) { newHost in
                                    unifiHost = newHost
                                    TLSPinStore.resetTrust(host: newHost.isEmpty ? monitor.gatewayIP : newHost)
                                }
                            }
                        }
                    } label: {
                        LText("Router address")
                    }
                    Picker(selection: $unifiUseAPIKey) {
                        LText("Local admin").tag(false)
                        LText("API key").tag(true)
                    } label: {
                        LText("Authentication")
                    }
                    .pickerStyle(.segmented)
                    LabeledContent {
                        HStack(spacing: 6) {
                            let host = unifiHost.isEmpty ? monitor.gatewayIP : unifiHost
                            if unifiConfigured {
                                LText("Configured")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            } else {
                                LText("Not set")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                            }
                            Button("Edit…") {
                                if unifiUseAPIKey {
                                    EditUniFiAPIKeyController.shared.show(host: host) {
                                        NotificationCenter.default.post(name: .routerCredentialsChanged, object: nil)
                                    }
                                } else {
                                    EditRouterCredentialsController.shared.show(
                                        title: "UniFi Credentials",
                                        host: host
                                    ) { username, password in
                                        UniFiMonitor.saveCredentials(host: host, username: username, password: password)
                                        NotificationCenter.default.post(name: .routerCredentialsChanged, object: nil)
                                    }
                                }
                            }
                        }
                    } label: {
                        LText(unifiUseAPIKey ? "API key" : "Credentials")
                    }
                    if unifiUseAPIKey {
                        PreferenceNote("Queries your UniFi gateway via its local API (HTTPS) using a Network API key. Create one in the UniFi Network app under Settings → Control Plane → Integrations. API keys work with 2FA enabled and never expire.")
                    } else {
                        PreferenceNote("Queries your UniFi gateway via its local API (HTTPS). Requires a local admin account on the UniFi controller. If the account has 2FA enabled, use an API key instead — password login cannot complete a 2FA challenge.")
                    }
                    if let error = monitor.unifiError {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.system(size: 11))
                            Text(error)
                                .foregroundStyle(.secondary)
                                .font(.caption)
                                .preferenceNote(fullText: error)
                        }
                    }
                }
            } header: {
                LText("UniFi Bandwidth")
            }
                }

                if selectedPane == .router {
                    Section {
                Toggle(isOn: $openWRTEnabled) {
                    LText("Show OpenWRT bandwidth in popover")
                }
                if openWRTEnabled {
                    LabeledContent {
                        HStack(spacing: 6) {
                            if openWRTHost.isEmpty {
                                Text(monitor.gatewayIP)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                LText("(auto)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text(openWRTHost)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary)
                            }
                            Button("Edit…") {
                                EditRouterHostController.shared.show(
                                    title: "OpenWRT Address",
                                    placeholder: "Router IP or URL (auto uses gateway)",
                                    currentHost: openWRTHost
                                ) { newHost in
                                    openWRTHost = newHost
                                    TLSPinStore.resetTrust(host: newHost.isEmpty ? monitor.gatewayIP : newHost)
                                }
                            }
                        }
                    } label: {
                        LText("Router address")
                    }
                    LabeledContent {
                        HStack(spacing: 6) {
                            let host = openWRTHost.isEmpty ? monitor.gatewayIP : openWRTHost
                            if openWRTConfigured {
                                LText("Configured")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            } else {
                                LText("Not set")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                            }
                            Button("Edit…") {
                                EditRouterCredentialsController.shared.show(
                                    title: "OpenWRT Credentials",
                                    host: host
                                ) { username, password in
                                    OpenWRTMonitor.saveCredentials(host: host, username: username, password: password)
                                    NotificationCenter.default.post(name: .routerCredentialsChanged, object: nil)
                                }
                            }
                        }
                    } label: {
                        LText("Credentials")
                    }
                    PreferenceNote("Queries your OpenWRT router via ubus JSON-RPC over HTTPS. Auto uses the current default gateway, which may be the wrong router on dual-router setups. Set a fixed OpenWRT IP or URL if needed — for plain HTTP, enter http://<IP>. Requires the router's admin credentials and the uhttpd-mod-ubus package.")
                    if let error = monitor.openWRTError {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.system(size: 11))
                            Text(error)
                                .foregroundStyle(.secondary)
                                .font(.caption)
                                .preferenceNote(fullText: error)
                        }
                    }
                }
            } header: {
                LText("OpenWRT Bandwidth")
            }
                }

                if selectedPane == .router {
                    Section {
                Toggle(isOn: $opnsenseEnabled) {
                    LText("Show OPNsense bandwidth in popover")
                }
                if opnsenseEnabled {
                    LabeledContent {
                        HStack(spacing: 6) {
                            if opnsenseHost.isEmpty {
                                Text(monitor.gatewayIP)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                LText("(auto)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text(opnsenseHost)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.primary)
                            }
                            Button("Edit…") {
                                EditRouterHostController.shared.show(
                                    title: "OPNsense Address",
                                    placeholder: "Router IP or URL (auto uses gateway)",
                                    currentHost: opnsenseHost
                                ) { newHost in
                                    opnsenseHost = newHost
                                    TLSPinStore.resetTrust(host: newHost.isEmpty ? monitor.gatewayIP : newHost)
                                }
                            }
                        }
                    } label: {
                        LText("Router address")
                    }
                    LabeledContent {
                        HStack(spacing: 6) {
                            let host = opnsenseHost.isEmpty ? monitor.gatewayIP : opnsenseHost
                            if opnsenseConfigured {
                                LText("Configured")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            } else {
                                LText("Not set")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                            }
                            Button("Edit…") {
                                EditOPNsenseCredentialsController.shared.show(host: host) {
                                    NotificationCenter.default.post(name: .routerCredentialsChanged, object: nil)
                                }
                            }
                        }
                    } label: {
                        LText("API Credentials")
                    }
                    PreferenceNote("Queries your OPNsense router via its REST API over HTTPS. Auto uses the current default gateway. If the web interface uses plain HTTP or a different port, enter the full URL (e.g. http://192.168.1.1 or https://192.168.1.1:8443). Requires an API key and secret configured in OPNsense.")
                    if let error = monitor.opnsenseError {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.system(size: 11))
                            Text(error)
                                .foregroundStyle(.secondary)
                                .font(.caption)
                                .preferenceNote(fullText: error)
                        }
                    }
                }
            } header: {
                LText("OPNsense Bandwidth")
            }
                }

            }
            .formStyle(.grouped)
            .overlay {
                if !searchText.isEmpty {
                    PreferenceSearchResults(query: searchText) { pane in
                        selectedPane = pane
                        searchText = ""
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            hiddenAdapters = Set(UserDefaults.standard.stringArray(forKey: "hiddenAdapters") ?? [])
            adapterNames = loadAdapterNames()
            adapterOrder = UserDefaults.standard.stringArray(forKey: "adapterOrder") ?? []
            hiddenApps = UserDefaults.standard.stringArray(forKey: "hiddenApps") ?? []
            customDNSPresets = loadCustomDNSPresets()
            hiddenDNSPresets = Set(UserDefaults.standard.stringArray(forKey: "hiddenDNSPresets") ?? [])
            dnsPresetOrder = UserDefaults.standard.stringArray(forKey: "dnsPresetOrder") ?? []
            dnsRules = DNSRule.load()
            refreshLaunchAtLogin()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLaunchAtLogin()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsProfileImported)) { _ in
            hiddenAdapters = Set(UserDefaults.standard.stringArray(forKey: "hiddenAdapters") ?? [])
            adapterNames = loadAdapterNames()
            adapterOrder = UserDefaults.standard.stringArray(forKey: "adapterOrder") ?? []
            hiddenApps = UserDefaults.standard.stringArray(forKey: "hiddenApps") ?? []
            customDNSPresets = loadCustomDNSPresets()
            hiddenDNSPresets = Set(UserDefaults.standard.stringArray(forKey: "hiddenDNSPresets") ?? [])
            dnsPresetOrder = UserDefaults.standard.stringArray(forKey: "dnsPresetOrder") ?? []
            dnsRules = DNSRule.load()
            refreshRouterCredentialStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            refreshLaunchAtLogin()
        }
        .sheet(item: $renamingAdapter) { adapter in
            RenameAdapterSheet(
                adapter: adapter,
                currentName: adapterNames[adapter.id] ?? "",
                onSave: { newName in
                    adapterNames[adapter.id] = newName.isEmpty ? nil : newName
                    saveAdapterNames(adapterNames)
                    renamingAdapter = nil
                },
                onCancel: { renamingAdapter = nil }
            )
        }
        .sheet(isPresented: $showHiddenAppsSheet) {
            HiddenAppsSheet(
                recentAppNames: monitor.recentAppNames,
                hiddenApps: $hiddenApps,
                onDone: { showHiddenAppsSheet = false }
            )
        }
        .onAppear {
            if menuBarMode == "sparkline" {
                menuBarMode = "dashboard"
            }
            if menuBarMode == "icon", menuBarIconSymbol == "network" {
                menuBarIconSymbol = "netfluss"
            }
            refreshRouterCredentialStatus()
        }
        .onChange(of: menuBarMode) { newValue in
            if newValue == "icon", menuBarIconSymbol == "network" {
                menuBarIconSymbol = "netfluss"
            }
        }
        .onChange(of: unifiUseAPIKey) { _ in refreshRouterCredentialStatus() }
        .onChange(of: unifiHost) { _ in refreshRouterCredentialStatus() }
        .onChange(of: openWRTHost) { _ in refreshRouterCredentialStatus() }
        .onChange(of: opnsenseHost) { _ in refreshRouterCredentialStatus() }
        .onReceive(NotificationCenter.default.publisher(for: .routerCredentialsChanged)) { _ in
            refreshRouterCredentialStatus()
        }
    }

    /// Re-read the router "credentials configured?" flags from the keychain.
    /// Called on appear, when hosts/mode change, and after an editor saves — so
    /// `body` never touches the keychain on its 1 Hz re-evaluation.
    /// Launch at login (issue #67). Every SMAppService state gets its own
    /// explanation: the old toggle swallowed all of them and snapped back off,
    /// which users reasonably read as "greyed out".
    @ViewBuilder
    private var launchAtLoginControls: some View {
        Toggle(isOn: Binding(
            get: { launchAtLoginState.isOn },
            set: { enable in
                let result = LaunchAtLogin.set(enabled: enable)
                launchAtLoginState = result.state
                launchAtLoginError = result.error
            }
        )) {
            LText("Launch at login")
        }
        // Only a translocated copy is disabled outright: nothing the user does
        // in NetFluss can register it, so a live switch would just lie.
        .disabled(launchAtLoginState == .unavailable && LaunchAtLogin.isTranslocated)

        switch launchAtLoginState {
        case .needsApproval:
            PreferenceNote("macOS is waiting for you to allow NetFluss under System Settings → General → Login Items & Extensions.")
            Button {
                LaunchAtLogin.openLoginItemsSettings()
            } label: {
                LText("Open Login Items…")
            }
        case .unavailable:
            PreferenceNote("macOS only opens NetFluss at login when it runs from the Applications folder. Move it there and open it again.")
        case .on, .off:
            if let error = launchAtLoginError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .preferenceNote(fullText: error)
            }
        }
    }

    private func refreshLaunchAtLogin() {
        let state = LaunchAtLogin.currentState
        if state != launchAtLoginState {
            launchAtLoginState = state
            // A state change from outside — approving it in System Settings,
            // say — makes any earlier error stale.
            launchAtLoginError = nil
        }
    }

    @ViewBuilder
    private var dnsRuleSettings: some View {
        ForEach($dnsRules) { $rule in
            dnsRuleRow($rule)
        }

        HStack(spacing: 8) {
            Button {
                addRuleForCurrentNetwork()
            } label: {
                LText("Add current network")
            }
            .disabled(currentSSID == nil)
            if let ssid = currentSSID {
                Text(ssid)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        if currentSSID == nil {
            PreferenceNote("No Wi-Fi network name is available. Join a Wi-Fi network, or allow Location access below — macOS withholds the network name without it.")
        }

        LabeledContent {
            TrailingPreferenceControl(width: appearanceControlWidth) {
                Picker("", selection: $dnsRuleFallbackPresetID) {
                    LText("Leave unchanged").tag("")
                    ForEach(sortedDNSPresets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }
        } label: {
            LText("Any other network")
        }
        PreferenceNote("Applied on networks without a rule of their own, including wired ones. This is what stops a public resolver following you home.")

        Toggle(isOn: $menuBarShowResolver) {
            LText("Show active resolver in menu bar")
        }
        PreferenceNote("Appears only while the resolver is not the system default, so the menu bar stays quiet on a network you have not overridden.")

        Text(dnsAutoSwitchExplanation)
            .font(.caption)
            .foregroundStyle(.secondary)
            .preferenceNote(fullText: dnsAutoSwitchExplanation)
    }

    @ViewBuilder
    private func dnsRuleRow(_ rule: Binding<DNSRule>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Toggle("", isOn: rule.enabled).labelsHidden()
                Text(rule.wrappedValue.ssid)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Picker("", selection: rule.presetID) {
                    ForEach(sortedDNSPresets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
                Button {
                    let id = rule.wrappedValue.id
                    dnsRules.removeAll { $0.id == id }
                    DNSRule.save(dnsRules)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
            Toggle(isOn: Binding(
                get: { !(rule.wrappedValue.bssid ?? "").isEmpty },
                set: { pinned in
                    rule.wrappedValue.bssid = pinned ? currentBSSID : nil
                    DNSRule.save(dnsRules)
                }
            )) {
                LText("Only this access point")
            }
            .font(.caption)
            .disabled(currentBSSID == nil && (rule.wrappedValue.bssid ?? "").isEmpty)
        }
        .onChange(of: rule.wrappedValue) { _ in DNSRule.save(dnsRules) }
    }

    private var currentSSID: String? {
        monitor.adapters.first { $0.type == .wifi && $0.isUp && !($0.wifiSSID ?? "").isEmpty }?.wifiSSID
    }

    private var currentBSSID: String? {
        monitor.adapters.first { $0.type == .wifi && $0.isUp }?.wifiDetail?.bssid
    }

    private func addRuleForCurrentNetwork() {
        guard let ssid = currentSSID else { return }
        guard !dnsRules.contains(where: { $0.ssid == ssid }) else { return }
        dnsRules.append(DNSRule(ssid: ssid, presetID: "system"))
        DNSRule.save(dnsRules)
    }

    /// Live state from the engine, so a resolver the app changed by itself is
    /// never left unexplained.
    private var dnsAutoSwitchExplanation: String {
        switch monitor.dnsAutoSwitchState {
        case .off, .noRule:
            return L10n.text("No rule applies to the current network.")
        case .needsHelper:
            return L10n.text("Install the privileged helper to let NetFluss change DNS without asking each time.")
        case .suspendedByVPN:
            return L10n.text("Paused: a VPN profile is controlling DNS right now.")
        case .waitingForPortal(let ssid):
            return L10n.format("Waiting for %@ to let you online before changing DNS.", ssid)
        case .waitingForNetwork(let ssid):
            return L10n.format("Waiting for a connection to %@ before changing DNS.", ssid)
        case .applied(let ssid, let presetID):
            let name = presetName(presetID)
            return ssid.isEmpty
                ? L10n.format("Using %@ on this network.", name)
                : L10n.format("Using %@ on %@.", name, ssid)
        case .encryptedDNSUnavailable(let presetID):
            return monitor.encryptedDNSStatus == .unavailable
                ? L10n.format("%@ needs encrypted DNS, which this build of NetFluss can't set up.", presetName(presetID))
                : L10n.format("%@ needs encrypted DNS, but macOS wasn't allowed to add NetFluss's DNS settings. Choose the preset once by hand to be asked again.", presetName(presetID))
        case .manualOverride(let ssid):
            return ssid.isEmpty
                ? L10n.text("Chosen by hand on this network. The rules apply again on the next network you join.")
                : L10n.format("Chosen by hand on %@. The rules apply again on the next network you join.", ssid)
        case .waitingForEncryptedDNS(let presetID):
            return L10n.format("%1$@ is set up. Switch on NetFluss in %2$@ to use it.", presetName(presetID), EncryptedDNSController.settingsPath)
        }
    }

    private func presetName(_ presetID: String) -> String {
        NetworkMonitor.allDNSPresets(includeHidden: true).first { $0.id == presetID }?.name ?? presetID
    }

    /// Status of macOS's encrypted-DNS configuration and the one thing the user
    /// may have to do about it.
    @ViewBuilder
    private var encryptedDNSSettings: some View {
        Text(L10n.format("DoH and DoT presets use the encrypted DNS built into macOS — no helper and no background service. The first time, macOS asks whether to allow NetFluss's DNS settings; then switch NetFluss on in %@. The encrypted presets start hidden in the popover; switch them on in the DNS switcher list.", EncryptedDNSController.settingsPath))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        let status = monitor.encryptedDNSStatus
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: encryptedDNSStatusSymbol(status))
                .foregroundStyle(encryptedDNSStatusColor(status))
            Text(encryptedDNSStatusText(status))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }

        if status.awaitingUser != nil || status.isInstalled {
            HStack(spacing: 8) {
                if status.awaitingUser != nil {
                    Button {
                        EncryptedDNSController.openSystemSettings()
                    } label: {
                        LText("Open System Settings")
                    }
                }
                Spacer()
                Button(role: .destructive) {
                    monitor.removeEncryptedDNS()
                } label: {
                    LText("Remove DNS Configuration")
                }
                .disabled(monitor.removingEncryptedDNS)
            }
        }
        if let error = monitor.encryptedDNSRemoveError {
            Text(error)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private func encryptedDNSStatusText(_ status: EncryptedDNSStatus) -> String {
        switch status {
        case .unknown:
            return L10n.text("Checking…")
        case .unavailable:
            return L10n.text("Not available in this build. Encrypted DNS needs the signed NetFluss app from the Releases page.")
        case .notInstalled:
            return L10n.text("Not set up yet. Choose a DoH or DoT preset to set it up.")
        case .installed(let config, let enabled):
            if config.paused {
                return L10n.text("Off: a plain DNS preset is in use.")
            }
            let name = allDNSPresets.first { $0.target == config.target }?.name ?? config.transport.endpoint
            return enabled
                ? L10n.format("On: %@", name)
                : L10n.format("%1$@ is set up. Switch on NetFluss in %2$@ to use it.", name, EncryptedDNSController.settingsPath)
        }
    }

    private func encryptedDNSStatusSymbol(_ status: EncryptedDNSStatus) -> String {
        if status.isActive { return "lock.fill" }
        if status.awaitingUser != nil { return "exclamationmark.triangle.fill" }
        return "lock.open"
    }

    private func encryptedDNSStatusColor(_ status: EncryptedDNSStatus) -> Color {
        if status.isActive { return .green }
        if status.awaitingUser != nil { return .orange }
        return .secondary
    }

    @ViewBuilder
    private var linkIndicatorSettings: some View {
        LabeledContent {
            TrailingPreferenceControl(width: appearanceControlWidth) {
                ColorSwatchPicker(selection: $menuBarLinkColorOnline, customHex: $menuBarLinkColorOnlineHex)
            }
        } label: {
            LText("Connected")
        }
        LabeledContent {
            TrailingPreferenceControl(width: appearanceControlWidth) {
                ColorSwatchPicker(selection: $menuBarLinkColorLimited, customHex: $menuBarLinkColorLimitedHex)
            }
        } label: {
            LText("No internet")
        }
        LabeledContent {
            TrailingPreferenceControl(width: appearanceControlWidth) {
                ColorSwatchPicker(selection: $menuBarLinkColorOffline, customHex: $menuBarLinkColorOfflineHex)
            }
        } label: {
            LText("Not connected")
        }
        Toggle(isOn: $menuBarLinkCheckInternet) {
            LText("Check internet access")
        }
        PreferenceNote("Without this check the symbol only reports whether the interface is up. With it, NetFluss asks Apple's captive-portal address — the one macOS itself uses — often enough to notice a hotel login page or a dead upstream, and rarely enough to cost nothing.")
        if menuBarLinkCheckInternet {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(menuBarLinkProbeURL.isEmpty ? "captive.apple.com" : menuBarLinkProbeURL)
                        .font(.system(size: 12))
                        .foregroundStyle(menuBarLinkProbeURL.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Edit…") {
                        EditRouterHostController.shared.show(
                            title: "Internet Check Address",
                            placeholder: "URL to check (empty uses Apple's)",
                            currentHost: menuBarLinkProbeURL
                        ) { newURL in
                            menuBarLinkProbeURL = newURL
                        }
                    }
                }
            } label: {
                LText("Check address")
            }
        }
    }

    /// Pulled out of the Form: inline, the address/secret/test rows blew past
    /// the type-checker's budget for a single expression.
    @ViewBuilder
    private var proxyNodeSettings: some View {
        LabeledContent {
            HStack(spacing: 6) {
                Text(effectiveClashHost)
                    .font(.system(size: 12))
                    .foregroundStyle(clashAPIHost.isEmpty ? Color.secondary : Color.primary)
                if clashAPIHost.isEmpty {
                    LText("(default)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Button("Edit…") {
                    EditRouterHostController.shared.show(
                        title: "Proxy Controller Address",
                        placeholder: "Host:port of the Clash API (default 127.0.0.1:9090)",
                        currentHost: clashAPIHost
                    ) { newHost in
                        clashAPIHost = newHost
                    }
                }
            }
        } label: {
            LText("Controller address")
        }

        LabeledContent {
            HStack(spacing: 6) {
                if clashSecretConfigured {
                    LText("Configured")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    LText("None")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Button("Edit…") {
                    EditClashSecretController.shared.show(host: effectiveClashHost) {
                        refreshClashSecretStatus()
                    }
                }
            }
        } label: {
            LText("Controller secret")
        }

        HStack(spacing: 8) {
            Button {
                testClashController()
            } label: {
                LText("Test connection")
            }
            .disabled(clashTestInFlight)
            if let status = clashTestStatus {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(clashTestSucceeded ? Color.secondary : Color.orange)
                    .preferenceNote(fullText: status)
            }
            Spacer()
        }

        PreferenceNote("The Clash API is off unless your client sets external-controller. In sing-box that is experimental.clash_api.external_controller in the config; most GUI clients enable it on 127.0.0.1:9090 already.")
    }

    /// What the sampler will actually talk to, so the pane and the collector
    /// never disagree about which address is in use.
    private var effectiveClashHost: String {
        clashAPIHost.isEmpty ? "127.0.0.1:\(ClashAPIMonitor.defaultPort)" : clashAPIHost
    }

    private func refreshClashSecretStatus() {
        let secret = VPNCredentialStore().load(account: StatisticsManager.proxyNodeSecretAccount)?.password
        clashSecretConfigured = !(secret ?? "").isEmpty
    }

    private func testClashController() {
        clashTestInFlight = true
        clashTestStatus = nil
        let host = effectiveClashHost
        let secret = VPNCredentialStore().load(account: StatisticsManager.proxyNodeSecretAccount)?.password ?? ""

        Task {
            do {
                let snapshot = try await ClashAPIMonitor.fetchConnections(host: host, secret: secret)
                await MainActor.run {
                    clashTestSucceeded = true
                    clashTestStatus = L10n.format(
                        "Connected — %d open connections.",
                        snapshot.connections.count
                    )
                    clashTestInFlight = false
                }
            } catch {
                await MainActor.run {
                    clashTestSucceeded = false
                    clashTestStatus = StatisticsManager.describe(error)
                    clashTestInFlight = false
                }
            }
        }
    }

    private func refreshRouterCredentialStatus() {
        let unifi = unifiHost.isEmpty ? monitor.gatewayIP : unifiHost
        unifiConfigured = unifiUseAPIKey
            ? (UniFiMonitor.loadAPIKey(host: unifi) != nil)
            : (UniFiMonitor.loadCredentials(host: unifi) != nil)
        openWRTConfigured = OpenWRTMonitor.loadCredentials(host: openWRTHost.isEmpty ? monitor.gatewayIP : openWRTHost) != nil
        refreshClashSecretStatus()
        opnsenseConfigured = OPNsenseMonitor.loadCredentials(host: opnsenseHost.isEmpty ? monitor.gatewayIP : opnsenseHost) != nil
    }

    private var preferencesToolbar: some View {
        VStack(spacing: 8) {
            LText("Preferences")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 10)

            TextField(L10n.text("Search settings"), text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 260)
                .onExitCommand { searchText = "" }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(PreferencePane.allCases) { pane in
                        Button {
                            selectedPane = pane
                            searchText = ""
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: pane.systemImage)
                                    .font(.system(size: 24, weight: .medium))
                                    .symbolRenderingMode(.hierarchical)
                                LText(pane.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundColor(selectedPane == pane ? .accentColor : .secondary)
                            .frame(width: 72, height: 62)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(selectedPane == pane ? Color.accentColor.opacity(0.11) : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(L10n.text(pane.title))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }
        }
        .background(.regularMaterial)
    }

    private var adapterRows: [AdapterStatus] {
        monitor.adapters
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            .filter { adapter in
                if !showOtherAdapters, adapter.type == .other { return false }
                if !showInactive, adapter.rxRateBps == 0, adapter.txRateBps == 0, adapter.isUp == false { return false }
                return true
            }
    }

    private var sortedAdapterRows: [AdapterStatus] {
        let rows = adapterRows
        if adapterOrder.isEmpty { return rows }
        return rows.sorted {
            let ai = adapterOrder.firstIndex(of: $0.id) ?? Int.max
            let bi = adapterOrder.firstIndex(of: $1.id) ?? Int.max
            return ai != bi ? ai < bi
                 : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    private func adapterDisplayLabel(for adapter: AdapterStatus) -> String {
        if let custom = adapterNames[adapter.id], !custom.isEmpty { return custom }
        return adapter.displayName
    }

    private func bindingFor(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !hiddenAdapters.contains(id) },
            set: { isOn in
                if isOn {
                    hiddenAdapters.remove(id)
                } else {
                    hiddenAdapters.insert(id)
                }
                UserDefaults.standard.set(Array(hiddenAdapters), forKey: "hiddenAdapters")
            }
        )
    }

    private func loadAdapterNames() -> [String: String] {
        guard let data = UserDefaults.standard.data(forKey: "adapterCustomNames"),
              let dict = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return dict
    }

    private func saveAdapterNames(_ names: [String: String]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(names), forKey: "adapterCustomNames")
    }

    private var allDNSPresets: [DNSPreset] {
        // Reading the tick is what makes SwiftUI redraw after a rename: the
        // names live in UserDefaults, which the view does not observe.
        _ = dnsPresetRenameTick
        return NetworkMonitor.displayedBuiltInDNSPresets() + customDNSPresets
    }

    private var hiddenAppsButtonTitle: String {
        let base = L10n.text("Apps to Hide…")
        guard !hiddenApps.isEmpty else { return base }
        return L10n.format("Apps to Hide (%d)…", hiddenApps.count)
    }

    private var sortedDNSPresets: [DNSPreset] {
        let presets = allDNSPresets
        if dnsPresetOrder.isEmpty { return presets }
        return presets.sorted {
            let ai = dnsPresetOrder.firstIndex(of: $0.id) ?? Int.max
            let bi = dnsPresetOrder.firstIndex(of: $1.id) ?? Int.max
            return ai < bi
        }
    }

    private func dnsBindingFor(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !hiddenDNSPresets.contains(id) },
            set: { isOn in
                if isOn {
                    hiddenDNSPresets.remove(id)
                } else {
                    hiddenDNSPresets.insert(id)
                }
                UserDefaults.standard.set(Array(hiddenDNSPresets), forKey: "hiddenDNSPresets")
            }
        )
    }

    private func loadCustomDNSPresets() -> [DNSPreset] {
        guard let data = UserDefaults.standard.data(forKey: "customDNSPresets"),
              let presets = try? JSONDecoder().decode([DNSPreset].self, from: data)
        else { return [] }
        return presets
    }

    private func saveCustomDNSPresets() {
        UserDefaults.standard.set(try? JSONEncoder().encode(customDNSPresets), forKey: "customDNSPresets")
    }

}

// MARK: - Rename Sheet

struct RenameAdapterSheet: View {
    let adapter: AdapterStatus
    let currentName: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("Rename \"\(adapter.displayName)\"")
                .font(.headline)
            TextField("Custom name", text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit { onSave(text) }
            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { onSave(text) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .onAppear { text = currentName }
    }
}

// MARK: - Hidden Apps Sheet

struct HiddenAppsSheet: View {
    let recentAppNames: [String]
    @Binding var hiddenApps: [String]
    let onDone: () -> Void

    private var visibleRecent: [String] {
        recentAppNames.filter { !hiddenApps.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hide Apps")
                .font(.headline)

            Text("Apps that used bandwidth in the last 60 seconds:")
                .font(.caption)
                .foregroundStyle(.secondary)

            if visibleRecent.isEmpty {
                Text("No recent apps detected yet. Keep Top Apps enabled and check back shortly.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(visibleRecent, id: \.self) { name in
                            HStack {
                                Text(name)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    hiddenApps.append(name)
                                    UserDefaults.standard.set(hiddenApps, forKey: "hiddenApps")
                                } label: {
                                    Image(systemName: "eye.slash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("Hide \(name)")
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 6)
                        }
                    }
                }
                .frame(maxHeight: 160)
            }

            if !hiddenApps.isEmpty {
                Divider()
                Text("Hidden apps:")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(hiddenApps, id: \.self) { name in
                            HStack {
                                Text(name)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button {
                                    hiddenApps.removeAll { $0 == name }
                                    UserDefaults.standard.set(hiddenApps, forKey: "hiddenApps")
                                } label: {
                                    Image(systemName: "eye")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.borderless)
                                .help("Show \(name)")
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 6)
                        }
                    }
                }
                .frame(maxHeight: 120)
            }

            HStack {
                Spacer()
                Button("Done") { onDone() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 340)
    }
}


// MARK: - Popover section reorder editor

private struct PopoverSectionsReorderEditor: View {
    @AppStorage("showTotalsHeader") private var showTotalsHeader: Bool = true
    @AppStorage("showAdapterList") private var showAdapterList: Bool = true
    @AppStorage("connectionStatusMode") private var connectionStatusMode: String = "flow"
    @AppStorage("lastConnectionStatusMode") private var lastConnectionStatusMode: String = "flow"
    @AppStorage("showDNSSwitcher") private var showDNSSwitcher: Bool = false
    @AppStorage("showWifiSwitcher") private var showWifiSwitcher: Bool = false
    @AppStorage("showVPN") private var showVPN: Bool = false
    @AppStorage("showTopApps") private var showTopApps: Bool = false
    @AppStorage("showUsageSummary") private var showUsageSummary: Bool = false
    @AppStorage("collectStatistics") private var collectStatistics: Bool = false
    @AppStorage("showTrafficTimer") private var showTrafficTimer: Bool = false
    @AppStorage("fritzBoxEnabled") private var fritzBoxEnabled: Bool = false
    @AppStorage("unifiEnabled") private var unifiEnabled: Bool = false
    @AppStorage("openWRTEnabled") private var openWRTEnabled: Bool = false
    @AppStorage("opnsenseEnabled") private var opnsenseEnabled: Bool = false

    @State private var sections: [PopoverSection] = PopoverSection.resolvedOrder(
        from: UserDefaults.standard.stringArray(forKey: "popoverSectionOrder")
    )

    private var anyRouterEnabled: Bool {
        fritzBoxEnabled || unifiEnabled || openWRTEnabled || opnsenseEnabled
    }

    private func toggleBinding(_ section: PopoverSection) -> Binding<Bool> {
        switch section {
        case .totals:
            return Binding(get: { showTotalsHeader }, set: { showTotalsHeader = $0 })
        case .usage:
            return Binding(get: { showUsageSummary }, set: { showUsageSummary = $0 })
        case .adapters:
            return Binding(get: { showAdapterList }, set: { showAdapterList = $0 })
        case .connection:
            return Binding(
                get: { connectionStatusMode != "none" },
                set: { newValue in
                    if newValue {
                        connectionStatusMode = lastConnectionStatusMode.isEmpty || lastConnectionStatusMode == "none"
                            ? "flow"
                            : lastConnectionStatusMode
                    } else {
                        if connectionStatusMode != "none" {
                            lastConnectionStatusMode = connectionStatusMode
                        }
                        connectionStatusMode = "none"
                    }
                }
            )
        case .dns:
            return Binding(get: { showDNSSwitcher }, set: { showDNSSwitcher = $0 })
        case .router:
            return Binding(
                get: { anyRouterEnabled },
                set: { newValue in
                    if !newValue {
                        fritzBoxEnabled = false
                        unifiEnabled = false
                        openWRTEnabled = false
                        opnsenseEnabled = false
                    }
                    // Turning Router ON here is a no-op — individual routers
                    // need to be configured in the Router pane.
                }
            )
        case .wifi:
            return Binding(get: { showWifiSwitcher }, set: { showWifiSwitcher = $0 })
        case .vpn:
            return Binding(get: { showVPN }, set: { showVPN = $0 })
        case .topApps:
            return Binding(get: { showTopApps }, set: { showTopApps = $0 })
        case .timer:
            return Binding(get: { showTrafficTimer }, set: { showTrafficTimer = $0 })
        }
    }

    private func toggleDisabled(_ section: PopoverSection) -> Bool {
        // Router toggle can only be turned OFF from here (turning on requires
        // configuring an individual router in the Router pane).
        (section == .router && !anyRouterEnabled) || (section == .usage && !collectStatistics)
    }

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(sections) { section in
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .frame(width: 14)
                        Toggle("", isOn: toggleBinding(section))
                            .labelsHidden()
                            .disabled(toggleDisabled(section))
                        Image(systemName: section.systemImage)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 18)
                        Text(LocalizedStringKey(section.displayName))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
                .onMove { source, destination in
                    sections.move(fromOffsets: source, toOffset: destination)
                    persist()
                }
            }
            .listStyle(.plain)
            .frame(height: CGFloat(PopoverSection.allCases.count) * 30 + 12)
            .scrollDisabled(true)
        }
    }

    private func persist() {
        UserDefaults.standard.set(sections.map(\.rawValue), forKey: "popoverSectionOrder")
    }
}

// MARK: - System access controls (Preferences → General)

private struct SystemAccessControls: View {
    @ObservedObject private var wifi = WifiManager.shared
    @State private var helperStatus: String? = nil
    @State private var helperWorking = false

    private var locationStatusLabel: String {
        switch wifi.locationStatus {
        case .notDetermined: return L10n.text("Not requested yet")
        case .denied: return L10n.text("Denied — open System Settings to allow")
        case .authorized: return L10n.text("Granted")
        }
    }

    private var locationButtonTitle: String {
        switch wifi.locationStatus {
        case .notDetermined: return L10n.text("Grant Location Access…")
        case .denied: return L10n.text("Open Location Settings…")
        case .authorized: return L10n.text("Refresh Wi-Fi Scan")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Location -----------------------------------------------------
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button(locationButtonTitle) {
                        wifi.requestLocationAccess()
                    }
                    Spacer()
                    Text(locationStatusLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                PreferenceNote("Required to list nearby Wi-Fi networks. macOS uses the same gate for its own Wi-Fi menu.")
            }

            Divider()

            // Helper -------------------------------------------------------
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button {
                        installHelper()
                    } label: {
                        if helperWorking {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small).frame(width: 12, height: 12)
                                Text("Installing…")
                            }
                        } else {
                            Text("Install Privileged Helper…")
                        }
                    }
                    .disabled(helperWorking)
                    Spacer()
                    if let helperStatus, !helperStatus.isEmpty {
                        Text(helperStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .help(helperStatus)
                            .multilineTextAlignment(.trailing)
                    }
                }
                PreferenceNote("Used to change DNS servers and to persist new Wi-Fi credentials into macOS's Known Networks. macOS may show a \"Background Items Added\" approval prompt the first time.")
            }
        }
    }

    private func installHelper() {
        helperWorking = true
        helperStatus = nil
        Task {
            let outcome = await PrivilegedHelperManager.shared.install()
            await MainActor.run {
                helperWorking = false
                switch outcome {
                case .alreadyEnabled:
                    helperStatus = L10n.text("Already installed")
                case .registered:
                    helperStatus = L10n.text("Registered")
                case .requiresApproval(let msg):
                    helperStatus = msg
                case .unavailable(let msg):
                    helperStatus = msg
                case .failed(let msg):
                    helperStatus = msg
                }
            }
        }
    }
}
