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
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case german = "de"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case french = "fr"
    case spanish = "es"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:
            return "System Default"
        case .english:
            return "English"
        case .german:
            return "Deutsch"
        case .simplifiedChinese:
            return "简体中文"
        case .traditionalChinese:
            return "繁體中文"
        case .french:
            return "Français"
        case .spanish:
            return "Español"
        }
    }

    var locale: Locale {
        switch self {
        case .system:
            return .autoupdatingCurrent
        case .english, .german, .simplifiedChinese, .traditionalChinese, .french, .spanish:
            return Locale(identifier: rawValue)
        }
    }

    /// This language with the region, clock and calendar of the system, so that a
    /// 24-hour clock stays one when the app speaks English.
    var regionalLocale: Locale {
        guard self != .system else { return .autoupdatingCurrent }
        var components = Locale.Components(locale: .current)
        components.languageComponents = Locale.Language.Components(identifier: rawValue)
        return Locale(components: components)
    }

    var bundle: Bundle {
        AppLanguage.bundle(for: self)
    }

    static func current(from rawValue: String) -> AppLanguage {
        AppLanguage(rawValue: rawValue) ?? .system
    }

    static var selected: AppLanguage {
        current(from: UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue)
    }

    private static func bundle(for language: AppLanguage) -> Bundle {
        if language == .system {
            if Bundle.main.path(forResource: "Localizable", ofType: "strings") != nil {
                return .main
            }
            return .module
        }

        let codes = [language.rawValue, language.rawValue.lowercased()]
        for code in codes {
            if let bundle = localizedBundle(for: code, in: .main) {
                return bundle
            }
        }

        for code in codes {
            if let bundle = localizedBundle(for: code, in: .module) {
                return bundle
            }
        }

        return .main
    }

    private static func localizedBundle(for code: String, in bundle: Bundle) -> Bundle? {
        guard let path = bundle.path(forResource: code, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }
}

enum L10n {
    static func text(_ key: String) -> String {
        NSLocalizedString(key, bundle: AppLanguage.selected.bundle, value: key, comment: "")
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: text(key), locale: AppLanguage.selected.locale, arguments: arguments)
    }
}

struct LText: View {
    @AppStorage("appLanguage") private var appLanguage: String = AppLanguage.system.rawValue
    private let key: String

    init(_ key: String) {
        self.key = key
    }

    var body: some View {
        let language = AppLanguage.current(from: appLanguage)
        Text(NSLocalizedString(key, bundle: language.bundle, value: key, comment: ""))
    }
}

struct LocalizedRoot<Content: View>: View {
    @AppStorage("appLanguage") private var appLanguage: String = AppLanguage.system.rawValue
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let language = AppLanguage.current(from: appLanguage)
        content
            .environment(\.locale, language.locale)
            .id(appLanguage)
    }
}
