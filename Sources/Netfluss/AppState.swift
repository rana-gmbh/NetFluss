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

import Foundation

@MainActor
final class AppState {
    let monitor: NetworkMonitor
    let statisticsManager: StatisticsManager
    let speedTestManager: SpeedTestManager
    let wifiManager: WifiManager
    let vpnManager: VPNManager
    let statusBar: StatusBarController
    private var defaultsObserver: NSObjectProtocol?

    init() {
        UserDefaults.standard.register(defaults: [
            "refreshInterval": 1.0,
            "showInactive": false,
            "showOtherAdapters": false,
            "useBits": false,
            "hiddenAdapters": [],
            "showTopApps": false,
            "uploadColor": automaticAccentID,
            "uploadColorHex": "",
            "downloadColor": automaticAccentID,
            "downloadColorHex": "",
            "menuBarUploadTextColor": "system",
            "menuBarUploadTextColorHex": "",
            "menuBarDownloadTextColor": "system",
            "menuBarDownloadTextColorHex": "",
            "theme": "system",
            "menuBarFontSize": 10.0,
            "menuBarFontDesign": "monospaced",
            "adapterOrder": [],
            "adapterCustomNames": Data(),
            "menuBarMode": "rates",
            "menuBarIconSymbol": "netfluss",
            "menuBarPinnedUnit": "auto",
            "menuBarDecimals": 0,
            "totalsOnlyVisibleAdapters": false,
            "excludeTunnelAdaptersFromTotals": false,
            "adapterGracePeriodEnabled": false,
            "adapterGracePeriodSeconds": 3.0,
            "topAppsGracePeriodEnabled": false,
            "topAppsGracePeriodSeconds": 3.0,
            "excludeLocalNetworkTraffic": false,
            "collectStatistics": false,
            "collectProxyNodeStatistics": false,
            "clashAPIHost": "",
            "collectAppStatistics": true,
            "speedTestProvider": "mlab",
            "speedTestMLabConsentAccepted": false,
            "connectionStatusMode": "flow",
            "hiddenApps": [],
            "externalIPv6": false,
            "lookUpPublicIP": true,
            "showDNSSwitcher": false,
            "dnsAutoSwitchEnabled": false,
            "dnsRuleFallbackPresetID": "",
            "menuBarShowResolver": false,
            "menuBarResolverColor": "system",
            "menuBarResolverColorHex": "",
            "showWifiSwitcher": false,
            "wifiLimitEnabled": false,
            "wifiLimitCount": 10,
            "showTotalsHeader": true,
            "showAdapterList": true,
            "showUsageSummary": false,
            "showTrafficTimer": false,
            MainWindowStyle.defaultsKey: MainWindowStyle.instrument.rawValue,
            "popoverSectionOrder": PopoverSection.defaultOrder.map(\.rawValue),
            "instrumentSectionOrder": MainWindowStyle.instrument.defaultSectionOrder.map(\.rawValue),
            "quietSectionOrder": MainWindowStyle.quiet.defaultSectionOrder.map(\.rawValue),
            "tilesSectionOrder": MainWindowStyle.tiles.defaultSectionOrder.map(\.rawValue),
            "lastConnectionStatusMode": "flow",
            "customDNSPresets": Data(),
            "hiddenDNSPresets": [],
            "dnsPresetOrder": [],
            "fritzBoxEnabled": false,
            "fritzBoxHost": "",
            "unifiEnabled": false,
            "unifiHost": "",
            "unifiUseAPIKey": false,
            "openWRTEnabled": false,
            "openWRTHost": "",
            "opnsenseEnabled": false,
            "opnsenseHost": "",
            "automaticUpdateChecksEnabled": true,
            "appLanguage": AppLanguage.system.rawValue,
            "showVPN": false,
            "menuBarVPNIndicator": "off",
            "menuBarVPNIndicatorColor": "green",
            "menuBarVPNIndicatorColorHex": "",
            "menuBarVPNShowWhenOff": true,
            "menuBarVPNIndicatorSize": 14.0,
            "menuBarRateAlignment": "center",
            "menuBarShowCountryFlag": false,
            "menuBarLinkIndicator": false,
            "menuBarLinkCheckInternet": true,
            "menuBarLinkProbeURL": "",
            "menuBarLinkColorOnline": "green",
            "menuBarLinkColorOnlineHex": "",
            "menuBarLinkColorLimited": "orange",
            "menuBarLinkColorLimitedHex": "",
            "menuBarLinkColorOffline": "red",
            "menuBarLinkColorOfflineHex": "",
            "menuBarCountryFlagOnlyWithVPN": false,
            "networkSliceHostsLive": false,
            "networkSliceServicesLive": false,
            "networkSliceAppsLive": false
        ])
        // The encrypted (DoH/DoT) built-ins start out of the popover.
        DNSPreset.hideNewEncryptedBuiltIns()
        let monitor = NetworkMonitor()
        self.monitor = monitor
        let statisticsManager = StatisticsManager(monitor: monitor)
        self.statisticsManager = statisticsManager
        let speedTestManager = SpeedTestManager(monitor: monitor)
        self.speedTestManager = speedTestManager
        let wifiManager = WifiManager.shared
        self.wifiManager = wifiManager
        self.vpnManager = VPNManager.shared
        VPNManager.shared.networkMonitor = monitor
        SettingsProfileService.shared.attach(
            monitor: monitor,
            statisticsManager: statisticsManager,
            speedTestManager: speedTestManager
        )
        TrafficTimer.shared.attach(to: monitor)
        RateHistory.shared.attach(to: monitor)
        // Undo any VPN DNS override left behind by a previous session that died
        // before restoring it, before we (maybe) connect on launch (issue #48).
        monitor.restoreStaleVPNDNSIfNeeded()
        VPNManager.shared.connectOnLaunchIfNeeded()
        self.statusBar = StatusBarController(
            monitor: monitor,
            statisticsManager: statisticsManager,
            speedTestManager: speedTestManager,
            wifiManager: wifiManager
        )
        AppUpdater.shared.start()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncAutomaticUpdateChecks()
                self?.monitor.applyPreferences()
                self?.statisticsManager.applyPreferences()
            }
        }
    }

    deinit {
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
        }
    }

    private func syncAutomaticUpdateChecks() {
        AppUpdater.shared.applyAutomaticChecksPreference()
    }

    func flushStatistics() {
        statisticsManager.flushSynchronously()
    }

    func showPreferences() {
        PreferencesWindowController.shared.show(monitor: monitor)
    }
}
