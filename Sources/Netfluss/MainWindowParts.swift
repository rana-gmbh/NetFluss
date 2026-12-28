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

import AppKit
import Combine
import SwiftUI

// The parts the Instrument, Quiet and Tiles views are put together from. A part
// knows the settings, the managers and the rules; where it goes and how large it
// is, is up to the view. Classic predates these and has its own.

/// What differs between the views for the parts they share.
struct MainWindowLook {
    /// nil = the font of the surrounding text, with digits of equal width.
    var numberDesign: Font.Design?
    var numberSize: CGFloat = 11.5
    var titleSize: CGFloat = 11
    var track = Palette.track
    var line = Palette.line
    var selection = Palette.selection

    static let instrument = MainWindowLook(numberDesign: .monospaced, numberSize: 11)
    static let quiet = MainWindowLook()
    static let tiles = MainWindowLook(
        titleSize: 11.5,
        track: Palette.Tiles.line,
        line: Palette.Tiles.line,
        selection: Palette.Tiles.selection
    )
}

private struct MainWindowLookKey: EnvironmentKey {
    static let defaultValue = MainWindowLook.instrument
}

extension EnvironmentValues {
    var mainWindowLook: MainWindowLook {
        get { self[MainWindowLookKey.self] }
        set { self[MainWindowLookKey.self] = newValue }
    }
}

extension View {
    /// The view's font for rates, byte counts and addresses.
    func numberFont(size: CGFloat? = nil, weight: Font.Weight = .regular) -> some View {
        modifier(NumberFont(size: size, weight: weight))
    }
}

private struct NumberFont: ViewModifier {
    let size: CGFloat?
    let weight: Font.Weight
    @Environment(\.mainWindowLook) private var look

    func body(content: Content) -> some View {
        content
            .font(.system(size: size ?? look.numberSize, weight: weight, design: look.numberDesign).monospacedDigit())
            .lineLimit(1)
    }
}

// MARK: - Window

/// Header on top, footer at the bottom, and between them the sections, which
/// scroll as soon as they no longer fit the screen or the height the user chose.
struct MainWindowScaffold<Header: View, Sections: View, Footer: View>: View {
    let style: MainWindowStyle
    let width: CGFloat
    let headerHeight: CGFloat
    let footerHeight: CGFloat
    let screenVisibleFrame: CGRect
    let isPinned: Bool
    /// Another page starts at its top, not where the last one was scrolled to.
    let page: AnyHashable
    let header: Header
    /// nil = the user switched every section off.
    let sections: Sections?
    let footer: Footer

    /// Popover arrow, title bar and some air, so the window stays on screen.
    private let screenReserve: CGFloat = 60

    /// Where the user dragged the popover to, 0 = fit the content.
    @AppStorage private var savedHeight: Double
    @State private var contentHeight: CGFloat
    /// Height during a resize drag, saved once at its end. nil = no drag.
    @State private var liveDragHeight: CGFloat?

    init(
        style: MainWindowStyle,
        width: CGFloat,
        headerHeight: CGFloat,
        footerHeight: CGFloat,
        screenVisibleFrame: CGRect,
        isPinned: Bool,
        page: AnyHashable = 0,
        sections: Sections?,
        @ViewBuilder header: () -> Header,
        @ViewBuilder footer: () -> Footer
    ) {
        self.style = style
        self.width = width
        self.headerHeight = headerHeight
        self.footerHeight = footerHeight
        self.screenVisibleFrame = screenVisibleFrame
        self.isPinned = isPinned
        self.page = page
        self.header = header()
        self.sections = sections
        self.footer = footer()
        _contentHeight = State(initialValue: LastContentHeight.of[style] ?? 0)
        _savedHeight = AppStorage(wrappedValue: 0, style.popoverHeightKey)
    }

    var body: some View {
        let chrome = headerHeight + footerHeight
        let limit = heightLimit
        let sectionsHeight = sections == nil
            ? 0
            : max(0, min(contentHeight > 0 ? contentHeight : limit, limit - chrome))

        VStack(spacing: 0) {
            header.frame(height: headerHeight)
            if let sections {
                scrolling(sections).frame(height: sectionsHeight)
            }
            footer
                .frame(height: footerHeight)
                .overlay(alignment: .bottom) {
                    if !isPinned {
                        PopoverResizeHandle(
                            liveHeight: $liveDragHeight,
                            heightKey: style.popoverHeightKey,
                            currentHeight: chrome + sectionsHeight,
                            showsDivider: false
                        )
                        .frame(width: 90)
                    }
                }
        }
        .frame(width: width)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .environment(\.appTheme, .forStyle(style))
    }

