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
final class PreferencesWindowController: NSObject, NSWindowDelegate {
    static let shared = PreferencesWindowController()
    private var window: NSWindow?
    private var closingWindows: [NSWindow] = []

    func show(monitor: NetworkMonitor) {
        // Close the popover synchronously before showing the preferences window.
        NotificationCenter.default.post(name: .closePopover, object: nil)

        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = LocalizedRoot {
            PreferencesView()
                .environmentObject(monitor)
                .environmentObject(PreferencesNetworkState(monitor: monitor))
                .environmentObject(VPNManager.shared)
        }
        let window = Self.makeWindow(content: view)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)

        self.window = window
    }

    static func makeWindow(content: some View) -> NSWindow {
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = []

        let window = NSWindow(contentViewController: hosting)
        window.title = L10n.text("Preferences")
        // The tabs sit in the title bar. The empty toolbar makes it tall enough
        // for them and centres the window buttons in it.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        let available = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? NSSize(width: 1032, height: 740)
        window.setContentSize(NSSize(width: min(1032, available.width - 40), height: min(740, available.height - 40)))
        window.minSize = NSSize(width: 720, height: 520)
        window.maxSize = NSSize(width: 1200, height: 10000)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow, closingWindow == window else { return }
        window = nil
        closingWindows.append(closingWindow)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak closingWindow] in
            guard let self, let closingWindow else { return }
            closingWindow.delegate = nil
            closingWindow.contentViewController = nil
            self.closingWindows.removeAll { $0 === closingWindow }
        }
    }
}

@MainActor
final class AddDNSWindowController {
    static let shared = AddDNSWindowController()
    private var panel: NSPanel?
    private var onSave: ((DNSPreset) -> Void)?

    func show(onSave: @escaping (DNSPreset) -> Void) {
        showPanel(editing: nil, onSave: onSave)
    }

    func showEdit(preset: DNSPreset, onSave: @escaping (DNSPreset) -> Void) {
        showPanel(editing: preset, onSave: onSave)
    }

    /// Built-in presets can be relabelled but not repointed.
    func showRename(preset: DNSPreset, onSave: @escaping (DNSPreset) -> Void) {
        showPanel(editing: preset, nameOnly: true, onSave: onSave)
    }

    private func showPanel(editing preset: DNSPreset?, nameOnly: Bool = false, onSave: @escaping (DNSPreset) -> Void) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        self.onSave = onSave

        let view = AddDNSPanelView(editing: preset, nameOnly: nameOnly) { [weak self] saved in
            onSave(saved)
            self?.close()
        } onCancel: { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: LocalizedRoot { view })

        let isEdit = preset != nil
        let panel = NSPanel(contentViewController: hosting)
        panel.title = L10n.text(nameOnly ? "Rename DNS Profile" : (isEdit ? "Edit Custom DNS" : "Add Custom DNS"))
        panel.styleMask = [.titled, .closable, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 380, height: nameOnly ? 190 : 330))
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()

        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        onSave = nil
        reactivatePreferencesWindow()
    }
}

private func reactivatePreferencesWindow() {
    // After a panel closes, re-activate the preferences window so it
    // regains key/main status and toggles show the accent color.
    if let window = NSApp.windows.first(where: { $0.title == "Preferences" && $0.isVisible }) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class EditFritzBoxHostController {
    static let shared = EditFritzBoxHostController()
    private var panel: NSPanel?

    func show(currentHost: String, onSave: @escaping (String) -> Void) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = EditFritzBoxHostPanelView(currentHost: currentHost) { [weak self] newHost in
            onSave(newHost)
            self?.close()
        } onCancel: { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: LocalizedRoot { view })

        let panel = NSPanel(contentViewController: hosting)
        panel.title = L10n.text("Fritz!Box Address")
        panel.styleMask = [.titled, .closable, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 300, height: 160))
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()

        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        reactivatePreferencesWindow()
    }
}

