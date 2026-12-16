// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Text.Json.Nodes;

namespace NetFluss.Core.SettingsProfile;

/// <summary>
/// The <c>settings</c> and <c>windows</c> blocks: shared preferences under their macOS
/// <c>UserDefaults</c> names and in the Mac's value forms, mapped to <see cref="AppSettings"/>
/// as the table in docs/SETTINGS-PROFILE.md lays out.
///
/// <para>Reading is forgiving one key at a time: a key this build does not know is ignored,
/// and a value of the wrong type, out of range or naming an unknown choice leaves the
/// current value alone rather than failing the import.</para>
/// </summary>
public static class ProfileSettings
{
    private sealed record Entry(string Key, Func<AppSettings, JsonNode?> Read, Func<AppSettings, JsonNode?, bool> Write);

    private static readonly (string Mac, AppLanguage Windows)[] Languages =
    [
        ("system", AppLanguage.System),
        ("en", AppLanguage.English),
        ("de", AppLanguage.German),
        ("zh-Hans", AppLanguage.SimplifiedChinese),
        ("zh-Hant", AppLanguage.TraditionalChinese),
        ("fr", AppLanguage.French),
        ("es", AppLanguage.Spanish),
    ];

    private static readonly (string Mac, ConnectionDisplayMode Windows)[] ConnectionModes =
    [
        ("flow", ConnectionDisplayMode.Flow),
        ("list", ConnectionDisplayMode.List),
        ("none", ConnectionDisplayMode.None),
    ];

    /// <summary>The tray glyph ids (NetFluss.Tray's <c>TrayGlyphLibrary</c>), with their macOS SF Symbol names where they differ.</summary>
    private static readonly (string Mac, string Windows)[] Glyphs =
    [
        ("netfluss", "netfluss"),
        ("arrow.up.arrow.down", "arrows"),
        ("network", "network"),
        ("wifi", "wifi"),
        ("antenna.radiowaves.left.and.right", "antenna"),
    ];

