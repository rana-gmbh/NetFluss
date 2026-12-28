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

struct AdaptersPane: View {
    @EnvironmentObject private var monitor: PreferencesNetworkState
    @AppStorage("showInactive") private var showInactive = false
    @AppStorage("showOtherAdapters") private var showOtherAdapters = false
    @AppStorage("adapterGracePeriodEnabled") private var adapterGracePeriodEnabled = false
    @AppStorage("adapterGracePeriodSeconds") private var adapterGracePeriodSeconds = 3.0
    @AppStorage("totalsOnlyVisibleAdapters") private var totalsOnlyVisibleAdapters = false
    @AppStorage("excludeTunnelAdaptersFromTotals") private var excludeTunnelAdaptersFromTotals = false

    @State private var hidden: Set<String> = []
    @State private var names: [String: String] = [:]
    @State private var order: [String] = []
    @State private var renaming: AdapterStatus?

    var body: some View {
        SettingsColumns {
            SettingsGroup("Adapters", footer: rows.isEmpty ? nil : "Drag to change the order in the main window.") {
                if rows.isEmpty {
                    SettingsBlock { SettingsNote("No adapters match current filters.") }
                } else {
                    SettingsReorderList(items: rows, rowHeight: 41) { order = $0 } onDrop: {
                        UserDefaults.standard.set(order, forKey: "adapterOrder")
                    } row: { adapter in
                        row(adapter)
                    }
                }
            }
        } trailing: {
            SettingsGroup("Adapter Visibility") {
                SettingsToggle("Show inactive adapters", isOn: $showInactive)
                SettingsToggle("Show other adapters (VPN, virtual)", isOn: $showOtherAdapters)
                SettingsToggle("Hide adapters after inactivity", isOn: $adapterGracePeriodEnabled)
                if adapterGracePeriodEnabled {
                    SettingsChoice("Hide after", selection: $adapterGracePeriodSeconds, options: GracePeriod.options)
                }
            }
            SettingsGroup("Totals") {
                SettingsToggle(
                    "Only include visible adapters in totals",
                    isOn: $totalsOnlyVisibleAdapters,
                    note: "The Download and Upload summary and the menu bar use only the adapters switched on here."
                )
                SettingsToggle(
                    "Exclude VPN/tunnel adapters from totals",
                    isOn: $excludeTunnelAdaptersFromTotals,
                    note: "Leaves out utun, tun, tap, ipsec and ppp. Loopback and AirDrop never count, since they carry no internet traffic."
                )
            }
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: .settingsProfileImported)) { _ in load() }
        .sheet(item: $renaming) { adapter in
            RenameAdapterSheet(
                adapter: adapter,
                currentName: names[adapter.id] ?? "",
                onSave: { name in
                    names[adapter.id] = name.isEmpty ? nil : name
                    UserDefaults.standard.set(try? JSONEncoder().encode(names), forKey: "adapterCustomNames")
                    renaming = nil
                },
                onCancel: { renaming = nil }
            )
        }
    }

    @ViewBuilder
    private func row(_ adapter: AdapterStatus) -> some View {
        let name = names[adapter.id].flatMap { $0.isEmpty ? nil : $0 } ?? adapter.displayName
        SettingsSwitch(name: name, isOn: Binding(
            get: { !hidden.contains(adapter.id) },
            set: { isShown in
                if isShown { hidden.remove(adapter.id) } else { hidden.insert(adapter.id) }
                UserDefaults.standard.set(Array(hidden), forKey: "hiddenAdapters")
            }
        ))
        Image(systemName: adapter.systemImage)
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink)
            .frame(width: 18)
            .accessibilityHidden(true)
        Text(name)
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
        Spacer(minLength: 0)
        Text(adapter.id)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Palette.secondary)
        SmallIconButton(symbol: "pencil", name: "Rename") { renaming = adapter }
    }

    private var rows: [AdapterStatus] {
        monitor.adapters
            .filter { adapter in
                if !showOtherAdapters, adapter.type == .other { return false }
                if !showInactive, adapter.rxRateBps == 0, adapter.txRateBps == 0, !adapter.isUp { return false }
                return true
            }
            .sorted {
                let first = order.firstIndex(of: $0.id) ?? Int.max
                let second = order.firstIndex(of: $1.id) ?? Int.max
                return first != second
                    ? first < second
                    : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
    }

    private func load() {
        let defaults = UserDefaults.standard
        hidden = Set(defaults.stringArray(forKey: "hiddenAdapters") ?? [])
        names = AdapterStatus.customNames(in: defaults)
        order = defaults.stringArray(forKey: "adapterOrder") ?? []
    }
}

/// How long something stays visible after its traffic stopped.
enum GracePeriod {
    static let options: [(value: Double, title: String)] = [(3, "3 s"), (5, "5 s"), (10, "10 s")]
}

struct RenameAdapterSheet: View {
    let adapter: AdapterStatus
    let currentName: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String = ""

    var body: some View {
        VStack(spacing: 16) {
            Text(L10n.format("Rename “%@”", adapter.displayName))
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
