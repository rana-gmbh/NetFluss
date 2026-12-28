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

struct DNSPane: View {
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @State private var customPresets: [DNSPreset] = []
    @State private var hidden: Set<String> = []
    @State private var order: [String] = []
    /// Bumped after a built-in is renamed; the names live in UserDefaults, not
    /// in @State, so the list needs a nudge to redraw.
    @State private var renames: UInt = 0

    private var presets: [DNSPreset] {
        _ = renames
        let all = NetworkMonitor.displayedBuiltInDNSPresets() + customPresets
        return order.isEmpty ? all : all.sorted {
            (order.firstIndex(of: $0.id) ?? Int.max) < (order.firstIndex(of: $1.id) ?? Int.max)
        }
    }

    var body: some View {
        let presets = presets
        SettingsColumns {
            DNSSwitcherGroup(
                presets: presets, customPresets: $customPresets, hidden: $hidden, order: $order,
                onRename: { renames &+= 1 }
            )
        } trailing: {
            EncryptedDNSGroup(presets: presets)
            AutomaticDNSGroup(presets: presets)
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: .settingsProfileImported)) { _ in load() }
    }

    private func load() {
        let defaults = UserDefaults.standard
        customPresets = defaults.data(forKey: "customDNSPresets")
            .flatMap { try? JSONDecoder().decode([DNSPreset].self, from: $0) } ?? []
        hidden = Set(defaults.stringArray(forKey: "hiddenDNSPresets") ?? [])
        order = defaults.stringArray(forKey: "dnsPresetOrder") ?? []
        renames &+= 1
    }
}

// MARK: - Switcher

private struct DNSSwitcherGroup: View {
    let presets: [DNSPreset]
    @Binding var customPresets: [DNSPreset]
    @Binding var hidden: Set<String>
    @Binding var order: [String]
    let onRename: () -> Void
    @AppStorage("showDNSSwitcher") private var showDNSSwitcher = false

    var body: some View {
        SettingsGroup("DNS Switcher") {
            SettingsToggle(
                "Show DNS switcher in popover",
                isOn: $showDNSSwitcher,
                note: "DNS changes and Ethernet reconnects install a privileged helper the first time. macOS may ask for administrator approval and, on some systems, additional approval in System Settings."
            )
            if showDNSSwitcher {
                SettingsReorderList(items: presets, rowHeight: 46) { order = $0 } onDrop: {
                    saveOrder()
                } row: { preset in
                    row(preset)
                }
                SettingsBlock {
                    Button(action: add) { LText("Add Custom DNS…") }
                        .buttonStyle(SettingsButtonStyle())
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ preset: DNSPreset) -> some View {
        SettingsSwitch(name: preset.name, isOn: Binding(
            get: { !hidden.contains(preset.id) },
            set: { isShown in
                if isShown { hidden.remove(preset.id) } else { hidden.insert(preset.id) }
                UserDefaults.standard.set(Array(hidden), forKey: "hiddenDNSPresets")
            }
        ))
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(preset.name)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                if let transport = preset.transport {
                    if preset.name.contains(transport.shortName) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Palette.secondary)
                            .accessibilityHidden(true)
                    } else {
                        DNSTransportBadge(transport: transport)
                    }
                }
            }
            if let address = preset.transport?.endpoint ?? (preset.servers.isEmpty ? nil : preset.servers.joined(separator: ", ")) {
                Text(address)
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .truncationMode(.middle)
            }
        }
        .lineLimit(1)
        Spacer(minLength: 0)
        if preset.isBuiltIn {
            SmallIconButton(symbol: "pencil", name: "Rename") { rename(preset) }
        } else {
            SmallIconButton(symbol: "pencil", name: "Edit") { edit(preset) }
            SmallIconButton(symbol: "trash", name: "Delete", tint: Palette.red) { delete(preset) }
        }
    }

    /// Built-in presets can be relabelled but not repointed.
    private func rename(_ preset: DNSPreset) {
        AddDNSWindowController.shared.showRename(preset: preset) { updated in
            NetworkMonitor.setDNSPresetName(updated.name, for: preset.id)
            onRename()
        }
    }

    private func edit(_ preset: DNSPreset) {
        AddDNSWindowController.shared.showEdit(preset: preset) { updated in
            if let index = customPresets.firstIndex(where: { $0.id == updated.id }) {
                customPresets[index] = updated
            }
            savePresets()
        }
    }

    private func delete(_ preset: DNSPreset) {
        customPresets.removeAll { $0.id == preset.id }
        savePresets()
        order.removeAll { $0 == preset.id }
        saveOrder()
    }

    private func add() {
        AddDNSWindowController.shared.show { preset in
            customPresets.append(preset)
            savePresets()
            // In the stored order too, so it appears at the end.
            if !order.contains(preset.id) {
                order.append(preset.id)
                saveOrder()
            }
        }
    }

    private func savePresets() {
        UserDefaults.standard.set(try? JSONEncoder().encode(customPresets), forKey: "customDNSPresets")
    }

    private func saveOrder() {
        UserDefaults.standard.set(order, forKey: "dnsPresetOrder")
    }
}