    private static readonly Entry[] Shared =
    [
        Number("refreshInterval", 0.5, 5, s => s.RefreshIntervalSeconds, (s, v) => s.RefreshIntervalSeconds = v),
        Bool("useBits", s => s.UseBits, (s, v) => s.UseBits = v),
        Bool("lookUpPublicIP", s => s.AllowIpLookups, (s, v) => s.AllowIpLookups = v),
        Bool("externalIPv6", s => s.ExternalIPv6, (s, v) => s.ExternalIPv6 = v),
        Bool("automaticUpdateChecksEnabled", s => s.AutomaticUpdateChecks, (s, v) => s.AutomaticUpdateChecks = v),
        Mapped("appLanguage", Languages, s => s.Language, (s, v) => s.Language = v),
        Bool("showInactive", s => s.ShowInactiveAdapters, (s, v) => s.ShowInactiveAdapters = v),
        Bool("showOtherAdapters", s => s.ShowOtherAdapters, (s, v) => s.ShowOtherAdapters = v),
        Bool("totalsOnlyVisibleAdapters", s => s.TotalsFromVisibleAdaptersOnly, (s, v) => s.TotalsFromVisibleAdaptersOnly = v),
        Bool("excludeTunnelAdaptersFromTotals", s => s.ExcludeTunnelAdapters, (s, v) => s.ExcludeTunnelAdapters = v),
        Bool("adapterGracePeriodEnabled", s => s.AdapterGraceEnabled, (s, v) => s.AdapterGraceEnabled = v),
        Number("adapterGracePeriodSeconds", 1, 60, s => s.AdapterGraceSeconds, (s, v) => s.AdapterGraceSeconds = v),
        Bool("showTopApps", s => s.ShowTopApps, (s, v) => s.ShowTopApps = v),
        Bool("topAppsGracePeriodEnabled", s => s.TopAppsGraceEnabled, (s, v) => s.TopAppsGraceEnabled = v),
        Number("topAppsGracePeriodSeconds", 1, 30, s => s.TopAppsGraceSeconds, (s, v) => s.TopAppsGraceSeconds = v),
        Bool("excludeLocalNetworkTraffic", s => s.ExcludeLocalNetworkTraffic, (s, v) => s.ExcludeLocalNetworkTraffic = v),
        List("hiddenApps", s => s.HiddenApps, (s, v) => s.HiddenApps = v, nameof(AppSettings.HiddenApps)),
        Color("downloadColor", s => s.DownloadAccent, (s, v) => s.DownloadAccent = v),
        Hex("downloadColorHex", s => s.DownloadCustomHex, (s, v) => s.DownloadCustomHex = v),
        Color("uploadColor", s => s.UploadAccent, (s, v) => s.UploadAccent = v),
        Hex("uploadColorHex", s => s.UploadCustomHex, (s, v) => s.UploadCustomHex = v),
        Number("menuBarFontSize", 8, 16, s => s.ReadoutFontSize, (s, v) => s.ReadoutFontSize = v),
        Mapped("menuBarIconSymbol", Glyphs, s => s.TrayIconGlyph, (s, v) => s.TrayIconGlyph = v),
        Choice("menuBarRateAlignment", ["left", "center", "right"], s => s.RateAlignment, (s, v) => s.RateAlignment = v),
        Choice("menuBarVPNIndicator", ["off", "dot", "shield", "globe", "bars"], s => s.VpnIndicator, (s, v) => s.VpnIndicator = v),
        Color("menuBarVPNIndicatorColor", s => s.VpnIndicatorColor, (s, v) => s.VpnIndicatorColor = v),
        Hex("menuBarVPNIndicatorColorHex", s => s.VpnIndicatorColorHex, (s, v) => s.VpnIndicatorColorHex = v),
        Bool("menuBarVPNShowWhenOff", s => s.VpnShowWhenOff, (s, v) => s.VpnShowWhenOff = v),
        Number("menuBarVPNIndicatorSize", 10, 18, s => s.VpnIndicatorSize, (s, v) => s.VpnIndicatorSize = v),
        Bool("menuBarShowCountryFlag", s => s.ShowCountryFlag, (s, v) => s.ShowCountryFlag = v),
        Bool("menuBarCountryFlagOnlyWithVPN", s => s.CountryFlagOnlyWithVpn, (s, v) => s.CountryFlagOnlyWithVpn = v),
        Bool("menuBarLinkIndicator", s => s.LinkIndicator, (s, v) => s.LinkIndicator = v),
        Bool("menuBarLinkCheckInternet", s => s.LinkCheckInternet, (s, v) => s.LinkCheckInternet = v),
        Text("menuBarLinkProbeURL", s => s.LinkProbeUrl, (s, v) => s.LinkProbeUrl = v),
        Color("menuBarLinkColorOnline", s => s.LinkColorOnline, (s, v) => s.LinkColorOnline = v),
        Hex("menuBarLinkColorOnlineHex", s => s.LinkColorOnlineHex, (s, v) => s.LinkColorOnlineHex = v),
        Color("menuBarLinkColorLimited", s => s.LinkColorLimited, (s, v) => s.LinkColorLimited = v),
        Hex("menuBarLinkColorLimitedHex", s => s.LinkColorLimitedHex, (s, v) => s.LinkColorLimitedHex = v),
        Color("menuBarLinkColorOffline", s => s.LinkColorOffline, (s, v) => s.LinkColorOffline = v),
        Hex("menuBarLinkColorOfflineHex", s => s.LinkColorOfflineHex, (s, v) => s.LinkColorOfflineHex = v),
        Bool("menuBarShowResolver", s => s.ShowResolver, (s, v) => s.ShowResolver = v),
        Color("menuBarResolverColor", s => s.ResolverColor, (s, v) => s.ResolverColor = v),
        Hex("menuBarResolverColorHex", s => s.ResolverColorHex, (s, v) => s.ResolverColorHex = v),
        List("popoverSectionOrder", s => s.PopoverSectionOrder, (s, v) => s.PopoverSectionOrder = v, nameof(AppSettings.PopoverSectionOrder)),
        Bool("showTotalsHeader", s => s.ShowTotalsHeader, (s, v) => s.ShowTotalsHeader = v),
        Bool("showAdapterList", s => s.ShowAdapterList, (s, v) => s.ShowAdapterList = v),
        Bool("showUsageSummary", s => s.ShowUsageSummary, (s, v) => s.ShowUsageSummary = v),
        Bool("showTrafficTimer", s => s.ShowTrafficTimer, (s, v) => s.ShowTrafficTimer = v),

        // The current mode first: setting it to Flow or List also moves the remembered mode,
        // which the second key then sets to what the file says.
        Mapped("connectionStatusMode", ConnectionModes, s => s.ConnectionMode, (s, v) => s.ConnectionMode = v),
        Mapped("lastConnectionStatusMode", ConnectionModes[..2], s => s.LastConnectionMode, (s, v) => s.LastConnectionMode = v),
        Bool("collectStatistics", s => s.CollectStatistics, (s, v) => s.CollectStatistics = v),
        Bool("collectAppStatistics", s => s.CollectAppStatistics, (s, v) => s.CollectAppStatistics = v),
        Bool("collectProxyNodeStatistics", s => s.CollectProxyNodeStatistics, (s, v) => s.CollectProxyNodeStatistics = v),
        Text("clashAPIHost", s => s.ClashApiHost, (s, v) => s.ClashApiHost = v),
        Choice("speedTestProvider", ["mlab", "cloudflare"], s => s.SpeedTestProvider, (s, v) => s.SpeedTestProvider = v),
        Bool("showDNSSwitcher", s => s.ShowDnsSwitcher, (s, v) => s.ShowDnsSwitcher = v),
        Bool("showWifiSwitcher", s => s.ShowWifiSwitcher, (s, v) => s.ShowWifiSwitcher = v),
        Bool("wifiLimitEnabled", s => s.WifiLimitEnabled, (s, v) => s.WifiLimitEnabled = v),
        Integer("wifiLimitCount", 1, 50, s => s.WifiLimitCount, (s, v) => s.WifiLimitCount = v),
        List("pinnedWifiSSIDs", s => s.PinnedWifiNetworks, (s, v) => s.PinnedWifiNetworks = v, nameof(AppSettings.PinnedWifiNetworks)),
        Bool("showVPN", s => s.ShowVpn, (s, v) => s.ShowVpn = v),
        Bool("fritzBoxEnabled", s => s.FritzBoxEnabled, (s, v) => s.FritzBoxEnabled = v),
        Text("fritzBoxHost", s => s.FritzBoxHost, (s, v) => s.FritzBoxHost = v),
        Bool("unifiEnabled", s => s.UniFiEnabled, (s, v) => s.UniFiEnabled = v),
        Text("unifiHost", s => s.UniFiHost, (s, v) => s.UniFiHost = v),
        Bool("unifiUseAPIKey", s => s.UniFiUseApiKey, (s, v) => s.UniFiUseApiKey = v),
        Bool("openWRTEnabled", s => s.OpenWrtEnabled, (s, v) => s.OpenWrtEnabled = v),
        Text("openWRTHost", s => s.OpenWrtHost, (s, v) => s.OpenWrtHost = v),
        Bool("opnsenseEnabled", s => s.OpnSenseEnabled, (s, v) => s.OpnSenseEnabled = v),
        Text("opnsenseHost", s => s.OpnSenseHost, (s, v) => s.OpnSenseHost = v),
        Bool("networkSliceHostsLive", s => s.NetworkSliceHostsLive, (s, v) => s.NetworkSliceHostsLive = v),
        Bool("networkSliceServicesLive", s => s.NetworkSliceServicesLive, (s, v) => s.NetworkSliceServicesLive = v),
        Bool("networkSliceAppsLive", s => s.NetworkSliceAppsLive, (s, v) => s.NetworkSliceAppsLive = v),
    ];

