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
import Foundation
import NetworkExtension
import Darwin

/// Owns the user's VPN profiles and the single active connection. The UI
/// (popover + Preferences) observes `profiles` and `status`.
///
/// Backends per `VPNProtocolKind`:
///   - OpenVPN / WireGuard: the privileged helper launches the bundled binary;
///     live state comes from the binary's control channel (OpenVPN management
///     socket / WireGuard UAPI) — see the marked TODOs for that driver.
///   - IKEv2 / IPsec / L2TP: the macOS-native VPN stack, started/stopped via
///     the helper's `scutil --nc` wrappers.
@MainActor
final class VPNManager: ObservableObject {
    static let shared = VPNManager()

    @Published private(set) var profiles: [VPNProfile] = [] {
        didSet { refreshNativeWatchers() }
    }
    @Published private(set) var status: VPNRuntimeStatus = .idle
    /// The last Disconnect couldn't stop the tunnel, so it may still be up.
    /// Keeps the Disconnect button offered instead of Connect.
    @Published private(set) var stopFailed = false

    /// Set by AppState so the manager can refresh the public IP/flag on
    /// connect/disconnect.
    weak var networkMonitor: NetworkMonitor? {
        didSet { observeTunnels() }
    }
    private var tunnelsObservation: AnyCancellable?
    private var untrackedTunnelCheck: Task<Void, Never>?
    /// System VPN services followed through SystemConfiguration, by name.
    private var nativeWatchers: [String: NativeVPNWatcher] = [:]
    /// Tunnel interfaces up before a system VPN was started, to tell which one
    /// it brought up.
    private var tunnelsBeforeNativeStart: Set<String> = []
    /// A system VPN that was connected outside NetFluss (System Settings, the
    /// menu bar). Quitting NetFluss leaves that one alone.
    private var nativeConnectedElsewhere = false

    private let helper: PrivilegedHelperManager
    private let store: VPNProfileStore
    private let credentialStore: VPNCredentialStore
    /// Helper-side handle of the running bundled-binary tunnel (if any).
    private var activeTunnelHandle: String?
    /// Management-interface driver for the active OpenVPN tunnel.
    private var ovpnClient: OpenVPNManagementClient?
    /// NEVPNManager-backed IKEv2 controller; `activeIKEv2` gates its status
    /// notifications to the current connection.
    private let ikev2Controller = IKEv2VPNController()
    private var activeIKEv2 = false
    /// Bumped whenever the wanted connection changes, so a backend start that
    /// finishes after the user cancelled can tell it is no longer wanted.
    private var connectAttempt: UInt64 = 0
    /// Keychain answers for `hasStoredCredentials`, which views read while drawing.
    private var credentialPresence: [UUID: Bool] = [:]

    /// Auto-reconnect: when a profile with `options.autoReconnect` drops
    /// unexpectedly, we re-dispatch the connection with exponential backoff
    /// instead of going to a terminal state. `reconnectAttempts` resets on a
    /// successful (re)connect and on a user-initiated connect/disconnect.
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempts = 0
    private static let maxReconnectAttempts = 10
    /// Liveness poll for WireGuard, which has no control-channel drop signal —
    /// we watch the tunnel interface and treat its disappearance as a drop.
    private var wgMonitorTask: Task<Void, Never>?
    /// IKEv2 initial-connect retries. NEVPNManager frequently drops the very
    /// first start right after (re)configuring the tunnel; a retry succeeds. We
    /// retry the initial connect automatically (independent of auto-reconnect),
    /// which is why a manual second attempt "just works".
    private var ikev2InitialRetries = 0
    private static let maxIKEv2InitialRetries = 3
    /// A tunnel up at least this long counts as a real session; a drop sooner is
    /// treated as an initial-connect failure (and auto-retried).
    private static let ikev2StableThreshold: TimeInterval = 20

    init(
        helper: PrivilegedHelperManager = .shared,
        store: VPNProfileStore = VPNProfileStore(),
        credentialStore: VPNCredentialStore = VPNCredentialStore()
    ) {
        self.helper = helper
        self.store = store
        self.credentialStore = credentialStore
        self.profiles = (try? store.load()) ?? []
        ikev2Controller.onStatusChange = { [weak self] status in
            self?.handleIKEv2Status(status)
        }
        refreshNativeWatchers()
    }

    // MARK: - Profile management

    /// Import an OpenVPN config (single `.ovpn`, folder, or `.zip`) into a new
    /// profile. The raw files are copied into the profile's directory and each
    /// `.ovpn` becomes a selectable server. Optional `name` overrides the
    /// suggested name derived from the source.
    @discardableResult
    func importOpenVPNProfile(from source: URL, name: String? = nil) throws -> (profile: VPNProfile, warnings: [String]) {
        let result = try VPNConfigImporter.importOpenVPN(from: source)
        let id = UUID()
        try store.writeConfigFiles(result.files, profileID: id)
        let profile = VPNProfile(
            id: id,
            name: name ?? result.suggestedName,
            kind: .openVPN,
            configFileName: result.primaryFileName,
            servers: result.endpoints,
            requiresCredentials: result.requiresCredentials
        )
        profiles.append(profile)
        try store.save(profiles)
        return (profile, result.warnings)
    }

    func hasStoredCredentials(_ profile: VPNProfile) -> Bool {
        if let known = credentialPresence[profile.id] { return known }
        let present = credentialStore.load(account: profile.keychainAccount) != nil
        credentialPresence[profile.id] = present
        return present
    }

    /// Import a WireGuard config (single `.conf`, folder, or `.zip`) into a new
    /// profile. Each `.conf` becomes a selectable server.
    @discardableResult
    func importWireGuardProfile(from source: URL, name: String? = nil) throws -> VPNProfile {
        let result = try VPNConfigImporter.importWireGuard(from: source)
        let id = UUID()
        try store.writeConfigFiles(result.files, profileID: id)
        let profile = VPNProfile(
            id: id,
            name: name ?? result.suggestedName,
            kind: .wireGuard,
            configFileName: result.primaryFileName,
            servers: result.endpoints,
            requiresCredentials: false
        )
        profiles.append(profile)
        try store.save(profiles)
        return profile
    }

