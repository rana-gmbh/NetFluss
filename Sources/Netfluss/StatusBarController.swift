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

extension Notification.Name {
    static let closePopover = Notification.Name("com.local.netfluss.closePopover")
    static let showPreferences = Notification.Name("com.local.netfluss.showPreferences")
}

private enum MenuBarDisplayStyle: String {
    case stack = "rates"
    case unified = "unified"
    case dashboard = "dashboard"
    case dashboardBasic = "dashboardBasic"
}

/// Where the rates sit inside their space (issue #65).
///
/// `center` is the original behaviour: each line is centred on its *live*
/// width, so the arrows drift as the digits and units change. `left` and
/// `right` lay everything out against a block sized from the reference text
/// instead, so the arrows never move; they differ only in where each number
/// sits within its own fixed-width slot.
private enum MenuBarRateAlignment: String {
    case center
    case left
    case right

    static var current: MenuBarRateAlignment {
        MenuBarRateAlignment(rawValue: UserDefaults.standard.string(forKey: "menuBarRateAlignment") ?? "") ?? .center
    }
}

private struct MenuBarMetrics {
    let rxRateBps: Double
    let txRateBps: Double
    let totalRateBps: Double
    let maxTotalRateBps: Double?
    let historySourceKey: String
}

private struct CompactMetricTexts {
    let down: String
    let up: String
    let total: String
    let reference: String
    let totalReference: String
}

private struct MenuBarDisplayModel {
    let style: MenuBarDisplayStyle
    let font: NSFont
    let smallFont: NSFont
    let emphasisFont: NSFont
    let textColor: NSColor
    let secondaryTextColor: NSColor
    let upColor: NSColor
    let downColor: NSColor
    let upTextColor: NSColor
    let downTextColor: NSColor
    let fillColor: NSColor
    let strokeColor: NSColor
    let ringColor: NSColor
    let fullUpText: String
    let fullDownText: String
    let referenceFullText: String
    let compactUpText: String
    let compactDownText: String
    let referenceCompactText: String
    let totalText: String
    let referenceTotalText: String
    let ringProgress: CGFloat
    let accessories: MenuBarAccessories
    let alignment: MenuBarRateAlignment
}

/// Optional status marks drawn to the right of the rates: a VPN indicator
/// (dot or shield) and the flag of the public IP's country (issue #60).
/// Both are sized from `menuBarVPNIndicatorSize`, not from the rate font, so
/// they can be read at a glance in a 22 pt menu bar.
private struct MenuBarAccessories {
    enum VPNMark {
        case dot(active: Bool, color: NSColor, diameter: CGFloat)
        case symbol(NSImage)
    }

    /// Wi-Fi / cable glyph, coloured by link health. Drawn leftmost so the row
    /// reads "which connection, is it tunnelled, where does it come out".
    let link: NSImage?
    let vpn: VPNMark?
    let flag: String?
    let flagFont: NSFont
    /// Active DNS resolver's name, drawn last so the symbols stay grouped.
    let resolver: String?
    let resolverFont: NSFont
    let resolverColor: NSColor

    static let none = MenuBarAccessories(
        link: nil,
        vpn: nil,
        flag: nil,
        flagFont: .systemFont(ofSize: 10),
        resolver: nil,
        resolverFont: .systemFont(ofSize: 10),
        resolverColor: .secondaryLabelColor
    )

    var isEmpty: Bool { link == nil && vpn == nil && flag == nil && resolver == nil }
}

private final class MenuBarRatesView: NSView {
    static let horizontalPadding: CGFloat = 5
    private static let stackHorizontalPadding: CGFloat = 2
    private static let stackSpacing: CGFloat = 1
    private static let capsulePadding: CGFloat = 7
    private static let accessoryGap: CGFloat = 5
    private static let accessorySpacing: CGFloat = 3

    private struct TextRun {
        let text: String
        let font: NSFont
        let color: NSColor

        var attributes: [NSAttributedString.Key: Any] {
            [.font: font, .foregroundColor: color]
        }

        var size: NSSize {
            (text as NSString).size(withAttributes: attributes)
        }
    }

    private var model: MenuBarDisplayModel?

    override var isFlipped: Bool { true }
    override var allowsVibrancy: Bool { false }
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func update(model: MenuBarDisplayModel) {
        self.model = model
        needsDisplay = true
    }

    static func preferredWidth(for model: MenuBarDisplayModel) -> CGFloat {
        ceil(ratesWidth(for: model) + trailingReserve(for: model))
    }

    private static func ratesWidth(for model: MenuBarDisplayModel) -> CGFloat {
        switch model.style {
        case .stack:
            let downRuns = stackRuns(
                text: model.referenceFullText,
                font: model.font,
                textColor: model.downTextColor,
                arrow: "↓",
                arrowColor: model.downColor
            )
            let upRuns = stackRuns(
                text: model.referenceFullText,
                font: model.font,
                textColor: model.upTextColor,
                arrow: "↑",
                arrowColor: model.upColor
            )
            return ceil(max(width(of: downRuns), width(of: upRuns)) + (stackHorizontalPadding * 2))
        case .unified:
            let runs = unifiedRuns(
                downText: model.referenceFullText,
                upText: model.referenceFullText,
                font: model.font,
                downTextColor: model.downTextColor,
                upTextColor: model.upTextColor,
                secondaryTextColor: model.secondaryTextColor,
                downColor: model.downColor,
                upColor: model.upColor
            )
            return ceil(width(of: runs) + (capsulePadding * 2) + (horizontalPadding * 2))
        case .dashboard, .dashboardBasic:
            let runs = dashboardRuns(
                totalText: model.referenceTotalText,
                downText: model.referenceCompactText,
                upText: model.referenceCompactText,
                totalFont: model.emphasisFont,
                detailFont: model.smallFont,
                textColor: model.textColor,
                downTextColor: model.downTextColor,
                upTextColor: model.upTextColor,
                secondaryTextColor: model.secondaryTextColor,
                downColor: model.downColor,
                upColor: model.upColor,
                includeTotal: model.style == .dashboard
            )
            if model.style == .dashboard {
                let ringSize = dashboardRingSize(for: model)
                return ceil((horizontalPadding * 3) + ringSize + width(of: runs))
            } else {
                return ceil((horizontalPadding * 2) + (capsulePadding * 2) + width(of: runs))
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let model else { return }

        switch model.style {
        case .stack:
            drawStack(model)
        case .unified:
            drawUnified(model)
        case .dashboard, .dashboardBasic:
            drawDashboard(model)
        }
        drawAccessories(model)
    }

    // MARK: Accessories (VPN indicator + country flag)

    /// Width of the accessory items themselves, including the spacing between them.
    private static func accessoryItemsWidth(_ accessories: MenuBarAccessories) -> CGFloat {
        var widths: [CGFloat] = []
        if let link = accessories.link { widths.append(link.size.width) }
        if let vpn = accessories.vpn { widths.append(size(of: vpn).width) }
        if let flag = accessories.flag { widths.append(flagSize(flag, font: accessories.flagFont).width) }
        if let resolver = accessories.resolver {
            widths.append(textSize(resolver, font: accessories.resolverFont).width)
        }
        guard !widths.isEmpty else { return 0 }
        return widths.reduce(0, +) + accessorySpacing * CGFloat(widths.count - 1)
    }

    /// Extra width the accessories add to the right of the rates. The rates are
    /// laid out in the remaining area so they keep their usual padding.
    private static func trailingReserve(for model: MenuBarDisplayModel) -> CGFloat {
        guard !model.accessories.isEmpty else { return 0 }
        let reserve = accessoryItemsWidth(model.accessories) + accessoryGap
        // The ring dashboard's content fills its capsule edge to edge, so give
        // the accessories their own trailing capsule padding.
        return model.style == .dashboard ? reserve + capsulePadding : reserve
    }

    /// Right edge the accessories align to, matching each style's padding.
    private func accessoryTrailingEdge(for model: MenuBarDisplayModel) -> CGFloat {
        switch model.style {
        case .stack:
            return bounds.width - Self.stackHorizontalPadding
        case .unified, .dashboard, .dashboardBasic:
            return bounds.width - Self.horizontalPadding - Self.capsulePadding
        }
    }

    private static func size(of mark: MenuBarAccessories.VPNMark) -> NSSize {
        switch mark {
        case .dot(_, _, let diameter):
            return NSSize(width: diameter, height: diameter)
        case .symbol(let image):
            return image.size
        }
    }

    private static func flagSize(_ flag: String, font: NSFont) -> NSSize {
        (flag as NSString).size(withAttributes: [.font: font])
    }

    private static func textSize(_ text: String, font: NSFont) -> NSSize {
        (text as NSString).size(withAttributes: [.font: font])
    }

    private func drawAccessories(_ model: MenuBarDisplayModel) {
        let accessories = model.accessories
        guard !accessories.isEmpty else { return }

        var x = accessoryTrailingEdge(for: model) - Self.accessoryItemsWidth(accessories)
        let midY = bounds.midY

        if let link = accessories.link {
            let rect = NSRect(
                x: x,
                y: floor(midY - link.size.height / 2),
                width: link.size.width,
                height: link.size.height
            )
            link.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            x += link.size.width + Self.accessorySpacing
        }

        if let vpn = accessories.vpn {
            let size = Self.size(of: vpn)
            let rect = NSRect(x: x, y: floor(midY - size.height / 2), width: size.width, height: size.height)
            switch vpn {
            case .dot(let active, let color, _):
                if active {
                    color.setFill()
                    NSBezierPath(ovalIn: rect).fill()
                } else {
                    let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.75, dy: 0.75))
                    ring.lineWidth = 1.5
                    color.setStroke()
                    ring.stroke()
                }
            case .symbol(let image):
                image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            x += size.width + Self.accessorySpacing
        }

        if let flag = accessories.flag {
            let size = Self.flagSize(flag, font: accessories.flagFont)
            (flag as NSString).draw(
                at: NSPoint(x: x, y: floor(midY - size.height / 2)),
                withAttributes: [.font: accessories.flagFont]
            )
            x += size.width + Self.accessorySpacing
        }

        if let resolver = accessories.resolver {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: accessories.resolverFont,
                .foregroundColor: accessories.resolverColor
            ]
            let size = Self.textSize(resolver, font: accessories.resolverFont)
            (resolver as NSString).draw(
                at: NSPoint(x: x, y: floor(midY - size.height / 2)),
                withAttributes: attributes
            )
        }
    }

