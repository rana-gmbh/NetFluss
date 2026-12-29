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

final class SpeedTestWindowController: FittingWindowController {
    static let shared = SpeedTestWindowController()

    private var manager: SpeedTestManager?

    init() {
        super.init(firstHeight: 640)
    }

    func show(manager: SpeedTestManager) {
        NotificationCenter.default.post(name: .closePopover, object: nil)
        if showAgain() { return }

        let window = makeWindow(manager: manager)
        window.center()
        bringToFront(window)
    }

    /// Not on screen yet.
    func makeWindow(manager: SpeedTestManager) -> NSWindow {
        self.manager = manager
        let shape = Shape(
            title: L10n.text("Speed Test"), width: 1040,
            minSize: NSSize(width: SpeedTestLayout.minWidth, height: SpeedTestLayout.minHeight), maxWidth: 1600
        )
        return makeWindow(shape) { height in
            LocalizedRoot {
                SpeedTestView(height: height)
                    .environmentObject(manager)
            }
        }
    }

    /// A test only runs while its page is in a window.
    override func windowDidClose() {
        guard let manager, manager.phase.isRunning || manager.isAwaitingMLabConsent else { return }
        manager.cancel()
    }
}
