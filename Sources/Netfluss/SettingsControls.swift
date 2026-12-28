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
import SwiftUI

// The building blocks of the settings window: titled cards with one row per
// setting. Every string passed as a `title`, `note` or first argument is a key
// in Localizable.strings.

// MARK: - Layout

private struct SettingsIsWideKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the window has room for two columns.
    var settingsIsWide: Bool {
        get { self[SettingsIsWideKey.self] }
        set { self[SettingsIsWideKey.self] = newValue }
    }
}

/// Two columns of groups, or one below the other in a narrow window.
struct SettingsColumns<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @Environment(\.settingsIsWide) private var isWide

    var body: some View {
        let layout = isWide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        layout {
            VStack(alignment: .leading, spacing: 20) { leading }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 20) { trailing }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// The small heading above a card.
struct SettingsHeading: View {
    private let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        LText(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsGroup<Content: View>: View {
    private let title: String
    private let footer: String?
    private let content: Content

    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsHeading(title)
            SettingsCard { content }
            if let footer {
                SettingsNote(footer)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Palette.line, lineWidth: 1))
    }
}

extension View {
    /// The line between two rows. The first row's coincides with the card's edge.
    func settingsDivider() -> some View {
        overlay(alignment: .top) {
            Palette.line.frame(height: 1)
        }
    }
}

/// Free content in a card, with the padding of a row.
struct SettingsBlock<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) { content }
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsDivider()
    }
}

/// Explanatory text. Wraps instead of being cut off.
struct SettingsNote: View {
    private let text: String
    private let tint: Color

    init(_ key: String) {
        // A hyphen that doesn't break: "Wi-Fi" shouldn't end a line as "Wi-".
        text = L10n.text(key).replacingOccurrences(of: "Wi-Fi", with: "Wi\u{2011}Fi")
        tint = Palette.secondary
    }

    /// For status and error lines, whose text is put together at run time.
    init(verbatim text: String, tint: Color = Palette.secondary) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .lineSpacing(1.5)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A problem the user should see, such as a router that doesn't answer.
struct SettingsWarning: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Palette.amber)
            SettingsNote(verbatim: text)
        }
    }
}

// MARK: - Rows

struct SettingsLabel: View {
    let title: String
    var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            LText(title)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let note {
                SettingsNote(note)
            }
        }
    }
}

/// A label with its control on the right, or below it when both don't fit.
struct SettingsRow<Control: View>: View {
    private let title: String
    private let note: String?
    private let control: Control

    init(_ title: String, note: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.note = note
        self.control = control()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                SettingsLabel(title: title, note: note)
                    .frame(minWidth: 120, idealWidth: 120, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) { control }
                    .layoutPriority(1)
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsLabel(title: title, note: note)
                HStack(spacing: 8) { control }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .settingsRowFrame()
    }
}

private extension View {
    func settingsRowFrame() -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .settingsDivider()
    }
}

struct SettingsToggle: View {
    private let title: String
    private let note: String?
    @Binding private var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>, note: String? = nil) {
        self.title = title
        self.note = note
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsLabel(title: title, note: note)
        }
        .toggleStyle(SettingsSwitchStyle())
        .settingsRowFrame()
    }
}

/// One of a few values. Shows them side by side where they fit, as a pop-up
/// menu where they don't.
struct SettingsChoice<Value: Hashable>: View {
    private let title: String
    private let note: String?
    private let options: [(value: Value, title: String)]
    @Binding private var selection: Value

    /// The options' titles are shown as they are; look them up before.
    init(_ title: String, selection: Binding<Value>, note: String? = nil, options: [(value: Value, title: String)]) {
        self.title = title
        self.note = note
        self.options = options
        _selection = selection
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                SettingsLabel(title: title, note: note)
                    .frame(minWidth: 90, idealWidth: 90, maxWidth: .infinity, alignment: .leading)
                segments
            }
            VStack(alignment: .leading, spacing: 8) {
                SettingsLabel(title: title, note: note)
                segments
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 16) {
                SettingsLabel(title: title, note: note)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                SettingsSelect(name: title, selection: $selection, options: options)
            }
        }
        .settingsRowFrame()
    }

    private var segments: some View {
        SettingsSegments(name: title, selection: $selection, options: options)
    }
}

