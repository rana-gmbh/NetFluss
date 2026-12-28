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

@MainActor
final class StatisticsWindowController: NSObject, NSWindowDelegate {
    static let shared = StatisticsWindowController()

    private var window: NSWindow?
    private var closingWindows: [NSWindow] = []
    private var height: StatisticsWindowHeight?
    /// What `fit` last set. Any other height was somebody else's choice.
    private var fittedHeight: CGFloat = 0
    private var isFitting = false
    /// Spares the next window opening at one height and jumping to another.
    private var lastHeight: CGFloat = 640

    func show(manager: StatisticsManager) {
        NotificationCenter.default.post(name: .closePopover, object: nil)

        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            manager.refreshCurrentReport()
            return
        }

        let window = makeWindow(manager: manager)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Not on screen yet.
    func makeWindow(manager: StatisticsManager) -> NSWindow {
        let height = StatisticsWindowHeight()
        let window = Self.makeWindow(content: LocalizedRoot {
            StatisticsView(height: height)
                .environmentObject(manager)
        })
        window.setContentSize(NSSize(width: 960, height: lastHeight))
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.delegate = self
        self.window = window
        self.height = height
        fittedHeight = window.frame.height
        updateLimit()
        height.fit = { [weak self] contentHeight in
            // Asked for in the middle of a layout pass, which must not resize.
            DispatchQueue.main.async { self?.fit(contentHeight) }
        }
        return window
    }

    private static func makeWindow(content: some View) -> NSWindow {
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = []

        let window = NSWindow(contentViewController: hosting)
        window.title = L10n.text("Statistics")
        // The range sits in the title bar, as the tabs do in the settings window.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: StatisticsLayout.minWidth, height: 420)
        window.maxSize = NSSize(width: 1440, height: 10000)
        return window
    }

    // MARK: - Height

    /// The window is as high as its content, until the user sets a height (or a
    /// tile or full screen does). Reopened, it follows the content again.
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
