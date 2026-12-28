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

import Combine
import SwiftUI

/// How many lines the lists of the statistics window get.
///
/// The window follows its content: it shows ten apps, or as many as fit beside
/// the other lists, and fewer on a low screen. Once the user has set the height,
/// the lists fill that instead.
struct StatisticsLayout: Equatable {
    static let minWidth: CGFloat = 860
    static let headerHeight = PreferencesHeader.height
    static let margin = EdgeInsets(top: 16, leading: 20, bottom: 18, trailing: 20)
    static let columnSpacing: CGFloat = 32
    static let blockSpacing: CGFloat = 16
    /// Between the chart and the lists, with the line in it.
    static let chartGap: CGFloat = 25
    static let notesGap: CGFloat = 12
    /// Everything that isn't a list.
    static let chrome = headerHeight + margin.top + StatisticsChart.height + chartGap + margin.bottom

    /// With the line that sums up the rest.
    private static let usualAdapters = 7
    private static let usualApps = 11
    private static let fewestApps = 5
    private static let fewestAdapters = 4

    let adapters: Int
    let apps: Int

    /// `height`: of the window, or the most the screen has room for.
    /// `below`: what stands under the adapters, spacing included.
    init(height: CGFloat, isHeightChosen: Bool, adapterCount: Int, below: CGFloat) {
        let room = height - Self.chrome
        let adaptersFitting = max(Self.fewestAdapters, StatisticsTable.rows(in: room - below))
        adapters = isHeightChosen ? adaptersFitting : min(Self.usualAdapters, adaptersFitting)
        let fitting = StatisticsTable.rows(in: room)
        let beside = StatisticsTable.rows(in: StatisticsTable.height(rows: min(adapterCount, adapters)) + below)
        apps = max(Self.fewestApps, isHeightChosen ? fitting : min(fitting, max(Self.usualApps, beside)))
    }
}

/// What the window and its content tell each other about its height.
@MainActor
final class StatisticsWindowHeight: ObservableObject {
    /// The most the screen has room for.
    @Published var limit: CGFloat = 900
    /// The user has set the height, so it no longer follows the content.
    @Published var isChosen = false
    var fit: (CGFloat) -> Void = { _ in }
}

struct StatisticsView: View {
    @EnvironmentObject private var statisticsManager: StatisticsManager
    // Note: intentionally NOT observing NetworkMonitor — its adapters/totals
    // publish ~1/s and would re-evaluate this whole window every tick for
    // nothing. Preferences is opened via a notification instead.
    @ObservedObject var height: StatisticsWindowHeight
    /// Redraws in the new colours when they are changed in the settings.
    @StateObject private var settings = SettingsChanges()
    @AppStorage("collectStatistics") private var collectStatistics: Bool = false
    @AppStorage("collectAppStatistics") private var collectAppStatistics: Bool = true
    @AppStorage("collectProxyNodeStatistics") private var collectProxyNodeStatistics: Bool = false
    @AppStorage("excludeTunnelAdaptersFromTotals") private var excludeTunnelAdapters: Bool = false

    @State private var range: StatisticsRange
    @State private var customRange: ClosedRange<Date>?
    @State private var partHeights: [Part: CGFloat] = [:]
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private enum Part { case content, nodes, notes, scroller }

    init(height: StatisticsWindowHeight, range: StatisticsRange = .last24Hours) {
        self.height = height
        _range = State(initialValue: range)
    }

