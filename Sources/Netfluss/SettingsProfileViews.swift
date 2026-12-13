import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// "Transfer Settings" on the General pane: export the setup to a `.netfluss`
/// file, or import one made on another Mac or a Windows PC.
struct SettingsTransferControls: View {
    @State private var exporting = false
    @State private var importing: ImportRequest?

    struct ImportRequest: Identifiable {
        let id = UUID()
        let url: URL
        let envelope: SettingsProfileEnvelope
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                exporting = true
            } label: {
                LText("Export Settings…")
            }
            Button(action: chooseImportFile) {
                LText("Import Settings…")
            }
        }
        Text(L10n.text("Export your settings to a file and import them on another computer, Mac or Windows."))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .sheet(isPresented: $exporting) {
                SettingsExportSheet { exporting = false }
            }
            .sheet(item: $importing) { request in
                SettingsImportSheet(request: request) { importing = nil }
            }
    }

    static var fileType: UTType {
        UTType(filenameExtension: SettingsProfileFile.fileExtension, conformingTo: .json) ?? .json
    }

    private func chooseImportFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.fileType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = L10n.text("Import Settings")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let envelope = try SettingsProfileFile.readEnvelope(data)
            importing = ImportRequest(url: url, envelope: envelope)
        } catch {
            SettingsTransferAlert.show(
                title: L10n.text("Import Settings"),
                message: L10n.format("The settings could not be imported: %@", error.localizedDescription)
            )
        }
    }
}

enum SettingsTransferAlert {
    static func show(title: String, message: String, details: [String] = []) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = ([message] + (details.isEmpty ? [] : ["", L10n.text("Some items were skipped:")] + details.map { "• " + $0 }))
            .joined(separator: "\n")
        alert.alertStyle = details.isEmpty ? .informational : .warning
        alert.runModal()
    }
}

// MARK: - Export

private struct SettingsExportSheet: View {
    let onClose: () -> Void

    @State private var includeSettings = true
    @State private var includeDNS = true
    @State private var includeVPN = false
    @State private var includeHistory = false
    @State private var password = ""
    @State private var confirmation = ""
    @State private var working = false

    private var sections: Set<SettingsProfileSection> {
        var sections: Set<SettingsProfileSection> = []
        if includeSettings { sections.insert(.settings) }
        if includeDNS { sections.insert(.dns) }
        if includeVPN { sections.insert(.vpn) }
        if includeHistory { sections.insert(.history) }
        return sections
    }

    private var passwordProblem: String? {
        guard includeVPN else { return nil }
        if password.count < SettingsProfileCrypto.minimumPasswordLength { return L10n.text("Use at least 8 characters.") }
        if password != confirmation { return L10n.text("The passwords don't match.") }
        return nil
    }

    private var canExport: Bool { !sections.isEmpty && passwordProblem == nil && !working }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LText("Export Settings")
                .font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $includeSettings) { Text(SettingsProfileSection.settings.title) }
                Toggle(isOn: $includeDNS) { Text(SettingsProfileSection.dns.title) }
                Toggle(isOn: $includeVPN) { Text(SettingsProfileSection.vpn.title) }
                Toggle(isOn: $includeHistory) { Text(SettingsProfileSection.history.title) }
            }
            .toggleStyle(.checkbox)

            if includeVPN {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("VPN profiles and passwords are only exported in a password-protected file."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    SecureField(L10n.text("Password"), text: $password)
                    SecureField(L10n.text("Confirm Password"), text: $confirmation)
                    if let problem = passwordProblem, !password.isEmpty {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }

            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button(action: onClose) { LText("Cancel") }
                    .keyboardShortcut(.cancelAction)
                Button(action: export) { LText("Export") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canExport)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [SettingsTransferControls.fileType]
        panel.nameFieldStringValue = "NetFluss Settings.\(SettingsProfileFile.fileExtension)"
        panel.title = L10n.text("Export Settings")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let sections = self.sections
        let password = includeVPN ? self.password : nil
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let result = try await SettingsProfileService.shared.export(sections: sections, password: password)
                try result.data.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                onClose()
                if !result.skipped.isEmpty {
                    SettingsTransferAlert.show(title: L10n.text("Export Settings"), message: url.lastPathComponent, details: result.skipped)
                }
            } catch {
                SettingsTransferAlert.show(
                    title: L10n.text("Export Settings"),
                    message: L10n.format("The settings could not be exported: %@", error.localizedDescription)
                )
            }
        }
    }
}

// MARK: - Import

private struct SettingsImportSheet: View {
    let request: SettingsTransferControls.ImportRequest
    let onClose: () -> Void

    @State private var selected: Set<SettingsProfileSection> = []
    @State private var password = ""
    @State private var problem: String?
    @State private var working = false

    private var available: [SettingsProfileSection] { request.envelope.knownSections }

    private var origin: String {
        let platform = request.envelope.platform == "windows" ? "Windows" : "macOS"
        let date = DateFormatter.localizedString(from: request.envelope.createdAt, dateStyle: .medium, timeStyle: .short)
        return L10n.format("Exported from %@ on %@.", platform, date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LText("Import Settings")
                .font(.headline)
            Text(origin)
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(available, id: \.self) { section in
                    Toggle(isOn: Binding(
                        get: { selected.contains(section) },
                        set: { isOn in
                            if isOn { selected.insert(section) } else { selected.remove(section) }
                        }
                    )) {
                        Text(section.title)
                    }
                }
            }
            .toggleStyle(.checkbox)
            Text(L10n.text("Checked sections replace the current ones. VPN profiles and DNS presets are added; nothing is deleted."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if request.envelope.isEncrypted {
                VStack(alignment: .leading, spacing: 6) {
                    LText("Enter the password for this file.")
                        .font(.caption)
                    SecureField(L10n.text("Password"), text: $password)
                }
            }
            if let problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button(action: onClose) { LText("Cancel") }
                    .keyboardShortcut(.cancelAction)
                Button(action: runImport) { LText("Import") }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || working || (request.envelope.isEncrypted && password.isEmpty))
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { selected = Set(available) }
    }

    private func runImport() {
        let envelope = request.envelope
        let sections = selected
        let password = envelope.isEncrypted ? self.password : nil
        working = true
        problem = nil
        Task { @MainActor in
            defer { working = false }
            do {
                let payload = try await SettingsProfileService.shared.decrypt(envelope, password: password)
                let result = await SettingsProfileService.shared.apply(payload, from: envelope.platform, sections: sections)
                onClose()
                SettingsTransferAlert.show(
                    title: L10n.text("Import Settings"),
                    message: L10n.text("Settings imported."),
                    details: result.skipped
                )
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
