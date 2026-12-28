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

struct RouterPane: View {
    var body: some View {
        SettingsColumns {
            FritzBoxGroup()
            UniFiGroup()
        } trailing: {
            OpenWRTGroup()
            OPNsenseGroup()
        }
    }
}

/// The address row every router has: its own address, or the current gateway.
private struct RouterAddressRow: View {
    let kind: RouterKind
    @Binding var host: String
    @EnvironmentObject private var monitor: PreferencesNetworkState

    var body: some View {
        SettingsRow("Router address") {
            SettingsValue(text: host.isEmpty ? "\(monitor.gatewayIP) \(L10n.text("(auto)"))" : host)
            Button(action: edit) { LText("Edit…") }
                .buttonStyle(SettingsButtonStyle())
        }
    }

    private func edit() {
        switch kind {
        case .fritzBox:
            EditFritzBoxHostController.shared.show(currentHost: host) { host = $0 }
        case .unifi, .openWRT, .opnsense:
            EditRouterHostController.shared.show(
                title: "\(kind.name) Address",
                placeholder: kind == .unifi ? "Router IP (auto-detect)" : "Router IP or URL (auto uses gateway)",
                currentHost: host
            ) { newHost in
                host = newHost
                TLSPinStore.resetTrust(host: newHost.isEmpty ? monitor.gatewayIP : newHost)
            }
        }
    }
}

private struct CredentialsRow: View {
    let title: String
    let isConfigured: Bool
    let edit: () -> Void

    var body: some View {
        SettingsRow(title) {
            SettingsValue(
                text: L10n.text(isConfigured ? "Configured" : "Not set"),
                tint: isConfigured ? Palette.secondary : Palette.amber
            )
            Button(action: edit) { LText("Edit…") }
                .buttonStyle(SettingsButtonStyle())
        }
    }
}

private struct RouterNoteBlock: View {
    let note: String
    let error: String?

    var body: some View {
        SettingsBlock {
            SettingsNote(note)
            if let error {
                SettingsWarning(text: error)
            }
        }
    }
}

private extension View {
    /// Asks the keychain whether credentials are stored: when the group appears,
    /// when `key` changes and after an editor saved. Never in `body`, since each
    /// answer is a round trip to the security daemon.
    func readingCredentials(for key: String, _ read: @escaping () -> Void) -> some View {
        onAppear(perform: read)
            .onChange(of: key) { _ in read() }
            .onReceive(NotificationCenter.default.publisher(for: .routerCredentialsChanged)) { _ in read() }
            .onReceive(NotificationCenter.default.publisher(for: .settingsProfileImported)) { _ in read() }
    }
}

@MainActor
private func credentialsDidChange() {
    NotificationCenter.default.post(name: .routerCredentialsChanged, object: nil)
}

private struct FritzBoxGroup: View {
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @AppStorage("fritzBoxEnabled") private var isEnabled = false
    @AppStorage("fritzBoxHost") private var host = ""

    var body: some View {
        SettingsGroup("Fritz!Box Bandwidth") {
            SettingsToggle("Show Fritz!Box bandwidth in popover", isOn: $isEnabled)
            if isEnabled {
                RouterAddressRow(kind: .fritzBox, host: $host)
                RouterNoteBlock(
                    note: "Queries your Fritz!Box via TR-064 (no authentication needed for bandwidth data). Auto uses the current default gateway. Set a fixed address if your Fritz!Box is reachable at a different IP. Port 49000 must be reachable.",
                    error: monitor.fritzBoxError
                )
            }
        }
    }
}

private struct UniFiGroup: View {
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @AppStorage("unifiEnabled") private var isEnabled = false
    @AppStorage("unifiHost") private var host = ""
    @AppStorage("unifiUseAPIKey") private var usesAPIKey = false
    @State private var isConfigured = false

    private var effectiveHost: String { host.isEmpty ? monitor.gatewayIP : host }