    var body: some View {
        VStack(spacing: 0) {
            StatisticsHeader(range: $range, customRange: $customRange)
                .zIndex(1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: StatisticsLayout.minWidth)
        .background(Palette.background)
        .ignoresSafeArea(edges: .top)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .environment(\.locale, AppLanguage.selected.regionalLocale)
        .onAppear(perform: load)
        .onChange(of: range) { _ in load() }
        .onChange(of: customRange) { _ in load() }
        .onChange(of: [collectStatistics, collectAppStatistics, excludeTunnelAdapters]) { _ in
            statisticsManager.refreshCurrentReport()
        }
        .onReceive(refreshTimer) { _ in
            statisticsManager.refreshCurrentReport()
        }
    }

    private func load() {
        if let customRange {
            statisticsManager.loadReport(customStart: customRange.lowerBound, customEnd: customRange.upperBound)
        } else {
            statisticsManager.loadReport(for: range)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if let report = statisticsManager.report, report.hasAdapterData || report.hasAppData {
            GeometryReader { window in
                ScrollView {
                    page(report, window: window.size)
                        .fixedSize(horizontal: false, vertical: true)
                        .measured(as: Part.content)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                        .background(
                            // A scroll bar that is always visible takes room of its own.
                            GeometryReader { inner in
                                Color.clear.preference(
                                    key: PartHeightKey<Part>.self, value: [.scroller: window.size.width - inner.size.width]
                                )
                            }
                        )
                }
            }
            .onPreferenceChange(PartHeightKey<Part>.self) { heights in
                partHeights = heights
                if let content = heights[.content] {
                    height.fit(StatisticsLayout.headerHeight + content.rounded(.up))
                }
            }
        } else if statisticsManager.report == nil {
            ProgressView(L10n.text("Loading statistics…"))
        } else {
            emptyState
        }
    }

    private func page(_ report: StatisticsReport, window: CGSize) -> some View {
        let below = [Part.nodes, .notes].reduce(CGFloat(0)) { sum, part in
            guard let height = partHeights[part], height > 0 else { return sum }
            return sum + height + (part == .notes ? StatisticsLayout.notesGap : StatisticsLayout.blockSpacing)
        }
        let layout = StatisticsLayout(
            height: height.isChosen ? window.height + StatisticsLayout.headerHeight : height.limit,
            isHeightChosen: height.isChosen,
            adapterCount: report.adapters.count,
            below: below
        )
        let margin = StatisticsLayout.margin
        let width = window.width - (partHeights[.scroller] ?? 0) - margin.leading - margin.trailing - StatisticsLayout.columnSpacing
        let leading = (width * 0.48).rounded(), trailing = width - leading
        let dates = StatisticsDates(granularity: report.timelineGranularity)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 0) {
                    StatisticsFigure(isDownload: true, total: report.totalDownloadBytes, points: report.timeline, dates: dates, color: downloadColor)
                    Spacer(minLength: 0)
                    StatisticsFigure(isDownload: false, total: report.totalUploadBytes, points: report.timeline, dates: dates, color: uploadColor)
                }
                .frame(width: 208, alignment: .leading)
                StatisticsChart(
                    title: "\(L10n.text(report.displayTitle)) · \(L10n.text(report.displayBucketTitle))",
                    points: report.timeline, dates: dates, downloadColor: downloadColor, uploadColor: uploadColor
                )
            }
            .frame(height: StatisticsChart.height)
            Palette.line.frame(height: 1).padding(.vertical, (StatisticsLayout.chartGap - 1) / 2)
            HStack(alignment: .top, spacing: StatisticsLayout.columnSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    StatisticsTable(
                        title: "Adapters", list: report.adapters, lines: layout.adapters, width: leading, barShare: 0.24,
                        downloadColor: downloadColor, uploadColor: uploadColor, emptyText: "No adapter history yet."
                    )
                    if collectProxyNodeStatistics {
                        nodes(report, width: leading)
                            .measured(as: Part.nodes)
                            .padding(.top, StatisticsLayout.blockSpacing)
                    }
                    Spacer(minLength: StatisticsLayout.notesGap)
                    notes(report)
                        .measured(as: Part.notes)
                }
                .frame(width: leading, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .top)
                apps(report, lines: layout.apps, width: trailing)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(margin)
    }

    // MARK: - Lists

