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
import WebKit

/// How many lines the table gets, and how high the window is with them.
struct SpeedTestLayout: Equatable {
    static let minWidth: CGFloat = 900
    static let minHeight: CGFloat = 380
    static let headerHeight = PreferencesHeader.height
    static let margin = EdgeInsets(top: 16, leading: 20, bottom: 18, trailing: 20)
    /// Between the parts.
    static let gap: CGFloat = 16

    private static let usual = 11
    private static let most = 16
    private static let fewest = 4
    /// From this height on a screen has room for more than the usual lines.
    private static let tallScreen: CGFloat = 1060

    /// Of the table, with the one that sums up the rest. 0 without tests.
    let lines: Int
    /// What the window needs to show it all.
    let height: CGFloat

    /// `height`: of the window, or the most the screen has room for.
    /// `texts`: the heights of the notice, if there is one, and of the text at the end.
    init(height: CGFloat, isHeightChosen: Bool, showsAll: Bool, testCount: Int, showsFacts: Bool, texts: [CGFloat]) {
        var parts = [SpeedTestChart.height] + texts
        if showsFacts { parts.append(SpeedTestFacts.height) }
        if testCount > 0 { parts.append(SpeedTestTable.headingHeight) }
        let chrome = Self.headerHeight + Self.margin.top + Self.margin.bottom
            + parts.reduce(0, +) + CGFloat(parts.count - 1) * Self.gap

        if testCount == 0 {
            lines = 0
        } else if showsAll {
            lines = testCount + 1
        } else {
            let limit = isHeightChosen ? .max : (height >= Self.tallScreen ? Self.most : Self.usual)
            let room = max(Self.fewest, Int((height - chrome) / SpeedTestTable.rowHeight))
            lines = min(testCount, limit, room)
        }
        self.height = chrome + CGFloat(lines) * SpeedTestTable.rowHeight
    }
}

/// The test whose numbers show at the top: the one the user clicked, the running
/// one, or the newest.
struct SpeedTestSubject: Equatable {
    /// nil while a test runs, and for one that didn't finish.
    var result: SpeedTestResult?
    let provider: SpeedTestProvider
    let downloadMbps: Double?
    let uploadMbps: Double?
    let latencyMs: Double?
    let jitterMs: Double?
    let server: String?
    let startedAt: Date
    /// nil while it runs.
    let finishedAt: Date?

    init(_ result: SpeedTestResult) {
        self.result = result
        provider = result.provider
        downloadMbps = result.downloadMbps
        uploadMbps = result.uploadMbps
        latencyMs = result.latencyMs
        jitterMs = result.jitterMs
        server = SpeedTestText.server(name: result.serverName, location: result.serverLocation)
        startedAt = result.startedAt
        finishedAt = result.finishedAt
    }

    @MainActor
    init?(_ manager: SpeedTestManager, selection: UUID?) {
        if let selected = manager.history.first(where: { $0.id == selection }) {
            self.init(selected)
        } else if let startedAt = manager.startedAt, manager.result == nil,
                  // One that was stopped before it measured anything says nothing.
                  manager.phase.isRunning || manager.currentDownloadMbps != nil {
            self.init(runOf: manager, startedAt: startedAt)
        } else if let newest = manager.history.first {
            self.init(newest)
        } else {
            return nil
        }
    }

    @MainActor
    private init(runOf manager: SpeedTestManager, startedAt: Date) {
        provider = manager.activeProvider
        downloadMbps = manager.currentDownloadMbps
        uploadMbps = manager.currentUploadMbps
        latencyMs = manager.currentLatencyMs
        jitterMs = manager.currentJitterMs
        server = SpeedTestText.server(name: manager.serverName, location: manager.serverLocation)
        self.startedAt = startedAt
        finishedAt = manager.phase.isRunning ? nil : manager.finishedAt
    }

    var isRunning: Bool { finishedAt == nil }
}

struct SpeedTestView: View {
    @EnvironmentObject private var manager: SpeedTestManager
    @ObservedObject var height: WindowHeight
    /// Redraws in the new colours when they are changed in the settings.
    @StateObject private var settings = SettingsChanges()
    @AppStorage("speedTestProvider") private var providerID = SpeedTestProvider.mlab.rawValue