    /// Create an IKEv2 profile managed via NEVPNManager. The username/password are
    /// stored in NetFluss's own Keychain; at connect time the password is read back
    /// and passed directly to the connection (see `startIKEv2`). We do NOT rely on
    /// a `passwordReference` because the macOS IKEv2 EAP path ignores it and would
    /// prompt for the password on every connect.
    @discardableResult
    func addIKEv2Profile(name: String, server: String, remoteID: String, username: String, password: String) -> VPNProfile {
        let profile = VPNProfile(
            name: name,
            kind: .ikev2,
            configFileName: "",
            servers: [],
            requiresCredentials: true,
            ikev2Server: server,
            ikev2RemoteID: remoteID,
            ikev2Username: username
        )
        credentialStore.save(account: profile.keychainAccount, username: username, password: password)
        credentialPresence[profile.id] = nil
        profiles.append(profile)
        try? store.save(profiles)
        return profile
    }

    /// macOS-native VPN services (IKEv2/IPsec/L2TP) configured in System Settings
    /// or installed from a .mobileconfig.
    func nativeServices() -> [NativeVPN.Service] { NativeVPN.list() }

    /// Create an `.ikev2` profile that controls an existing native VPN service.
    @discardableResult
    func addNativeProfile(service: NativeVPN.Service) -> VPNProfile {
        if let existing = profiles.first(where: { $0.nativeServiceName == service.name }) { return existing }
        let profile = VPNProfile(
            name: service.name,
            kind: .ikev2,
            configFileName: "",
            servers: [],
            nativeServiceName: service.name
        )
        profiles.append(profile)
        try? store.save(profiles)
        return profile
    }

    /// Store (or clear) the username/password for a profile in the Keychain.
    func setCredentials(for profile: VPNProfile, username: String?, password: String?) {
        credentialPresence[profile.id] = nil
        if username == nil && password == nil {
            credentialStore.delete(account: profile.keychainAccount)
        } else {
            credentialStore.save(account: profile.keychainAccount, username: username, password: password)
        }
    }

    func deleteProfile(_ profile: VPNProfile) {
        if status.profileID == profile.id { disconnect() }
        credentialStore.delete(account: profile.keychainAccount)
        credentialPresence[profile.id] = nil
        profiles.removeAll { $0.id == profile.id }
        try? store.removeProfileDirectory(profile.id)
        try? store.save(profiles)
    }

    // MARK: Settings profile transfer

    func configFiles(for profile: VPNProfile) throws -> [VPNConfigImporter.ConfigFile] {
        try store.readConfigFiles(profileID: profile.id)
    }

    func storedCredentials(for profile: VPNProfile) -> VPNCredentialStore.Credentials? {
        credentialStore.load(account: profile.keychainAccount)
    }