struct EditFritzBoxHostPanelView: View {
    let currentHost: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("Fritz!Box Address")
                .font(.headline)
            TextField("Router IP (auto-detect)", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack(spacing: 12) {
                Button("Reset to Auto") {
                    onSave("")
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .onAppear { text = currentHost }
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
    }
}

// MARK: - Generic Router Host Editor

@MainActor
final class EditRouterHostController {
    static let shared = EditRouterHostController()
    private var panel: NSPanel?

    func show(title: String, placeholder: String, currentHost: String, onSave: @escaping (String) -> Void) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = EditRouterHostPanelView(title: title, placeholder: placeholder, currentHost: currentHost) { [weak self] newHost in
            onSave(newHost)
            self?.close()
        } onCancel: { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: LocalizedRoot { view })

        let panel = NSPanel(contentViewController: hosting)
        panel.title = L10n.text(title)
        panel.styleMask = [.titled, .closable, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 300, height: 160))
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()

        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        reactivatePreferencesWindow()
    }
}

struct EditRouterHostPanelView: View {
    let title: String
    let placeholder: String
    let currentHost: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var text: String = ""

    var body: some View {
        VStack(spacing: 16) {
            LText(title)
                .font(.headline)
            TextField(L10n.text(placeholder), text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack(spacing: 12) {
                Button("Reset to Auto") {
                    onSave("")
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .onAppear { text = currentHost }
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
    }
}

// MARK: - Router Credentials Editor

@MainActor
final class EditRouterCredentialsController {
    static let shared = EditRouterCredentialsController()
    private var panel: NSPanel?

    func show(title: String, host: String, onSave: @escaping (String, String) -> Void) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = EditRouterCredentialsPanelView(title: title, host: host) { [weak self] username, password in
            onSave(username, password)
            self?.close()
        } onCancel: { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: LocalizedRoot { view })

        let panel = NSPanel(contentViewController: hosting)
        panel.title = L10n.text(title)
        panel.styleMask = [.titled, .closable, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 320, height: 220))
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()

        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        reactivatePreferencesWindow()
    }
}

struct EditRouterCredentialsPanelView: View {
    let title: String
    let host: String
    let onSave: (String, String) -> Void
    let onCancel: () -> Void

    @State private var username: String = ""
    @State private var password: String = ""

    var body: some View {
        VStack(spacing: 16) {
            LText(title)
                .font(.headline)
            Text("for \(host)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField("Username", text: $username)
                .textFieldStyle(.roundedBorder)
            SecureField("Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }
        }
        .padding(24)
    }

    private func save() {
        let trimmedUser = username.trimmingCharacters(in: .whitespaces)
        guard !trimmedUser.isEmpty, !password.isEmpty else { return }
        onSave(trimmedUser, password)
    }
}

// MARK: - Clash API Secret Editor

/// Editor for the proxy controller's `secret` (issue #61). Unlike the router
/// credential editors an empty value is valid and meaningful: sing-box only
/// requires a secret when `experimental.clash_api.secret` is set, and clearing
/// the field is how a user removes one.
@MainActor
final class EditClashSecretController {
    static let shared = EditClashSecretController()
    private var panel: NSPanel?

    func show(host: String, onSave: @escaping () -> Void = {}) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = EditClashSecretPanelView(host: host) { [weak self] secret in
            let store = VPNCredentialStore()
            if secret.isEmpty {
                store.delete(account: StatisticsManager.proxyNodeSecretAccount)
            } else {
                store.save(account: StatisticsManager.proxyNodeSecretAccount, username: nil, password: secret)
            }
            NotificationCenter.default.post(name: .routerCredentialsChanged, object: nil)
            onSave()
            self?.close()
        } onCancel: { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: LocalizedRoot { view })

        let panel = NSPanel(contentViewController: hosting)
        panel.title = L10n.text("Proxy Controller Secret")
        panel.styleMask = [.titled, .closable, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 340, height: 240))
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()

        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        reactivatePreferencesWindow()
    }
}

struct EditClashSecretPanelView: View {
    let host: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var secret: String = ""

    var body: some View {
        VStack(spacing: 16) {
            LText("Proxy Controller Secret")
                .font(.headline)
            Text("for \(host)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            LText("The secret from your client's Clash API settings. Leave empty if none is configured.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Secret", text: $secret)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
    }

    private func save() {
        onSave(secret.trimmingCharacters(in: .whitespaces))
    }
}

// MARK: - UniFi API Key Editor

@MainActor
final class EditUniFiAPIKeyController {
    static let shared = EditUniFiAPIKeyController()
    private var panel: NSPanel?

    func show(host: String, onSave: @escaping () -> Void = {}) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = EditUniFiAPIKeyPanelView(host: host) { [weak self] apiKey in
            if apiKey.isEmpty {
                UniFiMonitor.deleteAPIKey(host: host)
            } else {
                UniFiMonitor.saveAPIKey(host: host, apiKey: apiKey)
            }
            onSave()
            self?.close()
        } onCancel: { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: LocalizedRoot { view })

        let panel = NSPanel(contentViewController: hosting)
        panel.title = L10n.text("UniFi API Key")
        panel.styleMask = [.titled, .closable, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 340, height: 240))
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()

        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        reactivatePreferencesWindow()
    }
}

struct EditUniFiAPIKeyPanelView: View {
    let host: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @State private var apiKey: String = ""

    var body: some View {
        VStack(spacing: 16) {
            Text("UniFi API Key")
                .font(.headline)
            Text("for \(host)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Create a key in the UniFi Network app under Settings → Control Plane → Integrations.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("API Key", text: $apiKey)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
    }

    private func save() {
        let trimmed = apiKey.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
    }
}

// MARK: - OPNsense Credentials Editor

@MainActor
final class EditOPNsenseCredentialsController {
    static let shared = EditOPNsenseCredentialsController()
    private var panel: NSPanel?

    func show(host: String, onSave: @escaping () -> Void = {}) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = EditOPNsenseCredentialsPanelView(host: host) { [weak self] apiKey, apiSecret in
            OPNsenseMonitor.saveCredentials(host: host, apiKey: apiKey, apiSecret: apiSecret)
            onSave()
            self?.close()
        } onCancel: { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: LocalizedRoot { view })
        // Grow with the (multi-line) diagnosis and the re-trust button.
        hosting.sizingOptions = [.preferredContentSize]

        let panel = NSPanel(contentViewController: hosting)
        panel.title = L10n.text("OPNsense API Credentials")
        panel.styleMask = [.titled, .closable, .nonactivatingPanel]
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.setContentSize(NSSize(width: 340, height: 280))
        panel.isReleasedWhenClosed = false
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()

        self.panel = panel
    }

    private func close() {
        panel?.close()
        panel = nil
        reactivatePreferencesWindow()
    }
}

struct EditOPNsenseCredentialsPanelView: View {
    let host: String
    let onSave: (String, String) -> Void
    let onCancel: () -> Void

    @State private var apiKey: String = ""
    @State private var apiSecret: String = ""
    @State private var isTesting = false
    @State private var testPassed = false
    @State private var testError: String?
    /// The last test failed because the pinned TLS certificate changed.
    @State private var certificateChanged = false

    private var canTest: Bool {
        !apiKey.trimmingCharacters(in: .whitespaces).isEmpty && !apiSecret.isEmpty
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("OPNsense API Credentials")
                .font(.headline)
            Text("for \(host)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField("API Key", text: $apiKey)
                .textFieldStyle(.roundedBorder)
                .disabled(isTesting)
            SecureField("API Secret", text: $apiSecret)
                .textFieldStyle(.roundedBorder)
                .disabled(isTesting)
                .onSubmit { testConnection() }
            Text("Generate these in OPNsense: System → User Management → API")
                .font(.caption)
                .foregroundStyle(.secondary)

            // Test connection status
            if let error = testError {
                VStack(spacing: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            .font(.system(size: 12))
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if certificateChanged {
                        // Explicit user action = re-trust (TOFU) the router's
                        // current certificate, then test again.
                        Button("Trust Current Certificate") {
                            TLSPinStore.resetTrust(host: host)
                            testConnection()
                        }
                        .controlSize(.small)
                        .disabled(isTesting)
                    }
                }
            } else if testPassed {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: 12))
                    Text("Connection successful")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isTesting)
                Spacer()
                Button(L10n.text(isTesting ? "Testing…" : "Test Connection")) {
                    testConnection()
                }
                .disabled(isTesting || !canTest)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(isTesting || !testPassed)
            }
        }
        .padding(24)
        .frame(width: 340)
        .onAppear {
            if let creds = OPNsenseMonitor.loadCredentials(host: host) {
                apiKey = creds.apiKey
                apiSecret = creds.apiSecret
            }
        }
    }

