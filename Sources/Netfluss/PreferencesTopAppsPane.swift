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

struct TopAppsPane: View {
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @AppStorage("showTopApps") private var showTopApps = false
    @AppStorage("topAppsGracePeriodEnabled") private var gracePeriodEnabled = false
    @AppStorage("topAppsGracePeriodSeconds") private var gracePeriodSeconds = 3.0
    @AppStorage("excludeLocalNetworkTraffic") private var excludeLocalNetworkTraffic = false
    @State private var hidden: [String] = []

    var body: some View {
        SettingsColumns {
            SettingsGroup("Top Apps") {
                SettingsToggle(
                    "Show top apps by network usage",
                    isOn: $showTopApps,
                    note: "Shows the top 5 processes ranked by current network traffic."
                )
                if showTopApps {
                    SettingsToggle("Keep apps visible after traffic stops", isOn: $gracePeriodEnabled)
                    if gracePeriodEnabled {
                        SettingsChoice("Visible for", selection: $gracePeriodSeconds, options: GracePeriod.options)
                    }
                }
                SettingsToggle(
                    "Exclude local network traffic",
                    isOn: $excludeLocalNetworkTraffic,
                    note: "Traffic to devices on your local network (NAS, home server, printer) is excluded from Top Apps and app statistics. Adapter totals and existing history are not changed; applies from now on."
                )
            }
        } trailing: {
            if showTopApps {
                SettingsGroup("Apps that used bandwidth in the last 60 seconds") {
                    let recent = monitor.recentAppNames.filter { !hidden.contains($0) }
                    if recent.isEmpty {
                        SettingsBlock {
                            SettingsNote("No recent apps detected yet. Keep Top Apps enabled and check back shortly.")
                        }
                    }
                    ForEach(recent, id: \.self) { name in
                        row(name, isShown: true)
                    }
                }
                if !hidden.isEmpty {
                    SettingsGroup("Hidden apps") {
                        ForEach(hidden, id: \.self) { name in
                            row(name, isShown: false)
                        }
                    }
                }
            }
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: .settingsProfileImported)) { _ in load() }
    }

    private func row(_ name: String, isShown: Bool) -> some View {
        HStack(spacing: 10) {
            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(isShown ? Palette.ink : Palette.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            SettingsSwitch(name: L10n.format("Show %@", name), isOn: Binding(
                get: { !hidden.contains(name) },
                set: { show in
                    hidden.removeAll { $0 == name }
                    if !show { hidden.append(name) }
                    UserDefaults.standard.set(hidden, forKey: "hiddenApps")
                }
            ))
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .frame(minHeight: 41)
        .settingsDivider()
    }

    private func load() {
        hidden = UserDefaults.standard.stringArray(forKey: "hiddenApps") ?? []
    }
}