    /// Horizontal extent the rates are drawn in, leaving room for the accessories.
    private var ratesWidthInBounds: CGFloat {
        guard let model else { return bounds.width }
        return bounds.width - Self.trailingReserve(for: model)
    }

    // MARK: Fixed-block layout (issue #65)

    /// A piece of a rate line: either drawn at its natural width, or placed in a
    /// slot as wide as the reference text, so nothing after it moves when the
    /// value changes length. Summed, the segments always come to the same width.
    private enum Segment {
        case fixed(TextRun)
        case slot(TextRun, width: CGFloat)

        var advance: CGFloat {
            switch self {
            case .fixed(let run): return ceil(run.size.width)
            case .slot(_, let width): return width
            }
        }

        var fits: Bool {
            guard case .slot(let run, let width) = self else { return true }
            return ceil(run.size.width) <= width
        }
    }

    private static func blockWidth(_ segments: [Segment]) -> CGFloat {
        segments.reduce(0) { $0 + $1.advance }
    }

    /// The reference text is the widest form the formatter produces, but a
    /// proportional font can still surprise. When a live value would overflow
    /// its slot the caller falls back to centring, rather than letting a number
    /// run into its arrow.
    private static func fits(_ segments: [Segment]) -> Bool {
        segments.allSatisfy(\.fits)
    }

    private static func referenceWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil(TextRun(text: text, font: font, color: .clear).size.width)
    }

    private func draw(segments: [Segment], at origin: NSPoint, alignment: MenuBarRateAlignment) {
        var x = origin.x
        for segment in segments {
            switch segment {
            case .fixed(let run):
                (run.text as NSString).draw(at: NSPoint(x: x, y: origin.y), withAttributes: run.attributes)
            case .slot(let run, let width):
                let offset = alignment == .right ? max(0, width - ceil(run.size.width)) : 0
                (run.text as NSString).draw(at: NSPoint(x: x + offset, y: origin.y), withAttributes: run.attributes)
            }
            x += segment.advance
        }
    }

    private static func stackSegments(
        text: String,
        reference: String,
        font: NSFont,
        textColor: NSColor,
        arrow: String,
        arrowColor: NSColor
    ) -> [Segment] {
        [
            .fixed(TextRun(text: arrow, font: font, color: arrowColor)),
            .fixed(TextRun(text: " ", font: font, color: textColor)),
            .slot(TextRun(text: text, font: font, color: textColor), width: referenceWidth(reference, font: font))
        ]
    }

    private func drawStack(_ model: MenuBarDisplayModel) {
        let lineHeight = Self.stackLineHeight(for: model.font)
        let upRuns = Self.stackRuns(
            text: model.fullUpText,
            font: model.font,
            textColor: model.upTextColor,
            arrow: "↑",
            arrowColor: model.upColor
        )
        let downRuns = Self.stackRuns(
            text: model.fullDownText,
            font: model.font,
            textColor: model.downTextColor,
            arrow: "↓",
            arrowColor: model.downColor
        )

        let spacing: CGFloat = ((lineHeight * 2) + Self.stackSpacing) <= bounds.height
            ? Self.stackSpacing
            : 0
        let totalHeight = (lineHeight * 2) + spacing
        let originY = floor((bounds.height - totalHeight) / 2)

        if model.alignment != .center {
            let up = Self.stackSegments(
                text: model.fullUpText,
                reference: model.referenceFullText,
                font: model.font,
                textColor: model.upTextColor,
                arrow: "↑",
                arrowColor: model.upColor
            )
            let down = Self.stackSegments(
                text: model.fullDownText,
                reference: model.referenceFullText,
                font: model.font,
                textColor: model.downTextColor,
                arrow: "↓",
                arrowColor: model.downColor
            )
            if Self.fits(up), Self.fits(down) {
                // One origin for both lines, so ↑ and ↓ stack in a column, and a
                // block width taken from the reference text, so it never moves.
                let block = max(Self.blockWidth(up), Self.blockWidth(down))
                let x = floor((ratesWidthInBounds - block) / 2)
                draw(segments: up, at: NSPoint(x: x, y: originY), alignment: model.alignment)
                draw(segments: down, at: NSPoint(x: x, y: originY + lineHeight + spacing), alignment: model.alignment)
                return
            }
        }

        let upWidth = Self.width(of: upRuns)
        let downWidth = Self.width(of: downRuns)
        let upX = floor((ratesWidthInBounds - upWidth) / 2)
        let downX = floor((ratesWidthInBounds - downWidth) / 2)

        draw(runs: upRuns, at: NSPoint(x: upX, y: originY))
        draw(runs: downRuns, at: NSPoint(x: downX, y: originY + lineHeight + spacing))
    }

    private func drawUnified(_ model: MenuBarDisplayModel) {
        let runs = Self.unifiedRuns(
            downText: model.fullDownText,
            upText: model.fullUpText,
            font: model.font,
            downTextColor: model.downTextColor,
            upTextColor: model.upTextColor,
            secondaryTextColor: model.secondaryTextColor,
            downColor: model.downColor,
            upColor: model.upColor
        )
        let lineHeight = Self.lineHeight(for: model.font)
        let capsuleHeight = max(lineHeight + 6, 18)
        let capsuleRect = NSRect(
            x: Self.horizontalPadding,
            y: floor((bounds.height - capsuleHeight) / 2),
            width: bounds.width - (Self.horizontalPadding * 2),
            height: capsuleHeight
        )

        let path = NSBezierPath(roundedRect: capsuleRect, xRadius: capsuleHeight / 2, yRadius: capsuleHeight / 2)
        model.fillColor.setFill()
        path.fill()
        model.strokeColor.setStroke()
        path.lineWidth = 1
        path.stroke()

        let textY = floor((bounds.height - lineHeight) / 2)
        let contentWidth = Self.width(of: runs)
        let contentMidX = (capsuleRect.minX + ratesWidthInBounds - Self.horizontalPadding) / 2

        if model.alignment != .center {
            let slot = Self.referenceWidth(model.referenceFullText, font: model.font)
            let segments: [Segment] = [
                .slot(TextRun(text: model.fullDownText, font: model.font, color: model.downTextColor), width: slot),
                .fixed(TextRun(text: " ", font: model.font, color: model.downTextColor)),
                .fixed(TextRun(text: "↓", font: model.font, color: model.downColor)),
                .fixed(TextRun(text: " • ", font: model.font, color: model.secondaryTextColor)),
                .slot(TextRun(text: model.fullUpText, font: model.font, color: model.upTextColor), width: slot),
                .fixed(TextRun(text: " ", font: model.font, color: model.upTextColor)),
                .fixed(TextRun(text: "↑", font: model.font, color: model.upColor))
            ]
            if Self.fits(segments) {
                let block = Self.blockWidth(segments)
                let x = max(capsuleRect.minX + Self.capsulePadding, floor(contentMidX - (block / 2)))
                draw(segments: segments, at: NSPoint(x: x, y: textY), alignment: model.alignment)
                return
            }
        }

        let textX = max(capsuleRect.minX + Self.capsulePadding, floor(contentMidX - (contentWidth / 2)))
        draw(runs: runs, at: NSPoint(x: textX, y: textY))
    }

    private func drawDashboard(_ model: MenuBarDisplayModel) {
        let runs = Self.dashboardRuns(
            totalText: model.totalText,
            downText: model.compactDownText,
            upText: model.compactUpText,
            totalFont: model.emphasisFont,
            detailFont: model.smallFont,
            textColor: model.textColor,
            downTextColor: model.downTextColor,
            upTextColor: model.upTextColor,
            secondaryTextColor: model.secondaryTextColor,
            downColor: model.downColor,
            upColor: model.upColor,
            includeTotal: model.style == .dashboard
        )
        let capsuleRect = NSRect(
            x: Self.horizontalPadding,
            y: floor((bounds.height - 20) / 2),
            width: bounds.width - (Self.horizontalPadding * 2),
            height: 20
        )

        let path = NSBezierPath(roundedRect: capsuleRect, xRadius: 10, yRadius: 10)
        model.fillColor.setFill()
        path.fill()
        model.strokeColor.setStroke()
        path.lineWidth = 1
        path.stroke()

        let lineHeight = Self.lineHeight(for: model.smallFont)
        let textY = floor((bounds.height - lineHeight) / 2)
        let runsWidth = Self.width(of: runs)
        let contentMidX = (capsuleRect.minX + ratesWidthInBounds - Self.horizontalPadding) / 2

        if model.alignment != .center {
            let compactSlot = Self.referenceWidth(model.referenceCompactText, font: model.smallFont)
            var segments: [Segment] = []
            if model.style == .dashboard {
                // "Σ " stays put; only the total itself sits in a slot.
                segments += [
                    .fixed(TextRun(text: "Σ ", font: model.emphasisFont, color: model.textColor)),
                    .slot(
                        TextRun(text: model.totalText, font: model.emphasisFont, color: model.textColor),
                        width: Self.referenceWidth(model.referenceTotalText, font: model.emphasisFont)
                    ),
                    .fixed(TextRun(text: "  |  ", font: model.smallFont, color: model.secondaryTextColor))
                ]
            }
            segments += [
                .fixed(TextRun(text: "↓", font: model.smallFont, color: model.downColor)),
                .fixed(TextRun(text: " ", font: model.smallFont, color: model.downTextColor)),
                .slot(TextRun(text: model.compactDownText, font: model.smallFont, color: model.downTextColor), width: compactSlot),
                .fixed(TextRun(text: "  |  ", font: model.smallFont, color: model.secondaryTextColor)),
                .fixed(TextRun(text: "↑", font: model.smallFont, color: model.upColor)),
                .fixed(TextRun(text: " ", font: model.smallFont, color: model.upTextColor)),
                .slot(TextRun(text: model.compactUpText, font: model.smallFont, color: model.upTextColor), width: compactSlot)
            ]
            if Self.fits(segments) {
                let block = Self.blockWidth(segments)
                if model.style == .dashboard {
                    let ringSize = Self.dashboardRingSize(for: model)
                    let ringRect = NSRect(
                        x: floor(contentMidX - ((ringSize + 6 + block) / 2)),
                        y: floor((bounds.height - ringSize) / 2),
                        width: ringSize,
                        height: ringSize
                    )
                    drawRing(in: ringRect, progress: model.ringProgress, color: model.ringColor, secondaryColor: model.secondaryTextColor)
                    draw(segments: segments, at: NSPoint(x: ringRect.maxX + 6, y: textY), alignment: model.alignment)
                } else {
                    draw(segments: segments, at: NSPoint(x: floor(contentMidX - (block / 2)), y: textY), alignment: model.alignment)
                }
                return
            }
        }

        if model.style == .dashboard {
            let ringSize = Self.dashboardRingSize(for: model)
            let ringRect = NSRect(
                x: floor(contentMidX - ((ringSize + 6 + runsWidth) / 2)),
                y: floor((bounds.height - ringSize) / 2),
                width: ringSize,
                height: ringSize
            )
            drawRing(in: ringRect, progress: model.ringProgress, color: model.ringColor, secondaryColor: model.secondaryTextColor)
            draw(runs: runs, at: NSPoint(x: ringRect.maxX + 6, y: textY))
        } else {
            let textX = floor(contentMidX - (runsWidth / 2))
            draw(runs: runs, at: NSPoint(x: textX, y: textY))
        }
    }

    @discardableResult
    private func draw(runs: [TextRun], at point: NSPoint) -> CGFloat {
        var x = point.x
        for run in runs {
            (run.text as NSString).draw(at: NSPoint(x: x, y: point.y), withAttributes: run.attributes)
            x += ceil(run.size.width)
        }
        return x - point.x
    }

    private func drawRing(in rect: NSRect, progress: CGFloat, color: NSColor, secondaryColor: NSColor) {
        let background = NSBezierPath(ovalIn: rect)
        secondaryColor.withAlphaComponent(0.25).setStroke()
        background.lineWidth = 2
        background.stroke()

        guard progress > 0 else { return }

        let startAngle: CGFloat = 90
        let endAngle = startAngle - (360 * min(max(progress, 0.08), 1))
        let arc = NSBezierPath()
        arc.appendArc(
            withCenter: NSPoint(x: rect.midX, y: rect.midY),
            radius: (rect.width / 2) - 1,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: true
        )
        arc.lineWidth = 2.5
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }


    private static func stackRuns(
        text: String,
        font: NSFont,
        textColor: NSColor,
        arrow: String,
        arrowColor: NSColor
    ) -> [TextRun] {
        [
            TextRun(text: arrow, font: font, color: arrowColor),
            TextRun(text: " ", font: font, color: textColor),
            TextRun(text: text, font: font, color: textColor)
        ]
    }

    private static func unifiedRuns(
        downText: String,
        upText: String,
        font: NSFont,
        downTextColor: NSColor,
        upTextColor: NSColor,
        secondaryTextColor: NSColor,
        downColor: NSColor,
        upColor: NSColor
    ) -> [TextRun] {
        [
            TextRun(text: downText, font: font, color: downTextColor),
            TextRun(text: " ", font: font, color: downTextColor),
            TextRun(text: "↓", font: font, color: downColor),
            TextRun(text: " • ", font: font, color: secondaryTextColor),
            TextRun(text: upText, font: font, color: upTextColor),
            TextRun(text: " ", font: font, color: upTextColor),
            TextRun(text: "↑", font: font, color: upColor)
        ]
    }

    private static func dashboardRuns(
        totalText: String,
        downText: String,
        upText: String,
        totalFont: NSFont,
        detailFont: NSFont,
        textColor: NSColor,
        downTextColor: NSColor,
        upTextColor: NSColor,
        secondaryTextColor: NSColor,
        downColor: NSColor,
        upColor: NSColor,
        includeTotal: Bool
    ) -> [TextRun] {
        var runs: [TextRun] = []
        if includeTotal {
            runs.append(TextRun(text: "Σ \(totalText)", font: totalFont, color: textColor))
            runs.append(TextRun(text: "  |  ", font: detailFont, color: secondaryTextColor))
        }
        runs.append(contentsOf: [
            TextRun(text: "↓", font: detailFont, color: downColor),
            TextRun(text: " \(downText)", font: detailFont, color: downTextColor),
            TextRun(text: "  |  ", font: detailFont, color: secondaryTextColor),
            TextRun(text: "↑", font: detailFont, color: upColor),
            TextRun(text: " \(upText)", font: detailFont, color: upTextColor)
        ])
        return runs
    }

    private static func width(of runs: [TextRun]) -> CGFloat {
        runs.reduce(0) { $0 + ceil($1.size.width) }
    }

    private static func lineHeight(for font: NSFont) -> CGFloat {
        ceil(font.boundingRectForFont.height)
    }

    private static func stackLineHeight(for font: NSFont) -> CGFloat {
        ceil(font.ascender + abs(font.descender))
    }

    private static func dashboardRingSize(for model: MenuBarDisplayModel) -> CGFloat {
        max(12, lineHeight(for: model.smallFont) + 1)
    }
}