    private func testConnection() {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespaces)
        guard !trimmedKey.isEmpty, !apiSecret.isEmpty else { return }

        isTesting = true
        testError = nil
        testPassed = false
        certificateChanged = false

        Task {
            do {
                try await OPNsenseMonitor.login(host: host, apiKey: trimmedKey, apiSecret: apiSecret)
                await MainActor.run {
                    testPassed = true
                    testError = nil
                    isTesting = false
                }
            } catch {
                let changed = TLSPinStore.certificateChanged(host: host)
                let errorMsg: String
                if changed {
                    errorMsg = RouterConnectionDiagnosis.certificateChangedMessage(
                        router: "OPNsense",
                        host: host,
                        retrustHint: L10n.text("If you expected this (for example after replacing the router's certificate), click “Trust Current Certificate”.")
                    ) ?? L10n.format("%@'s TLS certificate changed since NetFluss first trusted it.", "OPNsense")
                } else if let opnsenseError = error as? OPNsenseError {
                    switch opnsenseError {
                    case .authFailed:
                        errorMsg = L10n.text("API key or secret is incorrect (HTTP 401/403)")
                    case .invalidURL:
                        errorMsg = L10n.text("Invalid router address or URL format")
                    case .httpStatus(let code):
                        errorMsg = L10n.format("HTTP error %ld — check the router address and verify the API is enabled", code)
                    case .parseError:
                        errorMsg = L10n.text("Router returned unexpected format — verify the API endpoint or check the OPNsense logs (console output has details)")
                    case .requestFailed(let urlError):
                        errorMsg = RouterConnectionDiagnosis.transportMessage(
                            router: "OPNsense", host: host, error: urlError, allowsHTTP: true
                        )
                    case .noWANInterface:
                        errorMsg = L10n.text("Router responded but WAN interface not found")
                    }
                } else if let urlError = error as? URLError {
                    errorMsg = RouterConnectionDiagnosis.transportMessage(
                        router: "OPNsense", host: host, error: urlError, allowsHTTP: true
                    )
                } else {
                    errorMsg = L10n.format("Error: %@", (error as NSError).localizedDescription)
                }
                await MainActor.run {
                    testPassed = false
                    testError = errorMsg
                    certificateChanged = changed
                    isTesting = false
                }
            }
        }
    }

    private func save() {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespaces)
        guard !trimmedKey.isEmpty, !apiSecret.isEmpty, testPassed else { return }
        onSave(trimmedKey, apiSecret)
    }
}

