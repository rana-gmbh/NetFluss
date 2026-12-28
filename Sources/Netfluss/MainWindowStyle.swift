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

import Foundation

/// Which layout the main window (popover and pinned window) uses.
enum MainWindowStyle: String, CaseIterable, Identifiable, Sendable {
    /// Everything in one wide view: graph on top, the sections in columns.
    case instrument
    /// One calm column whose lists fold away.
    case quiet
    /// Everything at a glance on tiles; lists open on a page of their own.
    case tiles
    /// The single 340 pt column NetFluss had up to 2.9.
    case classic

    static let defaultsKey = "mainWindowStyle"

    var id: Self { self }

    static var current: MainWindowStyle {
        current(from: .standard)
    }

    static func current(from defaults: UserDefaults) -> MainWindowStyle {
        defaults.string(forKey: defaultsKey).flatMap(MainWindowStyle.init(rawValue:)) ?? .instrument
    }

    var displayName: String {
        switch self {
        case .instrument: return "Instrument"
        case .quiet: return "Quiet"
        case .tiles: return "Tiles"
        case .classic: return "Classic"
        }
    }

    var summary: String {
        switch self {
        case .instrument: return "Everything in one wide view"
        case .quiet: return "One column, details fold away"
        case .tiles: return "Glance first, open what you need"
        case .classic: return "One narrow column"
        }
    }

    /// Each view keeps its own section order: Instrument fills columns, so the
    /// order that reads well in one column doesn't read well there.
    var sectionOrderKey: String {
        switch self {
        case .instrument: return "instrumentSectionOrder"
        case .quiet: return "quietSectionOrder"
        case .tiles: return "tilesSectionOrder"
        case .classic: return "popoverSectionOrder"
        }
    }

    /// The height the user dragged the popover to, 0 = fit the content.
    var popoverHeightKey: String {
        switch self {
        case .instrument: return "instrumentPopoverHeight"
        case .quiet: return "quietPopoverHeight"
        case .tiles: return "tilesPopoverHeight"
        case .classic: return "popoverHeight"
        }
    }

    var defaultSectionOrder: [PopoverSection] {
        switch self {
        case .instrument:
            return [.totals, .connection, .adapters, .router, .topApps, .dns, .wifi, .vpn, .usage, .timer]
        case .quiet:
            return [.totals, .adapters, .connection, .dns, .wifi, .vpn, .router, .topApps, .usage, .timer]
        case .tiles:
            return [.totals, .adapters, .connection, .dns, .vpn, .wifi, .router, .topApps, .usage, .timer]
        case .classic:
            return PopoverSection.defaultOrder
        }
    }

    /// Sections with a fixed place at the top of the window, so they can be
    /// switched off but not dragged.
    var fixedSections: [PopoverSection] {
        switch self {
        case .instrument: return InstrumentLayout.wideSections
        case .quiet, .tiles: return [.totals]
        case .classic: return []
        }
    }

    func sectionOrder(from defaults: UserDefaults = .standard) -> [PopoverSection] {
        let order = PopoverSection.resolvedOrder(
            from: defaults.stringArray(forKey: sectionOrderKey),
            defaultOrder: defaultSectionOrder
        )
        let fixed = fixedSections
        return fixed + order.filter { !fixed.contains($0) }
    }
}

