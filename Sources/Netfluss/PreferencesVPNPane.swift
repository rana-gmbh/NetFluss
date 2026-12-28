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
import UniformTypeIdentifiers

struct VPNPane: View {
    @EnvironmentObject private var vpn: VPNManager

    var body: some View {
        SettingsColumns {
            if vpn.profiles.isEmpty {
                VPNImportGroup()
            } else {
                SettingsGroup("Profiles") {
                    ForEach(vpn.profiles) { VPNProfileBlock(profile: $0) }
                }
            }
        } trailing: {
            if !vpn.profiles.isEmpty {
                VPNImportGroup()
            }
            SystemVPNGroup()
            VPNDiagnosticsGroup()
        }
    }
}

private struct VPNImportGroup: View {
    @EnvironmentObject private var vpn: VPNManager
    @AppStorage("showVPN") private var showVPN = false
    @State private var error: String?
    @State private var warning: String?

    var body: some View {
        SettingsGroup("VPN") {
            SettingsToggle("Show VPN in popover", isOn: $showVPN)
            SettingsBlock {
                if !VPNManager.bundledToolsSupported {
                    SettingsNote("OpenVPN and WireGuard need macOS 14 or later. IKEv2 and system VPNs still work.")
                }
                SettingsNote("Import a single config file, or a folder or .zip of them (e.g. a provider's router profiles). Each config becomes a selectable server.")
                SettingsButtons {
                    Button { importProfile(kind: .openVPN) } label: { LText("Import OpenVPN profile…") }
                    Button { importProfile(kind: .wireGuard) } label: { LText("Import WireGuard profile…") }
                }
                .buttonStyle(SettingsButtonStyle())
                if let error {
                    SettingsNote(verbatim: error, tint: Palette.red)
                }
                if let warning {
                    SettingsWarning(text: warning)
                }
            }
        }
    }