    /// <summary>The Windows-only block, under the <see cref="AppSettings"/> property names.</summary>
    private static readonly Entry[] WindowsOnly =
    [
        Enum<MeterStyle>(nameof(AppSettings.MeterStyle), s => s.MeterStyle, (s, v) => s.MeterStyle = v),
        Bool(nameof(AppSettings.ShowArrows), s => s.ShowArrows, (s, v) => s.ShowArrows = v),
        Bool(nameof(AppSettings.EnforceContrast), s => s.EnforceContrast, (s, v) => s.EnforceContrast = v),
        Enum<MeterSurface>(nameof(AppSettings.MeterSurface), s => s.MeterSurface, (s, v) => s.MeterSurface = v),
        Enum<ReadoutStyle>(nameof(AppSettings.ReadoutStyle), s => s.ReadoutStyle, (s, v) => s.ReadoutStyle = v),
        Bool(nameof(AppSettings.ShowFloatingWidget), s => s.ShowFloatingWidget, (s, v) => s.ShowFloatingWidget = v),
        Bool(nameof(AppSettings.HideTrayIcon), s => s.HideTrayIcon, (s, v) => s.HideTrayIcon = v),
        Number(nameof(AppSettings.PopoverWidth), 280, 900, s => s.PopoverWidth, (s, v) => s.PopoverWidth = v),
        Choice(nameof(AppSettings.ThemeId), [.. AppTheme.All.Select(t => t.Id)], s => s.ThemeId, (s, v) => s.ThemeId = v),
        Bool(nameof(AppSettings.AutomaticallyInstallUpdates), s => s.AutomaticallyInstallUpdates, (s, v) => s.AutomaticallyInstallUpdates = v),
    ];