    private var heightLimit: CGFloat {
        let screenMax = max(screenVisibleFrame.height - screenReserve, 260)
        let wanted = liveDragHeight ?? CGFloat(savedHeight)
        return wanted > 0 ? min(wanted, screenMax) : screenMax
    }

    private func scrolling(_ sections: Sections) -> some View {
        ScrollView {
            sections
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: ContentHeightKey.self, value: geo.size.height)
                    }
                )
                // A scroll bar that takes up room covers the margin instead of
                // pushing the content to the left.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .id(page)
        .onPreferenceChange(ContentHeightKey.self) { height in
            contentHeight = height
            LastContentHeight.of[style] = height
        }
    }
}

/// The content is rebuilt on every open. Starting from the last height spares the
/// popover opening at full screen height and collapsing to fit.
@MainActor
private enum LastContentHeight {
    static var of: [MainWindowStyle: CGFloat] = [:]
}

/// Redraws a view that reads UserDefaults directly after every settings change.
@MainActor
final class SettingsChanges: ObservableObject {
    private var cancellable: AnyCancellable?

    init() {
        cancellable = NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }
}

/// The menu and the pin.
struct WindowButtons: View {
    let isPinned: Bool
    let actions: MainWindowActions
    var tint = Palette.ink
    var pinnedTint = Palette.accent
    var fill = Palette.iconButton
    var pinnedFill = Palette.iconButton
    var cornerRadius: CGFloat = 6

    var body: some View {
        HStack(spacing: 2) {
            button("ellipsis", name: "NetFluss menu", tint: tint, fill: fill, action: actions.showMenu)
            button(
                isPinned ? "pin.fill" : "pin",
                name: isPinned ? "Unpin window" : "Pin as window",
                tint: isPinned ? pinnedTint : tint,
                fill: isPinned ? pinnedFill : fill,
                action: actions.togglePin
            )
        }
    }

    private func button(_ symbol: String, name: String, tint: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(fill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .iconButton(name)
    }
}

/// A total rate as a large number with a small unit.
struct BigRate: View {
    let isDownload: Bool
    let rate: Double
    let font: Font
    var tracking: CGFloat = 0
    /// nil = the colour of the arrow.
    var numberColor: Color?
    var secondary = Palette.secondary
    var labelWeight: Font.Weight = .regular
    var lineHeight: CGFloat = 32

    @AppStorage("useBits") private var useBits = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        let label = isDownload ? "Download" : "Upload"
        let color = isDownload ? downloadAccentColor(for: theme) : uploadAccentColor(for: theme)
        let text = RateFormatter.formatRate(rate, useBits: useBits)
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: isDownload ? "arrow.down" : "arrow.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(color)
                LText(label)
                    .font(.system(size: 11, weight: labelWeight))
                    .foregroundStyle(secondary)
            }
            .frame(height: 16)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(parts.first ?? text)
                    .font(font)
                    .tracking(tracking)
                    .foregroundStyle(numberColor ?? color)
                Text(parts.count > 1 ? parts[1] : "")
                    .font(.system(size: 12, weight: labelWeight))
                    .foregroundStyle(secondary)
            }
            .lineLimit(1)
            .frame(height: lineHeight)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(label))
        .accessibilityValue(text)
    }
}

/// The other windows, reached from the bottom of every view.
struct FooterItem: Identifiable {
    let symbol: String
    let name: String
    let action: () -> Void
    var id: String { name }

    static func all(_ actions: MainWindowActions) -> [FooterItem] {
        [
            FooterItem(symbol: "chart.bar.xaxis", name: "Statistics", action: actions.showStatistics),
            FooterItem(symbol: "speedometer", name: "Speed Test", action: actions.showSpeedTest),
            FooterItem(symbol: "waveform.path.ecg", name: "Network Slice", action: actions.showNetworkSlice),
            FooterItem(symbol: "gearshape", name: "Preferences", action: actions.showPreferences)
        ]
    }
}

/// The footer of the narrow views: symbols with their names below.
struct StackedFooter: View {
    let actions: MainWindowActions
    var labelColor = Palette.secondary
    var weight: Font.Weight = .regular