    private func importProfile(kind: VPNProtocolKind) {
        error = nil
        warning = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.zip, .folder]
        if let type = UTType(filenameExtension: kind == .openVPN ? "ovpn" : "conf") { types.append(type) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            switch kind {
            case .openVPN: warning = try vpn.importOpenVPNProfile(from: url).warnings.first
            case .wireGuard: try vpn.importWireGuardProfile(from: url)
            case .ikev2: break
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct SystemVPNGroup: View {
    @EnvironmentObject private var vpn: VPNManager
    @State private var services: [NativeVPN.Service] = []
    @State private var isAddingIKEv2 = false

    var body: some View {
        SettingsGroup("System VPN (IKEv2 / IPsec / L2TP)") {
            SettingsBlock {
                if services.isEmpty {
                    SettingsNote("No system VPNs found. Configure one in System Settings → VPN, or install a provider configuration profile below.")
                }
                SettingsButtons {
                    if !services.isEmpty {
                        Menu {
                            ForEach(services) { service in
                                Button("\(service.name) — \(service.kind)") { vpn.addNativeProfile(service: service) }
                            }
                        } label: {
                            LText("Add system VPN…")
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                    }
                    Button { isAddingIKEv2 = true } label: { LText("Add IKEv2 VPN…") }
                    Button(action: installConfigurationProfile) { LText("Install configuration profile (.mobileconfig)…") }
                    Button(action: refresh) { LText("Refresh system VPNs") }
                }
                .buttonStyle(SettingsButtonStyle())
            }
        }
        .onAppear(perform: refresh)
        .sheet(isPresented: $isAddingIKEv2) {
            AddIKEv2Sheet(onInstalled: refresh)
        }
    }

    /// Off the main thread: `NativeVPN.list()` spawns `scutil` (30–150 ms),
    /// which froze the pane on open.
    private func refresh() {
        Task {
            services = await Task.detached(priority: .userInitiated) { NativeVPN.list() }.value
        }
    }

    private func installConfigurationProfile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        if let type = UTType(filenameExtension: "mobileconfig") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        ProfileInstaller.present(url)
    }
}

private struct VPNDiagnosticsGroup: View {
    @State private var isCopied = false

    var body: some View {
        SettingsGroup("VPN Diagnostics") {
            SettingsBlock {
                SettingsNote("If a VPN connection fails, copy this log and send it — it records the bundled tools, their architecture, and the connection tool's full output.")
                SettingsButtons {
                    Button {
                        VPNDiagnosticsLog.shared.copyToPasteboard()
                        isCopied = true
                    } label: { LText("Copy VPN diagnostics") }
                    Button { VPNDiagnosticsLog.shared.revealInFinder() } label: { LText("Reveal VPN log in Finder") }
                    Button {
                        VPNDiagnosticsLog.shared.clear()
                        isCopied = false
                    } label: { LText("Clear VPN log") }
                }
                .buttonStyle(SettingsButtonStyle())
                if isCopied {
                    SettingsCheckmark(text: L10n.text("Copied to clipboard."))
                }
            }
        }
    }
}

// MARK: - Profiles

/// One profile: name, server, options and credentials.
private struct VPNProfileBlock: View {
    let profile: VPNProfile
    @EnvironmentObject private var vpn: VPNManager
    @State private var name = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isEditingCredentials = false
    @FocusState private var isNaming: Bool

    /// DNS presets from the DNS pane that have plain servers.
    private var dnsPresets: [DNSPreset] {
        NetworkMonitor.allDNSPresets().filter { !$0.servers.isEmpty && !$0.isEncrypted }
    }

    var body: some View {
        SettingsBlock {
            VStack(alignment: .leading, spacing: 5) {
                header
                SettingsNote(verbatim: subtitle)
            }
            if profile.servers.count > 1 {
                HStack(spacing: 16) {
                    LText("Server")
                    Spacer(minLength: 0)
                    SettingsSelect(
                        name: "Server",
                        selection: Binding(get: { profile.selectedServerIndex }, set: { vpn.selectServer($0, for: profile) }),
                        options: profile.servers.enumerated().map { ($0.offset, $0.element.label) },
                        width: 210
                    )
                }
            }
            options
            if profile.requiresCredentials {
                credentials
            }
        }
        .onAppear { name = profile.name }
    }

    private var header: some View {
        HStack(spacing: 4) {
            TextField("", text: $name, prompt: Text(L10n.text("Name")))
                .settingsField()
                .fontWeight(.semibold)
                .focused($isNaming)
                .onSubmit(rename)
                .onChange(of: isNaming) { isNaming in
                    if !isNaming { rename() }
                }
                .accessibilityLabel(L10n.text("Name"))
                .padding(.trailing, 6)
            if vpn.profiles.count > 1 {
                let index = vpn.profiles.firstIndex { $0.id == profile.id } ?? 0
                moveButton("chevron.up", "Move up", up: true, isEnabled: index > 0)
                moveButton("chevron.down", "Move down", up: false, isEnabled: index < vpn.profiles.count - 1)
            }
            SmallIconButton(symbol: "trash", name: "Delete", tint: Palette.red) { vpn.deleteProfile(profile) }
        }
    }

    private func moveButton(_ symbol: String, _ name: String, up: Bool, isEnabled: Bool) -> some View {
        SmallIconButton(symbol: symbol, name: name, tint: isEnabled ? Palette.secondary : Palette.faint) {
            vpn.moveProfile(profile, up: up)
        }
        .disabled(!isEnabled)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 0) {
            if supportsAutoReconnect {
                Toggle(isOn: Binding(get: { profile.options.autoReconnect }, set: { vpn.setAutoReconnect($0, for: profile) })) {
                    LText("Reconnect automatically")
                }
            }
            Toggle(isOn: Binding(get: { profile.options.connectOnLaunch }, set: { vpn.setConnectOnLaunch($0, for: profile) })) {
                LText("Connect when NetFluss starts")
            }
            Toggle(isOn: Binding(get: { profile.options.useProfileDNS }, set: { vpn.setUseProfileDNS($0, for: profile) })) {
                LText("Use custom DNS while connected")
            }
            if profile.options.useProfileDNS {
                SettingsSelect(
                    name: "Choose a DNS preset",
                    selection: Binding(
                        get: { profile.options.dnsPresetID ?? "" },
                        set: { vpn.setProfileDNSPreset($0.isEmpty ? nil : $0, for: profile) }
                    ),
                    options: [("", L10n.text("Choose a DNS preset"))] + dnsPresets.map { ($0.id, $0.name) },
                    width: 200
                )
                .padding(.leading, 23)
                .padding(.top, 4)
            }
        }
        .toggleStyle(SettingsCheckboxStyle())
    }

    @ViewBuilder
    private var credentials: some View {
        HStack(spacing: 12) {
            if vpn.hasStoredCredentials(profile) {
                SettingsCheckmark(text: L10n.text("Credentials stored"))
            } else {
                SettingsValue(text: L10n.text("Credentials required"), tint: Palette.amber)
            }
            Spacer(minLength: 0)
            Button { isEditingCredentials.toggle() } label: { LText(isEditingCredentials ? "Cancel" : "Edit…") }
                .buttonStyle(SettingsButtonStyle())
        }
        if isEditingCredentials {
            TextField("", text: $username, prompt: Text(L10n.text("Username")))
                .settingsField()
                .accessibilityLabel(L10n.text("Username"))
            SecureField("", text: $password, prompt: Text(L10n.text("Password")))
                .settingsField()
                .accessibilityLabel(L10n.text("Password"))
            Button(action: saveCredentials) { LText("Save credentials") }
                .buttonStyle(SettingsButtonStyle())
        }
    }

    private var subtitle: String {
        if profile.kind == .ikev2 {
            return L10n.format("System VPN · %@", profile.nativeServiceName ?? profile.kind.displayName)
        }
        return L10n.format("%@ · %@ server(s)", profile.kind.displayName, String(profile.servers.count))
    }

    /// Offered only where NetFluss can detect a drop: OpenVPN (management
    /// socket), WireGuard (interface poll) and IKEv2 over NEVPNManager. Services
    /// managed through scutil have no drop signal.
    private var supportsAutoReconnect: Bool {
        switch profile.kind {
        case .openVPN, .wireGuard: return true
        case .ikev2: return profile.ikev2Server != nil
        }
    }

    private func rename() {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = profile.name
        } else {
            vpn.rename(profile, to: name)
        }
    }

    private func saveCredentials() {
        vpn.setCredentials(
            for: profile,
            username: username.isEmpty ? nil : username,
            password: password.isEmpty ? nil : password
        )
        password = ""
        isEditingCredentials = false
    }
}
