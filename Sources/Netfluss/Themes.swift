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

// MARK: - Color(hex:) extension

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255
        let g = Double((int >> 8) & 0xFF) / 255
        let b = Double(int & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

extension NSColor {
    convenience init?(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard hex.count == 6 else { return nil }

        var int: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&int) else { return nil }

        self.init(
            red: CGFloat((int >> 16) & 0xFF) / 255,
            green: CGFloat((int >> 8) & 0xFF) / 255,
            blue: CGFloat(int & 0xFF) / 255,
            alpha: 1
        )
    }

    var rgbHexString: String? {
        guard let rgb = usingColorSpace(.deviceRGB) else { return nil }
        let red = Int(round(rgb.redComponent * 255))
        let green = Int(round(rgb.greenComponent * 255))
        let blue = Int(round(rgb.blueComponent * 255))
        return String(format: "%02X%02X%02X", red, green, blue)
    }
}

func resolvedAccentColor(selection: String, customHex: String, fallback: Color) -> Color {
    if selection == "custom", let custom = NSColor(hex: customHex) {
        return Color(nsColor: custom)
    }
    if let named = accentNSColor(named: selection) {
        return Color(nsColor: named)
    }
    return fallback
}

func resolvedAccentNSColor(selection: String, customHex: String, fallback: NSColor) -> NSColor {
    if selection == "custom", let custom = NSColor(hex: customHex) {
        return custom
    }
    return accentNSColor(named: selection) ?? fallback
}

/// Colour setting that takes the colour of the selected main window view. Any
/// name `accentNSColor` doesn't know falls back to the theme the same way.
let automaticAccentID = "automatic"

func downloadAccentColor(for theme: AppTheme) -> Color {
    resolvedAccentColor(
        selection: UserDefaults.standard.string(forKey: "downloadColor") ?? automaticAccentID,
        customHex: UserDefaults.standard.string(forKey: "downloadColorHex") ?? "",
        fallback: theme.downloadColor
    )
}

func uploadAccentColor(for theme: AppTheme) -> Color {
    resolvedAccentColor(
        selection: UserDefaults.standard.string(forKey: "uploadColor") ?? automaticAccentID,
        customHex: UserDefaults.standard.string(forKey: "uploadColorHex") ?? "",
        fallback: theme.uploadColor
    )
}

/// For the statistics and the Network Slice: white and black are choices for the
/// menu bar and would vanish in a window.
func legibleDownloadColor() -> Color {
    legible(downloadAccentColor(for: .current), fallback: AppTheme.current.downloadColor)
}

func legibleUploadColor() -> Color {
    legible(uploadAccentColor(for: .current), fallback: AppTheme.current.uploadColor)
}

private func legible(_ color: Color, fallback: Color) -> Color {
    guard let rgb = NSColor(color).usingColorSpace(.deviceRGB) else { return fallback }
    let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
    return luminance > 0.92 || luminance < 0.10 ? fallback : color
}

private func accentNSColor(named name: String) -> NSColor? {
    switch name {
    case "green":  return .systemGreen
    case "blue":   return .systemBlue
    case "orange": return .systemOrange
    case "red":    return .systemRed
    case "yellow": return .systemYellow
    case "teal":   return .systemTeal
    case "purple": return .systemPurple
    case "pink":   return .systemPink
    case "white":  return .white
    case "black":  return .black
    case "system": return .labelColor
    default:       return nil
    }
}

// MARK: - Palette

/// The colours of the main window views, except Classic, and of the settings
/// window. Each one follows the light or dark appearance of whatever it is drawn
/// into.
enum Palette {
    static let background = dynamic(light: 0xFAFCFC, dark: 0x12181A)
    static let ink = dynamic(light: 0x162024, dark: 0xEAF0F0)
    static let secondary = dynamic(light: 0x55666A, dark: 0x9AA9AC)
    static let line = dynamic(light: 0xE0E7E9, dark: 0x242F32)
    static let graphLine = dynamic(light: 0xD0DBDD, dark: 0x33424A)
    static let accent = dynamic(light: 0x0B7A7B, dark: 0x45C4BE)
    static let amber = dynamic(light: 0xA85B08, dark: 0xF0A94B)
    static let red = dynamic(light: 0xB4362C, dark: 0xEE8A80)
    static let track = dynamic(light: 0xDFE7E9, dark: 0x263236)
    static let bar = dynamic(light: 0xF1F5F5, dark: 0x171F22)
    static let control = dynamic(light: 0xFFFFFF, dark: 0x1D272A)
    static let controlBorder = dynamic(light: 0xD0DADC, dark: 0x364448)
    static let iconButton = dynamic(light: 0xE8EFF0, dark: 0x1E292C)
    static let selection = dynamic(light: 0xE1F0EF, dark: 0x1B2F31)
    static let route = dynamic(light: 0x9CC9C7, dark: 0x35575A)
    static let faint = dynamic(light: 0xC6D2D4, dark: 0x3A494D)
    static let marker = dynamic(light: 0x8C999B, dark: 0x6F8286)
    // The settings window
    static let window = dynamic(light: 0xF5F8F8, dark: 0x12181A)
    static let card = dynamic(light: 0xFFFFFF, dark: 0x171F22)
    static let field = dynamic(light: 0xEDF2F3, dark: 0x1F2A2D)
    static let segments = dynamic(light: 0xE6ECEE, dark: 0x0F1517)
    static let selectedSegment = dynamic(light: 0xFFFFFF, dark: 0x34454A)
    static let switchOn = dynamic(light: 0x0B7A7B, dark: 0x2FA8A2)
    static let switchOff = dynamic(light: 0xAEBBBE, dark: 0x4A595D)
    static let knob = dynamic(light: 0xFFFFFF, dark: 0xF6FAFA)
    static let grip = dynamic(light: 0x7C8A8C, dark: 0x7F9094)
    /// Text and symbols on top of `accent`.
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x0E1415)

    /// The Tiles view: raised tiles on a darker ground, and a deep green header
    /// that is the same in light and dark.
    enum Tiles {
        static let background = dynamic(light: 0xE6EDEE, dark: 0x121819)
        static let tile = dynamic(light: 0xFFFFFF, dark: 0x1F292C)
        static let line = dynamic(light: 0xE3EAEB, dark: 0x2E3A3D)
        static let selection = dynamic(light: 0xDFF0EF, dark: 0x1E3B3C)
        static let button = dynamic(light: 0xE6EDEE, dark: 0x2E3A3D)
        static let chipOff = dynamic(light: 0xDCE5E6, dark: 0x334145)
        static let route = dynamic(light: 0x9CC9C7, dark: 0x35696A)
        static let header = dynamic(light: 0x0D4B4F, dark: 0x0D4B4F)
        static let headerButton = dynamic(light: 0x1F5C60, dark: 0x1F5C60)
        static let headerSecondary = dynamic(light: 0xC5DEDD, dark: 0xC5DEDD)
        static let headerLine = dynamic(light: 0x3B7478, dark: 0x3B7478)
        static let mint = dynamic(light: 0x86E3DB, dark: 0x86E3DB)
    }

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: dynamicNSColor(light: light, dark: dark))
    }

    static func dynamicNSColor(light: UInt32, dark: UInt32) -> NSColor {
        let lightColor = NSColor(rgb: light)
        let darkColor = NSColor(rgb: dark)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
        }
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }

    /// The fixed colour this one shows in dark mode, for the menu bar styles that
    /// draw on a dark capsule whatever the appearance is.
    var darkVariant: NSColor {
        var resolved = self
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            resolved = usingColorSpace(.sRGB) ?? self
        }
        return resolved
    }
}