    var body: some View {
        HStack(spacing: 0) {
            ForEach(FooterItem.all(actions)) { item in
                ItemButton(item: item, labelColor: labelColor, weight: weight)
            }
        }
    }

    private struct ItemButton: View {
        let item: FooterItem
        let labelColor: Color
        let weight: Font.Weight
        @Environment(\.mainWindowLook) private var look
        @State private var isHovering = false

        var body: some View {
            Button(action: item.action) {
                VStack(spacing: 4) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 15, weight: weight))
                        .frame(height: 17)
                    LText(item.name)
                        .font(.system(size: 11, weight: weight))
                        .foregroundStyle(labelColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(isHovering ? look.track : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .onHover { isHovering = $0 }
            .iconButton(item.name)
        }
    }
}

// MARK: - Small parts

/// A heading, whatever belongs at its right end, and the section below.
struct SectionBlock<Accessory: View, Content: View>: View {
    let title: String
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content
    @Environment(\.mainWindowLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: look.titleSize, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                accessory
            }
            .frame(minHeight: 16)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SectionBlock where Accessory == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

struct RateArrow: View {
    let isDownload: Bool
    @Environment(\.appTheme) private var theme

    var body: some View {
        Image(systemName: isDownload ? "arrow.down" : "arrow.up")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(isDownload ? downloadAccentColor(for: theme) : uploadAccentColor(for: theme))
            .frame(width: 10)
            .accessibilityLabel(L10n.text(isDownload ? "Download" : "Upload"))
    }
}

/// A rate with its arrow, before it or, where rates are lined up, after it.
struct RateLabel: View {
    let rate: Double
    let isDownload: Bool
    var arrowLast = false
    var weight: Font.Weight = .regular
    @AppStorage("useBits") private var useBits = false

    var body: some View {
        HStack(spacing: 4) {
            if !arrowLast { RateArrow(isDownload: isDownload) }
            Text(RateFormatter.formatRate(rate, useBits: useBits)).numberFont(weight: weight)
            if arrowLast { RateArrow(isDownload: isDownload) }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Draws the label and nothing else. `.plain` also fades a disabled button,
/// which would dim the selected row of a list.
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct SmallIconButton: View {
    let symbol: String
    let name: String
    var tint: Color = Palette.secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .iconButton(name)
    }
}

struct NoticeText: View {
    let text: String
    var isWarning = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if isWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.amber)
            }
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct LinkButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LText(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.accent)
        }
        .buttonStyle(BareButtonStyle())
    }
}

struct SmallSpinner: View {
    var body: some View {
        ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 16, height: 16)
    }
}

struct ThinBar: View {
    let fraction: Double
    let color: Color
    let height: CGFloat
    @Environment(\.mainWindowLook) private var look

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(look.track)
                Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The raised box of buttons and pop-up menus.
    func controlBox() -> some View {
        background(Palette.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Palette.controlBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
    }

    /// The highlight of the selected row in a list.
    func rowBackground(isOn: Bool, cornerRadius: CGFloat = 6) -> some View {
        modifier(RowBackground(isOn: isOn, cornerRadius: cornerRadius))
    }
}

private struct RowBackground: ViewModifier {
    let isOn: Bool
    let cornerRadius: CGFloat
    @Environment(\.mainWindowLook) private var look

    func body(content: Content) -> some View {
        content.background(
            isOn ? look.selection : .clear,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
    }
}

/// Tells the chosen row of a list from the others.
struct SelectionMark: View {
    let isOn: Bool
    var color = Palette.marker

    var body: some View {
        ZStack {
            if isOn {
                Circle().fill(Palette.accent)
            } else {
                Circle().strokeBorder(color, lineWidth: 1.5)
            }
        }
        .frame(width: 10, height: 10)
        .padding(.horizontal, 2)
        .accessibilityHidden(true)
    }
}

/// A pop-up menu that takes the width it is given.
struct SelectBox<Choices: View>: View {
    let name: String
    let title: String
    @ViewBuilder let choices: Choices
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            choices
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.leading, 9)
            .padding(.trailing, 7)
            .frame(height: 28)
            .frame(maxWidth: .infinity)
            .controlBox()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(L10n.text(name))
        .accessibilityValue(title)
    }
}

/// One line about a section that is folded away.
struct SectionSummary {
    let text: String
    /// Something went wrong or waits for the user.
    var needsAttention = false
}
