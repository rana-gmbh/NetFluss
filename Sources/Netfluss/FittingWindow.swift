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

/// What a window and its content tell each other about its height.
@MainActor
final class WindowHeight: ObservableObject {
    /// The most the screen has room for.
    @Published var limit: CGFloat = 900
    /// The user has set the height, so it no longer follows the content.
    @Published var isChosen = false
    var fit: (CGFloat) -> Void = { _ in }
}

/// A window that is as high as its content, until the user sets a height (or a
/// tile or full screen does). Reopened, it follows the content again.
///
/// Its controls sit in the title bar, as the tabs do in the settings window.
@MainActor
class FittingWindowController: NSObject, NSWindowDelegate {
    struct Shape {
        let title: String
        let width: CGFloat
        let minSize: NSSize
        let maxWidth: CGFloat
    }

    private(set) var window: NSWindow?
    private var closingWindows: [NSWindow] = []
    private var height: WindowHeight?
    /// What `fit` last set. Any other height was somebody else's choice.
    private var fittedHeight: CGFloat = 0
    private var isFitting = false
    /// Spares the next window opening at one height and jumping to another.
    private var lastHeight: CGFloat

    init(firstHeight: CGFloat) {
        lastHeight = firstHeight
    }

    /// For subclasses.
    func windowDidClose() {}

    /// `false` if there is no window yet.
    func showAgain() -> Bool {
        guard let window, window.isVisible || window.isMiniaturized else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        bringToFront(window)
        return true
    }

    func bringToFront(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Not on screen yet.
    func makeWindow(_ shape: Shape, content: (WindowHeight) -> some View) -> NSWindow {
        let height = WindowHeight()
        height.fit = { [weak self] contentHeight in
            // Asked for in the middle of a layout pass, which must not resize.
            DispatchQueue.main.async { self?.fit(contentHeight) }
        }
        let hosting = NSHostingController(rootView: content(height))
        hosting.sizingOptions = []

        let window = NSWindow(contentViewController: hosting)
        window.title = shape.title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.minSize = shape.minSize
        window.maxSize = NSSize(width: shape.maxWidth, height: 10000)
        window.setContentSize(NSSize(width: shape.width, height: lastHeight))
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.delegate = self
        self.window = window
        self.height = height
        fittedHeight = window.frame.height
        updateLimit()
        return window
    }

    private func fit(_ contentHeight: CGFloat) {
        guard let window, let height, !height.isChosen else { return }
        let target = min(max(contentHeight, window.minSize.height), height.limit)
        guard abs(target - window.frame.height) >= 1 else { return }
        var frame = window.frame
        // The top edge stays where it is, unless the window would leave the screen.
        frame.origin.y = frame.maxY - target
        frame.size.height = target
        if let screen = window.screen?.visibleFrame, frame.minY < screen.minY {
            frame.origin.y = min(screen.minY, screen.maxY - target)
        }
        lastHeight = target
        isFitting = true
        window.setFrame(frame, display: true)
        isFitting = false
        fittedHeight = window.frame.height
    }

    private func updateLimit() {
        guard let height, let screen = window?.screen ?? NSScreen.main else { return }
        let limit = screen.visibleFrame.height
        if height.limit != limit { height.limit = limit }
    }

    func windowDidResize(_ notification: Notification) {
        guard let window, let height, notification.object as? NSWindow === window, !isFitting, !height.isChosen,
              abs(window.frame.height - fittedHeight) >= 1
        else { return }
        height.isChosen = true
    }

    func windowDidChangeScreen(_ notification: Notification) {
        updateLimit()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow, closingWindow == window else { return }
        windowDidClose()
        window = nil
        height = nil
        closingWindows.append(closingWindow)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak closingWindow] in
            guard let self, let closingWindow else { return }
            closingWindow.delegate = nil
            closingWindow.contentViewController = nil
            self.closingWindows.removeAll { $0 === closingWindow }
        }
    }
}

// MARK: - Measuring

struct PartHeightKey<Part: Hashable>: PreferenceKey {
    static var defaultValue: [Part: CGFloat] { [:] }

    static func reduce(value: inout [Part: CGFloat], nextValue: () -> [Part: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    func measured<Part: Hashable>(as part: Part) -> some View {
        background(
            GeometryReader { geometry in
                Color.clear.preference(key: PartHeightKey<Part>.self, value: [part: geometry.size.height])
            }
        )
    }
}