    var body: some View {
        SettingsGroup("UniFi Bandwidth") {
            SettingsToggle("Show UniFi bandwidth in popover", isOn: $isEnabled)
            if isEnabled {
                RouterAddressRow(kind: .unifi, host: $host)
                SettingsChoice("Authentication", selection: $usesAPIKey, options: [
                    (false, L10n.text("Local admin")), (true, L10n.text("API key"))
                ])
                CredentialsRow(title: usesAPIKey ? "API key" : "Credentials", isConfigured: isConfigured, edit: edit)
                RouterNoteBlock(
                    note: usesAPIKey
                        ? "Queries your UniFi gateway via its local API (HTTPS) using a Network API key. Create one in the UniFi Network app under Settings → Control Plane → Integrations. API keys work with 2FA enabled and never expire."
                        : "Queries your UniFi gateway via its local API (HTTPS). Requires a local admin account on the UniFi controller. If the account has 2FA enabled, use an API key instead — password login cannot complete a 2FA challenge.",
                    error: monitor.unifiError
                )
            }
        }
        .readingCredentials(for: "\(effectiveHost) \(usesAPIKey)") {
            isConfigured = usesAPIKey
                ? UniFiMonitor.loadAPIKey(host: effectiveHost) != nil
                : UniFiMonitor.loadCredentials(host: effectiveHost) != nil
        }
    }

    private func edit() {
        let host = effectiveHost
        if usesAPIKey {
            EditUniFiAPIKeyController.shared.show(host: host) { credentialsDidChange() }
        } else {
            EditRouterCredentialsController.shared.show(title: "UniFi Credentials", host: host) { username, password in
                UniFiMonitor.saveCredentials(host: host, username: username, password: password)
                credentialsDidChange()
            }
        }
    }
}

private struct OpenWRTGroup: View {
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @AppStorage("openWRTEnabled") private var isEnabled = false
    @AppStorage("openWRTHost") private var host = ""
    @State private var isConfigured = false

    private var effectiveHost: String { host.isEmpty ? monitor.gatewayIP : host }

    var body: some View {
        SettingsGroup("OpenWRT Bandwidth") {
            SettingsToggle("Show OpenWRT bandwidth in popover", isOn: $isEnabled)
            if isEnabled {
                RouterAddressRow(kind: .openWRT, host: $host)
                CredentialsRow(title: "Credentials", isConfigured: isConfigured) {
                    let host = effectiveHost
                    EditRouterCredentialsController.shared.show(title: "OpenWRT Credentials", host: host) { username, password in
                        OpenWRTMonitor.saveCredentials(host: host, username: username, password: password)
                        credentialsDidChange()
                    }
                }
                RouterNoteBlock(
                    note: "Queries your OpenWRT router via ubus JSON-RPC over HTTPS. Auto uses the current default gateway, which may be the wrong router on dual-router setups. Set a fixed OpenWRT IP or URL if needed — for plain HTTP, enter http://<IP>. Requires the router's admin credentials and the uhttpd-mod-ubus package.",
                    error: monitor.openWRTError
                )
            }
        }
        .readingCredentials(for: effectiveHost) {
            isConfigured = OpenWRTMonitor.loadCredentials(host: effectiveHost) != nil
        }
    }
}

private struct OPNsenseGroup: View {
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @AppStorage("opnsenseEnabled") private var isEnabled = false
    @AppStorage("opnsenseHost") private var host = ""
    @State private var isConfigured = false

    private var effectiveHost: String { host.isEmpty ? monitor.gatewayIP : host }

    var body: some View {
        SettingsGroup("OPNsense Bandwidth") {
            SettingsToggle("Show OPNsense bandwidth in popover", isOn: $isEnabled)
            if isEnabled {
                RouterAddressRow(kind: .opnsense, host: $host)
                CredentialsRow(title: "API Credentials", isConfigured: isConfigured) {
                    EditOPNsenseCredentialsController.shared.show(host: effectiveHost) { credentialsDidChange() }
                }
                RouterNoteBlock(
                    note: "Queries your OPNsense router via its REST API over HTTPS. Auto uses the current default gateway. If the web interface uses plain HTTP or a different port, enter the full URL (e.g. http://192.168.1.1 or https://192.168.1.1:8443). Requires an API key and secret configured in OPNsense.",
                    error: monitor.opnsenseError
                )
            }
        }
        .readingCredentials(for: effectiveHost) {
            isConfigured = OPNsenseMonitor.loadCredentials(host: effectiveHost) != nil
        }
    }
}