    /// Adds a profile from a settings import, or replaces the one with its id
    /// (files as a whole). A profile that is connected right now is left alone.
    func storeImportedProfile(_ profile: VPNProfile, files: [VPNConfigImporter.ConfigFile],
                              credentials: VPNCredentialStore.Credentials?) throws {
        if status.profileID == profile.id, status.state.isActive || status.state.isBusy {
            throw VPNImportError.connected
        }
        try store.removeProfileDirectory(profile.id)
        if !files.isEmpty {
            try store.writeConfigFiles(files, profileID: profile.id)
        }
        if let credentials {
            credentialStore.save(account: profile.keychainAccount, username: credentials.username, password: credentials.password)
        }
        credentialPresence[profile.id] = nil
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[index] = profile
        } else {
            profiles.append(profile)
        }
        try store.save(profiles)
    }

    enum VPNImportError: Error, LocalizedError {
        case connected

        var errorDescription: String? {
            L10n.text("Disconnect it first, then import again.")
        }
    }

    func update(_ profile: VPNProfile) {
        guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[idx] = profile
        try? store.save(profiles)
    }

    func rename(_ profile: VPNProfile, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var p = profiles.first(where: { $0.id == profile.id }), p.name != trimmed else { return }
        p.name = trimmed
        update(p)
    }

    func selectServer(_ index: Int, for profile: VPNProfile) {
        guard var p = profiles.first(where: { $0.id == profile.id }) else { return }
        p.selectedServerIndex = index
        update(p)
    }

    /// Move a profile one slot up or down. The stored order drives both the
    /// Preferences list and the popover's profile dropdown.
    func moveProfile(_ profile: VPNProfile, up: Bool) {
        guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        let target = up ? idx - 1 : idx + 1
        guard profiles.indices.contains(target) else { return }
        profiles.swapAt(idx, target)
        try? store.save(profiles)
    }

    /// Reorder profiles from a SwiftUI `onMove` (kept for List-based callers).
    func moveProfiles(fromOffsets source: IndexSet, toOffset destination: Int) {
        profiles.move(fromOffsets: source, toOffset: destination)
        try? store.save(profiles)
    }

    /// Enable/disable automatic reconnection for a profile.
    func setAutoReconnect(_ enabled: Bool, for profile: VPNProfile) {
        guard var p = profiles.first(where: { $0.id == profile.id }),
              p.options.autoReconnect != enabled else { return }
        p.options.autoReconnect = enabled
        update(p)
    }

    /// Enable/disable connect-on-launch. Only one profile can auto-connect (a
    /// single tunnel is active at a time), so enabling it clears the flag on the
    /// others.
    func setConnectOnLaunch(_ enabled: Bool, for profile: VPNProfile) {
        var changed = false
        for i in profiles.indices {
            let want = profiles[i].id == profile.id ? enabled : (enabled ? false : profiles[i].options.connectOnLaunch)
            if profiles[i].options.connectOnLaunch != want {
                profiles[i].options.connectOnLaunch = want
                changed = true
            }
        }
        if changed { try? store.save(profiles) }
    }

    /// Connect the profile marked connect-on-launch, if any. Called once at app
    /// startup. A no-op if a tunnel is already active. Deferred a few seconds so
    /// the network stack / VPN subsystem is ready (an immediate connect at launch
    /// is unreliable, especially for IKEv2).
    func connectOnLaunchIfNeeded() {
        Task { [weak self] in
            await self?.stopOrphanedTunnels()
            guard let profile = self?.profiles.first(where: { $0.options.connectOnLaunch }) else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !self.status.state.isActive,
                  self.profiles.contains(where: { $0.id == profile.id }) else { return }
            self.connect(profile)
        }
    }

    /// Stop tunnels left by a run of NetFluss that crashed. A root tunnel this
    /// process knows nothing about shows as "not connected" and can't be stopped
    /// from the UI, and connect-on-launch would start a second one beside it.
    ///
    /// Only asks an already-enabled helper with profiles to look after: reaching
    /// the helper registers it, which must not happen just because the app
    /// launched.
    private func stopOrphanedTunnels() async {
        guard !profiles.isEmpty, !status.state.isActive, await helper.isEnabled else { return }
        guard let result = await helper.stopOrphanedVPNTunnels(owner: NSUserName()), result.success else { return }
        let stopped = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if stopped != "0" { VPNDiagnosticsLog.shared.log("Stopped \(stopped) tunnel(s) left by an earlier run") }
    }

    /// The bundled OpenVPN and WireGuard tools are built for macOS 14: the last
    /// builds for macOS 13 are stuck on OpenSSL 3.5.2. IKEv2 and system VPNs use
    /// macOS's own client, so they still work on 13.
    nonisolated static func supportsBundledTools(on version: OperatingSystemVersion) -> Bool {
        version.majorVersion >= 14
    }

    nonisolated static var bundledToolsSupported: Bool {
        supportsBundledTools(on: ProcessInfo.processInfo.operatingSystemVersion)
    }

    /// Whether quitting has anything to take down.
    var hasActiveConnection: Bool {
        status.state.isActive || activeTunnelHandle != nil || activeIKEv2 || ovpnClient != nil
    }

    /// Take the connection down before the app exits. Nothing else can: without
    /// the app there is no way to control a tunnel still running as root, and the
    /// next launch would not know about it.
    func prepareForTermination() async {
        guard hasActiveConnection else { return }
        connectAttempt &+= 1
        cancelPendingReconnect()
        stopWireGuardMonitor()
        await networkMonitor?.restoreVPNDNSAndWait()
        ovpnClient?.disconnect()

        if let handle = activeTunnelHandle {
            _ = await helper.stopVPNTunnel(handle: handle)
            activeTunnelHandle = nil
        } else if let profileID = status.profileID,
                  let profile = profiles.first(where: { $0.id == profileID }),
                  profile.kind == .ikev2 {
            if profile.ikev2Server != nil {
                ikev2Controller.disconnect()
                activeIKEv2 = false
            } else if let service = profile.nativeServiceName, !nativeConnectedElsewhere {
                _ = await ProcessRunner.offloaded { NativeVPN.stop(service) }
            }
        }
        ovpnClient?.close()
        ovpnClient = nil
        status = .idle
    }

    /// Enable/disable applying the profile's own DNS servers while connected.
    func setUseProfileDNS(_ enabled: Bool, for profile: VPNProfile) {
        guard var p = profiles.first(where: { $0.id == profile.id }),
              p.options.useProfileDNS != enabled else { return }
        p.options.useProfileDNS = enabled
        update(p)
    }

    /// Set the DNS preset (by id) applied while connected when useProfileDNS.
    func setProfileDNSPreset(_ presetID: String?, for profile: VPNProfile) {
        guard var p = profiles.first(where: { $0.id == profile.id }) else { return }
        p.options.dnsPresetID = presetID
        update(p)
    }

    // MARK: - Connection

    func connect(_ profile: VPNProfile, server: VPNServerEndpoint? = nil) {
        guard !status.state.isActive else { return }
        cancelPendingReconnect()
        reconnectAttempts = 0
        ikev2InitialRetries = 0
        let endpoint = server ?? profile.selectedServer
        let defaults = UserDefaults.standard
        VPNDiagnosticsLog.shared.log("Connect requested: \"\(profile.name)\" [\(profile.kind.rawValue)] server=\(endpoint?.label ?? "-")")
        VPNDiagnosticsLog.shared.logEnvironment(
            registeredHelperPath: defaults.string(forKey: PrivilegedHelperManager.registeredHelperBundlePathKey),
            registeredHelperVersion: defaults.integer(forKey: PrivilegedHelperManager.registeredHelperVersionKey)
        )
        dispatchConnect(profile, endpoint: endpoint, reconnecting: false)
    }

    /// Start the backend for a profile. Shared by the user-facing `connect` and
    /// the auto-reconnect loop; `reconnecting` only affects the displayed state.
    private func dispatchConnect(_ profile: VPNProfile, endpoint: VPNServerEndpoint?, reconnecting: Bool) {
        connectAttempt &+= 1
        let attempt = connectAttempt
        nativeConnectedElsewhere = false
        status = VPNRuntimeStatus(state: reconnecting ? .reconnecting : .connecting,
                                  profileID: profile.id, serverID: endpoint?.id)
        Task { [weak self] in
            guard let self else { return }
            // One connection at a time: whatever ran before goes first. Starting
            // over a live tunnel lost the only handle to it, and its utun stayed
            // up behind a profile reading "Not connected" (issue #68).
            await self.clearPreviousTunnels()
            guard attempt == self.connectAttempt else { return }
            switch profile.kind {
            case .openVPN, .wireGuard:
                await self.startBundledTunnel(profile, endpoint: endpoint)
            case .ikev2:
                if profile.ikev2Server != nil {
                    await self.startIKEv2(profile)        // NEVPNManager
                } else {
                    await self.startNativeTunnel(profile) // legacy scutil service
                }
            }
        }
    }

    func disconnect() {
        // Proceed if we're actively connected OR a backend is still lingering: a
        // tunnel can outlive an `.failed` state (e.g. a WireGuard utun that stayed
        // up), and the user must still be able to tear it down. Without this,
        // disconnect() no-ops from `.failed` and orphans the tunnel + temp config.
        guard hasActiveConnection else { return }
        // A deliberate disconnect ends any auto-reconnect cycle.
        connectAttempt &+= 1
        cancelPendingReconnect()
        stopWireGuardMonitor()
        reconnectAttempts = 0
        ikev2InitialRetries = 0
        networkMonitor?.restoreVPNDNS()
        let previous = status
        status.state = .disconnecting

        // Ask openvpn to exit cleanly over the management socket first.
        ovpnClient?.disconnect()

        Task { [weak self] in
            guard let self else { return }
            if let handle = self.activeTunnelHandle {
                // Give the clean shutdown a moment, then ensure the process is gone.
                try? await Task.sleep(nanoseconds: 500_000_000)
                let stop = await self.helper.stopVPNTunnel(handle: handle)
                guard let stop, stop.success else {
                    // Saying "Not connected" here is how a tunnel ends up up and
                    // unexplained. Keep the handle so Disconnect can try again.
                    let reason = stop.map { $0.stderr.isEmpty ? $0.stdout : $0.stderr } ?? "no reply from the helper"
                    VPNDiagnosticsLog.shared.log("Disconnect (\(handle)) FAILED: \(reason.isEmpty ? "unknown" : reason)")
                    self.ovpnClient?.close()
                    self.ovpnClient = nil
                    self.stopFailed = true
                    self.status.state = .failed(L10n.text("NetFluss couldn't stop the VPN tunnel, so it may still be up. Try Disconnect again."))
                    return
                }
                VPNDiagnosticsLog.shared.log("Disconnected \(handle)")
                self.activeTunnelHandle = nil
                // Anything else this user's helper still runs is a leftover.
                await self.stopOrphanedTunnelsNow(reason: "after disconnecting")
            } else if let profileID = previous.profileID,
                      let profile = self.profiles.first(where: { $0.id == profileID }),
                      profile.kind == .ikev2 {
                if profile.ikev2Server != nil {
                    self.ikev2Controller.disconnect()   // NEVPNManager; status flows via handleIKEv2Status
                    self.activeIKEv2 = false
                } else if let service = profile.nativeServiceName {
                    _ = await ProcessRunner.offloaded { NativeVPN.stop(service) }
                }
            }
            self.ovpnClient?.close()
            self.ovpnClient = nil
            self.stopFailed = false
            self.nativeConnectedElsewhere = false
            self.status = .idle
            self.refreshPublicIP()
        }
    }

    // MARK: - Leftover tunnels

    /// Stop the tunnel this manager last ran, and any other the helper still
    /// runs for this user, before a new connection starts.
    private func clearPreviousTunnels() async {
        ovpnClient?.close()
        ovpnClient = nil
        stopWireGuardMonitor()
        if let handle = activeTunnelHandle {
            let stop = await helper.stopVPNTunnel(handle: handle)
            VPNDiagnosticsLog.shared.log(stop?.success == true
                ? "Stopped the previous tunnel \(handle) before connecting"
                : "Could not stop the previous tunnel \(handle) before connecting")
            activeTunnelHandle = nil
        }
        stopFailed = false
        await stopOrphanedTunnelsNow(reason: "before connecting")
    }

    /// Ask the helper to stop every tunnel it runs for this user. Only while no
    /// tunnel is tracked here: it can't tell a wanted one from a leftover.
    private func stopOrphanedTunnelsNow(reason: String) async {
        guard activeTunnelHandle == nil, await helper.isEnabled else { return }
        guard let result = await helper.stopOrphanedVPNTunnels(owner: NSUserName()), result.success else { return }
        let stopped = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stopped.isEmpty, stopped != "0" {
            VPNDiagnosticsLog.shared.log("Stopped \(stopped) leftover tunnel(s) \(reason)")
        }
    }

    /// Nothing is running or starting here, so any tunnel the helper runs for
    /// this user is one this app lost track of.
    private var isQuiet: Bool {
        !status.state.isActive && status.state != .disconnecting
            && activeTunnelHandle == nil && ovpnClient == nil && !activeIKEv2
    }

    private func observeTunnels() {
        tunnelsObservation = networkMonitor?.$vpnTunnels
            .removeDuplicates()
            .sink { [weak self] tunnels in
                Task { @MainActor in self?.tunnelsChanged(tunnels) }
            }
    }

    /// A tunnel came up or went away while nothing is connected here: if the
    /// helper says one of them is ours, stop it. Same as at launch, but without
    /// waiting for the next launch to notice.
    private func tunnelsChanged(_ tunnels: Set<String>) {
        guard !tunnels.isEmpty, isQuiet else { return }
        untrackedTunnelCheck?.cancel()
        untrackedTunnelCheck = Task { [weak self] in
            // Let a stop that is still in flight finish first.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, self.isQuiet, await self.helper.isEnabled else { return }
            let attempt = self.connectAttempt
            guard let list = await self.helper.listVPNTunnels(owner: NSUserName()), list.success else { return }
            let handles = list.stdout.split(whereSeparator: \.isNewline).map(String.init)
            for handle in handles {
                // A connect started meanwhile owns whatever it brings up.
                guard attempt == self.connectAttempt, self.isQuiet else { return }
                let stop = await self.helper.stopVPNTunnel(handle: handle)
                VPNDiagnosticsLog.shared.log(stop?.success == true
                    ? "Stopped tunnel \(handle), left running with no connection in NetFluss"
                    : "Could not stop tunnel \(handle), left running with no connection in NetFluss")
            }
        }
    }

    /// A failed connection leaves nothing running: an openvpn kept alive behind
    /// "Failed" holds its utun up, which reads as a VPN that never went away.
    private func releaseFailedTunnel() {
        guard let handle = activeTunnelHandle else { return }
        activeTunnelHandle = nil
        ovpnClient?.close()
        ovpnClient = nil
        let helper = self.helper
        Task {
            let stop = await helper.stopVPNTunnel(handle: handle)
            if stop?.success != true {
                VPNDiagnosticsLog.shared.log("Could not stop the failed tunnel \(handle)")
            }
        }
    }

    // MARK: - Backends

    private func startBundledTunnel(_ profile: VPNProfile, endpoint: VPNServerEndpoint?) async {
        guard Self.bundledToolsSupported else {
            status.state = .failed(L10n.text("OpenVPN and WireGuard need macOS 14 or later. IKEv2 and system VPNs still work."))
            return
        }
        let configPath = store.configPath(for: profile, endpoint: endpoint)
        let socketPath = Self.managementSocketPath(for: profile)
        let attempt = connectAttempt

        let result = await helper.startVPNTunnel(
            kind: profile.kind.rawValue,
            configPath: configPath,
            managementSocketPath: socketPath,
            socketOwner: NSUserName()
        )

        // WireGuard can take a while to come up. If the user cancelled meanwhile,
        // this tunnel is unwanted and nothing else knows about it.
        guard attempt == connectAttempt else {
            if let result, result.success {
                let handle = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                _ = await helper.stopVPNTunnel(handle: handle)
            }
            return
        }

        guard let result, result.success else {
            let reason = result?.stderr ?? L10n.text("Could not start the VPN helper.")
            VPNDiagnosticsLog.shared.log("Helper start FAILED (\(profile.kind.rawValue)): \(reason)")
            captureToolLog(for: profile)
            status.state = .failed(reason)
            return
        }
        activeTunnelHandle = result.stdout   // helper returns the handle in stdout
        VPNDiagnosticsLog.shared.log("Helper started \(profile.kind.rawValue), handle=\(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))")

        guard profile.kind == .openVPN else {
            // WireGuard: wg-quick brought the tunnel up synchronously, so a
            // successful helper reply means we're connected.
            let iface = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            captureToolLog(for: profile)   // record the full wg-quick output either way
            status.state = .connected
            status.connectedSince = Date()
            status.tunnelInterface = iface
            status.assignedIP = wireGuardAddress(for: profile, endpoint: endpoint)
            reconnectAttempts = 0
            VPNDiagnosticsLog.shared.log("WireGuard connected: interface=\(iface)")
            startWireGuardMonitor(interface: iface, profileID: profile.id)
            refreshPublicIP()
            applyWireGuardDNS(profile, endpoint: endpoint)
            return
        }

        let client = OpenVPNManagementClient(socketPath: socketPath)
        // Capture the store + account (both Sendable) so the provider can read
        // the Keychain from the client's background queue without the MainActor.
        let credentialStore = self.credentialStore
        let account = profile.keychainAccount
        client.credentialsProvider = { _ in
            guard let creds = credentialStore.load(account: account) else { return nil }
            return (username: creds.username, password: creds.password)
        }
        client.onEvent = { [weak self] event in
            Task { @MainActor in self?.handleOpenVPNEvent(event) }
        }
        ovpnClient = client
        client.connect()
    }

    private func handleOpenVPNEvent(_ event: OpenVPNManagementClient.Event) {
        switch event {
        case .state(let state, let assignedIP):
            switch state {
            case "CONNECTED":
                VPNDiagnosticsLog.shared.log("OpenVPN connected\(assignedIP.map { " (\($0))" } ?? "")")
                status.state = .connected
                if status.connectedSince == nil { status.connectedSince = Date() }
                if let assignedIP {
                    status.assignedIP = assignedIP
                    // The management state names no device; the address finds it.
                    status.tunnelInterface = VPNDetector.snapshot().tunnels.first { $0.value == assignedIP }?.key
                }
                reconnectAttempts = 0    // a good connection clears the backoff
                refreshPublicIP()
                applyProfileDNSIfNeeded(status.profileID)
            case "RECONNECTING":
                status.state = .reconnecting
            case "EXITING":
                handleUnexpectedStop()
            default:
                if status.state == .idle { status.state = .connecting }
            }
        case .byteCount(let inBytes, let outBytes):
            status.bytesIn = inBytes
            status.bytesOut = outBytes
        case .needCredentials:
            status.state = .failed(L10n.text("This VPN needs a username and password. Add them in the profile's settings and reconnect."))
            releaseFailedTunnel()
        case .authFailed(let message):
            failWithReason(message)
        case .disconnected:
            handleUnexpectedStop()
        case .log:
            break
        }
    }

    /// Refresh the public IP + country flag now and again shortly after, since
    /// routes/DNS can take a moment to settle right after the tunnel comes up
    /// (and to restore the real IP after disconnect).
    private func refreshPublicIP() {
        networkMonitor?.forceRefreshExternalIP()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            self?.networkMonitor?.forceRefreshExternalIP()
        }
    }

    /// Apply the profile's own DNS servers once it's connected (if enabled). The
    /// prior resolver config is restored on disconnect/drop via restoreVPNDNS().
    private func applyProfileDNSIfNeeded(_ profileID: UUID?) {
        guard let profileID,
              let profile = profiles.first(where: { $0.id == profileID }),
              profile.options.useProfileDNS,
              let presetID = profile.options.dnsPresetID,
              let preset = NetworkMonitor.allDNSPresets().first(where: { $0.id == presetID }),
              !preset.servers.isEmpty, !preset.isEncrypted else { return }
        networkMonitor?.applyVPNDNS(preset.servers)
    }

    /// Apply DNS for a WireGuard tunnel ourselves (the helper strips `DNS` from the
    /// config so wg-quick can't spawn its orphan-prone DNS monitor — issue #48).
    /// A user-selected preset wins; otherwise the config's own `DNS` servers are
    /// applied via the restorable path. Restored on disconnect/drop.
    private func applyWireGuardDNS(_ profile: VPNProfile, endpoint: VPNServerEndpoint?) {
        if profile.options.useProfileDNS,
           let presetID = profile.options.dnsPresetID,
           let preset = NetworkMonitor.allDNSPresets().first(where: { $0.id == presetID }),
           !preset.servers.isEmpty, !preset.isEncrypted {
            networkMonitor?.applyVPNDNS(preset.servers)
            return
        }
        let dns = wireGuardConfigDNS(for: profile, endpoint: endpoint)
        if !dns.isEmpty { networkMonitor?.applyVPNDNS(dns) }
    }

    /// The `[Interface]` `DNS =` servers from a WireGuard config (IPs only; search
    /// domains are ignored). Empty if none.
    private func wireGuardConfigDNS(for profile: VPNProfile, endpoint: VPNServerEndpoint?) -> [String] {
        let path = store.configPath(for: profile, endpoint: endpoint)
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        for raw in text.split(whereSeparator: \.isNewline) {
            let parts = raw.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].caseInsensitiveCompare("DNS") == .orderedSame else { continue }
            return parts[1].split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdefABCDEF.:").inverted) == nil }
        }
        return []
    }

    /// openvpn stopped on its own (failed to connect, or an established tunnel
    /// dropped). Surface the real reason from its log instead of silently
    /// returning to "Not connected".
    private func handleUnexpectedStop() {
        if case .failed = status.state { return }          // already have a reason
        networkMonitor?.restoreVPNDNS()                    // tunnel DNS is unreachable now
        if status.state == .disconnecting || status.state == .idle {
            status = VPNRuntimeStatus(state: .idle, profileID: status.profileID)
            return
        }
        // Unexpected drop (or a failed reconnect attempt): retry if the profile
        // opted in, otherwise surface the failure.
        if scheduleReconnectIfEnabled(profileID: status.profileID) { return }
        failWithReason(L10n.text("The VPN connection stopped."))
    }

    /// Set a provisional failure, then refine it with the real reason read from
    /// openvpn's (root-owned) log via the helper.
    private func failWithReason(_ base: String) {
        VPNDiagnosticsLog.shared.log("VPN failed: \(base)")
        status.state = .failed(base)
        releaseFailedTunnel()
        guard let profileID = status.profileID,
              let profile = profiles.first(where: { $0.id == profileID }) else { return }
        let logPath = Self.managementLogPath(for: profile)
        Task { [weak self] in
            guard let self else { return }
            // openvpn writes its own log and the helper appends the process's
            // captured stderr on exit; both can land a beat after we give up on
            // the management socket, so retry briefly before settling for the
            // generic message.
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(nanoseconds: 400_000_000) }
                let result = await self.helper.readVPNLog(path: logPath)
                // Only refine if we're still showing the failure for this attempt.
                guard self.status.profileID == profileID, case .failed = self.status.state else { return }
                if let log = result?.stdout, !log.isEmpty, let summary = Self.summarizeLog(log) {
                    VPNDiagnosticsLog.shared.logBlock("openvpn log", log)
                    self.status.state = .failed(summary)
                    return
                }
            }
        }
    }

    /// Read the helper-written tunnel log (openvpn stderr / wg-quick output) and
    /// append it to the VPN diagnostics log, so a user can send us exactly what
    /// the bundled tool did — success or failure.
    private func captureToolLog(for profile: VPNProfile) {
        let logPath = Self.managementLogPath(for: profile)
        Task { [weak self] in
            guard let self else { return }
            // wg-quick's log is written synchronously before the helper replies;
            // a short retry covers the openvpn case where it lands a beat later.
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(nanoseconds: 300_000_000) }
                if let log = await self.helper.readVPNLog(path: logPath)?.stdout, !log.isEmpty {
                    VPNDiagnosticsLog.shared.logBlock("\(profile.kind.rawValue) tool log", log)
                    return
                }
            }
        }
    }

    /// Pull the most telling line(s) out of an openvpn log tail.
    private static func summarizeLog(_ log: String) -> String? {
        let lines = log.split(whereSeparator: \.isNewline).map(String.init)
        let notable = lines.filter {
            let l = $0.lowercased()
            return l.contains("error") || l.contains("fatal") || l.contains("cannot")
                || l.contains("failed") || l.contains("must define") || l.contains("auth_")
        }
        let chosen = notable.isEmpty ? Array(lines.suffix(1)) : Array(notable.suffix(2))
        // Strip openvpn's leading timestamp for brevity.
        let cleaned = chosen.map { line -> String in
            let parts = line.split(separator: " ", maxSplits: 2)
            return parts.count == 3 && parts[0].allSatisfy({ $0.isNumber || $0 == "-" }) ? String(parts[2]) : line
        }
        let joined = cleaned.joined(separator: " — ")
        return joined.isEmpty ? nil : joined
    }

    private func startIKEv2(_ profile: VPNProfile) async {
        guard let server = profile.ikev2Server,
              let remoteID = profile.ikev2RemoteID,
              let username = profile.ikev2Username else {
            status.state = .failed(L10n.text("This IKEv2 profile is missing its server settings."))
            return
        }
        // Read the password back from our own Keychain and pass it to the
        // connection directly — macOS ignores a stored passwordReference for
        // IKEv2 EAP (it would prompt every connect).
        guard let password = credentialStore.load(account: profile.keychainAccount)?.password,
              !password.isEmpty else {
            status.state = .failed(L10n.text("The VPN password isn't stored — remove the profile and add it again."))
            return
        }
        let attempt = connectAttempt
        activeIKEv2 = true
        do {
            try await ikev2Controller.connect(
                name: profile.name, server: server, remoteID: remoteID,
                username: username, password: password
            )
            // Connection progress arrives via handleIKEv2Status.
            if attempt != connectAttempt { ikev2Controller.disconnect() }
        } catch {
            activeIKEv2 = false
            status.state = .failed(error.localizedDescription)
        }
    }

    private func handleIKEv2Status(_ status: NEVPNStatus) {
        guard activeIKEv2 else { return }
        switch status {
        case .connecting:
            self.status.state = .connecting
        case .connected:
            self.status.state = .connected
            if self.status.connectedSince == nil { self.status.connectedSince = Date() }
            reconnectAttempts = 0
            // Note: ikev2InitialRetries is NOT reset here — a brief connect that
            // immediately drops shouldn't refill the retry budget (that would
            // loop). It resets on a stable drop and on user connect/disconnect.
            refreshPublicIP()
            applyProfileDNSIfNeeded(self.status.profileID)
        case .reasserting:
            self.status.state = .reconnecting
        case .disconnecting:
            self.status.state = .disconnecting
        case .disconnected, .invalid:
            activeIKEv2 = false
            networkMonitor?.restoreVPNDNS()
            let profileID = self.status.profileID
            let isInvalid = (status == .invalid)
            let serverID = self.status.serverID
            // A tunnel that was only up briefly (or never) is an initial-connect
            // failure, not an established drop — even if it flashed "connected".
            let connectedFor = self.status.connectedSince.map { Date().timeIntervalSince($0) }
            let wasStablyConnected = (connectedFor ?? 0) >= Self.ikev2StableThreshold
            if wasStablyConnected { ikev2InitialRetries = 0 }
            // Surface why it dropped (auth/config/etc.) rather than silently idling.
            ikev2Controller.fetchLastError { [weak self] reason, code in
                guard let self else { return }
                let retryable = !isInvalid && Self.ikev2DropIsRetryable(code)
                // Initial-connect quirk: NEVPNManager often drops the first start(s)
                // right after (re)configuring; a retry succeeds. Retry the initial
                // connect automatically, regardless of the auto-reconnect option,
                // so the user doesn't have to press Connect twice.
                if retryable, !wasStablyConnected,
                   self.ikev2InitialRetries < Self.maxIKEv2InitialRetries,
                   let profileID,
                   let profile = self.profiles.first(where: { $0.id == profileID }),
                   profile.kind == .ikev2, profile.ikev2Server != nil {
                    self.ikev2InitialRetries += 1
                    self.scheduleIKEv2InitialRetry(profile, serverID: serverID)
                    return
                }
                // A stable tunnel dropped, or initial retries ran out — fall back
                // to auto-reconnect if the profile opted in (bounded, with backoff).
                if retryable, self.scheduleReconnectIfEnabled(profileID: profileID) {
                    return
                }
                self.status = VPNRuntimeStatus(state: reason.map { .failed($0) } ?? .idle, profileID: profileID)
                self.refreshPublicIP()
            }
        @unknown default:
            break
        }
    }

    /// Re-attempt an IKEv2 connect after the first start dropped immediately (a
    /// common NEVPNManager quirk). The UI stays in "Connecting…" while waiting so
    /// the retry is invisible to the user.
    private func scheduleIKEv2InitialRetry(_ profile: VPNProfile, serverID: UUID?) {
        cancelPendingReconnect()
        status = VPNRuntimeStatus(state: .connecting, profileID: profile.id, serverID: serverID)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled,
                  self.status.profileID == profile.id, self.status.state == .connecting else { return }
            await self.startIKEv2(profile)
        }
    }

    // MARK: - Auto-reconnect

    /// Schedule a reconnect for the profile if it has auto-reconnect enabled and
    /// we haven't exhausted the attempt budget. Returns true when a reconnect was
    /// scheduled (the caller should then NOT set a terminal state). Sets the
    /// status to `.reconnecting` while waiting.
    private func scheduleReconnectIfEnabled(profileID: UUID?) -> Bool {
        guard let profileID,
              let profile = profiles.first(where: { $0.id == profileID }),
              profile.options.autoReconnect,
              reconnectAttempts < Self.maxReconnectAttempts else { return false }

        let attempt = reconnectAttempts
        reconnectAttempts += 1
        cancelPendingReconnect()
        stopWireGuardMonitor()
        let delay = Self.reconnectDelay(attempt: attempt)
        let serverID = status.serverID
        status = VPNRuntimeStatus(state: .reconnecting, profileID: profileID, serverID: serverID)

        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            // Bail if the user disconnected or switched away while we waited.
            guard self.status.profileID == profileID, self.status.state == .reconnecting,
                  let profile = self.profiles.first(where: { $0.id == profileID }) else { return }
            // Clean up any lingering bundled-tunnel process before restarting it
            // (e.g. a WireGuard helper whose interface vanished but didn't exit).
            if profile.kind == .openVPN || profile.kind == .wireGuard {
                if let handle = self.activeTunnelHandle {
                    _ = await self.helper.stopVPNTunnel(handle: handle)
                    self.activeTunnelHandle = nil
                }
                self.ovpnClient?.close()
                self.ovpnClient = nil
            }
            guard self.status.profileID == profileID, self.status.state == .reconnecting else { return }
            let endpoint = profile.servers.first(where: { $0.id == serverID }) ?? profile.selectedServer
            self.dispatchConnect(profile, endpoint: endpoint, reconnecting: true)
        }
        return true
    }

    private func cancelPendingReconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
    }

    /// Exponential backoff capped at 30 s: 2, 4, 8, 16, 30, 30, …
    private static func reconnectDelay(attempt: Int) -> Double {
        min(30, 2 * pow(2, Double(attempt)))
    }

    /// Whether an IKEv2 disconnect error code is worth retrying. Auth (8), client
    /// certificate (9/10/11) and configuration (4/13) errors are permanent; the
    /// rest (network/server transients, or no error at all) are retryable.
    private static func ikev2DropIsRetryable(_ code: Int?) -> Bool {
        guard let code else { return true }
        switch code {
        case 4, 8, 9, 10, 11, 13: return false
        default: return true
        }
    }

    // MARK: - WireGuard liveness

    /// WireGuard has no control channel, so poll the tunnel interface; if it
    /// disappears while we think we're connected, treat it as an unexpected drop.
    private func startWireGuardMonitor(interface: String, profileID: UUID) {
        stopWireGuardMonitor()
        guard !interface.isEmpty else { return }
        wgMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                guard self.status.profileID == profileID, self.status.state == .connected else { return }
                if !Self.interfaceExists(interface) {
                    self.handleWireGuardDrop()
                    return
                }
            }
        }
    }

    private func stopWireGuardMonitor() {
        wgMonitorTask?.cancel()
        wgMonitorTask = nil
    }

    private func handleWireGuardDrop() {
        if case .failed = status.state { return }
        if status.state == .disconnecting || status.state == .idle { return }
        networkMonitor?.restoreVPNDNS()
        if scheduleReconnectIfEnabled(profileID: status.profileID) { return }
        // Tear down any lingering tunnel so a give-up can't orphan a utun device.
        if let handle = activeTunnelHandle {
            let helper = self.helper
            Task { _ = await helper.stopVPNTunnel(handle: handle) }
            activeTunnelHandle = nil
        }
        VPNDiagnosticsLog.shared.log("WireGuard tunnel dropped (interface gone)")
        status.state = .failed(L10n.text("The VPN connection stopped."))
    }

    private static func interfaceExists(_ name: String) -> Bool {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0 else { return true }  // on error, don't declare a drop
        defer { freeifaddrs(addrs) }
        var ptr = addrs
        while let cur = ptr {
            if String(cString: cur.pointee.ifa_name) == name { return true }
            ptr = cur.pointee.ifa_next
        }
        return false
    }

    private func startNativeTunnel(_ profile: VPNProfile) async {
        guard let service = profile.nativeServiceName else {
            status.state = .failed(L10n.text("No system VPN service is associated with this profile."))
            return
        }
        tunnelsBeforeNativeStart = Set(VPNDetector.snapshot().tunnels.keys)
        guard await ProcessRunner.offloaded({ NativeVPN.start(service) }) else {
            status.state = .failed(L10n.text("Could not start the system VPN."))
            return
        }
        // Native connect is asynchronous — poll for the Connected state. The
        // service's watcher usually reports it first.
        for _ in 0..<25 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard status.profileID == profile.id, status.state.isActive else { return }
            if status.state == .connected { return }
            if await ProcessRunner.offloaded({ NativeVPN.status(service) }) == "Connected" {
                markNativeConnected()
                return
            }
        }
        let finalStatus = await ProcessRunner.offloaded { NativeVPN.status(service) }
        status.state = .failed(L10n.format("The system VPN did not connect (%@).", finalStatus))
    }

    private func markNativeConnected() {
        guard status.state != .connected else { return }
        status.state = .connected
        status.connectedSince = Date()
        let added = Set(VPNDetector.snapshot().tunnels.keys).subtracting(tunnelsBeforeNativeStart)
        if added.count == 1 { status.tunnelInterface = added.first }
        refreshPublicIP()
    }

    // MARK: - System VPN status

    /// Follow every system VPN a profile points at. Without this a system VPN
    /// that dropped, or was disconnected in System Settings, kept reading
    /// "Connected" here, and one connected there never showed up (issue #68).
    private func refreshNativeWatchers() {
        let wanted = Set(profiles.compactMap { $0.kind == .ikev2 && $0.ikev2Server == nil ? $0.nativeServiceName : nil })
        for name in nativeWatchers.keys where !wanted.contains(name) {
            nativeWatchers.removeValue(forKey: name)?.invalidate()
        }
        let missing = wanted.subtracting(nativeWatchers.keys)
        guard !missing.isEmpty else { return }
        Task { [weak self] in
            let services = await ProcessRunner.offloaded { NativeVPN.list() }
            guard let self else { return }
            let stillWanted = Set(self.profiles.compactMap {
                $0.kind == .ikev2 && $0.ikev2Server == nil ? $0.nativeServiceName : nil
            })
            for service in services where missing.contains(service.name) && stillWanted.contains(service.name) {
                guard self.nativeWatchers[service.name] == nil, let serviceID = service.serviceID else { continue }
                let name = service.name
                guard let watcher = NativeVPNWatcher(serviceID: serviceID, onChange: { [weak self] state in
                    self?.handleNativeStatus(state, serviceName: name)
                }) else { continue }
                self.nativeWatchers[name] = watcher
                watcher.start()
            }
        }
    }

    private func handleNativeStatus(_ state: NativeVPNWatcher.State, serviceName: String) {
        guard let profile = profiles.first(where: {
            $0.kind == .ikev2 && $0.ikev2Server == nil && $0.nativeServiceName == serviceName
        }) else { return }
        let isCurrent = status.profileID == profile.id
        switch state {
        case .connected:
            if isCurrent, status.state == .connecting || status.state == .reconnecting {
                markNativeConnected()
            } else if isQuiet {
                // A start of ours that outlasted its wait still counts as ours.
                let ours = isCurrent && { if case .failed = status.state { return true }; return false }()
                VPNDiagnosticsLog.shared.log(ours
                    ? "System VPN \"\(serviceName)\" connected late"
                    : "System VPN \"\(serviceName)\" connected outside NetFluss")
                nativeConnectedElsewhere = !ours
                if !ours { tunnelsBeforeNativeStart = [] }
                status = VPNRuntimeStatus(state: .connected, profileID: profile.id)
                status.connectedSince = Date()
                refreshPublicIP()
            }
        case .disconnected:
            guard isCurrent, status.state == .connected else { return }
            VPNDiagnosticsLog.shared.log("System VPN \"\(serviceName)\" disconnected")
            nativeConnectedElsewhere = false
            networkMonitor?.restoreVPNDNS()
            status = VPNRuntimeStatus(state: .idle, profileID: profile.id)
            refreshPublicIP()
        case .connecting, .disconnecting:
            break
        }
    }

    /// Parse the local [Interface] Address from a WireGuard config for display.
    private func wireGuardAddress(for profile: VPNProfile, endpoint: VPNServerEndpoint?) -> String? {
        let path = store.configPath(for: profile, endpoint: endpoint)
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].caseInsensitiveCompare("Address") == .orderedSame else { continue }
            let first = parts[1].split(separator: ",").first.map(String.init) ?? parts[1]
            return first.split(separator: "/").first.map(String.init)
        }
        return nil
    }

    /// Unix socket path for the OpenVPN management interface. Kept short to stay
    /// under the ~104-char sockaddr_un limit.
    private static func managementSocketPath(for profile: VPNProfile) -> String {
        let short = profile.id.uuidString.prefix(8)
        return "/tmp/netfluss-vpn-\(short).sock"
    }

    private static func managementLogPath(for profile: VPNProfile) -> String {
        (managementSocketPath(for: profile) as NSString).deletingPathExtension + ".log"
    }
}

