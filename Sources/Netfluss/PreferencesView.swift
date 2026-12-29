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

enum PreferencePane: String, CaseIterable, Identifiable {
    case general
    case adapters
    case statistics
    case appearance
    case topApps
    case dns
    case wifi
    case vpn
    case router

    var id: Self { self }

    var title: String {
        switch self {
        case .general: return "General"
        case .adapters: return "Adapters"
        case .statistics: return "Statistics"
        case .appearance: return "Appearance"
        case .topApps: return "Top Apps"
        case .dns: return "DNS"
        case .wifi: return "Wi-Fi"
        case .vpn: return "VPN"
        case .router: return "Router"
        }
    }
}

/// The settings window: tabs and search in the title bar, one pane below.
struct PreferencesView: View {
    @State private var selectedPane: PreferencePane
    @State private var searchText = ""

    init(pane: PreferencePane = .general) {
        _selectedPane = State(initialValue: pane)
    }

    var body: some View {
        VStack(spacing: 0) {
            PreferencesHeader(selectedPane: $selectedPane, searchText: $searchText)
                // The scroll view reaches up under the title bar and would take
                // the clicks meant for the tabs.
                .zIndex(1)
            GeometryReader { geometry in
                ScrollView {
                    pane
                        .padding(EdgeInsets(top: 20, leading: 24, bottom: 28, trailing: 24))
                        .frame(maxWidth: 1080)
                        .frame(maxWidth: .infinity)
                }
                // Each pane starts at its top.
                .id(selectedPane)
                .environment(\.settingsIsWide, geometry.size.width >= 860)
            }
            .overlay {
                if !searchText.isEmpty {
                    PreferenceSearchResults(query: searchText) { pane in
                        selectedPane = pane
                        searchText = ""
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.window)
        .ignoresSafeArea(edges: .top)
        .tint(Palette.accent)
    }

    @ViewBuilder
    private var pane: some View {
        switch selectedPane {
        case .general: GeneralPane()
        case .adapters: AdaptersPane()
        case .statistics: StatisticsPane()
        case .appearance: AppearancePane()
        case .topApps: TopAppsPane()
        case .dns: DNSPane()
        case .wifi: WifiPane()
        case .vpn: VPNPane()
        case .router: RouterPane()
        }
    }
}

/// Sits in the title bar, to the right of the window buttons.
struct PreferencesHeader: View {
    @Binding var selectedPane: PreferencePane
    @Binding var searchText: String

    /// The height of the title bar of a window with a toolbar.
    static let height: CGFloat = 52
    static let windowButtonsWidth: CGFloat = 82
    /// Where a window title starts. The tabs bring their own padding, a title needs the
    /// distance macOS keeps.
    static let titleLeading = windowButtonsWidth + 14

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                tabs
                Spacer(minLength: 0)
                searchField.frame(width: 215)
            }
            HStack(spacing: 16) {
                tabs
                Spacer(minLength: 0)
                searchField.frame(width: 145)
            }
            HStack(spacing: 16) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { tabs }
                        .onAppear { proxy.scrollTo(selectedPane) }
                        .onChange(of: selectedPane) { proxy.scrollTo($0) }
                }
                searchField.frame(width: 145)
            }
        }
        .padding(.leading, Self.windowButtonsWidth)
        .padding(.trailing, 16)
        .frame(height: Self.height)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(PreferencePane.allCases) { pane in
                let isSelected = pane == selectedPane
                Button {
                    selectedPane = pane
                    searchText = ""
                } label: {
                    LText(pane.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Palette.ink : Palette.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(height: Self.height)
                        .overlay(alignment: .bottom) {
                            if isSelected { Palette.accent.frame(height: 2) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(BareButtonStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .id(pane)
            }
        }
        .fixedSize()
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            TextField("", text: $searchText, prompt: Text(L10n.text("Search settings")).foregroundColor(Palette.secondary))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.ink)
                .accessibilityLabel(L10n.text("Search settings"))
                .onExitCommand { searchText = "" }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Palette.field, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