/// What the menu bar label shows: from the monitor, or made up for the preview
/// in the settings window.
private struct MenuBarLabelInput {
    let metrics: MenuBarMetrics
    let ringProgress: CGFloat
    let vpnActive: Bool
    let linkStatus: LinkStatus
    let countryCode: String
    let dnsPresetID: String?
    let isDarkAppearance: Bool
}

private struct MenuBarRenderState: Equatable {
    let mode: String
    let upText: String
    let downText: String
    let referenceFullText: String
    let compactUpText: String
    let compactDownText: String
    let referenceCompactText: String
    let totalText: String
    let referenceTotalText: String
    let fontSize: Double
    let fontDesign: String
    let colorKey: String
    let upTextColorKey: String
    let downTextColorKey: String
    let ringProgressBucket: Int
    var accessoryKey: String = ""
    var alignment: String = MenuBarRateAlignment.center.rawValue
}

/// Turns the menu bar settings plus an input into something to draw.
@MainActor
private final class MenuBarLabelBuilder {
    private struct FontState: Hashable {
        let fontSize: Double
        let fontDesign: String
        let weight: Double
    }

    private var cachedFonts: [FontState: NSFont] = [:]
    /// Built symbol images, so a tick that changes nothing doesn't rebuild them
    /// just to find that out. Cleared whenever a setting changes.
    private var accessoryImages: [String: NSImage] = [:]
    /// The resolver label, which otherwise decodes every preset on every tick.
    private var resolverLabel: (presetID: String, name: String)?

    /// The images and names depend on settings that may just have changed.
    func forgetCaches() {
        accessoryImages.removeAll()
        resolverLabel = nil
    }

