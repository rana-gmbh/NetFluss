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

enum SpeedTestSort {
    case time, latency, jitter, download, upload

    /// The newest or the best first. What wasn't measured comes last.
    func sorted(_ results: [SpeedTestResult]) -> [SpeedTestResult] {
        func value(_ result: SpeedTestResult) -> Double {
            let value: Double?
            switch self {
            case .time: value = result.finishedAt.timeIntervalSinceReferenceDate
            case .latency: value = result.latencyMs.map { -$0 }
            case .jitter: value = result.jitterMs.map { -$0 }
            case .download: value = result.downloadMbps
            case .upload: value = result.uploadMbps
            }
            return value ?? -.infinity
        }
        return results.sorted { (value($0), $0.finishedAt) > (value($1), $1.finishedAt) }
    }
}

/// Where a note is being written.
struct SpeedTestNoteEdit: Equatable {
    let id: UUID
    let isInTable: Bool
}

/// The note of a test, or "Add note". A click turns it into a text field.
struct SpeedTestNote: View {
    @EnvironmentObject private var manager: SpeedTestManager
    let id: UUID
    let isInTable: Bool
    @Binding var edit: SpeedTestNoteEdit?

    var body: some View {
        let place = SpeedTestNoteEdit(id: id, isInTable: isInTable)
        let note = manager.note(for: id)
        if edit == place {
            SpeedTestNoteField(note: note) { manager.updateNote($0, for: id) } close: {
                if edit == place { edit = nil }
            }
        } else {
            Button { edit = place } label: {
                HStack(spacing: 6) {
                    if note.isEmpty {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 10.5))
                            .accessibilityHidden(true)
                        LText("Add note")
                    } else {
                        Text(note)
                    }
                }
                .font(.system(size: 12.5))
                .foregroundStyle(note.isEmpty ? Palette.secondary : Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .help(note.isEmpty ? L10n.text("Add note") : note)
            .accessibilityLabel(L10n.text(note.isEmpty ? "Add note" : "Edit Note"))
            .accessibilityValue(note)
        }
    }
}

/// Saves while typing, so that closing the window loses nothing. Escape brings
/// back what was there, and an empty field removes the note.
private struct SpeedTestNoteField: View {
    let save: (String) -> Void
    let close: () -> Void
    @State private var original: String
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(note: String, save: @escaping (String) -> Void, close: @escaping () -> Void) {
        self.save = save
        self.close = close
        _original = State(initialValue: note)
        _text = State(initialValue: note)
    }

    var body: some View {
        TextField(L10n.text("Cafe X, back room, hotel Wi-Fi, coworking desk 4…"), text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 20, maxHeight: 20)
            .background(Palette.control, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.accent, lineWidth: 1))
            // The text stays where it was before the click.
            .padding(.leading, -6)
            .accessibilityLabel(L10n.text("Speed Test Note"))
            .onAppear { DispatchQueue.main.async { isFocused = true } }
            .onChange(of: text) { save($0) }
            .onChange(of: isFocused) { if !$0 { close() } }
            .onSubmit(close)
            .onExitCommand {
                save(original)
                close()
            }
    }
}

/// The saved tests. A click on one shows it at the top of the window.
struct SpeedTestTable: View {
    static let headingHeight: CGFloat = 26
    static let rowHeight: CGFloat = 24

    let results: [SpeedTestResult]
    /// With the one that says how many more there are.
    let lines: Int
    let shown: UUID?
    let width: CGFloat
    let downloadColor: Color
    let uploadColor: Color
    @Binding var sort: SpeedTestSort
    @Binding var showsAll: Bool
    @Binding var edit: SpeedTestNoteEdit?
    let select: (UUID) -> Void

    @State private var hovered: UUID?

    private enum Column: CaseIterable {
        case time, provider, server, note, bar, latency, jitter, download, upload

        var share: CGFloat {
            switch self {
            case .time: return 0.135
            case .provider: return 0.09
            case .server: return 0.145
            case .note: return 0.204
            case .bar: return 0.11
            case .latency: return 0.071
            case .jitter: return 0.07
            case .download, .upload: return 0.0875
            }
        }
    }

    private func width(_ column: Column) -> CGFloat {
        guard column == .upload else { return (width * column.share).rounded(.down) }
        // What rounding left over, so that the numbers end at the margin.
        return Column.allCases.dropLast().reduce(width) { $0 - width($1) }
    }