    @ViewBuilder
    private func apps(_ report: StatisticsReport, lines: Int, width: CGFloat) -> some View {
        if collectAppStatistics || !report.apps.isEmpty || statisticsManager.isShowingSampleData {
            StatisticsTable(
                title: "Apps", list: report.apps, lines: lines, width: width, barShare: 0.36,
                downloadColor: downloadColor, uploadColor: uploadColor, emptyText: "No app history yet."
            )
        } else {
            VStack(alignment: .leading, spacing: 5) {
                LText("Apps")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(height: StatisticsTable.headingHeight)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        LText("App statistics are disabled")
                            .font(.system(size: 12.5, weight: .medium))
                        LText("Turn them on in Preferences if you want top download and upload apps in this view.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    openPreferences("Preferences")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Palette.bar, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .frame(width: width, alignment: .leading)
        }
    }

    /// Per-proxy-node usage from the Clash API (issue #61). Never cut short: it
    /// exists so that a metered subscription can be reconciled.
    private func nodes(_ report: StatisticsReport, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            StatisticsTable(
                title: "Proxy nodes", list: report.nodes, lines: .max, width: width, barShare: 0.24,
                downloadColor: downloadColor, uploadColor: uploadColor, emptyText: "No node traffic recorded yet.",
                name: { nodeDisplayName($0.name) },
                note: {
                    $0.name == ClashNodeAccumulator.unattributedKey
                        ? L10n.text("Unattributed covers traffic the controller counted but could not pin to a node — mostly connections that opened and closed between two reads, plus DNS.")
                        : nil
                }
            )
            if let error = statisticsManager.proxyNodeError {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text(error).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.amber)
                .padding(.top, 5)
            }
        }
    }

    /// The accumulator's bucket keys are storage keys, not display strings.
    private func nodeDisplayName(_ name: String) -> String {
        switch name {
        case ClashNodeAccumulator.unattributedKey: return L10n.text("Unattributed")
        case ClashAPIMonitor.unknownNodeKey: return L10n.text("Unknown node")
        default: return name
        }
    }

    /// Since when and how recently the numbers were collected.
    private func notes(_ report: StatisticsReport) -> some View {
        var lines: [String] = []
        if statisticsManager.isShowingSampleData {
            lines.append(L10n.text("Previewing generated sample statistics for the last year. Live collection continues with your current preferences."))
        } else if !collectStatistics {
            lines.append(L10n.text("Statistics collection is disabled in Preferences."))
        } else if !collectAppStatistics, !report.apps.isEmpty {
            lines.append(L10n.text("Adapter statistics are being collected. App statistics are currently disabled."))
        }
        let locale = AppLanguage.selected.regionalLocale
        func time(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
        }
        if let start = report.coverageStart {
            lines.append(L10n.format("Collecting since %@", start.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))))
        }
        if let date = report.lastAdapterSampleAt {
            lines.append(L10n.format("Last adapter update %@", time(date)))
        }
        if collectAppStatistics, let date = report.lastAppSampleAt {
            lines.append(L10n.format("Last app update %1$@, sampled every %2$@", time(date), StatisticsManager.appSamplingIntervalDescription))
        }
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(lines, id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.system(size: 11))
        .foregroundStyle(Palette.secondary)
    }

    // MARK: - Nothing to show

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: collectStatistics ? "chart.bar.xaxis" : "bolt.slash")
                .font(.system(size: 32))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            LText(collectStatistics ? "Not enough statistics yet" : "Statistics collection is off")
                .font(.system(size: 17, weight: .semibold))
            LText(
                collectStatistics
                    ? "Keep NetFluss running for a while and this view will fill in with adapter and app history."
                    : "Enable statistics in Preferences to start collecting preset and custom date range network history."
            )
            .font(.system(size: 13))
            .foregroundStyle(Palette.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            if !collectStatistics {
                openPreferences("Open Preferences")
            }
        }
        .padding(32)
        .onAppear { height.fit(440) }
    }

    private func openPreferences(_ title: String) -> some View {
        Button {
            NotificationCenter.default.post(name: .showPreferences, object: nil)
        } label: {
            LText(title)
        }
        .buttonStyle(SettingsButtonStyle())
    }

    // MARK: - Colours

    private var downloadColor: Color {
        legible(downloadAccentColor(for: .current), fallback: AppTheme.current.downloadColor)
    }

    private var uploadColor: Color {
        legible(uploadAccentColor(for: .current), fallback: AppTheme.current.uploadColor)
    }

    /// White and black are choices for the menu bar and would vanish in here.
    private func legible(_ color: Color, fallback: Color) -> Color {
        guard let rgb = NSColor(color).usingColorSpace(.deviceRGB) else { return fallback }
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return luminance > 0.92 || luminance < 0.10 ? fallback : color
    }
}