    /// Nil when nothing changed since `shown`.
    func label(
        style: MenuBarDisplayStyle,
        input: MenuBarLabelInput,
        unlessShowing shown: MenuBarRenderState?
    ) -> (model: MenuBarDisplayModel, state: MenuBarRenderState)? {
        let useBits = UserDefaults.standard.bool(forKey: "useBits")
        let pinnedUnit = UserDefaults.standard.string(forKey: "menuBarPinnedUnit") ?? "auto"
        let rawDecimals = UserDefaults.standard.integer(forKey: "menuBarDecimals")
        let rawFontSize = UserDefaults.standard.double(forKey: "menuBarFontSize")
        let fontSize = max(8, min(16, rawFontSize > 0 ? rawFontSize : 10))
        let fontDesign = UserDefaults.standard.string(forKey: "menuBarFontDesign") ?? "monospaced"

        let effectiveDecimals: Int
        if rawDecimals == 0 {
            effectiveDecimals = pinnedUnit == "auto" ? -1 : 2
        } else if rawDecimals == 10 {
            effectiveDecimals = 0
        } else {
            effectiveDecimals = rawDecimals
        }

        let metrics = input.metrics
        let fullUpText = formatRate(metrics.txRateBps, useBits: useBits, pinnedUnit: pinnedUnit, decimals: effectiveDecimals)
        let fullDownText = formatRate(metrics.rxRateBps, useBits: useBits, pinnedUnit: pinnedUnit, decimals: effectiveDecimals)
        let referenceFullText = fullRateReferenceText(useBits: useBits, pinnedUnit: pinnedUnit, decimals: effectiveDecimals)

        let compactTexts = compactMetricTexts(
            for: metrics,
            useBits: useBits,
            pinnedUnit: pinnedUnit,
            decimals: effectiveDecimals
        )
        let ringProgress = input.ringProgress
        let theme = AppTheme.current
        let uploadColorName = UserDefaults.standard.string(forKey: "uploadColor") ?? automaticAccentID
        let downloadColorName = UserDefaults.standard.string(forKey: "downloadColor") ?? automaticAccentID
        let uploadColorHex = UserDefaults.standard.string(forKey: "uploadColorHex") ?? ""
        let downloadColorHex = UserDefaults.standard.string(forKey: "downloadColorHex") ?? ""
        let menuBarUploadTextColorName = UserDefaults.standard.string(forKey: "menuBarUploadTextColor") ?? "system"
        let menuBarDownloadTextColorName = UserDefaults.standard.string(forKey: "menuBarDownloadTextColor") ?? "system"
        let menuBarUploadTextColorHex = UserDefaults.standard.string(forKey: "menuBarUploadTextColorHex") ?? ""
        let menuBarDownloadTextColorHex = UserDefaults.standard.string(forKey: "menuBarDownloadTextColorHex") ?? ""
        var upColor = resolvedAccentNSColor(
            selection: uploadColorName,
            customHex: uploadColorHex,
            fallback: NSColor(theme.uploadColor)
        )
        var downColor = resolvedAccentNSColor(
            selection: downloadColorName,
            customHex: downloadColorHex,
            fallback: NSColor(theme.downloadColor)
        )
        var upTextColor = resolvedAccentNSColor(
            selection: menuBarUploadTextColorName,
            customHex: menuBarUploadTextColorHex,
            fallback: upColor
        )
        var downTextColor = resolvedAccentNSColor(
            selection: menuBarDownloadTextColorName,
            customHex: menuBarDownloadTextColorHex,
            fallback: downColor
        )

        let defaultTextColor: NSColor
        switch style {
        case .dashboard, .dashboardBasic:
            defaultTextColor = .white
        case .stack, .unified:
            defaultTextColor = .labelColor
        }

        // "System default" resolves to NSColor.labelColor, which is near-black on a
        // light appearance. Dashboard styles draw a fixed dark capsule, so labelColor
        // would be invisible there — substitute the dashboard text color instead.
        switch style {
        case .dashboard, .dashboardBasic:
            if uploadColorName == "system" { upColor = defaultTextColor }
            if downloadColorName == "system" { downColor = defaultTextColor }
            if menuBarUploadTextColorName == "system" { upTextColor = defaultTextColor }
            if menuBarDownloadTextColorName == "system" { downTextColor = defaultTextColor }
            // Same for the theme's colours, which follow the appearance too.
            if uploadColorName == automaticAccentID { upColor = upColor.darkVariant }
            if downloadColorName == automaticAccentID { downColor = downColor.darkVariant }
        case .stack, .unified:
            break
        }

        let textColor = defaultTextColor
        let secondaryTextColor: NSColor = {
            switch style {
            case .dashboard, .dashboardBasic:
                return .white.withAlphaComponent(0.68)
            case .stack, .unified:
                return .secondaryLabelColor
            }
        }()

        let isDarkAppearance = input.isDarkAppearance
        let fillColor: NSColor = {
            switch style {
            case .stack:
                return .clear
            case .unified:
                return isDarkAppearance
                    ? NSColor(calibratedWhite: 1, alpha: 0.14)
                    : NSColor(calibratedWhite: 0, alpha: 0.10)
            case .dashboard, .dashboardBasic:
                return NSColor(calibratedWhite: 0, alpha: 0.78)
            }
        }()
        let strokeColor: NSColor = {
            switch style {
            case .stack:
                return .clear
            case .dashboard, .dashboardBasic:
                return NSColor.white.withAlphaComponent(0.10)
            case .unified:
                return isDarkAppearance
                    ? NSColor.white.withAlphaComponent(0.10)
                    : NSColor.black.withAlphaComponent(0.10)
            }
        }()

        let totalRate = max(metrics.totalRateBps, 0.0)
        let ringBlend = totalRate > 0 ? CGFloat(metrics.txRateBps / totalRate) : 0.5
        let ringColor = downColor.blended(withFraction: ringBlend, of: upColor) ?? downColor

        let (accessories, accessoryKey) = menuBarAccessories(
            style: style,
            defaultTextColor: defaultTextColor,
            secondaryTextColor: secondaryTextColor,
            input: input
        )

        let colorKey = [
            theme.id,
            uploadColorName,
            downloadColorName,
            uploadColorHex,
            downloadColorHex
        ].joined(separator: ":")
        let rateAlignment = MenuBarRateAlignment.current
        let renderState = MenuBarRenderState(
            mode: style.rawValue,
            upText: fullUpText,
            downText: fullDownText,
            referenceFullText: referenceFullText,
            compactUpText: compactTexts.up,
            compactDownText: compactTexts.down,
            referenceCompactText: compactTexts.reference,
            totalText: compactTexts.total,
            referenceTotalText: compactTexts.totalReference,
            fontSize: fontSize,
            fontDesign: fontDesign,
            colorKey: colorKey,
            upTextColorKey: [menuBarUploadTextColorName, menuBarUploadTextColorHex].joined(separator: ":"),
            downTextColorKey: [menuBarDownloadTextColorName, menuBarDownloadTextColorHex].joined(separator: ":"),
            ringProgressBucket: Int((ringProgress * 100).rounded()),
            accessoryKey: accessoryKey,
            alignment: rateAlignment.rawValue
        )
        if renderState == shown { return nil }

        let font = menuBarFont(size: fontSize, design: fontDesign, weight: .medium)
        let smallFont = menuBarFont(size: max(8, fontSize - 1), design: fontDesign, weight: .medium)
        let emphasisFont = menuBarFont(size: min(18, fontSize + 1), design: fontDesign, weight: .semibold)
        let model = MenuBarDisplayModel(
            style: style,
            font: font,
            smallFont: smallFont,
            emphasisFont: emphasisFont,
            textColor: textColor,
            secondaryTextColor: secondaryTextColor,
            upColor: upColor,
            downColor: downColor,
            upTextColor: upTextColor,
            downTextColor: downTextColor,
            fillColor: fillColor,
            strokeColor: strokeColor,
            ringColor: ringColor,
            fullUpText: fullUpText,
            fullDownText: fullDownText,
            referenceFullText: referenceFullText,
            compactUpText: compactTexts.up,
            compactDownText: compactTexts.down,
            referenceCompactText: compactTexts.reference,
            totalText: compactTexts.total,
            referenceTotalText: compactTexts.totalReference,
            ringProgress: ringProgress,
            accessories: accessories,
            alignment: rateAlignment
        )
        return (model, renderState)
    }

    /// Builds the optional VPN indicator + country flag shown right of the
    /// rates, plus a key describing them for render-state deduplication.
    /// The menu bar VPN indicator styles that draw something ("off" draws nothing).
    static let vpnIndicatorStyles: Set<String> = ["dot", "shield", "globe", "bars"]

    private func menuBarAccessories(
        style: MenuBarDisplayStyle,
        defaultTextColor: NSColor,
        secondaryTextColor: NSColor,
        input: MenuBarLabelInput
    ) -> (MenuBarAccessories, String) {
        let defaults = UserDefaults.standard
        let indicator = defaults.string(forKey: "menuBarVPNIndicator") ?? "off"
        let showWhenOff = defaults.bool(forKey: "menuBarVPNShowWhenOff")
        let showFlag = defaults.bool(forKey: "menuBarShowCountryFlag")
        let flagOnlyWithVPN = defaults.bool(forKey: "menuBarCountryFlagOnlyWithVPN")
        let markSize = Self.indicatorSize(from: defaults)
        let vpnActive = input.vpnActive
        let isDarkAppearance = input.isDarkAppearance

        var vpnMark: MenuBarAccessories.VPNMark?
        var vpnKey = "none"
        if Self.vpnIndicatorStyles.contains(indicator), vpnActive || showWhenOff {
            let colorName = defaults.string(forKey: "menuBarVPNIndicatorColor") ?? "green"
            let colorHex = defaults.string(forKey: "menuBarVPNIndicatorColorHex") ?? ""
            var activeColor = resolvedAccentNSColor(selection: colorName, customHex: colorHex, fallback: .systemGreen)
            // Same substitution as the rates: labelColor is unreadable on the
            // fixed dark dashboard capsule.
            if colorName == "system", style == .dashboard || style == .dashboardBasic {
                activeColor = defaultTextColor
            }
            // The chosen colour applies in both states, dimmed while the tunnel
            // is down: the slashed shield / hollow dot already carries "off",
            // and tying the swatch to the active state alone made it look
            // broken to anyone configuring it without a VPN up.
            let color = vpnActive ? activeColor : activeColor.withAlphaComponent(0.45)

            if indicator == "dot" {
                let diameter = max(5, (markSize * 0.6).rounded())
                vpnMark = .dot(active: vpnActive, color: color, diameter: diameter)
            } else if indicator == "bars" {
                let key = "bars|\(vpnActive)|\(colorName)|\(colorHex)|\(style.rawValue)|\(isDarkAppearance)|\(markSize)"
                if let image = accessoryImage(key, build: {
                    VPNBarsGlyph.image(height: markSize, color: color, active: vpnActive)
                }) {
                    vpnMark = .symbol(image)
                }
            } else {
                // `shield.slash` is the shape from the issue's mockup; the lock
                // inside `lock.shield.fill` turns to mush below ~16 pt, so the
                // Shield style's active state is the plain filled shield. Globe
                // is the network with a shield badge (issue #68).
                let symbolName: String
                if indicator == "globe" {
                    symbolName = vpnActive ? "network.badge.shield.half.filled" : "network.slash"
                } else {
                    symbolName = vpnActive ? "shield.fill" : "shield.slash"
                }
                let key = "\(symbolName)|\(colorName)|\(colorHex)|\(style.rawValue)|\(isDarkAppearance)|\(markSize)"
                let image = accessoryImage(key) {
                    let configuration = NSImage.SymbolConfiguration(pointSize: markSize, weight: .semibold)
                        .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
                    return NSImage(systemSymbolName: symbolName, accessibilityDescription: "VPN")?
                        .withSymbolConfiguration(configuration)
                }
                if let image { vpnMark = .symbol(image) }
            }
            vpnKey = [indicator, vpnActive ? "on" : "off", colorName, colorHex, isDarkAppearance ? "dark" : "light"]
                .joined(separator: ":")
        }

        var linkImage: NSImage?
        var linkKey = "none"
        if defaults.bool(forKey: "menuBarLinkIndicator") {
            let status = input.linkStatus
            let (colorName, colorHex, fallback) = Self.linkColorSetting(for: status.health, defaults: defaults)
            var color = resolvedAccentNSColor(selection: colorName, customHex: colorHex, fallback: fallback)
            if colorName == "system", style == .dashboard || style == .dashboardBasic {
                color = defaultTextColor
            }
            let key = "\(status.medium)|\(status.health)|\(colorName)|\(colorHex)|\(style.rawValue)|\(isDarkAppearance)|\(markSize)"
            linkImage = accessoryImage(key) {
                LinkHealthGlyph.image(medium: status.medium, health: status.health, pointSize: markSize, color: color)
            }
            linkKey = [status.medium.rawValue, status.health.rawValue, colorName, colorHex].joined(separator: ":")
        }

        // The flag reads as the VPN's exit country, so it can be limited to the
        // times a tunnel is actually up.
        let wantsFlag = showFlag && (vpnActive || !flagOnlyWithVPN)
        let flag = wantsFlag ? CountryFlag.emoji(for: input.countryCode) : nil
        // The resolver name only appears when it is not the system default:
        // quiet on the network you trust, informative on the one you don't.
        var resolver: String?
        var resolverColor = secondaryTextColor
        if defaults.bool(forKey: "menuBarShowResolver"),
           let presetID = input.dnsPresetID,
           presetID != "system",
           let name = resolverName(for: presetID) {
            resolver = name
            let colorName = defaults.string(forKey: "menuBarResolverColor") ?? "system"
            let colorHex = defaults.string(forKey: "menuBarResolverColorHex") ?? ""
            if colorName != "system" {
                resolverColor = resolvedAccentNSColor(
                    selection: colorName,
                    customHex: colorHex,
                    fallback: secondaryTextColor
                )
            }
        }

        let accessories = MenuBarAccessories(
            link: linkImage,
            vpn: vpnMark,
            flag: flag,
            // Emoji render a good bit smaller than their point size, so the flag
            // needs a nudge to match the shield next to it.
            flagFont: .systemFont(ofSize: markSize + 2),
            resolver: resolver,
            resolverFont: .systemFont(ofSize: max(9, markSize - 4), weight: .medium),
            resolverColor: resolverColor
        )
        return (
            accessories,
            "\(linkKey)|\(vpnKey)|\(flag ?? "")|\(resolver ?? "")"
                + "|\(defaults.string(forKey: "menuBarResolverColor") ?? "")"
                + "|\(defaults.string(forKey: "menuBarResolverColorHex") ?? "")"
                + "|\(String(format: "%.1f", markSize))"
        )
    }