// MARK: - AppTheme

struct AppTheme: Identifiable, Equatable {
    let id: String
    let displayName: String
    let downloadColor: Color
    let uploadColor: Color
    let backgroundColor: Color?
    let cardColor: Color?
    let textPrimary: Color?
    let textSecondary: Color?
    let isDark: Bool

    static let system = AppTheme(
        id: "system",
        displayName: "System",
        downloadColor: .blue,
        uploadColor: .green,
        backgroundColor: nil,
        cardColor: nil,
        textPrimary: nil,
        textSecondary: nil,
        isDark: false
    )

    static let instrument = AppTheme(
        id: "instrument",
        displayName: "Instrument",
        downloadColor: Palette.accent,
        uploadColor: Palette.amber,
        backgroundColor: Palette.background,
        cardColor: nil,
        textPrimary: Palette.ink,
        textSecondary: Palette.secondary,
        isDark: false
    )

    /// Quiet and Tiles: colour for download only.
    static let quiet = AppTheme(
        id: "quiet",
        displayName: "Quiet",
        downloadColor: Palette.accent,
        uploadColor: Palette.ink,
        backgroundColor: Palette.background,
        cardColor: nil,
        textPrimary: Palette.ink,
        textSecondary: Palette.secondary,
        isDark: false
    )

    /// On the dark header of Tiles.
    static let tilesHeader = AppTheme(
        id: "tilesHeader",
        displayName: "Tiles",
        downloadColor: Palette.Tiles.mint,
        uploadColor: .white,
        backgroundColor: Palette.Tiles.header,
        cardColor: nil,
        textPrimary: .white,
        textSecondary: Palette.Tiles.headerSecondary,
        isDark: true
    )

    /// The theme of the selected main window view.
    static var current: AppTheme { forStyle(.current) }

    static func forStyle(_ style: MainWindowStyle) -> AppTheme {
        switch style {
        case .instrument: return .instrument
        case .quiet, .tiles: return .quiet
        case .classic: return .system
        }
    }

    static let dracula = AppTheme(
        id: "dracula",
        displayName: "Dracula",
        downloadColor: Color(hex: "8be9fd"),
        uploadColor: Color(hex: "50fa7b"),
        backgroundColor: Color(hex: "282a36"),
        cardColor: Color(hex: "44475a"),
        textPrimary: .white,
        textSecondary: Color(hex: "6272a4"),
        isDark: true
    )

    static let nord = AppTheme(
        id: "nord",
        displayName: "Nord",
        downloadColor: Color(hex: "88c0d0"),
        uploadColor: Color(hex: "a3be8c"),
        backgroundColor: Color(hex: "2e3440"),
        cardColor: Color(hex: "3b4252"),
        textPrimary: Color(hex: "eceff4"),
        textSecondary: Color(hex: "4c566a"),
        isDark: true
    )

    static let solarized = AppTheme(
        id: "solarized",
        displayName: "Solarized",
        downloadColor: Color(hex: "268bd2"),
        uploadColor: Color(hex: "859900"),
        backgroundColor: Color(hex: "002b36"),
        cardColor: Color(hex: "073642"),
        textPrimary: Color(hex: "839496"),
        textSecondary: Color(hex: "586e75"),
        isDark: true
    )

    static let all: [AppTheme] = [.system, .dracula, .nord, .solarized]

    static func named(_ id: String) -> AppTheme {
        all.first { $0.id == id } ?? .system
    }
}

// MARK: - Environment key

struct AppThemeKey: EnvironmentKey {
    static let defaultValue: AppTheme = .system
}

extension EnvironmentValues {
    var appTheme: AppTheme {
        get { self[AppThemeKey.self] }
        set { self[AppThemeKey.self] = newValue }
    }
}