// MARK: - Encrypted DNS

/// Status of macOS's encrypted-DNS configuration and the one thing the user may
/// have to do about it.
private struct EncryptedDNSGroup: View {
    let presets: [DNSPreset]
    @EnvironmentObject private var monitor: PreferencesNetworkState

    var body: some View {
        let status = monitor.encryptedDNSStatus
        SettingsGroup("Encrypted DNS") {
            SettingsBlock {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol(status))
                        .font(.system(size: 12))
                        .foregroundStyle(status.isActive ? Palette.accent : (status.awaitingUser != nil ? Palette.amber : Palette.secondary))
                        .accessibilityHidden(true)
                    Text(text(status))
                        .fixedSize(horizontal: false, vertical: true)
                }
                SettingsNote(verbatim: L10n.format("DoH and DoT presets use the encrypted DNS built into macOS — no helper and no background service. The first time, macOS asks whether to allow NetFluss's DNS settings; then switch NetFluss on in %@. The encrypted presets start hidden in the popover; switch them on in the DNS switcher list.", EncryptedDNSController.settingsPath))
                if status.awaitingUser != nil || status.isInstalled {
                    SettingsButtons {
                        if status.awaitingUser != nil {
                            Button { EncryptedDNSController.openSystemSettings() } label: { LText("Open System Settings") }
                        }
                        Button(role: .destructive) { monitor.removeEncryptedDNS() } label: { LText("Remove DNS Configuration") }
                            .disabled(monitor.removingEncryptedDNS)
                    }
                    .buttonStyle(SettingsButtonStyle())
                }
                if let error = monitor.encryptedDNSRemoveError {
                    SettingsWarning(text: error)
                }
            }
        }
    }

    private func text(_ status: EncryptedDNSStatus) -> String {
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
            let name = presets.first { $0.target == config.target }?.name ?? config.transport.endpoint
            return enabled
                ? L10n.format("On: %@", name)
                : L10n.format("%1$@ is set up. Switch on NetFluss in %2$@ to use it.", name, EncryptedDNSController.settingsPath)
        }
    }

    private func symbol(_ status: EncryptedDNSStatus) -> String {
        if status.isActive { return "lock.fill" }
        if status.awaitingUser != nil { return "exclamationmark.triangle.fill" }
        return "lock.open"
    }
}

// MARK: - Automatic DNS

private struct AutomaticDNSGroup: View {
    let presets: [DNSPreset]
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @AppStorage("dnsAutoSwitchEnabled") private var isEnabled = false
    @AppStorage("dnsRuleFallbackPresetID") private var fallbackPresetID = ""
    @AppStorage("menuBarShowResolver") private var showsResolver = false
    @State private var rules: [DNSRule] = []

