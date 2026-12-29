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

struct StatisticsPane: View {
    @AppStorage("collectStatistics") private var collectStatistics = false
    @AppStorage("showUsageSummary") private var showUsageSummary = false
    @AppStorage("collectAppStatistics") private var collectAppStatistics = true
    @AppStorage("collectProxyNodeStatistics") private var collectProxyNodeStatistics = false

    var body: some View {
        SettingsColumns {
            SettingsGroup("History") {
                SettingsToggle(
                    "Collect historical statistics",
                    isOn: $collectStatistics,
                    note: "Keeps hourly and daily totals for each adapter. Off by default to avoid extra background work and energy use."
                )
                SettingsToggle(
                    "Display usage summary on popover",
                    isOn: $showUsageSummary,
                    note: "Shows today's and this month's upload, download, and total data in the popover. Requires historical statistics collection."
                )
                .disabled(!collectStatistics)
                if collectStatistics {
                    SettingsToggle(
                        "Collect app statistics",
                        isOn: $collectAppStatistics,
                        note: "Samples per-app network usage in the background, which may increase energy use."
                    )
                    SettingsToggle(
                        "Collect proxy node statistics",
                        isOn: $collectProxyNodeStatistics,
                        note: "Records how much traffic each outbound node carried, for clients that expose the Clash API — sing-box, mihomo, Clash Verge and others. Useful with a metered subscription."
                    )
                }
            }
        } trailing: {
            if collectStatistics, collectProxyNodeStatistics {
                ProxyControllerGroup()
            }
        }
    }
}

private struct ProxyControllerGroup: View {
    @AppStorage("clashAPIHost") private var host = ""
    // Read from the keychain on appear and after an edit, never in `body`.
    @State private var hasSecret = false
    @State private var isTesting = false
    @State private var result: (text: String, succeeded: Bool)?

    /// What the sampler will actually talk to, so the pane and the collector
    /// never disagree about which address is in use.
    private var effectiveHost: String {
        host.isEmpty ? "127.0.0.1:\(ClashAPIMonitor.defaultPort)" : host
    }

    var body: some View {
        SettingsGroup("Proxy controller") {
            SettingsRow("Controller address") {
                SettingsValue(text: host.isEmpty ? "\(effectiveHost) \(L10n.text("(default)"))" : host)
                Button(action: editHost) { LText("Edit…") }
                    .buttonStyle(SettingsButtonStyle())
            }
            SettingsRow("Controller secret") {
                SettingsValue(text: L10n.text(hasSecret ? "Configured" : "None"))
                Button {
                    EditClashSecretController.shared.show(host: effectiveHost, onSave: readSecret)
                } label: { LText("Edit…") }
                    .buttonStyle(SettingsButtonStyle())
            }
            SettingsBlock {
                HStack(spacing: 10) {
                    Button(action: test) { LText("Test connection") }
                        .buttonStyle(SettingsButtonStyle())
                        .disabled(isTesting)
                    if let result {
                        SettingsNote(verbatim: result.text, tint: result.succeeded ? Palette.secondary : Palette.amber)
                    }
                }
                SettingsNote("The Clash API is off unless your client sets external-controller. In sing-box that is experimental.clash_api.external_controller in the config; most GUI clients enable it on 127.0.0.1:9090 already.")
            }
        }
        .onAppear(perform: readSecret)
    }

    private func editHost() {
        EditRouterHostController.shared.show(
            title: "Proxy Controller Address",
            placeholder: "Host:port of the Clash API (default 127.0.0.1:9090)",
            currentHost: host
        ) { host = $0 }
    }

    private var storedSecret: String {
        VPNCredentialStore().load(account: StatisticsManager.proxyNodeSecretAccount)?.password ?? ""
    }

    private func readSecret() {
        hasSecret = !storedSecret.isEmpty
    }

    private func test() {
        isTesting = true
        result = nil
        let host = effectiveHost
        let secret = storedSecret
        Task {
            do {
                let snapshot = try await ClashAPIMonitor.fetchConnections(host: host, secret: secret)
                result = (L10n.format("Connected — %d open connections.", snapshot.connections.count), true)
            } catch {
                result = (StatisticsManager.describe(error), false)
            }
            isTesting = false
        }
    }
}
