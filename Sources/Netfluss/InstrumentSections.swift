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

/// One section in the Instrument view's columns.
struct InstrumentSection: View {
    let section: PopoverSection

    var body: some View {
        switch section {
        case .adapters: AdaptersColumn()
        case .router: RouterColumn()
        case .topApps: TopAppsColumn()
        case .dns: DNSColumn()
        case .wifi: WifiColumn()
        case .vpn: VPNColumn()
        case .usage: UsageTable()
        case .timer: TimerColumn()
        case .totals, .connection: EmptyView()   // across the top, see InstrumentView
        }
    }
}

private struct AdaptersColumn: View {
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        let adapters = monitor.listedAdapters
        SectionBlock(title: L10n.text("Adapters")) {
            if adapters.isEmpty {
                NoticeText(text: L10n.text("No active adapters"))
            } else {
                VStack(spacing: 0) {
                    ForEach(adapters) { line($0) }
                }
            }
        }
    }

    private func line(_ item: ListedAdapter) -> some View {
        let adapter = item.adapter
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: adapter.systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(adapter.isUp ? Palette.ink : Palette.marker)
                    .frame(width: 16)
                Text(item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(adapter.isUp ? Palette.ink : Palette.secondary)
                    .lineLimit(1)
                    .help(item.title)
                Spacer(minLength: 0)
                AdapterButtons(adapter: adapter).padding(.trailing, -5)
            }
            .frame(height: 24)
            HStack(spacing: 9) {
                RateLabel(rate: adapter.rxRateBps, isDownload: true)
                RateLabel(rate: adapter.txRateBps, isDownload: false)
                Spacer(minLength: 0)
                Text(item.linkSummary(includingType: false))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(height: 16)
        }
        .padding(.top, 3)
        .padding(.bottom, 7)
    }
}

private struct RouterColumn: View {
    @StateObject private var settings = SettingsChanges()
    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            ForEach(RouterKind.enabled()) { kind in
                RouterBlock(kind: kind) { down, up in
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 0) {
                        meter(down, isDownload: true)
                        meter(up, isDownload: false)
                    }
                }
            }
        }
    }

    private func meter(_ rate: RouterReading.Rate, isDownload: Bool) -> some View {
        GridRow {
            RateArrow(isDownload: isDownload)
            Text(RateFormatter.formatRate(rate.bytesPerSecond, useBits: useBits))
                .numberFont()
                .frame(width: 70, alignment: .leading)
            if rate.capacityBitsPerSecond > 0 {
                ThinBar(
                    fraction: rate.fraction,
                    color: isDownload ? downloadAccentColor(for: theme) : uploadAccentColor(for: theme),
                    height: 3
                )
                Text(RateFormatter.formatCapacity(bitsPerSecond: rate.capacityBitsPerSecond, useBits: useBits))
                    .numberFont()
                    .foregroundStyle(Palette.secondary)
                    .gridColumnAlignment(.trailing)
            }
        }
        .frame(height: 20)
    }
}

private struct TopAppsColumn: View {
    @EnvironmentObject private var monitor: NetworkMonitor
    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    private static let rateWidth: CGFloat = 68

    var body: some View {
        SectionBlock(title: L10n.text("Top Apps")) {
            if !monitor.topApps.isEmpty {
                HStack(spacing: 0) {
                    RateArrow(isDownload: true).frame(width: Self.rateWidth, alignment: .trailing)
                    RateArrow(isDownload: false).frame(width: Self.rateWidth, alignment: .trailing)
                }
            }
        } content: {
            TopAppsList(rowHeight: 25) { app, share in
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        AppName(app: app)
                        Spacer(minLength: 6)
                        rate(app.rxRateBps)
                        rate(app.txRateBps)
                    }
                    .frame(height: 23)
                    ThinBar(fraction: share, color: downloadAccentColor(for: theme), height: 2)
                }
            }
        }
    }

    private func rate(_ value: Double) -> some View {
        Text(RateFormatter.formatRate(value, useBits: useBits))
            .numberFont()
            .frame(width: Self.rateWidth, alignment: .trailing)
    }
}

private struct DNSColumn: View {
    @EnvironmentObject private var monitor: NetworkMonitor

    var body: some View {
        SectionBlock(title: L10n.text("DNS")) {
            if monitor.dnsChanging { SmallSpinner() }
        } content: {
            DNSPresetList(rowHeight: 28) { DNSPresetLine(state: $0) }
        }
    }
}

private struct WifiColumn: View {
    @EnvironmentObject private var wifi: WifiManager

    var body: some View {
        SectionBlock(title: L10n.text("Wi-Fi Networks")) {
            if wifi.connectingTo != nil { SmallSpinner() }
        } content: {
            WifiNetworkList(rowHeight: 35) { network in
                HStack(spacing: 9) {
                    SignalBars(level: network.signalBars, color: network.isCurrent ? Palette.accent : Palette.ink)
                    WifiNetworkName(network: network)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct VPNColumn: View {
    @State private var selectedProfileID: UUID?

    var body: some View {
        SectionBlock(title: "VPN") {
            VPNControls(selectedProfileID: $selectedProfileID)
        }
    }
}

private struct TimerColumn: View {
    var body: some View {
        SectionBlock(title: L10n.text("Traffic Timer")) {
            TimerState()
        } content: {
            HStack(spacing: 8) {
                TimerClock(font: .system(size: 30, design: .monospaced), tracking: -1.2)
                    .frame(height: 38)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimerButtons(size: 32, cornerRadius: 6)
            }
            VStack(spacing: 3) {
                TimerTraffic(isDownload: true)
                TimerTraffic(isDownload: false)
            }
            .padding(.top, 2)
            TimerShareBar(height: 3).padding(.vertical, 2)
            TimerFootnotes()
        }
    }
}
