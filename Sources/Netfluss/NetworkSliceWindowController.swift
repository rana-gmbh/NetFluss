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

final class NetworkSliceWindowController: FittingWindowController {
    static let shared = NetworkSliceWindowController()

    private var manager: NetworkSliceManager?

    init() {
        super.init(firstHeight: NetworkSliceLayout.minHeight)
    }

    func show(monitor: NetworkMonitor) {
        NotificationCenter.default.post(name: .closePopover, object: nil)
        if showAgain() { return }

        let manager = self.manager ?? NetworkSliceManager(monitor: monitor)
        self.manager = manager
        manager.start()
        let window = makeWindow(manager: manager)
        window.center()
        bringToFront(window)
    }

    /// Not on screen yet.
    func makeWindow(manager: NetworkSliceManager) -> NSWindow {
        let shape = Shape(
            title: L10n.text("Network Slice"), width: 1040,
            minSize: NSSize(width: NetworkSliceLayout.minWidth, height: NetworkSliceLayout.minHeight), maxWidth: 1600
        )
        return makeWindow(shape) { height in
            LocalizedRoot {
                NetworkSliceView(height: height)
                    .environmentObject(manager)
            }
        }
    }

    override func windowDidClose() {
        manager?.stop()
    }
}