extension PopoverSection {
    /// Whether the user switched the section on. Several sections share their
    /// switch with a settings pane, hence the different keys.
    func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        switch self {
        case .totals: return defaults.bool(forKey: "showTotalsHeader")
        case .usage: return defaults.bool(forKey: "showUsageSummary") && defaults.bool(forKey: "collectStatistics")
        case .adapters: return defaults.bool(forKey: "showAdapterList")
        case .connection: return (defaults.string(forKey: "connectionStatusMode") ?? "flow") != "none"
        case .dns: return defaults.bool(forKey: "showDNSSwitcher")
        case .router: return !RouterKind.enabled(in: defaults).isEmpty
        case .wifi: return defaults.bool(forKey: "showWifiSwitcher")
        case .vpn: return defaults.bool(forKey: "showVPN")
        case .topApps: return defaults.bool(forKey: "showTopApps")
        case .timer: return defaults.bool(forKey: "showTrafficTimer")
        }
    }

    func setEnabled(_ isOn: Bool, in defaults: UserDefaults = .standard) {
        switch self {
        case .totals: defaults.set(isOn, forKey: "showTotalsHeader")
        case .usage: defaults.set(isOn, forKey: "showUsageSummary")
        case .adapters: defaults.set(isOn, forKey: "showAdapterList")
        case .connection:
            // Comes back as the list or the flow, whichever it was.
            let mode = defaults.string(forKey: "connectionStatusMode") ?? "flow"
            if isOn {
                let last = defaults.string(forKey: "lastConnectionStatusMode") ?? "flow"
                defaults.set(last.isEmpty || last == "none" ? "flow" : last, forKey: "connectionStatusMode")
            } else {
                if mode != "none" { defaults.set(mode, forKey: "lastConnectionStatusMode") }
                defaults.set("none", forKey: "connectionStatusMode")
            }
        case .dns: defaults.set(isOn, forKey: "showDNSSwitcher")
        case .router:
            // Only off: which router to switch on is a choice for its own pane.
            guard !isOn else { return }
            for kind in RouterKind.allCases { defaults.set(false, forKey: kind.enabledKey) }
        case .wifi: defaults.set(isOn, forKey: "showWifiSwitcher")
        case .vpn: defaults.set(isOn, forKey: "showVPN")
        case .topApps: defaults.set(isOn, forKey: "showTopApps")
        case .timer: defaults.set(isOn, forKey: "showTrafficTimer")
        }
    }

    /// False where another setting has to come first: a router to ask, or the
    /// statistics to sum up.
    func canBeSwitched(in defaults: UserDefaults = .standard) -> Bool {
        switch self {
        case .router: return isEnabled(in: defaults)
        case .usage: return defaults.bool(forKey: "collectStatistics")
        default: return true
        }
    }
}

enum RouterKind: String, CaseIterable, Identifiable, Sendable {
    case fritzBox
    case unifi
    case openWRT
    case opnsense

    var id: Self { self }

    var enabledKey: String {
        switch self {
        case .fritzBox: return "fritzBoxEnabled"
        case .unifi: return "unifiEnabled"
        case .openWRT: return "openWRTEnabled"
        case .opnsense: return "opnsenseEnabled"
        }
    }

    /// Brand names, not localised.
    var name: String {
        switch self {
        case .fritzBox: return "Fritz!Box"
        case .unifi: return "UniFi"
        case .openWRT: return "OpenWRT"
        case .opnsense: return "OPNsense"
        }
    }

    static func enabled(in defaults: UserDefaults = .standard) -> [RouterKind] {
        allCases.filter { defaults.bool(forKey: $0.enabledKey) }
    }
}

/// Where the Instrument view puts its sections: the wide ones across the top,
/// the others in up to three columns, filled in the user's order.
struct InstrumentLayout: Equatable {
    static let wideSections: [PopoverSection] = [.totals, .connection]

    private static let singleWidth: CGFloat = 530
    private static let pairWidth: CGFloat = 580
    private static let fullWidth: CGFloat = 820
    private static let leadingColumnWidth: CGFloat = 290

    let columns: [[PopoverSection]]
    let width: CGFloat

    /// `availableWidth` is what the screen has to offer; a narrower screen gets
    /// fewer columns rather than squeezed ones.
    init(sections: [PopoverSection], weights: [PopoverSection: CGFloat] = [:], availableWidth: CGFloat = .infinity) {
        let stacked = sections.filter { !Self.wideSections.contains($0) }
        var count = min(3, max(1, stacked.count))
        while count > 1, Self.width(forColumns: count) > availableWidth { count -= 1 }

        columns = Self.split(stacked, into: count) { weights[$0] ?? 100 }
        width = min(Self.width(forColumns: count), availableWidth)
    }

    /// Layout for the current settings.
    @MainActor
    static func current(availableWidth: CGFloat = .infinity, defaults: UserDefaults = .standard) -> InstrumentLayout {
        InstrumentLayout(
            sections: MainWindowStyle.instrument.sectionOrder(from: defaults).filter { $0.isEnabled(in: defaults) },
            weights: weights(from: defaults),
            availableWidth: availableWidth
        )
    }