    /// <summary>The macOS keys this build maps, for tests and diagnostics.</summary>
    public static IReadOnlyList<string> SharedKeys { get; } = [.. Shared.Select(e => e.Key)];

    public static IReadOnlyList<string> WindowsKeys { get; } = [.. WindowsOnly.Select(e => e.Key)];

    public static JsonObject ExportShared(AppSettings settings) => Export(Shared, settings);

    public static JsonObject ExportWindows(AppSettings settings) => Export(WindowsOnly, settings);

    /// <summary>Applies the shared block; returns how many keys took effect.</summary>
    public static int ApplyShared(AppSettings settings, JsonObject block) => Apply(Shared, settings, block);

    public static int ApplyWindows(AppSettings settings, JsonObject block) => Apply(WindowsOnly, settings, block);

    private static JsonObject Export(Entry[] entries, AppSettings settings)
    {
        var block = new JsonObject();
        foreach (var entry in entries)
        {
            block[entry.Key] = entry.Read(settings);
        }

        return block;
    }

    private static int Apply(Entry[] entries, AppSettings settings, JsonObject block)
    {
        var applied = 0;
        foreach (var entry in entries)
        {
            if (block.TryGetPropertyValue(entry.Key, out var value) && entry.Write(settings, value))
            {
                applied++;
            }
        }

        return applied;
    }

    // ================================ Entry builders ================================

    private static Entry Bool(string key, Func<AppSettings, bool> get, Action<AppSettings, bool> set)
        => new(key, s => JsonValue.Create(get(s)), (s, node) =>
        {
            if (ProfileJson.Bool(node) is not { } value)
            {
                return false;
            }

            set(s, value);
            return true;
        });