// MARK: - Persistence

/// On-disk store: profile metadata as JSON plus per-profile config directories
/// under Application Support. Secrets are NOT stored here (Keychain, next phase).
struct VPNProfileStore {
    private let fileManager = FileManager.default
    private let baseDirectory: URL

    /// `baseDirectory` is for tests, which must not see the user's profiles.
    init(baseDirectory: URL? = nil) {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        self.baseDirectory = baseDirectory ?? appSupport.appendingPathComponent("Netfluss/VPN", isDirectory: true)
    }

    private var profilesFile: URL { baseDirectory.appendingPathComponent("profiles.json") }

    private func profileDirectory(_ id: UUID) -> URL {
        baseDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func load() throws -> [VPNProfile] {
        guard fileManager.fileExists(atPath: profilesFile.path) else { return [] }
        protectBaseDirectory()
        let data = try Data(contentsOf: profilesFile)
        return try JSONDecoder().decode([VPNProfile].self, from: data)
    }

    func save(_ profiles: [VPNProfile]) throws {
        try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(profiles)
        try data.write(to: profilesFile, options: .atomic)
    }

    func writeConfigFiles(_ files: [VPNConfigImporter.ConfigFile], profileID: UUID) throws {
        let dir = profileDirectory(profileID)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        protectBaseDirectory()
        for file in files {
            let dest = dir.appendingPathComponent(file.name)
            // file.name may carry subdirectories (folder/zip imports).
            try fileManager.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.data.write(to: dest, options: .atomic)
            // Configs can hold VPN private/pre-shared keys — keep them owner-only.
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
        }
    }

    /// WireGuard private keys and OpenVPN keys sit in these configs in plain text,
    /// so they stay out of Time Machine and out of other users' reach. Run on load
    /// as well, for profiles imported before this existed.
    private func protectBaseDirectory() {
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDirectory.path)
        var directory = baseDirectory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
    }

