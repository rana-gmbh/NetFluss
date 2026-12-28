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

struct GeneralPane: View {
    @AppStorage("appLanguage") private var appLanguage: String = AppLanguage.system.rawValue
    @AppStorage("useBits") private var useBits = false
    @AppStorage("refreshInterval") private var refreshInterval = 1.0
    @AppStorage("automaticUpdateChecksEnabled") private var automaticUpdateChecksEnabled = true
    @AppStorage("lookUpPublicIP") private var lookUpPublicIP = true

    var body: some View {
        SettingsColumns {
            SettingsGroup("Startup") {
                LaunchAtLoginRow()
                SettingsRow("Language", note: "System Default follows the language selected in macOS.") {
                    SettingsSelect(
                        name: "Language",
                        selection: $appLanguage,
                        options: AppLanguage.allCases.map { ($0.rawValue, L10n.text($0.displayName)) }
                    )
                }
            }
            SettingsGroup("Measurement") {
                SettingsToggle("Display rates in bits per second", isOn: $useBits)
                SettingsRow("Refresh interval") {
                    Slider(value: $refreshInterval, in: 0.5...5, step: 0.5) { LText("Refresh interval") }
                        .labelsHidden()
                        .tint(Palette.switchOn)
                        .frame(width: 150)
                    SettingsValue(text: String(format: "%.1f s", refreshInterval), tint: Palette.ink)
                        .frame(width: 36, alignment: .trailing)
                }
            }
            SettingsGroup("Updates and privacy") {
                SettingsToggle(
                    "Check for updates automatically",
                    isOn: $automaticUpdateChecksEnabled,
                    note: "Once a day, NetFluss looks for a new version on GitHub and asks whether to download and install it. You can also check any time from the menu bar icon's right-click menu or in About."
                )
                SettingsToggle(
                    "Look up public IP addresses and countries",
                    isOn: $lookUpPublicIP,
                    note: "Asks ipify and ipwho.is for your public IP address and its country, and api.country.is for the countries in Network Slice. With this off, NetFluss shows no external IP, country or flag."
                )
            }
        } trailing: {
            SettingsGroup("System access") {
                LocationAccessBlock()
                PrivilegedHelperBlock()
            }
            SettingsGroup("Transfer Settings") {
                SettingsBlock {
                    SettingsTransferControls()
                }
            }
        }
    }
}

/// Launch at login (issue #67). Every SMAppService state gets its own
/// explanation: the old toggle swallowed all of them and snapped back off,
/// which users reasonably read as "greyed out".
private struct LaunchAtLoginRow: View {
    @State private var state: LaunchAtLoginState = .off
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            SettingsToggle("Launch at login", isOn: Binding(
                get: { state.isOn },
                set: { enable in
                    let result = LaunchAtLogin.set(enabled: enable)
                    state = result.state
                    error = result.error
                }
            ))
            // Only a translocated copy is disabled outright: nothing the user does
            // in NetFluss can register it, so a live switch would just lie.
            .disabled(state == .unavailable && LaunchAtLogin.isTranslocated)

            switch state {
            case .needsApproval:
                SettingsBlock {
                    SettingsNote("macOS is waiting for you to allow NetFluss under System Settings → General → Login Items & Extensions.")
                    Button { LaunchAtLogin.openLoginItemsSettings() } label: { LText("Open Login Items…") }
                        .buttonStyle(SettingsButtonStyle())
                }
            case .unavailable:
                SettingsBlock {
                    SettingsNote("macOS only opens NetFluss at login when it runs from the Applications folder. Move it there and open it again.")
                }
            case .on, .off:
                if let error {
                    SettingsBlock { SettingsWarning(text: error) }
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refresh() }
    }

    private func refresh() {
        let current = LaunchAtLogin.currentState
        if current != state {
            state = current
            // A state change from outside, such as approving it in System
            // Settings, makes any earlier error stale.
            error = nil
        }
    }
}

private struct LocationAccessBlock: View {
    @ObservedObject private var wifi = WifiManager.shared

    private var buttonTitle: String {
        switch wifi.locationStatus {
        case .notDetermined: return "Grant Location Access…"
        case .denied: return "Open Location Settings…"
        case .authorized: return "Refresh Wi-Fi Scan"
        }
    }

    var body: some View {
        SettingsBlock {
            HStack(spacing: 12) {
                LText("Location")
                Spacer(minLength: 0)
                switch wifi.locationStatus {
                case .notDetermined: SettingsValue(text: L10n.text("Not requested yet"))
                case .denied: SettingsValue(text: L10n.text("Denied — open System Settings to allow"), tint: Palette.amber)
                case .authorized: SettingsCheckmark(text: L10n.text("Granted"))
                }
            }
            SettingsNote("Required to list nearby Wi-Fi networks. macOS uses the same gate for its own Wi-Fi menu.")
            Button { wifi.requestLocationAccess() } label: { LText(buttonTitle) }
                .buttonStyle(SettingsButtonStyle())
        }
    }
}

private struct PrivilegedHelperBlock: View {
    @State private var isWorking = false
    @State private var installed: String?
    @State private var problem: String?

    var body: some View {
        SettingsBlock {
            HStack(spacing: 12) {
                LText("Privileged helper")
                Spacer(minLength: 0)
                if let installed {
                    SettingsCheckmark(text: installed)
                }
            }
            SettingsNote("Used to change DNS servers and to persist new Wi-Fi credentials into macOS's Known Networks. macOS may show a \"Background Items Added\" approval prompt the first time.")
            if let problem {
                SettingsWarning(text: problem)
            }
            Button(action: install) {
                HStack(spacing: 6) {
                    if isWorking {
                        ProgressView().controlSize(.small).frame(width: 12, height: 12)
                    }
                    LText(isWorking ? "Installing…" : "Install Privileged Helper…")
                }
            }
            .buttonStyle(SettingsButtonStyle())
            .disabled(isWorking)
        }
    }

    private func install() {
        isWorking = true
        installed = nil
        problem = nil
        Task {
            let outcome = await PrivilegedHelperManager.shared.install()
            isWorking = false
            switch outcome {
            case .alreadyEnabled: installed = L10n.text("Already installed")
            case .registered: installed = L10n.text("Registered")
            case .requiresApproval(let message), .unavailable(let message), .failed(let message): problem = message
            }
        }
    }
}