    var body: some View {
        let sorted = sort.sorted(results)
        let isCut = sorted.count > lines
        let largest = results.map { ($0.downloadMbps ?? 0) + ($0.uploadMbps ?? 0) }.max() ?? 0
        VStack(alignment: .leading, spacing: 0) {
            heading.frame(height: Self.headingHeight)
            ForEach(isCut ? Array(sorted.prefix(lines - 1)) : sorted) { row($0, largest: largest) }
            if isCut || showsAll {
                HStack(spacing: 10) {
                    if isCut { Text(L10n.format("%@ more", "\(sorted.count - lines + 1)")) }
                    Button { showsAll.toggle() } label: {
                        LText(isCut ? "Show all" : "Show fewer")
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.accent)
                            .frame(height: Self.rowHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(BareButtonStyle())
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.secondary)
                .rowFrame(height: Self.rowHeight, width: width)
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Speed Test History"))
    }

    // MARK: - Heading

    private var heading: some View {
        HStack(spacing: 0) {
            sortHeading(.time, "When", .time, alignment: .leading)
            name("Provider", .provider)
            name("Server", .server)
            name("Note", .note)
            Color.clear.frame(width: width(.bar), height: 1)
            sortHeading(.latency, "Latency", .latency)
            sortHeading(.jitter, "Jitter", .jitter)
            sortHeading(.download, "Down", .download, name: "Download", direction: (true, downloadColor))
            sortHeading(.upload, "Up", .upload, name: "Upload", direction: (false, uploadColor))
        }
    }

    private func name(_ title: String, _ column: Column) -> some View {
        LText(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: width(column), alignment: .leading)
    }

    private func sortHeading(
        _ sort: SpeedTestSort,
        _ title: String,
        _ column: Column,
        name: String? = nil,
        direction: (isDownload: Bool, color: Color)? = nil,
        alignment: Alignment = .trailing
    ) -> some View {
        SortHeading(
            title: title, name: name, direction: direction, isSelected: sort == self.sort,
            width: width(column), height: Self.headingHeight, alignment: alignment
        ) { self.sort = sort }
    }

    // MARK: - Lines

    private func row(_ result: SpeedTestResult, largest: Double) -> some View {
        let isShown = result.id == shown
        let server = SpeedTestText.server(name: result.serverName, location: result.serverLocation)
        return ZStack(alignment: .leading) {
            // The whole line, below the note that has its own button.
            Button { select(result.id) } label: {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isShown ? Palette.selection : (hovered == result.id ? Palette.bar : .clear))
                    .padding(.horizontal, -6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BareButtonStyle())
            .help([SpeedTestText.full(result.finishedAt), server].compactMap { $0 }.joined(separator: "\n"))
            .accessibilityLabel([SpeedTestText.full(result.finishedAt), result.provider.displayName, server].compactMap { $0 }.joined(separator: ", "))
            .accessibilityValue(SpeedTestText.spoken(result))
            .accessibilityAddTraits(isShown ? .isSelected : [])
            HStack(spacing: 0) {
                Group {
                    text(SpeedTestText.moment(result.finishedAt), .time)
                    text(result.provider.displayName, .provider)
                    text(SpeedTestText.place(result), .server)
                }
                .label()
                SpeedTestNote(id: result.id, isInTable: true, edit: $edit)
                    .padding(.trailing, 14)
                    .frame(width: width(.note), alignment: .leading)
                Group {
                    TrafficBar(
                        download: result.downloadMbps ?? 0, upload: result.uploadMbps ?? 0, largest: largest,
                        downloadColor: downloadColor, uploadColor: uploadColor, isUploadFirst: sort == .upload
                    )
                    .frame(width: width(.bar))
                    number(SpeedTestText.milliseconds(result.latencyMs), .latency, .latency, isMissing: result.latencyMs == nil)
                    number(SpeedTestText.milliseconds(result.jitterMs), .jitter, .jitter, isMissing: result.jitterMs == nil)
                    number(SpeedTestText.speed(result.downloadMbps), .download, .download, isMissing: result.downloadMbps == nil)
                    number(SpeedTestText.speed(result.uploadMbps), .upload, .upload, isMissing: result.uploadMbps == nil)
                }
                .label()
            }
        }
        .rowFrame(height: Self.rowHeight, width: width)
        .onHover { isInside in
            if isInside { hovered = result.id } else if hovered == result.id { hovered = nil }
        }
    }

    private func text(_ text: String, _ column: Column) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .lineLimit(1)
            .minimumScaleFactor(0.9)
            .truncationMode(.middle)
            .padding(.trailing, 10)
            .frame(width: width(column), alignment: .leading)
    }

    private func number(_ text: String, _ column: Column, _ sort: SpeedTestSort, isMissing: Bool) -> some View {
        NumberCell(text: text, width: width(column), isSorted: sort == self.sort && !isMissing, isFaint: isMissing)
    }
}

private extension View {
    /// Belongs to the button below it, which also says it aloud.
    func label() -> some View {
        allowsHitTesting(false).accessibilityHidden(true)
    }
}
