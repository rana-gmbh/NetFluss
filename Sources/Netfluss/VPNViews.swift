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
import AppKit
import UniformTypeIdentifiers

// MARK: - Popover section

/// Compact VPN control in the popover: pick a profile + server and connect.
struct VPNSectionView: View {
    let useBits: Bool
    @EnvironmentObject private var vpn: VPNManager
    @EnvironmentObject private var monitor: NetworkMonitor
    @State private var selectedProfileID: UUID?

    private var currentProfile: VPNProfile? { vpn.shownProfile(selected: selectedProfileID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "VPN")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 8)

            if vpn.profiles.isEmpty {
                LText("No VPN profiles. Add one in Preferences → VPN.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            } else if let profile = currentProfile {
                content(for: profile)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder
    private func content(for profile: VPNProfile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if vpn.profiles.count > 1 {
                Picker(selection: Binding(get: { profile.id }, set: { selectedProfileID = $0 })) {
                    ForEach(vpn.profiles) { Text($0.name).tag($0.id) }
                } label: { EmptyView() }
                .labelsHidden()
            }

            if profile.servers.count > 1 {
                Picker(selection: serverBinding(profile)) {
                    ForEach(Array(profile.servers.enumerated()), id: \.offset) { idx, server in
                        Text(server.label).tag(idx)
                    }
                } label: { EmptyView() }
                .labelsHidden()
                .disabled(vpn.isActive(profile))
            }

            HStack(spacing: 8) {
                statusDot(profile)
                Text(vpn.statusText(for: profile))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button(L10n.text(vpn.isActive(profile) ? "Disconnect" : "Connect")) {
                    if vpn.isActive(profile) { vpn.disconnect() } else { vpn.connect(profile) }
                }
                .controlSize(.small)
                .disabled(vpn.status.state.isBusy)
            }

            if vpn.isActive(profile), vpn.status.state == .connected {
                // Exit location: flag + country + public IP (from the external-IP
                // lookup, refreshed on connect), then the assigned tunnel IP.
                HStack(spacing: 6) {
                    if let flag = CountryFlag.emoji(for: monitor.externalIPCountryCode) {
                        Text(flag).font(.system(size: 12))
                    }
                    if let country = CountryFlag.countryName(for: monitor.externalIPCountryCode) {
                        Text(country).font(.system(size: 11))
                    }
                    if monitor.externalIP != "—" {
                        Text(monitor.externalIP)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                if let ip = vpn.status.assignedIP {
                    Text(L10n.format("Tunnel %@", ip))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if vpn.status.profileID == profile.id, case .failed(let message) = vpn.status.state {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private func serverBinding(_ profile: VPNProfile) -> Binding<Int> {
        Binding(
            get: { profile.selectedServerIndex },
            set: { vpn.selectServer($0, for: profile) }
        )
    }

    @ViewBuilder
    private func statusDot(_ profile: VPNProfile) -> some View {
        let color: Color = {
            guard vpn.status.profileID == profile.id else { return .secondary }
            switch vpn.status.state {
            case .connected: return .green
            case .connecting, .reconnecting, .disconnecting: return .yellow
            case .failed: return .red
            case .idle: return .secondary
            }
        }()
        Circle().fill(color).frame(width: 7, height: 7)
    }
}

// MARK: - Add IKEv2 sheet

/// Form to enter IKEv2 (username/password) details, generate a .mobileconfig, and
/// hand it to macOS to install. After approval the service appears under
/// "Add system VPN…".
struct AddIKEv2Sheet: View {
    var onInstalled: () -> Void
    @EnvironmentObject private var vpn: VPNManager
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var server = ""
    @State private var remoteID = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LText("Add IKEv2 VPN").font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                field("Name", text: $name, placeholder: "My VPN")
                field("Server (host or IP)", text: $server, placeholder: "vpn.example.com")
                field("Remote ID", text: $remoteID, placeholder: "vpn.example.com")
                field("Username", text: $username, placeholder: "")
                secureField("Password", text: $password)
            }

            LText("Creates an IKEv2 profile NetFluss connects directly (username/password). The password is stored in your Keychain. If the server uses a private CA, trust its certificate in Keychain Access first.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(L10n.text("Cancel")) { dismiss() }
                Button(L10n.text("Add")) { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty || server.isEmpty || remoteID.isEmpty || username.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    @ViewBuilder
    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LText(label).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField("", text: text, prompt: placeholder.isEmpty ? nil : Text(L10n.text(placeholder)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .labelsHidden()
        }
    }

    @ViewBuilder
    private func secureField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LText(label).font(.system(size: 11)).foregroundStyle(.secondary)
            SecureField("", text: text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .labelsHidden()
        }
    }

    private func create() {
        vpn.addIKEv2Profile(name: name, server: server, remoteID: remoteID, username: username, password: password)
        onInstalled()
        dismiss()
    }
}

// MARK: - Profile installation

/// Hands a .mobileconfig to macOS for installation. Modern macOS no longer shows
/// an install dialog on open — it queues the profile and the user must approve it
/// in System Settings — so we also reveal the file and open the profiles pane.
enum ProfileInstaller {
    static func present(_ url: URL) {
        NSWorkspace.shared.open(url)
        NSWorkspace.shared.activateFileViewerSelecting([url])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            if let pane = URL(string: "x-apple.systempreferences:com.apple.preferences.configurationprofiles") {
                NSWorkspace.shared.open(pane)
            }
        }
    }
}