    private static Entry Number(string key, double min, double max, Func<AppSettings, double> get, Action<AppSettings, double> set)
        => new(key, s => JsonValue.Create(get(s)), (s, node) =>
        {
            if (ProfileJson.Number(node) is not { } value || value < min || value > max)
            {
                return false;
            }

            set(s, value);
            return true;
        });

    private static Entry Integer(string key, int min, int max, Func<AppSettings, int> get, Action<AppSettings, int> set)
        => new(key, s => JsonValue.Create(get(s)), (s, node) =>
        {
            if (ProfileJson.Int(node) is not { } value || value < min || value > max)
            {
                return false;
            }

            set(s, value);
            return true;
        });

    private static Entry Text(string key, Func<AppSettings, string> get, Action<AppSettings, string> set)
        => new(key, s => JsonValue.Create(get(s)), (s, node) =>
        {
            if (ProfileJson.String(node) is not { } value)
            {
                return false;
            }

            set(s, value);
            return true;
        });

    private static Entry Choice(string key, string[] allowed, Func<AppSettings, string> get, Action<AppSettings, string> set)
        => new(key, s => JsonValue.Create(get(s)), (s, node) =>
        {
            if (ProfileJson.String(node) is not { } value || !allowed.Contains(value, StringComparer.Ordinal))
            {
                return false;
            }

            set(s, value);
            return true;
        });

    /// <summary>An accent: a named colour, "system" or "custom".</summary>
    private static Entry Color(string key, Func<AppSettings, string> get, Action<AppSettings, string> set)
        => new(key, s => JsonValue.Create(get(s)), (s, node) =>
        {
            if (ProfileJson.String(node) is not { } value || !(value is "system" or "custom" || AccentPalette.IsNamed(value)))
            {
                return false;
            }

            set(s, value);
            return true;
        });

    /// <summary>A custom colour as <c>RRGGBB</c>; empty means "none chosen".</summary>
    private static Entry Hex(string key, Func<AppSettings, string> get, Action<AppSettings, string> set)
        => new(key, s => JsonValue.Create(get(s)), (s, node) =>
        {
            if (ProfileJson.String(node) is not { } value || (value.Length > 0 && !ThemeColor.TryFromHex(value, out _)))
            {
                return false;
            }

            set(s, value.TrimStart('#'));
            return true;
        });

    private static Entry Mapped<T>(string key, (string Mac, T Windows)[] map, Func<AppSettings, T> get, Action<AppSettings, T> set)
        where T : notnull
        => new(
            key,
            s =>
            {
                var current = get(s);
                return JsonValue.Create(map.FirstOrDefault(pair => EqualityComparer<T>.Default.Equals(pair.Windows, current)).Mac ?? map[0].Mac);
            },
            (s, node) =>
            {
                var value = ProfileJson.String(node);
                var match = map.FirstOrDefault(pair => pair.Mac == value);
                if (value is null || match.Mac is null)
                {
                    return false;
                }

                set(s, match.Windows);
                return true;
            });

    private static Entry Enum<T>(string key, Func<AppSettings, T> get, Action<AppSettings, T> set)
        where T : struct, System.Enum
        => new(key, s => JsonValue.Create(get(s).ToString()), (s, node) =>
        {
            if (ProfileJson.String(node) is not { } text || !System.Enum.TryParse<T>(text, ignoreCase: false, out var value) ||
                !System.Enum.IsDefined(value) || int.TryParse(text, out _))
            {
                return false;
            }

            set(s, value);
            return true;
        });

    /// <summary>A list replaced wholesale, then announced: AppSettings' own setters do not notify for lists.</summary>
    private static Entry List(string key, Func<AppSettings, List<string>> get, Action<AppSettings, List<string>> set, string property)
        => new(key, s => ProfileJson.Array(get(s)), (s, node) =>
        {
            if (ProfileJson.Strings(node) is not { } value)
            {
                return false;
            }

            set(s, value);
            s.NotifyReplaced(property);
            return true;
        });
}