    /// Absolute path of the config used to connect: the selected endpoint's own
    /// file, falling back to the profile's primary config.
    func configPath(for profile: VPNProfile, endpoint: VPNServerEndpoint?) -> String {
        let name = endpoint?.configFileName ?? profile.configFileName
        return profileDirectory(profile.id).appendingPathComponent(name).path
    }

    func removeProfileDirectory(_ id: UUID) throws {
        let dir = profileDirectory(id)
        if fileManager.fileExists(atPath: dir.path) { try fileManager.removeItem(at: dir) }
    }

    /// Every file in a profile's folder, by path relative to it, for a settings
    /// export. Symbolic links are left out: the import never writes them.
    func readConfigFiles(profileID: UUID) throws -> [VPNConfigImporter.ConfigFile] {
        let dir = profileDirectory(profileID).standardizedFileURL.resolvingSymlinksInPath()
        guard let enumerator = fileManager.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else { return [] }
        var files: [VPNConfigImporter.ConfigFile] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(dir.path + "/") else { continue }
            files.append(.init(name: String(path.dropFirst(dir.path.count + 1)), data: try Data(contentsOf: url)))
        }
        return files.sorted { $0.name < $1.name }
    }
}

#if DEBUG
extension VPNManager {
    /// Puts sample data on screen for the window snapshots.
    func show(profiles: [VPNProfile], status: VPNRuntimeStatus) {
        self.profiles = profiles
        self.status = status
    }
}
#endif