    @State private var selection: UUID?
    @State private var showsAll: Bool
    @State private var edit: SpeedTestNoteEdit?
    @State private var sort = SpeedTestSort.time
    /// Measured, because they wrap differently in every language.
    @State private var textHeights: [TextPart: CGFloat] = [.notice: 74, .about: 32]

    private enum TextPart: Hashable { case notice, about }

    init(height: WindowHeight, selection: UUID? = nil, showsAll: Bool = false, edit: SpeedTestNoteEdit? = nil) {
        self.height = height
        _selection = State(initialValue: selection)
        _showsAll = State(initialValue: showsAll)
        _edit = State(initialValue: edit)
    }

    private var provider: SpeedTestProvider { SpeedTestProvider(rawValue: providerID) ?? .mlab }
    /// Choosing the other provider is an answer, too.
    private var asksForConsent: Bool { manager.isAwaitingMLabConsent && provider == .mlab }
    private var showsNotice: Bool { asksForConsent || manager.lastErrorMessage != nil }

    private func layout(height: CGFloat, isHeightChosen: Bool, showsFacts: Bool) -> SpeedTestLayout {
        SpeedTestLayout(
            height: height, isHeightChosen: isHeightChosen, showsAll: showsAll,
            testCount: manager.history.count, showsFacts: showsFacts,
            texts: (showsNotice ? [.notice, .about] : [.about]).map { textHeights[$0] ?? 0 }
        )
    }