/// Side by side, the selected one raised.
struct SettingsSegments<Value: Hashable>: View {
    let name: String
    @Binding var selection: Value
    /// The titles are shown as they are; look them up before.
    let options: [(value: Value, title: String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSelected ? Palette.ink : Palette.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Palette.selectedSegment)
                                    .shadow(color: .black.opacity(0.14), radius: 1, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(BareButtonStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Palette.segments, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text(name))
    }
}

/// A pop-up menu of the settings window.
struct SettingsSelect<Value: Hashable>: View {
    let name: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var width: CGFloat = 170

    var body: some View {
        SelectBox(name: name, title: options.first { $0.value == selection }?.title ?? "") {
            Picker("", selection: $selection) {
                ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
            }
        }
        .frame(width: width)
    }
}

struct SettingsStepper: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit = ""

    var body: some View {
        HStack(spacing: 0) {
            button("minus", enabled: value > range.lowerBound) { value = max(range.lowerBound, value - 1) }
            Text("\(Int(value))\(unit)")
                .font(.system(size: 12.5))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .frame(minWidth: 44)
            button("plus", enabled: value < range.upperBound) { value = min(range.upperBound, value + 1) }
        }
        .frame(height: 28)
        .controlBox()
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(name))
        .accessibilityValue("\(Int(value))\(unit)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + 1)
            case .decrement: value = max(range.lowerBound, value - 1)
            @unknown default: break
            }
        }
    }

    private func button(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(enabled ? Palette.ink : Palette.faint)
                .frame(width: 28, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .disabled(!enabled)
    }
}

/// A value the user can only look at, next to its Edit button.
struct SettingsValue: View {
    let text: String
    var tint: Color = Palette.secondary

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// "Granted", "Already installed": a check mark in front of a state.
struct SettingsCheckmark: View {
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Palette.accent)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
        }
    }
}

// MARK: - Styles

struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 16) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            SettingsSwitch(name: "", isOn: configuration.$isOn)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

/// The switch alone, for list rows.
struct SettingsSwitch: View {
    /// What it switches, for VoiceOver. Shown as it is, not looked up.
    let name: String
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule()
                .fill(isOn ? Palette.switchOn : Palette.switchOff)
                .frame(width: 34, height: 20)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(Palette.knob)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                        .padding(2)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(BareButtonStyle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isOn)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Toggle(isOn: $isOn) { Text(name) }
                .toggleStyle(.switch)
        }
    }
}

struct SettingsCheckboxStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(configuration.isOn ? Palette.switchOn : Palette.control)
                    .overlay {
                        if configuration.isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(Palette.knob)
                        } else {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Palette.switchOff, lineWidth: 1)
                        }
                    }
                    .frame(width: 15, height: 15)
                configuration.label
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
            }
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.checkbox)
        }
    }
}

struct SettingsButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(configuration.role == .destructive ? Palette.red : Palette.ink)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .controlBox()
            .fixedSize()
            .opacity(!isEnabled ? 0.5 : (configuration.isPressed ? 0.7 : 1))
    }
}

/// The one thing a window is for.
struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Palette.onAccent)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .fixedSize()
            .opacity(!isEnabled ? 0.5 : (configuration.isPressed ? 0.7 : 1))
    }
}

extension View {
    /// A text field in the settings window's own box.
    func settingsField() -> some View {
        textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .controlBox()
    }
}

/// Buttons side by side, as many per line as fit.
struct SettingsButtons: Layout {
    var spacing: CGFloat = 8

