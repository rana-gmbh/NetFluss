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

struct AppearancePane: View {
    @AppStorage("menuBarMode") private var menuBarMode = "rates"
    /// Bumped on every settings change: the menu bar preview reads UserDefaults.
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            MainWindowStylePicker()
            SettingsColumns {
                MenuBarRatesGroup()
                ColorsGroup()
                if menuBarMode != "icon" {
                    MenuBarIndicatorsGroup()
                }
            } trailing: {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsHeading("Menu bar preview")
                    MenuBarPreviewStrip(isDark: true, revision: revision)
                    MenuBarPreviewStrip(isDark: false, revision: revision)
                }
                IPAddressesGroup()
                MainWindowSectionsGroup()
            }
        }
        .onAppear {
            // Values older versions stored.
            if menuBarMode == "sparkline" { menuBarMode = "dashboard" }
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            revision &+= 1
        }
    }
}

// MARK: - Main window view

private struct MainWindowStylePicker: View {
    @AppStorage(MainWindowStyle.defaultsKey) private var style = MainWindowStyle.instrument.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsHeading("Main window view")
            // Four in a row, or two by two in a narrow window.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach(MainWindowStyle.allCases) { option in
                    card(option, isSelected: option == (MainWindowStyle(rawValue: style) ?? .instrument))
                }
            }
        }
    }

    private func card(_ option: MainWindowStyle, isSelected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button { style = option.rawValue } label: {
            VStack(alignment: .leading, spacing: 0) {
                MainWindowThumbnail(style: option)
                    .frame(height: 124)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack(alignment: .firstTextBaseline) {
                    LText(option.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    if option == .instrument {
                        LText("Default")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.secondary)
                    }
                }
                .padding(.top, 9)
                LText(option.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
                    .padding(.bottom, 3)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: shape)
            .overlay(shape.strokeBorder(isSelected ? Palette.accent : Palette.line, lineWidth: isSelected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(BareButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A sketch of a main window view: bars for text, no real figures.
private struct MainWindowThumbnail: View {
    let style: MainWindowStyle

    var body: some View {
        Canvas { context, size in
            // Drawn on a 300 × 124 sheet, centred and scaled to fit.
            let scale = min(size.width / 300, size.height / 124)
            context.translateBy(x: (size.width - 300 * scale) / 2, y: (size.height - 124 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            switch style {
            case .instrument: drawInstrument(in: context)
            case .quiet: drawQuiet(in: context)
            case .tiles: drawTiles(in: context)
            case .classic: drawClassic(in: context)
            }
        }
        .background(Palette.segments)
        .accessibilityHidden(true)
    }

    private func bar(_ context: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat = 3, _ color: Color = Palette.faint) {
        context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: height / 2), with: .color(color))
    }

    private func line(_ context: GraphicsContext, _ from: CGPoint, _ to: CGPoint) {
        context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(Palette.faint), lineWidth: 1)
    }

    private func drawInstrument(in context: GraphicsContext) {
        context.fill(Path(roundedRect: CGRect(x: 38, y: 13, width: 224, height: 98), cornerRadius: 6), with: .color(Palette.card))
        bar(context, 47, 22, 26, 5, Palette.accent)
        bar(context, 47, 33, 20, 5, Palette.amber)
        let graph = Path { path in
            path.move(to: CGPoint(x: 96, y: 45))
            path.addCurve(to: CGPoint(x: 138, y: 31), control1: CGPoint(x: 112, y: 42), control2: CGPoint(x: 120, y: 31))
            path.addCurve(to: CGPoint(x: 178, y: 39), control1: CGPoint(x: 154, y: 31), control2: CGPoint(x: 162, y: 39))
            path.addCurve(to: CGPoint(x: 220, y: 23), control1: CGPoint(x: 196, y: 39), control2: CGPoint(x: 202, y: 23))
            path.addCurve(to: CGPoint(x: 262, y: 28), control1: CGPoint(x: 238, y: 23), control2: CGPoint(x: 246, y: 30))
        }
        context.stroke(graph, with: .color(Palette.accent), lineWidth: 1.8)
        line(context, CGPoint(x: 38, y: 52), CGPoint(x: 262, y: 52))
        line(context, CGPoint(x: 38, y: 64), CGPoint(x: 262, y: 64))
        line(context, CGPoint(x: 112, y: 64), CGPoint(x: 112, y: 111))
        line(context, CGPoint(x: 187, y: 64), CGPoint(x: 187, y: 111))
        for x: CGFloat in [47, 101, 155, 209] {
            context.fill(Path(ellipseIn: CGRect(x: x, y: 56, width: 4, height: 4)), with: .color(Palette.accent))
        }
        for x: CGFloat in [47, 121, 196] {
            for (y, width) in [(72, 40), (81, 54), (90, 46), (99, 52)] as [(CGFloat, CGFloat)] {
                bar(context, x, y, width)
            }
        }
    }

    /// The graph's line, starting at `x`, `y` and `width` wide.
    private func wave(_ context: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ color: Color) {
        let path = Path { path in
            path.move(to: CGPoint(x: x, y: y))
            var last = CGPoint(x: x, y: y)
            for (dx, dy) in [(0.26, -11.0), (0.24, 7.0), (0.25, -12.0), (0.25, 3.0)] {
                let next = CGPoint(x: last.x + width * dx, y: last.y + dy)
                let middle = (last.x + next.x) / 2
                path.addCurve(to: next, control1: CGPoint(x: middle, y: last.y), control2: CGPoint(x: middle, y: next.y))
                last = next
            }
        }
        context.stroke(path, with: .color(color), lineWidth: 1.8)
    }

    private func drawQuiet(in context: GraphicsContext) {
        context.fill(Path(roundedRect: CGRect(x: 116, y: 8, width: 68, height: 108), cornerRadius: 6), with: .color(Palette.card))
        bar(context, 123, 16, 20, 5, Palette.accent)
        bar(context, 152, 16, 16, 5, Palette.ink)
        wave(context, 116, 42, 68, Palette.accent)
        for y: CGFloat in [46, 66, 88] {
            line(context, CGPoint(x: 116, y: y), CGPoint(x: 184, y: y))
        }
        for (y, width) in [(52, 26), (59, 20), (72, 24), (80, 30), (94, 22), (101, 28), (108, 18)] as [(CGFloat, CGFloat)] {
            bar(context, 123, y, width)
            bar(context, 166, y, 11)
        }
    }

    private func drawTiles(in context: GraphicsContext) {
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat, _ color: Color) {
            context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius), with: .color(color))
        }
        box(106, 8, 88, 108, 10, Palette.Tiles.background)
        box(111, 13, 78, 30, 6, Palette.Tiles.header)
        bar(context, 117, 18, 18, 4, .white)
        wave(context, 111, 38, 78, Palette.Tiles.mint)
        for x: CGFloat in [111, 152] {
            for (y, height) in [(47, 17), (68, 17), (89, 22)] as [(CGFloat, CGFloat)] {
                box(x, y, 37, height, 5, Palette.Tiles.tile)
                context.fill(Path(ellipseIn: CGRect(x: x + 4.5, y: y + 4.5, width: 7, height: 7)), with: .color(Palette.accent))
                bar(context, x + 15, y + 6.5, 14)
            }
        }
    }

    private func drawClassic(in context: GraphicsContext) {
        context.fill(Path(roundedRect: CGRect(x: 116, y: 8, width: 68, height: 108), cornerRadius: 6), with: .color(Palette.card))
        bar(context, 123, 16, 20, 5, .blue)
        bar(context, 157, 16, 20, 5, .green)
        for y: CGFloat in [28, 47] {
            context.fill(Path(roundedRect: CGRect(x: 122, y: y, width: 56, height: 16), cornerRadius: 3), with: .color(Palette.segments))
            bar(context, 126, y + 4, 22)
            bar(context, 126, y + 9, 34)
        }
        line(context, CGPoint(x: 122, y: 70), CGPoint(x: 178, y: 70))
        for (y, width) in [(76, 26), (84, 34), (92, 24), (100, 30)] as [(CGFloat, CGFloat)] {
            bar(context, 123, y, width)
            bar(context, 166, y, 11)
        }
    }
}

// MARK: - Menu bar

private struct MenuBarRatesGroup: View {
    @AppStorage("menuBarMode") private var mode = "rates"
    @AppStorage("menuBarIconSymbol") private var iconSymbol = "netfluss"
    @AppStorage("menuBarFontSize") private var fontSize = 10.0
    @AppStorage("menuBarFontDesign") private var fontDesign = "monospaced"
    @AppStorage("menuBarRateAlignment") private var alignment = "center"
    @AppStorage("menuBarPinnedUnit") private var unit = "auto"
    @AppStorage("menuBarDecimals") private var decimals = 0
    @AppStorage("useBits") private var useBits = false

    var body: some View {
        SettingsGroup("Menu bar rates") {
            SettingsChoice(
                "Menu bar icon style",
                selection: $mode,
                note: mode.hasPrefix("dashboard")
                    ? "Dashboard uses router-wide traffic when Fritz!Box, UniFi, OpenWRT, or OPNsense bandwidth is enabled and available."
                    : nil,
                options: [
                    ("rates", L10n.text("Standard")), ("unified", L10n.text("Unified pill")),
                    ("dashboard", L10n.text("Dashboard")), ("dashboardBasic", L10n.text("Dashboard (basic)")),
                    ("icon", L10n.text("Icon"))
                ]
            )
            if mode == "icon" {
                SettingsRow("Menu bar icon") { iconMenu }
            } else {
                SettingsChoice("Menu bar font", selection: $fontDesign, options: [
                    ("monospaced", L10n.text("Monospaced")), ("default", L10n.text("System")), ("rounded", L10n.text("Rounded"))
                ])
                SettingsRow("Menu bar size") {
                    SettingsStepper(name: "Menu bar size", value: $fontSize, range: 8...16, unit: " pt")
                }
                SettingsChoice(
                    "Rate alignment",
                    selection: $alignment,
                    note: "Left and Right keep the arrows in place while the numbers change. Right also lines the numbers up like a column.",
                    options: [("center", L10n.text("Centered")), ("left", L10n.text("Left")), ("right", L10n.text("Right"))]
                )
                SettingsChoice("Menu bar unit", selection: $unit, options: [
                    ("auto", L10n.text("Auto")), ("K", useBits ? "Kb/s" : "KB/s"),
                    ("M", useBits ? "Mb/s" : "MB/s"), ("G", useBits ? "Gb/s" : "GB/s")
                ])
                SettingsChoice("Decimals", selection: $decimals, options: [
                    (0, L10n.text("Auto")), (10, "0"), (1, "1"), (2, "2"), (3, "3")
                ])
            }
        }
    }

    private var iconMenu: some View {
        SelectBox(
            name: "Menu bar icon",
            title: L10n.text(MenuBarIconLibrary.options.first { $0.id == iconSymbol }?.label ?? "NetFluss")
        ) {
            Picker("", selection: $iconSymbol) {
                ForEach(MenuBarIconLibrary.options) { option in
                    Label {
                        Text(L10n.text(option.label))
                    } icon: {
                        if let image = MenuBarIconLibrary.image(for: option.id, pointSize: 14) {
                            Image(nsImage: image).renderingMode(.template)
                        }
                    }
                    .tag(option.id)
                }
            }
        }
        .frame(width: 170)
    }
}

private struct ColorsGroup: View {
    @AppStorage("menuBarMode") private var menuBarMode = "rates"
    @AppStorage("downloadColor") private var download = automaticAccentID
    @AppStorage("downloadColorHex") private var downloadHex = ""
    @AppStorage("uploadColor") private var upload = automaticAccentID
    @AppStorage("uploadColorHex") private var uploadHex = ""
    @AppStorage("menuBarDownloadTextColor") private var downloadText = "system"
    @AppStorage("menuBarDownloadTextColorHex") private var downloadTextHex = ""
    @AppStorage("menuBarUploadTextColor") private var uploadText = "system"
    @AppStorage("menuBarUploadTextColorHex") private var uploadTextHex = ""
    @AppStorage(MainWindowStyle.defaultsKey) private var style = MainWindowStyle.instrument.rawValue

    var body: some View {
        let theme = AppTheme.forStyle(MainWindowStyle(rawValue: style) ?? .instrument)
        SettingsGroup("Colors", footer: "Automatic uses the colors of the selected main window view.") {
            SettingsRow("Download arrow ↓") {
                SettingsColor(name: "Download arrow ↓", selection: $download, customHex: $downloadHex, automatic: theme.downloadColor)
            }
            SettingsRow("Upload arrow ↑") {
                SettingsColor(name: "Upload arrow ↑", selection: $upload, customHex: $uploadHex, automatic: theme.uploadColor)
            }
            if menuBarMode != "icon" {
                SettingsRow("Download number ↓") {
                    SettingsColor(name: "Download number ↓", selection: $downloadText, customHex: $downloadTextHex)
                }
                SettingsRow("Upload number ↑") {
                    SettingsColor(name: "Upload number ↑", selection: $uploadText, customHex: $uploadTextHex)
                }
            }
        }
    }
}

private struct MenuBarIndicatorsGroup: View {
    @AppStorage("menuBarVPNIndicator") private var vpnIndicator = "off"
    @AppStorage("menuBarVPNIndicatorColor") private var vpnColor = "green"
    @AppStorage("menuBarVPNIndicatorColorHex") private var vpnColorHex = ""
    @AppStorage("menuBarVPNShowWhenOff") private var vpnShowsWhenOff = true
    @AppStorage("menuBarVPNIndicatorSize") private var indicatorSize = 14.0
    @AppStorage("menuBarShowCountryFlag") private var showsFlag = false
    @AppStorage("menuBarCountryFlagOnlyWithVPN") private var flagOnlyWithVPN = false
    @AppStorage("menuBarLinkIndicator") private var showsLink = false
    @AppStorage("menuBarLinkColorOnline") private var onlineColor = "green"
    @AppStorage("menuBarLinkColorOnlineHex") private var onlineColorHex = ""
    @AppStorage("menuBarLinkColorLimited") private var limitedColor = "orange"
    @AppStorage("menuBarLinkColorLimitedHex") private var limitedColorHex = ""
    @AppStorage("menuBarLinkColorOffline") private var offlineColor = "red"
    @AppStorage("menuBarLinkColorOfflineHex") private var offlineColorHex = ""
    @AppStorage("menuBarLinkCheckInternet") private var checksInternet = true
    @AppStorage("menuBarLinkProbeURL") private var probeURL = ""
    @AppStorage("menuBarShowResolver") private var showsResolver = false
    @AppStorage("menuBarResolverColor") private var resolverColor = "system"
    @AppStorage("menuBarResolverColorHex") private var resolverColorHex = ""

    var body: some View {
        SettingsGroup(
            "Menu bar indicators",
            footer: "Shown to the right of the rates. The VPN indicator also detects VPNs started by other apps. The country flag shows where your public IP is located (looked up via ipify.org and ipwho.is)."
        ) {
            SettingsChoice("VPN indicator", selection: $vpnIndicator, options: [
                ("off", L10n.text("Off")), ("dot", L10n.text("Dot")), ("shield", L10n.text("Shield")),
                ("globe", L10n.text("Globe")), ("bars", L10n.text("Bars"))
            ])
            if vpnIndicator != "off" {
                SettingsRow("VPN indicator color") {
                    SettingsColor(name: "VPN indicator color", selection: $vpnColor, customHex: $vpnColorHex)
                }
                SettingsToggle("Show when VPN is off", isOn: $vpnShowsWhenOff)
            }
            SettingsToggle("Country flag", isOn: $showsFlag)
            if showsFlag {
                SettingsToggle("Show flag only while a VPN is active", isOn: $flagOnlyWithVPN)
            }
            SettingsToggle(
                "Link indicator",
                isOn: $showsLink,
                note: "A Wi-Fi or cable symbol right of the rates, in the colour of the connection's state: connected, connected without internet, or not connected. The symbol follows whichever interface carries the traffic."
            )
            if showsLink {
                linkSettings
            }
            if vpnIndicator != "off" || showsFlag || showsLink {
                SettingsRow("Indicator size") {
                    SettingsStepper(name: "Indicator size", value: $indicatorSize, range: 10...18, unit: " pt")
                }
            }
            if showsResolver {
                SettingsRow("Resolver name colour") {
                    SettingsColor(name: "Resolver name colour", selection: $resolverColor, customHex: $resolverColorHex)
                }
            }
        }
    }

    @ViewBuilder
    private var linkSettings: some View {
        SettingsRow("Connected") {
            SettingsColor(name: "Connected", selection: $onlineColor, customHex: $onlineColorHex)
        }
        SettingsRow("No internet") {
            SettingsColor(name: "No internet", selection: $limitedColor, customHex: $limitedColorHex)
        }
        SettingsRow("Not connected") {
            SettingsColor(name: "Not connected", selection: $offlineColor, customHex: $offlineColorHex)
        }
        SettingsToggle(
            "Check internet access",
            isOn: $checksInternet,
            note: "Without this check the symbol only reports whether the interface is up. With it, NetFluss asks Apple's captive-portal address — the one macOS itself uses — often enough to notice a hotel login page or a dead upstream, and rarely enough to cost nothing."
        )
        if checksInternet {
            SettingsRow("Check address") {
                SettingsValue(text: probeURL.isEmpty ? "captive.apple.com" : probeURL)
                Button {
                    EditRouterHostController.shared.show(
                        title: "Internet Check Address",
                        placeholder: "URL to check (empty uses Apple's)",
                        currentHost: probeURL
                    ) { probeURL = $0 }
                } label: { LText("Edit…") }
                    .buttonStyle(SettingsButtonStyle())
            }
        }
    }
}

/// The label on a piece of menu bar, with the clock and battery next to it.
private struct MenuBarPreviewStrip: View {
    let isDark: Bool
    let revision: Int

    var body: some View {
        HStack(spacing: 14) {
            Spacer(minLength: 0)
            MenuBarPreview(isDark: isDark, revision: revision)
            Group {
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Text(verbatim: "9:41")
                    .monospacedDigit()
            }
            .opacity(0.6)
            .accessibilityHidden(true)
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(isDark ? Color(hex: "f1f6f6") : Color(hex: "172022"))
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
        .background(
            isDark ? Color(hex: "263335") : Color(hex: "e3eaea"),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Main window

private struct IPAddressesGroup: View {
    @AppStorage("connectionStatusMode") private var connectionStatusMode = "flow"
    @AppStorage("externalIPv6") private var externalIPv6 = false

    var body: some View {
        SettingsGroup("IP addresses") {
            SettingsChoice("IP display", selection: $connectionStatusMode, options: [
                ("list", L10n.text("List")), ("flow", L10n.text("Flow")), ("none", L10n.text("None"))
            ])
            SettingsChoice("External IP", selection: $externalIPv6, options: [(false, "IPv4"), (true, "IPv6")])
        }
    }
}

/// Which sections the main window shows, and in which order.
private struct MainWindowSectionsGroup: View {
    @AppStorage(MainWindowStyle.defaultsKey) private var styleName = MainWindowStyle.instrument.rawValue
    @State private var order: [PopoverSection] = []
    /// Bumped on every settings change: the switches read UserDefaults.
    @State private var revision = 0

    private var style: MainWindowStyle { MainWindowStyle(rawValue: styleName) ?? .instrument }

    var body: some View {
        let _ = revision
        let fixed = style.fixedSections
        SettingsGroup("Main window sections", footer: footer) {
            ForEach(fixed) { section in
                HStack(spacing: 10) {
                    // Where the others have their handle.
                    Color.clear.frame(width: 14, height: 1)
                    row(section)
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(minHeight: 40)
                .settingsDivider()
            }
            SettingsReorderList(items: order.filter { !fixed.contains($0) }, rowHeight: 40) { ids in
                order = fixed + ids.compactMap(PopoverSection.init(rawValue:))
            } onDrop: {
                UserDefaults.standard.set(order.map(\.rawValue), forKey: style.sectionOrderKey)
            } row: { section in
                row(section)
            }
        }
        .onAppear { order = style.sectionOrder() }
        .onChange(of: styleName) { name in
            order = (MainWindowStyle(rawValue: name) ?? .instrument).sectionOrder()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsProfileImported)) { _ in order = style.sectionOrder() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
            revision &+= 1
        }
    }

    private var footer: String {
        switch style {
        case .instrument:
            return "Drag to reorder. Instrument fills its columns from top to bottom. Each view keeps its own order. A section switched here is also switched in its own pane."
        case .tiles:
            return "Drag to reorder. Tiles puts small sections side by side, so one can move up to fill a row. Each view keeps its own order. A section switched here is also switched in its own pane."
        case .quiet, .classic:
            return "Drag to reorder. Each view keeps its own order. A section switched here is also switched in its own pane."
        }
    }

    @ViewBuilder
    private func row(_ section: PopoverSection) -> some View {
        Image(systemName: section.systemImage)
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink)
            .frame(width: 18)
            .accessibilityHidden(true)
        LText(section.displayName)
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
        Spacer(minLength: 0)
        SettingsSwitch(name: L10n.text(section.displayName), isOn: Binding(
            get: { section.isEnabled() },
            set: { section.setEnabled($0) }
        ))
        .disabled(!section.canBeSwitched())
        .padding(.trailing, 4)
    }
}
