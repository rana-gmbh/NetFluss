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

struct WifiPane: View {
    @AppStorage("showWifiSwitcher") private var showWifiSwitcher = false
    @AppStorage("wifiLimitEnabled") private var limitEnabled = false
    @AppStorage("wifiLimitCount") private var limitCount = 10

    var body: some View {
        SettingsGroup("Wi-Fi Switcher") {
            SettingsToggle(
                "Show Wi-Fi networks in popover",
                isOn: $showWifiSwitcher,
                note: "Lists nearby Wi-Fi networks from the system's cached scan. Tap a row to join — saved networks reconnect immediately, new secured networks prompt for a password."
            )
            if showWifiSwitcher {
                SettingsToggle("Only show the strongest networks", isOn: $limitEnabled)
                if limitEnabled {
                    SettingsRow(
                        "Maximum networks shown",
                        note: "Pinned networks and the currently-connected network always appear regardless of this limit."
                    ) {
                        SettingsStepper(
                            name: "Maximum networks shown",
                            value: Binding(get: { Double(limitCount) }, set: { limitCount = Int($0) }),
                            range: 1...30
                        )
                    }
                }
            }
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
    }
}