    func width(ofColumn index: Int) -> CGFloat {
        guard columns.count == 3 else { return width / CGFloat(max(1, columns.count)) }
        // Adapter names and rates need the most room.
        let leading = min(Self.leadingColumnWidth, width * 0.36)
        return index == 0 ? leading : (width - leading) / 2
    }

    private static func width(forColumns count: Int) -> CGFloat {
        switch count {
        case 1: return singleWidth
        case 2: return pairWidth
        default: return fullWidth
        }
    }

    /// Rough section heights, taken from the settings and never from live data:
    /// a Wi-Fi scan or a dropped adapter must not move sections between columns.
    @MainActor
    private static func weights(from defaults: UserDefaults) -> [PopoverSection: CGFloat] {
        let presets = NetworkMonitor.allDNSPresets().count
        let networks = defaults.bool(forKey: "wifiLimitEnabled") ? min(defaults.integer(forKey: "wifiLimitCount"), 6) : 5
        return [
            .adapters: 125,
            .router: CGFloat(RouterKind.enabled(in: defaults).count) * 78,
            .topApps: 160,
            .dns: 40 + 28 * CGFloat(presets),
            .wifi: 40 + 35 * CGFloat(networks),
            .vpn: 125,
            .usage: 105,
            .timer: 170
        ]
    }

    /// Splits the list, in order, into `count` runs whose tallest is as short as
    /// possible. At most eight sections and three runs, so trying all is cheap.
    static func split(
        _ sections: [PopoverSection],
        into count: Int,
        weight: (PopoverSection) -> CGFloat
    ) -> [[PopoverSection]] {
        guard !sections.isEmpty else { return [] }
        guard count > 1, sections.count > 1 else { return [sections] }

        func height(_ run: ArraySlice<PopoverSection>) -> CGFloat { run.reduce(0) { $0 + weight($1) } }

        var best: (cost: CGFloat, spread: CGFloat, columns: [[PopoverSection]])?
        for cut in 1...(sections.count - count + 1) {
            let head = sections[..<cut]
            let tail = split(Array(sections[cut...]), into: count - 1, weight: weight)
            let heights = [height(head)] + tail.map { height($0[...]) }
            let cost = heights.max() ?? 0
            let spread = heights.reduce(0) { $0 + $1 * $1 }
            if best == nil || cost < best!.cost || (cost == best!.cost && spread < best!.spread) {
                best = (cost, spread, [Array(head)] + tail)
            }
        }
        return best?.columns ?? [sections]
    }
}

/// How the Tiles view arranges its sections: wide ones take a whole row, small
/// ones share one.
struct TilesLayout: Equatable {
    enum Tile: Hashable {
        case section(PopoverSection)
        /// Each router has a tile of its own.
        case router(RouterKind)

        fileprivate enum Size { case wide, tall, small }

        /// Only tiles of about the same height go side by side.
        fileprivate var size: Size {
            switch self {
            case .section(.usage), .section(.timer): return .tall
            case .section(.dns), .section(.wifi), .section(.vpn), .router: return .small
            case .section: return .wide
            }
        }
    }

    struct Row: Equatable, Identifiable {
        var tiles: [Tile]
        var id: Tile { tiles[0] }
    }

    private(set) var rows: [Row] = []

    /// Keeps the user's order, except that a tile moves up when a row above still
    /// has room for it. One that finds no partner gets the whole row.
    init(sections: [PopoverSection], routers: [RouterKind]) {
        var openRow: [Tile.Size: Int] = [:]
        for tile in sections.flatMap({ $0 == .router ? routers.map(Tile.router) : [.section($0)] }) {
            if let index = openRow.removeValue(forKey: tile.size) {
                rows[index].tiles.append(tile)
            } else {
                if tile.size != .wide { openRow[tile.size] = rows.count }
                rows.append(Row(tiles: [tile]))
            }
        }
    }

    /// Layout for the current settings.
    static func current(from defaults: UserDefaults = .standard) -> TilesLayout {
        TilesLayout(
            sections: MainWindowStyle.tiles.sectionOrder(from: defaults).filter { $0 != .totals && $0.isEnabled(in: defaults) },
            routers: RouterKind.enabled(in: defaults)
        )
    }
}