    private var presetChoices: [(value: String, title: String)] {
        presets.map { ($0.id, $0.name) }
    }

    private var currentSSID: String? {
        monitor.adapters.first { $0.type == .wifi && $0.isUp && !($0.wifiSSID ?? "").isEmpty }?.wifiSSID
    }

    private var currentBSSID: String? {
        monitor.adapters.first { $0.type == .wifi && $0.isUp }?.wifiDetail?.bssid
    }

    var body: some View {
        SettingsGroup("Automatic DNS") {
            SettingsToggle(
                "Switch DNS automatically by network",
                isOn: $isEnabled,
                note: "Picks a resolver from the Wi-Fi network you join — one for home, another for public networks. Needs the privileged helper, otherwise every switch would ask for your password."
            )
            if isEnabled {
                ForEach($rules) { $rule in
                    ruleBlock($rule)
                }
                SettingsBlock {
                    HStack(spacing: 12) {
                        Button(action: addCurrentNetwork) { LText("Add current network") }
                            .buttonStyle(SettingsButtonStyle())
                            .disabled(currentSSID == nil)
                        if let currentSSID {
                            SettingsValue(text: currentSSID)
                        }
                    }
                    if currentSSID == nil {
                        SettingsNote("No Wi-Fi network name is available. Join a Wi-Fi network, or allow Location access below — macOS withholds the network name without it.")
                    }
                }
                SettingsRow(
                    "Any other network",
                    note: "Applied on networks without a rule of their own, including wired ones. This is what stops a public resolver following you home."
                ) {
                    SettingsSelect(
                        name: "Any other network",
                        selection: $fallbackPresetID,
                        options: [("", L10n.text("Leave unchanged"))] + presetChoices
                    )
                }
                SettingsBlock {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.accent)
                            .accessibilityHidden(true)
                        Text(explanation)
                            .font(.system(size: 12.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                SettingsToggle(
                    "Show active resolver in menu bar",
                    isOn: $showsResolver,
                    note: "Appears only while the resolver is not the system default, so the menu bar stays quiet on a network you have not overridden."
                )
            }
        }
        .onAppear { rules = DNSRule.load() }
        .onReceive(NotificationCenter.default.publisher(for: .settingsProfileImported)) { _ in rules = DNSRule.load() }
    }

    private func ruleBlock(_ rule: Binding<DNSRule>) -> some View {
        SettingsBlock {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    SettingsSwitch(name: rule.wrappedValue.ssid, isOn: rule.enabled)
                    Text(rule.wrappedValue.ssid)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    SettingsSelect(name: "DNS", selection: rule.presetID, options: presetChoices, width: 160)
                    SmallIconButton(symbol: "trash", name: "Delete", tint: Palette.red) {
                        let id = rule.wrappedValue.id
                        rules.removeAll { $0.id == id }
                        DNSRule.save(rules)
                    }
                }
                Toggle(isOn: Binding(
                    get: { !(rule.wrappedValue.bssid ?? "").isEmpty },
                    set: { rule.wrappedValue.bssid = $0 ? currentBSSID : nil }
                )) {
                    LText("Only this access point")
                }
                .toggleStyle(SettingsCheckboxStyle())
                .disabled(currentBSSID == nil && (rule.wrappedValue.bssid ?? "").isEmpty)
                .padding(.leading, 44)
            }
        }
        .onChange(of: rule.wrappedValue) { _ in DNSRule.save(rules) }
    }

    private func addCurrentNetwork() {
        guard let ssid = currentSSID, !rules.contains(where: { $0.ssid == ssid }) else { return }
        rules.append(DNSRule(ssid: ssid, presetID: "system"))
        DNSRule.save(rules)
    }

    /// Live state from the engine, so a resolver the app changed by itself is
    /// never left unexplained.
    private var explanation: String {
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
}