    private func lines(for subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var used: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !lines[lines.count - 1].isEmpty, used + size.width > width {
                lines.append([])
                used = 0
            }
            lines[lines.count - 1].append((index, size))
            used += size.width + spacing
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(for: subviews, width: proposal.width ?? .infinity)
        let widths = lines.map { line in
            line.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(max(0, line.count - 1))
        }
        let heights = lines.map { line in line.map(\.size.height).max() ?? 0 }
        return CGSize(
            width: widths.max() ?? 0,
            height: heights.reduce(0, +) + spacing * CGFloat(max(0, lines.count - 1))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(for: subviews, width: bounds.width) {
            let height = line.map(\.size.height).max() ?? 0
            var x = bounds.minX
            for item in line {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += height + spacing
        }
    }
}

// MARK: - Colours

/// Picks one of the named colours, the default, or any other colour.
struct SettingsColor: View {
    /// What the control colours, for VoiceOver.
    let name: String
    @Binding var selection: String
    @Binding var customHex: String
    /// Shown as "Automatic": the main window view's own colour.
    var automatic: Color?

    @State private var isPickingCustom = false

    private static let named = ["green", "blue", "orange", "red", "teal", "purple", "pink", "white", "black"]

    private var choices: [String] {
        var choices = (automatic == nil ? [] : [automaticAccentID]) + ["system"] + Self.named
        // Colours that can come from an imported file or an older version.
        if selection != "custom", !choices.contains(selection) { choices.append(selection) }
        return choices
    }

    private func title(_ id: String) -> String {
        L10n.text(id.prefix(1).uppercased() + id.dropFirst())
    }

    private func color(_ id: String) -> Color {
        if id == automaticAccentID { return automatic ?? Palette.ink }
        return Color(nsColor: resolvedAccentNSColor(selection: id, customHex: customHex, fallback: .labelColor))
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { color(selection) },
            set: { color in
                guard let hex = NSColor(color).usingColorSpace(.deviceRGB)?.rgbHexString else { return }
                customHex = hex
                selection = "custom"
            }
        )
    }

    var body: some View {
        Menu {
            Picker("", selection: $selection) {
                ForEach(choices, id: \.self) { id in
                    Label {
                        Text(title(id))
                    } icon: {
                        Image(nsImage: Self.dot(NSColor(color(id))))
                    }
                    .tag(id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button { isPickingCustom = true } label: { LText("Custom Color") }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(color(selection))
                    .overlay(Circle().strokeBorder(Palette.marker.opacity(0.5), lineWidth: 1))
                    .frame(width: 14, height: 14)
                Text(selection == "custom" ? L10n.text("Custom") : title(selection))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .controlBox()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.text(name))
        .accessibilityValue(selection == "custom" ? L10n.text("Custom") : title(selection))
        .popover(isPresented: $isPickingCustom, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                ColorPicker(selection: customColor, supportsOpacity: false) {
                    LText("Custom Color")
                }
                HStack {
                    Spacer()
                    Button { isPickingCustom = false } label: { LText("Done") }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(12)
            .frame(width: 210)
        }
    }

    /// Menus only draw images, not shapes.
    private static func dot(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 13, height: 13), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            color.setFill()
            path.fill()
            NSColor.gray.withAlphaComponent(0.5).setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

// MARK: - Lists

/// Rows of one height that the user drags into another order. The order follows
/// the pointer while dragging; `onDrop` is the moment to store it.
struct SettingsReorderList<Item: Identifiable, Row: View>: View where Item.ID == String {
    let items: [Item]
    let rowHeight: CGFloat
    let onReorder: ([String]) -> Void
    let onDrop: () -> Void
    @ViewBuilder let row: (Item) -> Row

    @State private var draggedID: String?
    @State private var startOrder: [String] = []
    @State private var offset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.grip)
                        .frame(width: 14)
                        .help(L10n.text("Drag to reorder"))
                        .accessibilityHidden(true)
                    row(item)
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
                .background(draggedID == item.id ? Palette.selection : Palette.card)
                .settingsDivider()
                .offset(y: draggedID == item.id ? offset : 0)
                .zIndex(draggedID == item.id ? 1 : 0)
                .contentShape(Rectangle())
                .simultaneousGesture(drag(item.id))
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: Text(L10n.text("Move up"))) { move(item.id, by: -1) }
                .accessibilityAction(named: Text(L10n.text("Move down"))) { move(item.id, by: 1) }
            }
        }
    }

    private func drag(_ id: String) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                if draggedID != id {
                    draggedID = id
                    startOrder = items.map(\.id)
                }
                guard let source = startOrder.firstIndex(of: id) else { return }
                let destination = Self.destination(
                    from: source, translation: value.translation.height, rowHeight: rowHeight, count: startOrder.count
                )
                offset = value.translation.height - CGFloat(destination - source) * rowHeight
                let order = Self.order(startOrder, moving: source, to: destination)
                if order != items.map(\.id) { onReorder(order) }
            }
            .onEnded { _ in
                draggedID = nil
                offset = 0
                onDrop()
            }
    }

    private func move(_ id: String, by step: Int) {
        let order = items.map(\.id)
        guard let source = order.firstIndex(of: id), order.indices.contains(source + step) else { return }
        onReorder(Self.order(order, moving: source, to: source + step))
        onDrop()
    }

    static func destination(from source: Int, translation: CGFloat, rowHeight: CGFloat, count: Int) -> Int {
        max(0, min(count - 1, source + Int((translation / rowHeight).rounded())))
    }

    static func order(_ order: [String], moving source: Int, to destination: Int) -> [String] {
        var order = order
        order.insert(order.remove(at: source), at: destination)
        return order
    }
}