    private func accessoryImage(_ key: String, build: () -> NSImage?) -> NSImage? {
        if let cached = accessoryImages[key] { return cached }
        let image = build()
        accessoryImages[key] = image
        return image
    }

    private func resolverName(for presetID: String) -> String? {
        if let resolverLabel, resolverLabel.presetID == presetID { return resolverLabel.name }
        guard let preset = NetworkMonitor.allDNSPresets(includeHidden: true).first(where: { $0.id == presetID }) else { return nil }
        resolverLabel = (presetID, preset.name)
        return preset.name
    }

    /// Colour preference for one link state, with the traffic-light defaults.
    private static func linkColorSetting(
        for health: LinkHealth,
        defaults: UserDefaults
    ) -> (name: String, hex: String, fallback: NSColor) {
        switch health {
        case .online:
            return (
                defaults.string(forKey: "menuBarLinkColorOnline") ?? "green",
                defaults.string(forKey: "menuBarLinkColorOnlineHex") ?? "",
                .systemGreen
            )
        case .limited:
            return (
                defaults.string(forKey: "menuBarLinkColorLimited") ?? "orange",
                defaults.string(forKey: "menuBarLinkColorLimitedHex") ?? "",
                .systemOrange
            )
        case .offline:
            return (
                defaults.string(forKey: "menuBarLinkColorOffline") ?? "red",
                defaults.string(forKey: "menuBarLinkColorOfflineHex") ?? "",
                .systemRed
            )
        }
    }

    /// Menu bar VPN indicator / flag size, clamped to what fits the menu bar.
    /// A symbol's image box runs about a third taller than its point size, so
    /// 18 pt is the largest that still clears a 22 pt menu bar unclipped.
    private static func indicatorSize(from defaults: UserDefaults) -> CGFloat {
        let raw = defaults.double(forKey: "menuBarVPNIndicatorSize")
        let size = CGFloat(raw > 0 ? raw : 14)
        let maxSize = max(10, NSStatusBar.system.thickness - 4)
        return min(max(size, 10), min(18, maxSize))
    }

    private func menuBarFont(size: Double, design: String, weight: NSFont.Weight) -> NSFont {
        let state = FontState(fontSize: size, fontDesign: design, weight: Double(weight.rawValue))
        if let cached = cachedFonts[state] {
            return cached
        }

        let font: NSFont
        switch design {
        case "monospaced":
            font = .monospacedSystemFont(ofSize: size, weight: weight)
        case "rounded":
            let base = NSFont.systemFont(ofSize: size, weight: weight)
            let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
            font = NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size, weight: weight)
        default:
            font = .systemFont(ofSize: size, weight: weight)
        }