// MARK: - Header

/// Sits in the title bar, to the right of the window buttons.
private struct StatisticsHeader: View {
    @Binding var range: StatisticsRange
    @Binding var customRange: ClosedRange<Date>?
    @EnvironmentObject private var statisticsManager: StatisticsManager
    @State private var isChoosingDates = false

    var body: some View {
        HStack(spacing: 10) {
            LText("Statistics")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if statisticsManager.sampleDataControlsEnabled {
                Button {
                    if statisticsManager.isShowingSampleData {
                        statisticsManager.disableSampleData()
                    } else {
                        statisticsManager.enableSampleData()
                    }
                } label: {
                    LText(statisticsManager.isShowingSampleData ? "Live Data" : "Load Sample Data")
                }
                .buttonStyle(SettingsButtonStyle())
            }
            SettingsSegments(
                name: "Range",
                selection: Binding<StatisticsRange?>(
                    get: { customRange == nil ? range : nil },
                    set: { chosen in
                        customRange = nil
                        if let chosen { range = chosen }
                    }
                ),
                options: StatisticsRange.allCases.map { ($0, $0.rawValue) }
            )
            customRangeButton
            SmallIconButton(symbol: "arrow.clockwise", name: "Refresh") { statisticsManager.refreshCurrentReport() }
        }
        .padding(.leading, PreferencesHeader.windowButtonsWidth)
        .padding(.trailing, 14)
        .frame(height: StatisticsLayout.headerHeight)
        .background(Palette.card)
        .overlay(alignment: .bottom) { Palette.line.frame(height: 1) }
    }

    private var customRangeButton: some View {
        HStack(spacing: 4) {
            Button { isChoosingDates = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "calendar")
                        .foregroundStyle(customRange == nil ? Palette.secondary : Palette.accent)
                        .accessibilityHidden(true)
                    if let customRange {
                        Text(summary(customRange)).monospacedDigit()
                    } else {
                        LText("Custom date range")
                    }
                }
            }
            .buttonStyle(SettingsButtonStyle())
            .popover(isPresented: $isChoosingDates, arrowEdge: .bottom) {
                CustomRangePicker(range: customRange) { chosen in
                    if let chosen { customRange = chosen }
                    isChoosingDates = false
                }
            }
            if customRange != nil {
                SmallIconButton(symbol: "xmark.circle.fill", name: "Clear custom date range") { customRange = nil }
            }
        }
    }

    private func summary(_ range: ClosedRange<Date>) -> String {
        let style = Date.FormatStyle(date: .numeric, time: .omitted, locale: AppLanguage.selected.regionalLocale)
        return "\(range.lowerBound.formatted(style)) – \(range.upperBound.formatted(style))"
    }
}

private struct CustomRangePicker: View {
    /// nil = cancelled.
    let choose: (ClosedRange<Date>?) -> Void
    @State private var start: Date
    @State private var end: Date