struct AddDNSPanelView: View {
    /// What kind of resolver a custom entry is. DNS-over-QUIC is absent on
    /// purpose: macOS can't do it without a local proxy.
    enum Kind: String, CaseIterable, Identifiable {
        case plain, https, tls
        var id: String { rawValue }
    }

    let editingPreset: DNSPreset?
    let nameOnly: Bool
    let onSave: (DNSPreset) -> Void
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var kind: Kind = .plain
    @State private var endpoint: String = ""
    @State private var primary: String = ""
    @State private var secondary: String = ""
    @State private var tertiary: String = ""
    @State private var quaternary: String = ""

    init(editing preset: DNSPreset? = nil,
         nameOnly: Bool = false,
         onSave: @escaping (DNSPreset) -> Void,
         onCancel: @escaping () -> Void) {
        self.editingPreset = preset
        self.nameOnly = nameOnly
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var isEditing: Bool { editingPreset != nil }

    private var enteredServers: [String] {
        [primary, secondary, tertiary, quaternary]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var transport: DNSTransport? {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .plain: return nil
        case .https: return .https(url: trimmed)
        case .tls: return .tls(serverName: trimmed.lowercased())
        }
    }

    private var draft: DNSPreset {
        DNSPreset(id: editingPreset?.id ?? UUID().uuidString,
                  name: name.trimmingCharacters(in: .whitespaces),
                  servers: enteredServers,
                  isBuiltIn: false,
                  transport: transport)
    }

    /// Why the entry can't be saved yet, or nil. Only shown once something has
    /// been typed into the offending field.
    private var problem: String? {
        if !enteredServers.allSatisfy(DNSEntryValidator.isIPAddress) {
            return L10n.text("Server addresses must be IP addresses, such as 1.1.1.1 or 2606:4700:4700::1111.")
        }
        switch kind {
        case .plain:
            return nil
        case .https:
            guard !endpoint.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return DNSEntryValidator.normalizedDoHURL(endpoint) == nil
                ? L10n.text("Enter an https:// address, such as https://dns.example.com/dns-query.")
                : nil
        case .tls:
            guard !endpoint.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return DNSEntryValidator.isValidServerName(endpoint)
                ? nil
                : L10n.text("Enter the server's host name, such as dns.example.com.")
        }
    }

    private var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if nameOnly { return true }
        switch kind {
        case .plain: return !enteredServers.isEmpty && problem == nil
        case .https, .tls: return DNSEntryValidator.isValid(draft)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            LText(nameOnly ? "Rename DNS Profile" : (isEditing ? "Edit Custom DNS" : "Add Custom DNS"))
                .font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                TextField("Name (e.g. My DNS)", text: $name)
                    .textFieldStyle(.roundedBorder)
                if nameOnly {
                    Text(renameSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LText("Only the name changes — the servers stay as they are.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker("", selection: $kind) {
                        LText("Plain DNS").tag(Kind.plain)
                        Text("DNS-over-HTTPS").tag(Kind.https)
                        Text("DNS-over-TLS").tag(Kind.tls)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    switch kind {
                    case .plain:
                        TextField("Primary DNS (e.g. 1.1.1.1)", text: $primary)
                            .textFieldStyle(.roundedBorder)
                        TextField("Secondary DNS (optional)", text: $secondary)
                            .textFieldStyle(.roundedBorder)
                        TextField("Tertiary DNS (optional)", text: $tertiary)
                            .textFieldStyle(.roundedBorder)
                        TextField("Quaternary DNS (optional)", text: $quaternary)
                            .textFieldStyle(.roundedBorder)
                    case .https:
                        TextField("URL (e.g. https://dns.example.com/dns-query)", text: $endpoint)
                            .textFieldStyle(.roundedBorder)
                        TextField("Server IP (optional)", text: $primary)
                            .textFieldStyle(.roundedBorder)
                        TextField("Second server IP (optional)", text: $secondary)
                            .textFieldStyle(.roundedBorder)
                        LText("The IPs let macOS reach the server without looking up its name first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    case .tls:
                        TextField("Server name (e.g. dns.example.com)", text: $endpoint)
                            .textFieldStyle(.roundedBorder)
                        TextField("Server IP (e.g. 1.1.1.1)", text: $primary)
                            .textFieldStyle(.roundedBorder)
                        TextField("Second server IP (optional)", text: $secondary)
                            .textFieldStyle(.roundedBorder)
                        LText("macOS connects to the IP and checks the server name against its certificate.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let problem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: 12) {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.text(isEditing ? "Save" : "Add")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!isValid)
            }
        }
        .padding(24)
        .onAppear {
            if let preset = editingPreset {
                name = preset.name
                switch preset.transport {
                case nil: kind = .plain
                case .https(let url): kind = .https; endpoint = url
                case .tls(let serverName): kind = .tls; endpoint = serverName
                }
                primary = preset.servers.first ?? ""
                secondary = preset.servers.count > 1 ? preset.servers[1] : ""
                tertiary = preset.servers.count > 2 ? preset.servers[2] : ""
                quaternary = preset.servers.count > 3 ? preset.servers[3] : ""
            }
        }
        .onChange(of: kind) { newKind in
            // Encrypted entries take two bootstrap IPs; don't keep hidden ones.
            if newKind != .plain { tertiary = ""; quaternary = "" }
        }
    }

    private var renameSummary: String {
        guard let preset = editingPreset else { return "" }
        if let transport = preset.transport { return "\(transport.shortName): \(transport.endpoint)" }
        return preset.servers.isEmpty
            ? L10n.text("Uses the servers from DHCP")
            : preset.servers.joined(separator: ", ")
    }

    private func save() {
        let trimName = name.trimmingCharacters(in: .whitespaces)
        if nameOnly, let preset = editingPreset {
            // A rename must not quietly redefine what the preset points at, or
            // turn a built-in into a custom one.
            onSave(preset.renamed(trimName))
            return
        }
        var preset = draft
        if case .https(let url) = preset.transport, let normalized = DNSEntryValidator.normalizedDoHURL(url) {
            preset = DNSPreset(id: preset.id, name: preset.name, servers: preset.servers,
                               isBuiltIn: false, transport: .https(url: normalized))
        }
        onSave(preset)
    }
}