    var body: some View {
        let subject = SpeedTestSubject(manager, selection: selection)
        let needed = layout(height: height.limit, isHeightChosen: false, showsFacts: subject != nil).height
        VStack(spacing: 0) {
            SpeedTestHeader(provider: provider, asksForConsent: asksForConsent) { providerID = $0.rawValue }
                .zIndex(1)
            GeometryReader { window in
                let room = window.size.height + SpeedTestLayout.headerHeight
                let layout = layout(
                    height: height.isChosen ? room : height.limit, isHeightChosen: height.isChosen, showsFacts: subject != nil
                )
                let fits = layout.height <= room + 1
                // Only all tests, or a window made very low, need more room than there is.
                ScrollView(.vertical, showsIndicators: !fits) {
                    page(subject, lines: layout.lines, width: window.size.width - SpeedTestLayout.margin.leading - SpeedTestLayout.margin.trailing)
                }
                .scrollDisabled(fits)
            }
        }
        .frame(minWidth: SpeedTestLayout.minWidth)
        .background(Palette.background)
        .ignoresSafeArea(edges: .top)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .environment(\.locale, AppLanguage.selected.regionalLocale)
        .overlay(alignment: .bottomTrailing) {
            // The test runs in a web page, which has to be in a window for that.
            if manager.phase.isRunning {
                SpeedTestRuntimeHost(webView: manager.runtimeWebView)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onPreferenceChange(PartHeightKey<TextPart>.self) { textHeights.merge($0) { $1 } }
        .onAppear { height.fit(needed) }
        .onChange(of: needed) { height.fit($0) }
        // A new test, and then its result, are what the user wants to see.
        .onChange(of: manager.startedAt) { _ in selection = nil }
        .onChange(of: manager.result?.id) { _ in selection = nil }
    }

    private func page(_ subject: SpeedTestSubject?, lines: Int, width: CGFloat) -> some View {
        let downloadColor = legibleDownloadColor(), uploadColor = legibleUploadColor()
        let isLive = subject?.isRunning == true
        return VStack(alignment: .leading, spacing: SpeedTestLayout.gap) {
            if showsNotice {
                SpeedTestNotice(asksForConsent: asksForConsent).measured(as: TextPart.notice)
            }
            HStack(alignment: .top, spacing: 24) {
                SpeedTestFigures(subject: subject, history: manager.history, downloadColor: downloadColor, uploadColor: uploadColor)
                    .frame(width: 208, alignment: .leading)
                SpeedTestChart(
                    results: manager.history, shown: subject?.result?.id,
                    run: isLive ? subject.map { .init(startedAt: $0.startedAt, samples: manager.samples) } : nil,
                    downloadColor: downloadColor, uploadColor: uploadColor, select: select
                )
            }
            .frame(height: SpeedTestChart.height)
            if let subject {
                SpeedTestFacts(subject: subject, width: width, edit: $edit)
            }
            if !manager.history.isEmpty {
                SpeedTestTable(
                    results: manager.history, lines: lines, shown: subject?.result?.id, width: width,
                    downloadColor: downloadColor, uploadColor: uploadColor,
                    sort: $sort, showsAll: $showsAll, edit: $edit, select: select
                )
            }
            about.measured(as: TextPart.about)
        }
        .frame(width: width, alignment: .leading)
        .padding(.top, SpeedTestLayout.margin.top)
        .padding(.horizontal, SpeedTestLayout.margin.leading)
        .padding(.bottom, SpeedTestLayout.margin.bottom)
    }

    /// A second click goes back to the running test or the newest one.
    private func select(_ id: UUID) {
        selection = selection == id ? nil : id
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 1) {
            LText(provider.runtimeDescription)
            LText(provider == .mlab
                ? "M-Lab keeps results public, so NetFluss stores your consent once before the first test."
                : "Cloudflare measures against nearby Cloudflare edge locations, so results can differ from broader Internet-path tests.")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Palette.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Header

/// Sits in the title bar, to the right of the window buttons.
private struct SpeedTestHeader: View {
    @EnvironmentObject private var manager: SpeedTestManager
    let provider: SpeedTestProvider
    let asksForConsent: Bool
    let choose: (SpeedTestProvider) -> Void

    var body: some View {
        let isRunning = manager.phase.isRunning
        HStack(spacing: 12) {
            LText("Speed Test")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if isRunning || manager.phase == .cancelled {
                HStack(spacing: 7) {
                    if isRunning { Circle().fill(Palette.accent).frame(width: 7, height: 7) }
                    LText(manager.phaseDetail)
                }
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            SettingsSegments(
                name: "Provider", selection: Binding(get: { provider }, set: choose),
                options: SpeedTestProvider.allCases.map { ($0, $0.displayName) }
            )
            .disabled(isRunning)
            .opacity(isRunning ? 0.5 : 1)
            .help(SpeedTestProvider.allCases.map {
                "\(L10n.text($0.preferenceLabel)): \(L10n.text($0.shortDescription))"
            }.joined(separator: "\n"))
            if isRunning || asksForConsent {
                Button(action: manager.cancel) { label("Cancel", symbol: "stop.fill") }
                    .buttonStyle(SettingsButtonStyle())
            } else {
                Button(action: manager.startWithSelectedProvider) {
                    label(manager.history.isEmpty && manager.finishedAt == nil ? "Run Test" : "Run Again", symbol: "play.fill")
                }
                .buttonStyle(ProminentButtonStyle())
            }
        }
        .padding(.leading, PreferencesHeader.windowButtonsWidth)
        .padding(.trailing, 14)
        .frame(height: SpeedTestLayout.headerHeight)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
        .overlay(alignment: .bottomLeading) {
            if isRunning {
                GeometryReader { geometry in
                    Palette.accent
                        .frame(width: geometry.size.width * manager.progress)
                        .animation(.easeOut(duration: 0.4), value: manager.progress)
                }
                .frame(height: 2)
                .accessibilityHidden(true)
            }
        }
    }

    private func label(_ title: String, symbol: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 9))
                .accessibilityHidden(true)
            LText(title)
        }
        .frame(minWidth: 82)
    }
}

// MARK: - Parts

/// What has to be answered, or what went wrong.
private struct SpeedTestNotice: View {
    @EnvironmentObject private var manager: SpeedTestManager
    let asksForConsent: Bool

    private static let privacyPolicy = URL(string: "https://www.measurementlab.net/privacy/")!

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: asksForConsent ? "info.circle" : "exclamationmark.triangle")
                .font(.system(size: 15))
                .foregroundStyle(asksForConsent ? Palette.amber : Palette.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                LText(asksForConsent ? "M-Lab Consent" : "Failed")
                    .font(.system(size: 12.5, weight: .semibold))
                Group {
                    if asksForConsent {
                        LText("M-Lab publishes measurement data publicly, including your public IP address. NetFluss needs your consent before running the first M-Lab speed test.")
                    } else {
                        Text(manager.lastErrorMessage ?? "").textSelection(.enabled)
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: asksForConsent ? 580 : .infinity, alignment: .leading)
            if asksForConsent {
                Spacer(minLength: 0)
                Link(L10n.text("Review M-Lab privacy policy"), destination: Self.privacyPolicy)
                    .font(.system(size: 12, weight: .medium))
                    .underline()
                    .foregroundStyle(Palette.accent)
                    .fixedSize()
                Button(action: manager.acceptMLabPolicyAndStart) { LText("Continue with M-Lab") }
                    .buttonStyle(ProminentButtonStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.bar, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// Download, upload, latency and jitter, and how they compare.
private struct SpeedTestFigures: View {
    let subject: SpeedTestSubject?
    let history: [SpeedTestResult]
    let downloadColor: Color
    let uploadColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            figure(isDownload: true, subject?.downloadMbps, of: history.compactMap(\.downloadMbps), color: downloadColor)
            Spacer(minLength: 0)
            figure(isDownload: false, subject?.uploadMbps, of: history.compactMap(\.uploadMbps), color: uploadColor)
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 28) {
                small("Latency", subject?.latencyMs)
                small("Jitter", subject?.jitterMs)
            }
        }
    }

    private func figure(isDownload: Bool, _ mbps: Double?, of all: [Double], color: Color) -> some View {
        let (number, unit) = SpeedTestText.speedParts(mbps, isPadded: subject?.isRunning == true)
        var details: [(text: String, number: String)] = []
        if all.count > 1, let best = all.max() {
            details = [
                (L10n.text("Average %@"), SpeedTestText.speed(all.reduce(0, +) / Double(all.count))),
                (L10n.text("Best %@"), SpeedTestText.speed(best))
            ]
        }
        return TrafficFigure(isDownload: isDownload, number: number, unit: unit, color: color, details: details)
            // As high without the lines below the number.
            .frame(height: 84, alignment: .top)
    }

    private func small(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LText(title).font(.system(size: 12, weight: .semibold))
            Text(SpeedTestText.milliseconds(value)).font(.system(size: 15, design: .monospaced))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Where and when the shown test was made.
struct SpeedTestFacts: View {
    static let height: CGFloat = 50
    /// Room for the text field of the note.
    private static let valueHeight: CGFloat = 20

    let subject: SpeedTestSubject
    let width: CGFloat
    @Binding var edit: SpeedTestNoteEdit?

    var body: some View {
        HStack(spacing: 0) {
            fact("Provider", subject.provider.displayName, share: 0.1)
            fact("Server", subject.server ?? (subject.isRunning ? L10n.text("Waiting for a server selection") : "–"), share: 0.32)
            fact("Started", SpeedTestText.full(subject.startedAt), share: 0.17)
            VStack(alignment: .leading, spacing: 0) {
                title("Duration")
                if let finishedAt = subject.finishedAt {
                    value(DurationText.short(finishedAt.timeIntervalSince(subject.startedAt)))
                } else {
                    TimelineView(.periodic(from: subject.startedAt, by: 1)) { context in
                        value(DurationText.short(context.date.timeIntervalSince(subject.startedAt))).monospacedDigit()
                    }
                }
            }
            .frame(width: inner * 0.09, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let result = subject.result {
                VStack(alignment: .leading, spacing: 0) {
                    title("Note")
                    SpeedTestNote(id: result.id, isInTable: false, edit: $edit).frame(height: Self.valueHeight)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: Self.height, alignment: .leading)
        .background(Palette.bar, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var inner: CGFloat { width - 28 }

    private func fact(_ name: String, _ text: String, share: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            title(name)
            value(text).textSelection(.enabled)
        }
        .padding(.trailing, 14)
        .frame(width: inner * share, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func title(_ name: String) -> some View {
        LText(name)
            .font(.system(size: 11))
            .foregroundStyle(Palette.secondary)
            .lineLimit(1)
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(height: Self.valueHeight)
    }
}

/// Keeps the page of the running test in the window.
private struct SpeedTestRuntimeHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        attachWebView(to: container)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        attachWebView(to: nsView)
        webView.frame = nsView.bounds
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        if let window = nsView.window, window.firstResponder === nsView.subviews.first {
            window.makeFirstResponder(nil)
        }
        nsView.subviews.forEach { $0.removeFromSuperview() }
    }

    private func attachWebView(to container: NSView) {
        if webView.superview !== container {
            webView.removeFromSuperview()
            webView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
    }
}
