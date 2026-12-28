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
final class PinnedMenuBarWindowController: NSObject, NSWindowDelegate {
    private var window: NSPanel?
    private var onClose: (() -> Void)?
    private var closingWindows: [NSWindow] = []
    /// Where the user put the window's top left corner. Kept apart from the
    /// frame, which moves when a tall view has to be pushed back on screen.
    private var topLeft = NSPoint.zero
    private var isFitting = false

    var isVisible: Bool {
        window?.isVisible == true
    }

    func show<Content: View>(
        rootView: Content,
        width: CGFloat,
        screenVisibleFrame: CGRect,
        initialFrame: NSRect? = nil,
        onClose: @escaping () -> Void
    ) {
        self.onClose = onClose

        // The view knows its size; the window follows it when a section, the
        // number of columns or the whole view changes.
        let hosting = NSHostingController(rootView: rootView.background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { [weak self] in self?.fit(to: geo.size) }
                    .onChange(of: geo.size) { [weak self] size in self?.fit(to: size) }
            }
        ))
        hosting.sizingOptions = []

        let targetFrame = constrainedFrame(
            initialFrame ?? defaultFrame(width: width, visibleFrame: screenVisibleFrame),
            to: screenVisibleFrame
        )

        if let window {
            window.contentViewController = hosting
            topLeft = NSPoint(x: targetFrame.minX, y: targetFrame.maxY)
            window.setFrame(targetFrame, display: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        topLeft = NSPoint(x: targetFrame.minX, y: targetFrame.maxY)
        let panel = NSPanel(contentViewController: hosting)
        panel.title = "NetFluss"
        panel.styleMask = [.titled, .closable, .fullSizeContentView]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self
        panel.setFrame(targetFrame, display: false)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)

        self.window = panel
    }

    func close() {
        window?.close()
    }

    /// Resizes the window to its content, keeping the top left corner in place.
    private func fit(to contentSize: CGSize) {
        guard contentSize.width > 0, contentSize.height > 0 else { return }
        // Out of the layout pass that reported the size.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window, let content = window.contentView else { return }
            let height = contentSize.height + content.safeAreaInsets.top
            let frame = NSRect(
                x: self.topLeft.x,
                y: self.topLeft.y - height,
                width: contentSize.width,
                height: height
            )
            let visibleFrame = window.screen?.visibleFrame ?? frame
            let target = self.constrainedFrame(frame, to: visibleFrame)
            guard target != window.frame else { return }
            self.isFitting = true
            window.setFrame(target, display: true)
            self.isFitting = false
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !isFitting, let window, notification.object as? NSWindow == window else { return }
        topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
    }

    func bringToFront() {
        guard let window, window.isVisible else { return }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow, closingWindow == window else { return }

        window = nil
        let callback = onClose
        onClose = nil
        callback?()

        closingWindows.append(closingWindow)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak closingWindow] in
            guard let self, let closingWindow else { return }
            closingWindow.delegate = nil
            closingWindow.contentViewController = nil
            self.closingWindows.removeAll { $0 === closingWindow }
        }
    }

    private func defaultFrame(width: CGFloat, visibleFrame: CGRect) -> NSRect {
        let savedHeight = UserDefaults.standard.double(forKey: MainWindowStyle.current.popoverHeightKey)
        let maxHeight = max(visibleFrame.height - 30, 260)
        let targetHeight = savedHeight > 0
            ? min(savedHeight + 40, maxHeight)
            : min(560, maxHeight)

        let origin = CGPoint(
            x: visibleFrame.midX - (width / 2),
            y: visibleFrame.midY - (targetHeight / 2)
        )
        return NSRect(origin: origin, size: NSSize(width: width, height: targetHeight))
    }

    private func constrainedFrame(_ frame: NSRect, to visibleFrame: CGRect) -> NSRect {
        var constrained = frame

        constrained.size.width = min(constrained.size.width, visibleFrame.width - 12)
        constrained.size.height = min(constrained.size.height, visibleFrame.height - 12)

        if constrained.minX < visibleFrame.minX + 6 {
            constrained.origin.x = visibleFrame.minX + 6
        } else if constrained.maxX > visibleFrame.maxX - 6 {
            constrained.origin.x = visibleFrame.maxX - constrained.width - 6
        }

        if constrained.minY < visibleFrame.minY + 6 {
            constrained.origin.y = visibleFrame.minY + 6
        } else if constrained.maxY > visibleFrame.maxY - 6 {
            constrained.origin.y = visibleFrame.maxY - constrained.height - 6
        }

        return constrained.integral
    }
}