    init(range: ClosedRange<Date>?, choose: @escaping (ClosedRange<Date>?) -> Void) {
        self.choose = choose
        let now = Date()
        _start = State(initialValue: range?.lowerBound ?? Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now)
        _end = State(initialValue: min(range?.upperBound ?? now, now))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LText("Custom Date Range")
                .font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    LText("From")
                    DatePicker("", selection: $start, in: ...end, displayedComponents: [.date])
                        .accessibilityLabel(L10n.text("From"))
                }
                GridRow {
                    LText("To")
                    DatePicker("", selection: $end, in: start...Date(), displayedComponents: [.date])
                        .accessibilityLabel(L10n.text("To"))
                }
            }
            .labelsHidden()
            .datePickerStyle(.field)
            HStack {
                Spacer()
                Button { choose(nil) } label: { LText("Cancel") }
                    .keyboardShortcut(.cancelAction)
                Button { choose(wholeDays) } label: { LText("Apply") }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13))
        .padding(18)
        .frame(width: 270)
    }

    private var wholeDays: ClosedRange<Date> {
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: min(start, end))
        let last = calendar.startOfDay(for: max(start, end))
        let next = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        return first...max(first, min(Date(), next.addingTimeInterval(-1)))
    }
}

// MARK: - Figures

/// What went one way in the range: the sum, the busiest bucket and the average.
private struct StatisticsFigure: View {
    let isDownload: Bool
    let total: UInt64
    let points: [StatisticsTimelinePoint]
    let dates: StatisticsDates
    let color: Color

    var body: some View {
        let recorded = points.filter(\.isRecorded)
        let peak = recorded.max { bytes($0) < bytes($1) }
        let average = recorded.isEmpty ? 0 : recorded.reduce(0) { $0 + bytes($1) } / UInt64(recorded.count)
        let (number, unit) = Self.parts(ByteText.short(total))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: isDownload ? "arrow.down" : "arrow.up")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(color)
                LText(isDownload ? "Download" : "Upload")
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(height: 16)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number)
                    .font(.system(size: 27, weight: .medium, design: .monospaced))
                    .tracking(-0.5)
                Text(unit)
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.secondary)
            }
            .frame(height: 34)
            Group {
                if let peak, bytes(peak) > 0 {
                    detail(L10n.text("Peak") + " %@ " + dates.moment(peak.date), bytes(peak))
                }
                detail(L10n.text(averageText), average)
            }
            .frame(height: 17)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }

    private func bytes(_ point: StatisticsTimelinePoint) -> UInt64 {
        isDownload ? point.downloadBytes : point.uploadBytes
    }

    /// `text` has the place for the number in it, which differs between languages.
    private func detail(_ text: String, _ bytes: UInt64) -> some View {
        let parts = text.components(separatedBy: "%@")
        return (
            Text(parts[0])
                + Text(ByteText.short(bytes)).font(.system(size: 11.5, design: .monospaced)).foregroundColor(Palette.ink)
                + Text(parts.dropFirst().joined())
        )
        .font(.system(size: 11.5))
        .foregroundColor(Palette.secondary)
    }

    private var averageText: String {
        switch dates.granularity {
        case .minute: return "Average %@ per minute"
        case .hour: return "Average %@ per hour"
        case .day: return "Average %@ per day"
        case .month: return "Average %@ per month"
        }
    }

    private static func parts(_ text: String) -> (number: String, unit: String) {
        guard let space = text.lastIndex(where: \.isWhitespace) else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }
}

// MARK: - Measuring

private struct PartHeightKey<Part: Hashable>: PreferenceKey {
    static var defaultValue: [Part: CGFloat] { [:] }

    static func reduce(value: inout [Part: CGFloat], nextValue: () -> [Part: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func measured<Part: Hashable>(as part: Part) -> some View {
        background(
            GeometryReader { geometry in
                Color.clear.preference(key: PartHeightKey<Part>.self, value: [part: geometry.size.height])
            }
        )
    }
}