        cachedFonts[state] = font
        return font
    }

    private func compactMetricTexts(
        for metrics: MenuBarMetrics,
        useBits: Bool,
        pinnedUnit: String,
        decimals: Int
    ) -> CompactMetricTexts {
        let referenceValue = max(metrics.totalRateBps, max(metrics.rxRateBps, metrics.txRateBps))
        let scaleIndex = compactScaleIndex(for: referenceValue, useBits: useBits, pinnedUnit: pinnedUnit)

        return CompactMetricTexts(
            down: compactRateText(metrics.rxRateBps, useBits: useBits, scaleIndex: scaleIndex, decimals: decimals),
            up: compactRateText(metrics.txRateBps, useBits: useBits, scaleIndex: scaleIndex, decimals: decimals),
            total: compactRateText(metrics.totalRateBps, useBits: useBits, scaleIndex: scaleIndex, decimals: decimals),
            reference: compactReferenceText(decimals: decimals, total: false),
            totalReference: compactReferenceText(decimals: decimals, total: true)
        )
    }

    private func compactScaleIndex(for bytesPerSecond: Double, useBits: Bool, pinnedUnit: String) -> Int {
        if pinnedUnit != "auto" {
            switch pinnedUnit {
            case "K": return 1
            case "M": return 2
            case "G": return 3
            default: return 0
            }
        }

        var adjusted = max(0, useBits ? bytesPerSecond * 8.0 : bytesPerSecond)
        var unitIndex = 0
        while adjusted >= 1000.0 && unitIndex < 4 {
            adjusted /= 1000.0
            unitIndex += 1
        }
        return unitIndex
    }

    private func compactRateText(
        _ bytesPerSecond: Double,
        useBits: Bool,
        scaleIndex: Int,
        decimals: Int
    ) -> String {
        let base = max(0, useBits ? bytesPerSecond * 8.0 : bytesPerSecond)
        let scaled = base / pow(1000.0, Double(scaleIndex))
        let effectiveDecimals = compactDecimals(for: scaled, preference: decimals)
        return String(format: "%.\(effectiveDecimals)f", scaled)
    }

    private func compactReferenceText(decimals: Int, total: Bool) -> String {
        let effectiveDecimals = decimals >= 0 ? decimals : 1
        let integerPart = total ? "1999" : "999"
        let decimalPart = effectiveDecimals > 0 ? ".\(String(repeating: "9", count: effectiveDecimals))" : ""
        return integerPart + decimalPart
    }

    private func compactDecimals(for scaledValue: Double, preference: Int) -> Int {
        if preference >= 0 { return preference }
        return scaledValue >= 100 ? 0 : 1
    }

    private func formatRate(_ bytesPerSecond: Double, useBits: Bool, pinnedUnit: String, decimals: Int) -> String {
        if decimals >= 0 {
            return RateFormatter.formatRate(bytesPerSecond, useBits: useBits, pinnedUnit: pinnedUnit, decimals: decimals)
        }
        return RateFormatter.formatRate(bytesPerSecond, useBits: useBits)
    }

    private func fullRateReferenceText(useBits: Bool, pinnedUnit: String, decimals: Int) -> String {
        if pinnedUnit != "auto" {
            let effectiveDecimals = max(0, decimals)
            let decimalPart = effectiveDecimals > 0 ? ".\(String(repeating: "9", count: effectiveDecimals))" : ""
            let unitSuffix: String
            switch pinnedUnit {
            case "K": unitSuffix = useBits ? "Kb/s" : "KB/s"
            case "G": unitSuffix = useBits ? "Gb/s" : "GB/s"
            default: unitSuffix = useBits ? "Mb/s" : "MB/s"
            }
            return "999\(decimalPart) \(unitSuffix)"
        }
        return useBits ? "9.99 Mb/s" : "9.99 MB/s"
    }
}

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate, NSMenuDelegate {
    private enum PopoverLayout {
        static let horizontalScreenMargin: CGFloat = 12
        static let anchorScreenInset: CGFloat = 26
    }
    private static let statusItemAutosaveName = NSStatusItem.AutosaveName("com.local.netfluss.statusItem")

    private struct PopoverPresentation {
        let contentWidth: CGFloat
        let availableWidth: CGFloat
        let sourceRect: NSRect
        let visibleFrame: CGRect
    }

    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let monitor: NetworkMonitor
    private let statisticsManager: StatisticsManager
    private let speedTestManager: SpeedTestManager
    private let wifiManager: WifiManager
    private let contextMenu = NSMenu()
    private let pinnedWindowController = PinnedMenuBarWindowController()
    private var cancellables: Set<AnyCancellable> = []
    private let ratesView = MenuBarRatesView()
    private var highlightPlaceholderImage: NSImage?
    private let labelBuilder = MenuBarLabelBuilder()
    private var lastRenderState: MenuBarRenderState?
    private var lastStatusItemLength: CGFloat?
    private var currentMenuBarMode: String?
    private var dashboardPeakRateBps: Double = 0
    private var dashboardPeakSourceKey: String?
    private var dashboardPeakDate: Date?
    /// Closes the popover on a click in another app while it is open; see
    /// `watchOutsideClicks()`.
    private var outsideClickMonitor: Any?

    init(monitor: NetworkMonitor, statisticsManager: StatisticsManager, speedTestManager: SpeedTestManager, wifiManager: WifiManager) {
        self.monitor = monitor
        self.statisticsManager = statisticsManager
        self.speedTestManager = speedTestManager
        self.wifiManager = wifiManager
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        statusItem.autosaveName = Self.statusItemAutosaveName
        // autosaveName persists isVisible across launches. Bartender (and similar) toggle
        // isVisible=false to hide menu bar items; that hidden state was getting persisted
        // under our autosaveName and the icon never reappeared. Force visible at startup —
        // host apps can re-hide it during the session if the user has them configured to.
        statusItem.isVisible = true

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.setButtonType(.momentaryChange)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            configureRatesView(in: button)
        }

        configureContextMenu()

        popover.behavior = .transient
        popover.delegate = self

        monitor.$totals
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateLabel()
            }
            .store(in: &cancellables)

        // VPN indicator / country flag can change between rate ticks.
        monitor.$vpnActive
            .combineLatest(monitor.$externalIPCountryCode)
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateLabel()
            }
            .store(in: &cancellables)

        // Link health changes on its own schedule: a probe verdict can land
        // between rate ticks, and the glyph must not wait for the next byte.
        monitor.$linkStatus
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateLabel()
            }
            .store(in: &cancellables)

        monitor.$activeDNSPresetID
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateLabel()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyPreferences()
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self, selector: #selector(closePopover),
            name: .closePopover, object: nil
        )

        // Suspend the detail polls (router HTTPS every 5s, CoreWLAN radio scans
        // every 8s, IP refresh) while the display is asleep or the session is
        // locked — nothing is visible to update, and a pinned window otherwise
        // kept them running 24/7. Resumes on wake/unlock.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(handleScreenSleep),
                              name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(handleScreenWake),
                              name: NSWorkspace.screensDidWakeNotification, object: nil)
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(handleScreenSleep),
                                name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(handleScreenWake),
                                name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)

        applyPreferences()
        updateLabel()
    }

    private var screenAsleep = false

    @objc private func handleScreenSleep() {
        screenAsleep = true
        monitor.setDisplaysAsleep(true)
        updateDetailMonitoring()
    }

    @objc private func handleScreenWake() {
        screenAsleep = false
        monitor.setDisplaysAsleep(false)
        updateDetailMonitoring()
    }

    @objc private func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
        teardownPopover()
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        let eventType = NSApp.currentEvent?.type
        let modifierFlags = NSApp.currentEvent?.modifierFlags ?? []

        if eventType == .rightMouseUp || (eventType == .leftMouseUp && modifierFlags.contains(.control)) {
            showContextMenu()
            return
        }

        togglePopover()
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button else { return }
        if pinnedWindowController.isVisible {
            pinnedWindowController.bringToFront()
            return
        }
        if popover.isShown {
            popover.performClose(nil)
            teardownPopover()
        } else {
            showPopover(relativeTo: button)
        }
    }

    @objc private func showPreferencesFromContextMenu(_ sender: Any?) {
        closePopover()
        PreferencesWindowController.shared.show(monitor: monitor)
    }

    @objc private func showStatisticsFromContextMenu(_ sender: Any?) {
        closePopover()
        StatisticsWindowController.shared.show(manager: statisticsManager)
    }

    @objc private func showSpeedTestFromContextMenu(_ sender: Any?) {
        closePopover()
        SpeedTestWindowController.shared.show(manager: speedTestManager)
    }

    @objc private func showNetworkSliceFromContextMenu(_ sender: Any?) {
        closePopover()
        NetworkSliceWindowController.shared.show(monitor: monitor)
    }

    @objc private func showAboutFromContextMenu(_ sender: Any?) {
        closePopover()
        AboutWindowController.shared.show()
    }

    @objc private func copyNetworkDiagnosticsFromContextMenu(_ sender: Any?) {
        closePopover()
        startNetworkDiagnosticsCapture()
    }

    private func startNetworkDiagnosticsCapture() {
        let duration = NetworkDiagnostics.defaultCaptureDuration

        let intro = NSAlert()
        intro.messageText = L10n.text("Record network diagnostics?")
        intro.informativeText = String(
            format: L10n.text("NetFluss will record per-interface byte counters for %.0f seconds. After you click Start, begin a large download (for example a Speed Test) and let it run until the capture finishes. The diagnostics will then be copied to your clipboard so you can paste them into a GitHub issue.\n\nNo network traffic is sent — only local counters from your machine are recorded."),
            duration
        )
        intro.addButton(withTitle: L10n.text("Start"))
        intro.addButton(withTitle: L10n.text("Cancel"))
        intro.alertStyle = .informational

        NSApp.activate(ignoringOtherApps: true)
        guard intro.runModal() == .alertFirstButtonReturn else { return }

        _ = monitor.diagnostics.beginCapture(duration: duration)

        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.25) { [weak self] in
            guard let self else { return }
            let result = self.monitor.diagnostics.finishCapture()

            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(result.dump, forType: .string)

            let done = NSAlert()
            done.messageText = L10n.text("Diagnostics copied to clipboard")
            done.informativeText = String(
                format: L10n.text("%d snapshots were captured. Paste them into the GitHub issue (issue #31) so the developer can identify which interface accumulates download bytes on your Mac."),
                result.snapshotCount
            )
            done.addButton(withTitle: L10n.text("OK"))
            done.alertStyle = .informational
            NSApp.activate(ignoringOtherApps: true)
            done.runModal()
        }
    }

    @objc private func openFileFlussFromContextMenu(_ sender: Any?) {
        closePopover()
        guard let url = URL(string: "https://github.com/rana-gmbh/FileFluss") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func openSupportFromContextMenu(_ sender: Any?) {
        closePopover()
        guard let url = URL(string: "https://buymeacoffee.com/robertrudolph") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func quitFromContextMenu(_ sender: Any?) {
        NSApplication.shared.terminate(nil)
    }

    func popoverDidShow(_ notification: Notification) {
        statusItem.button?.highlight(true)
    }

    func popoverWillClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
        teardownPopover()
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
        teardownPopover()
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === contextMenu else { return }
        let optionHeld = NSEvent.modifierFlags.contains(.option)
        if let item = menu.items.first(where: { $0.identifier?.rawValue == "netfluss.diagnostics" }) {
            item.isHidden = !optionHeld
        }
    }

    private func teardownPopover() {
        stopWatchingOutsideClicks()
        if popover.contentViewController != nil {
            popover.contentViewController = nil
        }
        updateDetailMonitoring()
    }

    /// `.transient` only closes the popover on clicks NetFluss itself sees,
    /// which in practice means while it is the active app. When something takes
    /// that away with the popover open (a system dialog during a VPN connect,
    /// for one), clicks elsewhere never reach it and the popover stayed open
    /// until the menu bar item was clicked again (#74). A global monitor gets
    /// exactly the clicks that go to other apps, never NetFluss's own (its
    /// status item, its dialogs), and needs no Accessibility permission.
    private func watchOutsideClicks() {
        stopWatchingOutsideClicks()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
            self.teardownPopover()
        }
    }

    private func stopWatchingOutsideClicks() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    private func configureContextMenu() {
        contextMenu.removeAllItems()

        let preferencesItem = NSMenuItem(title: L10n.text("Preferences"), action: #selector(showPreferencesFromContextMenu(_:)), keyEquivalent: ",")
        preferencesItem.target = self
        contextMenu.addItem(preferencesItem)

        let statisticsItem = NSMenuItem(title: L10n.text("Bandwidth Statistics"), action: #selector(showStatisticsFromContextMenu(_:)), keyEquivalent: "")
        statisticsItem.target = self
        contextMenu.addItem(statisticsItem)

        let speedTestItem = NSMenuItem(title: L10n.text("Speed Test…"), action: #selector(showSpeedTestFromContextMenu(_:)), keyEquivalent: "")
        speedTestItem.target = self
        contextMenu.addItem(speedTestItem)

        let networkSliceItem = NSMenuItem(title: L10n.text("Network Slice"), action: #selector(showNetworkSliceFromContextMenu(_:)), keyEquivalent: "")
        networkSliceItem.target = self
        contextMenu.addItem(networkSliceItem)

        let aboutItem = NSMenuItem(title: L10n.text("About NetFluss"), action: #selector(showAboutFromContextMenu(_:)), keyEquivalent: "")
        aboutItem.target = self
        contextMenu.addItem(aboutItem)

        let updatesItem = NSMenuItem(title: L10n.text("Check for Updates…"), action: #selector(AppUpdater.checkForUpdates(_:)), keyEquivalent: "")
        updatesItem.target = AppUpdater.shared
        contextMenu.addItem(updatesItem)

        let diagnosticsItem = NSMenuItem(title: L10n.text("Copy Network Diagnostics…"), action: #selector(copyNetworkDiagnosticsFromContextMenu(_:)), keyEquivalent: "")
        diagnosticsItem.target = self
        // Only visible when the user holds the Option key while opening the
        // context menu. Surfacing this via NSMenuDelegate keeps the normal
        // menu uncluttered for end users while leaving the diagnostic action
        // accessible when we need another dump.
        diagnosticsItem.isHidden = true
        diagnosticsItem.identifier = NSUserInterfaceItemIdentifier("netfluss.diagnostics")
        contextMenu.addItem(diagnosticsItem)

        contextMenu.delegate = self

        let fileFlussItem = NSMenuItem(title: L10n.text("Try FileFluss"), action: #selector(openFileFlussFromContextMenu(_:)), keyEquivalent: "")
        fileFlussItem.target = self
        contextMenu.addItem(fileFlussItem)

        let supportItem = NSMenuItem(title: L10n.text("Support NetFluss project"), action: #selector(openSupportFromContextMenu(_:)), keyEquivalent: "")
        supportItem.target = self
        contextMenu.addItem(supportItem)

        contextMenu.addItem(.separator())

        let quitItem = NSMenuItem(title: L10n.text("Quit NetFluss"), action: #selector(quitFromContextMenu(_:)), keyEquivalent: "q")
        quitItem.target = self
        contextMenu.addItem(quitItem)
    }

    private func showContextMenu() {
        closePopover()
        guard let button = statusItem.button else { return }
        statusItem.menu = contextMenu
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func showPopover(relativeTo button: NSStatusBarButton) {
        teardownPopover()
        let presentation = popoverPresentation(for: button)
        let contentView = menuBarRootView(
            availableWidth: presentation.availableWidth,
            visibleFrame: presentation.visibleFrame,
            isPinned: false
        )
        let hosting = NSHostingController(rootView: contentView)
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        if #available(macOS 14.0, *) {
            // Lets the view's own background fill the arrow as well.
            popover.hasFullSizeContent = MainWindowStyle.current == .instrument
        }

        // Cap contentSize so the popover window never opens taller than the
        // current screen even if a transient SwiftUI layout pass reports a
        // larger preferredContentSize.
        let cap = max(presentation.visibleFrame.height - 18, 240)
        popover.contentSize = NSSize(width: presentation.contentWidth, height: cap)

        popover.show(relativeTo: presentation.sourceRect, of: button, preferredEdge: .minY)
        watchOutsideClicks()
        button.highlight(true)
        DispatchQueue.main.async { [weak button] in
            button?.highlight(true)
        }
        updateDetailMonitoring()
        popover.contentViewController?.view.window?.makeKey()
        DispatchQueue.main.async { [weak self] in
            self?.constrainPopoverToVisibleFrame()
        }
    }

    private func togglePinnedWindow() {
        guard let button = statusItem.button else { return }

        if pinnedWindowController.isVisible {
            pinnedWindowController.close()
            showPopover(relativeTo: button)
            return
        }

        let presentation = popoverPresentation(for: button)
        let initialFrame = popover.contentViewController?.view.window?.frame
        let rootView = menuBarRootView(
            availableWidth: presentation.availableWidth,
            visibleFrame: presentation.visibleFrame,
            isPinned: true
        )

        pinnedWindowController.show(
            rootView: rootView,
            width: presentation.contentWidth,
            screenVisibleFrame: presentation.visibleFrame,
            initialFrame: initialFrame
        ) { [weak self] in
            self?.updateDetailMonitoring()
        }

        if popover.isShown {
            popover.performClose(nil)
        }
        teardownPopover()
    }

    private func menuBarRootView(
        availableWidth: CGFloat,
        visibleFrame: CGRect,
        isPinned: Bool
    ) -> some View {
        MainWindowView(
            availableWidth: availableWidth,
            screenVisibleFrame: visibleFrame,
            isPinned: isPinned,
            actions: MainWindowActions(
                togglePin: { [weak self] in self?.togglePinnedWindow() },
                showMenu: { [weak self] in self?.showContextMenu() },
                showStatistics: { [weak self] in self?.showStatisticsFromContextMenu(nil) },
                showSpeedTest: { [weak self] in self?.showSpeedTestFromContextMenu(nil) },
                showNetworkSlice: { [weak self] in self?.showNetworkSliceFromContextMenu(nil) },
                showPreferences: { [weak self] in self?.showPreferencesFromContextMenu(nil) }
            )
        )
        .environmentObject(monitor)
        .environmentObject(statisticsManager)
        .environmentObject(wifiManager)
        .environmentObject(VPNManager.shared)
        .environment(\.locale, AppLanguage.current(from: UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue).locale)
    }

    private func updateDetailMonitoring() {
        let isVisible = (popover.isShown || pinnedWindowController.isVisible) && !screenAsleep
        monitor.setDetailMonitoringEnabled(isVisible)
        statisticsManager.setLiveSummaryActive(isVisible)
        wifiManager.setActive(isVisible && UserDefaults.standard.bool(forKey: "showWifiSwitcher"))
    }

    private func popoverPresentation(for button: NSStatusBarButton) -> PopoverPresentation {
        let fallbackVisibleFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        guard let window = button.window else {
            return PopoverPresentation(
                contentWidth: MainWindowView.contentWidth(availableWidth: .infinity),
                availableWidth: .infinity,
                sourceRect: button.bounds,
                visibleFrame: fallbackVisibleFrame
            )
        }

        let visibleFrame = window.screen?.visibleFrame ?? fallbackVisibleFrame
        let availableWidth = max(visibleFrame.width - (PopoverLayout.horizontalScreenMargin * 2), 0)
        let usableWidth = availableWidth > 0 ? availableWidth : .infinity

        let buttonFrameInWindow = button.convert(button.bounds, to: nil)
        let buttonFrameOnScreen = window.convertToScreen(buttonFrameInWindow)
        let clampedAnchorX = min(
            max(buttonFrameOnScreen.midX, visibleFrame.minX + PopoverLayout.anchorScreenInset),
            visibleFrame.maxX - PopoverLayout.anchorScreenInset
        )

        var sourceRect = button.bounds
        sourceRect.origin.x += clampedAnchorX - buttonFrameOnScreen.midX

        return PopoverPresentation(
            contentWidth: MainWindowView.contentWidth(availableWidth: usableWidth),
            availableWidth: usableWidth,
            sourceRect: sourceRect,
            visibleFrame: visibleFrame
        )
    }

    private func constrainPopoverToVisibleFrame() {
        guard
            let window = popover.contentViewController?.view.window,
            let screen = window.screen ?? statusItem.button?.window?.screen
        else { return }

        let visibleFrame = screen.visibleFrame.insetBy(dx: PopoverLayout.horizontalScreenMargin, dy: 0)
        var frame = window.frame

        if frame.minX < visibleFrame.minX {
            frame.origin.x = visibleFrame.minX
        } else if frame.maxX > visibleFrame.maxX {
            frame.origin.x = visibleFrame.maxX - frame.width
        }

        if frame.origin.x != window.frame.origin.x {
            window.setFrame(frame, display: true)
        }
    }

    private var lastMenuLanguage: String?

    private func applyPreferences() {
        if UserDefaults.standard.string(forKey: "menuBarMode") == "sparkline" {
            UserDefaults.standard.set("dashboard", forKey: "menuBarMode")
        }

        let interval = UserDefaults.standard.double(forKey: "refreshInterval")
        let effectiveInterval = interval > 0 ? interval : 1.0
        monitor.start(interval: effectiveInterval)

        popover.appearance = nil
        labelBuilder.forgetCaches()
        // The context menu only depends on the app language (its items are static,
        // just localized). Rebuilding it on every defaults write — e.g. each frame
        // of a color-picker/slider drag — was needless churn. Rebuild only when the
        // language actually changed.
        let language = UserDefaults.standard.string(forKey: "appLanguage")
        if language != lastMenuLanguage {
            lastMenuLanguage = language
            configureContextMenu()
        }
        updateLabel()
    }

    private func updateLabel() {
        let mode = normalizedMenuBarMode()

        if mode == "icon" {
            let symbol = normalizedMenuBarIconSymbol()
            let iconState = MenuBarRenderState(
                mode: mode,
                upText: "",
                downText: "",
                referenceFullText: "",
                compactUpText: "",
                compactDownText: "",
                referenceCompactText: "",
                totalText: "",
                referenceTotalText: "",
                fontSize: 0,
                fontDesign: "",
                colorKey: symbol,
                upTextColorKey: "",
                downTextColorKey: "",
                ringProgressBucket: 0
            )
            if lastRenderState == iconState { return }
            lastRenderState = iconState
            if currentMenuBarMode != mode {
                ratesView.isHidden = true
                currentMenuBarMode = mode
            }
            statusItem.button?.image = MenuBarIconLibrary.image(for: symbol, pointSize: 14)
            statusItem.button?.imagePosition = .imageOnly
            if lastStatusItemLength != NSStatusItem.squareLength {
                statusItem.length = NSStatusItem.squareLength
                lastStatusItemLength = NSStatusItem.squareLength
            }
            return
        }

        guard
            let button = statusItem.button,
            let style = MenuBarDisplayStyle(rawValue: mode)
        else { return }

        if currentMenuBarMode != mode {
            ratesView.isHidden = false
            button.image = nil
            button.imagePosition = .noImage
            currentMenuBarMode = mode
        }

        let metrics = metrics(for: style)
        let input = MenuBarLabelInput(
            metrics: metrics,
            ringProgress: style == .dashboard ? ringProgress(for: metrics) : 0,
            vpnActive: monitor.vpnActive,
            linkStatus: monitor.linkStatus,
            countryCode: monitor.externalIPCountryCode,
            dnsPresetID: monitor.activeDNSPresetID,
            isDarkAppearance: button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        )
        guard let (model, state) = labelBuilder.label(style: style, input: input, unlessShowing: lastRenderState) else { return }
        lastRenderState = state

        let targetLength = MenuBarRatesView.preferredWidth(for: model)
        if lastStatusItemLength != targetLength {
            statusItem.length = targetLength
            lastStatusItemLength = targetLength
        }

        updateHighlightPlaceholder(width: targetLength, button: button)
        ratesView.update(model: model)
        layoutRatesView(in: button)
        describeForAccessibility(button, up: model.fullUpText, down: model.fullDownText)
    }

    /// The rates are drawn, not text, so VoiceOver has nothing to read otherwise.
    /// The tooltip gives the link state in words for anyone who can't tell the
    /// indicator's colours apart.
    private func describeForAccessibility(_ button: NSStatusBarButton, up: String, down: String) {
        button.setAccessibilityLabel("NetFluss")
        button.setAccessibilityValue("\(L10n.text("Download")) \(down), \(L10n.text("Upload")) \(up)")

        guard UserDefaults.standard.bool(forKey: "menuBarLinkIndicator") else {
            button.toolTip = nil
            return
        }
        let status = monitor.linkStatus
        let state: String
        switch status.health {
        case .online: state = L10n.text("Online")
        case .limited: state = L10n.text("Limited connection")
        case .offline: state = L10n.text("Offline")
        }
        let name = status.ssid ?? status.interfaceName
        button.toolTip = name.isEmpty ? state : "\(name): \(state)"
    }

    private func metrics(for style: MenuBarDisplayStyle) -> MenuBarMetrics {
        switch style {
        case .dashboard, .dashboardBasic:
            return routerAwareMetrics() ?? localMetrics()
        case .stack, .unified:
            return localMetrics()
        }
    }

    private func localMetrics() -> MenuBarMetrics {
        let totals = effectiveTotals()
        return MenuBarMetrics(
            rxRateBps: totals.rxRateBps,
            txRateBps: totals.txRateBps,
            totalRateBps: totals.rxRateBps + totals.txRateBps,
            maxTotalRateBps: nil,
            historySourceKey: "local"
        )
    }

    private func routerAwareMetrics() -> MenuBarMetrics? {
        if UserDefaults.standard.bool(forKey: "fritzBoxEnabled"), let data = monitor.fritzBox {
            let maxTotal = (monitor.fritzBoxMaxDown > 0 || monitor.fritzBoxMaxUp > 0)
                ? Double(monitor.fritzBoxMaxDown + monitor.fritzBoxMaxUp) / 8.0
                : nil
            return MenuBarMetrics(
                rxRateBps: data.rxRateBps,
                txRateBps: data.txRateBps,
                totalRateBps: data.rxRateBps + data.txRateBps,
                maxTotalRateBps: maxTotal,
                historySourceKey: "router:fritzbox"
            )
        }

        if UserDefaults.standard.bool(forKey: "unifiEnabled"), let data = monitor.unifi {
            let maxTotal = (data.maxDownstreamMbps > 0 || data.maxUpstreamMbps > 0)
                ? Double(data.maxDownstreamMbps + data.maxUpstreamMbps) * 125_000.0
                : nil
            return MenuBarMetrics(
                rxRateBps: data.rxRateBps,
                txRateBps: data.txRateBps,
                totalRateBps: data.rxRateBps + data.txRateBps,
                maxTotalRateBps: maxTotal,
                historySourceKey: "router:unifi"
            )
        }

        if UserDefaults.standard.bool(forKey: "openWRTEnabled"), let data = monitor.openWRT {
            let maxTotal = data.linkSpeedMbps > 0 ? Double(data.linkSpeedMbps) * 250_000.0 : nil
            return MenuBarMetrics(
                rxRateBps: data.rxRateBps,
                txRateBps: data.txRateBps,
                totalRateBps: data.rxRateBps + data.txRateBps,
                maxTotalRateBps: maxTotal,
                historySourceKey: "router:openwrt"
            )
        }

        return nil
    }

    private func ringProgress(for metrics: MenuBarMetrics) -> CGFloat {
        if let reference = metrics.maxTotalRateBps, reference > 0 {
            let ratio = CGFloat(metrics.totalRateBps / reference)
            if ratio <= 0 { return 0 }
            return min(max(ratio, 0.08), 1)
        }

        let now = Date()
        if dashboardPeakSourceKey != metrics.historySourceKey {
            dashboardPeakSourceKey = metrics.historySourceKey
            dashboardPeakRateBps = max(metrics.totalRateBps, 1)
            dashboardPeakDate = now
        } else if let last = dashboardPeakDate {
            let elapsed = max(now.timeIntervalSince(last), 0)
            let decayFactor = pow(0.92, elapsed)
            dashboardPeakRateBps = max(max(metrics.totalRateBps, dashboardPeakRateBps * decayFactor), 1)
            dashboardPeakDate = now
        } else {
            dashboardPeakRateBps = max(max(metrics.totalRateBps, dashboardPeakRateBps), 1)
            dashboardPeakDate = now
        }

        let ratio = CGFloat(metrics.totalRateBps / max(dashboardPeakRateBps, 1))
        if ratio <= 0 { return 0 }
        return min(max(ratio, 0.08), 1)
    }

    private func normalizedMenuBarMode() -> String {
        let mode = UserDefaults.standard.string(forKey: "menuBarMode") ?? "rates"
        if mode == "sparkline" {
            UserDefaults.standard.set("dashboard", forKey: "menuBarMode")
            return "dashboard"
        }
        return mode
    }

    private func normalizedMenuBarIconSymbol() -> String {
        let symbol = UserDefaults.standard.string(forKey: "menuBarIconSymbol") ?? "netfluss"
        if MenuBarIconLibrary.isSupported(symbol) {
            return symbol
        }
        UserDefaults.standard.set("netfluss", forKey: "menuBarIconSymbol")
        return "netfluss"
    }

    private func effectiveTotals() -> RateTotals {
        let onlyVisible = UserDefaults.standard.bool(forKey: "totalsOnlyVisibleAdapters")
        let excludeTunnelAdapters = UserDefaults.standard.bool(forKey: "excludeTunnelAdaptersFromTotals")
        guard onlyVisible || excludeTunnelAdapters else { return monitor.totals }

        let showInactive = UserDefaults.standard.bool(forKey: "showInactive")
        let showOtherAdapters = UserDefaults.standard.bool(forKey: "showOtherAdapters")
        let graceEnabled = UserDefaults.standard.bool(forKey: "adapterGracePeriodEnabled")
        let hidden = Set(UserDefaults.standard.stringArray(forKey: "hiddenAdapters") ?? [])

        return AdapterTotalsFilter.totals(
            from: monitor.adapters,
            onlyVisible: onlyVisible,
            excludeTunnelAdapters: excludeTunnelAdapters,
            showOtherAdapters: showOtherAdapters,
            showInactive: showInactive,
            graceEnabled: graceEnabled,
            hidden: hidden,
            graceDeadlines: monitor.adapterGraceDeadlines
        )
    }

    private func configureRatesView(in button: NSStatusBarButton) {
        button.title = ""
        button.image = nil
        ratesView.frame = button.bounds
        ratesView.autoresizingMask = [.width, .height]
        button.addSubview(ratesView)
    }

    private func layoutRatesView(in button: NSStatusBarButton) {
        if ratesView.superview !== button {
            button.addSubview(ratesView)
        }
        if ratesView.frame != button.bounds {
            ratesView.frame = button.bounds
        }
    }

    private func updateHighlightPlaceholder(width: CGFloat, button: NSStatusBarButton) {
        let height = max(button.bounds.height, NSStatusBar.system.thickness)
        let size = NSSize(width: max(width, 1), height: max(height, 1))
        if highlightPlaceholderImage?.size != size {
            highlightPlaceholderImage = NSImage(size: size)
        }
        if button.image !== highlightPlaceholderImage {
            button.image = highlightPlaceholderImage
            button.imagePosition = .imageOnly
        }
    }
}


/// The "Bars" VPN indicator: macOS's own VPN menu bar artwork (all four bars
/// when connected, none when not), tinted with the chosen colour like the
/// other styles. It is read from the system's VPN menu extra at run time, not
/// shipped; if a macOS release moves it, a drawn copy of the shape stands in.
enum VPNBarsGlyph {
    private static let systemArtwork = "/System/Library/CoreServices/Menu Extras/VPN.menu/Contents/Resources"
    /// VPN0 … VPN4 are the system's connecting animation; 4 is connected.
    private static let connected = NSImage(contentsOfFile: systemArtwork + "/VPN4.pdf")
    private static let disconnected = NSImage(contentsOfFile: systemArtwork + "/VPN0.pdf")

    static func image(height: CGFloat, color: NSColor, active: Bool) -> NSImage {
        guard let artwork = active ? connected : disconnected, artwork.size.height > 0 else {
            return drawn(height: height, color: color, active: active)
        }
        let size = NSSize(width: (height * artwork.size.width / artwork.size.height).rounded(), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // The artwork is a black template; recolour it, then apply the
            // colour's own transparency (the dimmed "off" state) to the result.
            context.setAlpha(color.alphaComponent)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            artwork.draw(in: rect)
            color.withAlphaComponent(1).set()
            rect.fill(using: .sourceAtop)
            context.endTransparencyLayer()
            return true
        }
        image.accessibilityDescription = "VPN"
        return image
    }

    /// The same shape, drawn: a frame with four bars cut into it.
    private static func drawn(height: CGFloat, color: NSColor, active: Bool) -> NSImage {
        let size = NSSize(width: (height * 18 / 14).rounded(), height: height)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setAlpha(color.alphaComponent)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let frame = rect.insetBy(dx: 0, dy: height * 0.07)
            color.withAlphaComponent(1).setFill()
            NSBezierPath(roundedRect: frame, xRadius: frame.height * 0.3, yRadius: frame.height * 0.3).fill()
            let inner = frame.insetBy(dx: frame.width * 0.2, dy: frame.height * 0.28)
            let gap = inner.width * 0.12
            let barWidth = (inner.width - gap * 3) / 4
            for index in 0..<4 {
                let bar = NSRect(x: inner.minX + CGFloat(index) * (barWidth + gap), y: inner.minY,
                                 width: barWidth, height: inner.height)
                // Connected cuts the bars out completely; off only part-way.
                NSColor(white: 0, alpha: active ? 1 : 0.6).set()
                bar.fill(using: .destinationOut)
            }
            context.endTransparencyLayer()
            return true
        }
        image.accessibilityDescription = "VPN"
        return image
    }
}

// MARK: - Preview for the settings window

/// The menu bar label with the current settings and made-up figures, drawn by
/// the code that draws the real one. Every indicator shows its connected state.
struct MenuBarPreview: View {
    let isDark: Bool
    /// Goes up with every settings change, so the label is built anew.
    let revision: Int

    var body: some View {
        let defaults = UserDefaults.standard
        Group {
            if defaults.string(forKey: "menuBarMode") == "icon" {
                let symbol = defaults.string(forKey: "menuBarIconSymbol") ?? ""
                if let image = MenuBarIconLibrary.image(
                    for: MenuBarIconLibrary.isSupported(symbol) ? symbol : "netfluss",
                    pointSize: 14
                ) {
                    Image(nsImage: image).renderingMode(.template)
                }
            } else {
                MenuBarPreviewLabel(isDark: isDark, revision: revision).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Menu bar preview"))
    }
}

private struct MenuBarPreviewLabel: NSViewRepresentable {
    let isDark: Bool
    let revision: Int

    @MainActor
    final class Coordinator {
        let builder = MenuBarLabelBuilder()
        var size = NSSize(width: 1, height: 22)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MenuBarRatesView {
        let view = MenuBarRatesView()
        view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        return view
    }

    func updateNSView(_ view: MenuBarRatesView, context: Context) {
        let mode = UserDefaults.standard.string(forKey: "menuBarMode") ?? ""
        let input = MenuBarLabelInput(
            metrics: MenuBarMetrics(
                rxRateBps: 3_420_000, txRateBps: 486_000, totalRateBps: 3_906_000,
                maxTotalRateBps: nil, historySourceKey: "preview"
            ),
            ringProgress: 0.6,
            vpnActive: true,
            linkStatus: LinkStatus(health: .online, medium: .wifi, interfaceName: "", ssid: nil),
            countryCode: Locale.current.region?.identifier ?? "US",
            dnsPresetID: "cloudflare",
            isDarkAppearance: isDark
        )
        context.coordinator.builder.forgetCaches()
        guard let (model, _) = context.coordinator.builder.label(
            style: MenuBarDisplayStyle(rawValue: mode) ?? .stack, input: input, unlessShowing: nil
        ) else { return }
        context.coordinator.size = NSSize(
            width: MenuBarRatesView.preferredWidth(for: model),
            height: max(22, NSStatusBar.system.thickness)
        )
        view.update(model: model)
        view.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MenuBarRatesView, context: Context) -> CGSize? {
        context.coordinator.size
    }
}
