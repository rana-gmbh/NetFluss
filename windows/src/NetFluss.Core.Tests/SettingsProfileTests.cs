// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using NetFluss.Core;
using NetFluss.Core.SettingsProfile;
using NetFluss.Core.Vpn;
using Xunit;

namespace NetFluss.Core.Tests;

/// <summary>
/// The <c>.netfluss</c> settings profile (docs/SETTINGS-PROFILE.md): the envelope and its
/// encryption, the key map shared with macOS, and the import rules — DNS presets through the
/// Add DNS validation, VPN files through the import path checks, history merged by maximum.
/// Joins the localization collection because skip messages are localized strings.
/// </summary>
[Collection(LocalizationCollection.Name)]
public sealed class SettingsProfileTests : IDisposable
{
    internal const string FixturePassword = "netfluss-fixture";
    private const int FastIterations = ProfileFile.MinimumIterations;

    private readonly string _directory = Path.Combine(Path.GetTempPath(), "netfluss-tests", Guid.NewGuid().ToString("N"));

    public void Dispose()
    {
        try
        {
            if (Directory.Exists(_directory))
            {
                Directory.Delete(_directory, recursive: true);
            }
        }
        catch (IOException)
        {
        }
    }

    // ===================================== Envelope =====================================

    [Fact]
    public void RoundTrip_PlainFile_RestoresSettingsDnsAdaptersAndHistory()
    {
        var source = Fixture.Populated(Sub("source"));
        var json = Export(source, [ProfileSections.Settings, ProfileSections.Dns, ProfileSections.History], password: null);

        var target = Fixture.Empty(Sub("target"));
        var report = Import(json, password: null, target);

        Assert.Empty(report.Skipped);
        var s = target.Settings;
        Assert.Equal(2, s.RefreshIntervalSeconds);
        Assert.True(s.UseBits);
        Assert.Equal(AppLanguage.German, s.Language);
        Assert.Equal("arrows", s.TrayIconGlyph);
        Assert.Equal(ConnectionDisplayMode.List, s.ConnectionMode);
        Assert.Equal(["Teams.exe"], s.HiddenApps);
        Assert.Equal(MeterStyle.Icon, s.MeterStyle);
        Assert.Equal(ReadoutStyle.Dashboard, s.ReadoutStyle);
        Assert.Equal("dracula", s.ThemeId);
        Assert.Equal("Office", s.AdapterCustomNames["{WIFI}"]);
        Assert.Contains("{ETH}", s.HiddenAdapters);

        Assert.Equal(Describe(source.Settings.CustomDnsPresets), Describe(target.Settings.CustomDnsPresets));
        Assert.Equal(source.Settings.DnsRules, target.Settings.DnsRules);
        Assert.Equal("custom-pihole", s.DnsRuleFallbackPresetId);
        Assert.Equal("Work", s.DnsPresetCustomNames["cloudflare"]);
        Assert.True(s.DnsAutoSwitchEnabled);

        var archive = target.Statistics.Snapshot();
        Assert.Equal(123UL, archive.AdapterHourly["2026-12-08-10"]["{WIFI}"].DownloadBytes);
        Assert.Equal(7UL, archive.AppDaily["2026-12-08"]["chrome.exe"].UploadBytes);
        Assert.Single(target.SpeedTests.Results);
    }

    [Fact]
    public void PlainFile_NeverCarriesVpnOrSecrets()
    {
        var source = Fixture.Populated(Sub("source"));
        var content = ProfileExporter.Build(source.Environment(), ProfileSections.All, encrypted: false, new ProfileReport());

        Assert.DoesNotContain(ProfileSections.Vpn, content.Sections);
        Assert.False(content.Payload.ContainsKey("vpn"));
        Assert.False(content.Payload.ContainsKey("credentials"));

        var withVpn = ProfileExporter.Build(source.Environment(), ProfileSections.All, encrypted: true, new ProfileReport());
        Assert.Throws<InvalidOperationException>(() => ProfileFile.Write(withVpn, null, DateTimeOffset.UtcNow, "1.0"));
    }

    [Fact]
    public void PlainFile_ThatClaimsVpn_HasItIgnored()
    {
        var json = """
            { "format": "netfluss-profile", "version": 1, "platform": "macos", "sections": ["settings", "vpn"],
              "payload": { "settings": { "useBits": true }, "vpn": { "profiles": [] }, "credentials": { "routers": [] } } }
            """;

        var header = ProfileFile.ReadHeader(json);
        var content = ProfileFile.Open(header, null);

        Assert.Equal([ProfileSections.Settings], header.Sections);
        Assert.False(content.Payload.ContainsKey("vpn"));
        Assert.False(content.Payload.ContainsKey("credentials"));
    }

    [Theory]
    [InlineData("not json")]
    [InlineData("[]")]
    [InlineData("""{ "format": "something-else", "version": 1, "payload": {} }""")]
    [InlineData("""{ "format": "netfluss-profile", "version": 0, "payload": {} }""")]
    [InlineData("""{ "format": "netfluss-profile", "version": 1 }""")]
    [InlineData("""{ "format": "netfluss-profile", "version": 1, "payload": {}, "payload": {} }""")]
    public void NotAProfile_IsRefused(string json)
    {
        var error = Assert.Throws<ProfileException>(() => ProfileFile.ReadHeader(json));
        Assert.Equal(ProfileError.NotAProfile, error.Error);
    }

    [Fact]
    public void NewerVersion_IsRefused()
    {
        var error = Assert.Throws<ProfileException>(() => ProfileFile.ReadHeader("""{ "format": "netfluss-profile", "version": 2, "payload": {} }"""));
        Assert.Equal(ProfileError.NewerVersion, error.Error);
    }

    [Fact]
    public void UnknownKeys_AreIgnored()
    {
        var json = """
            { "format": "netfluss-profile", "version": 1, "platform": "macos", "sections": ["settings", "future"], "extra": 1,
              "payload": { "settings": { "refreshInterval": 3, "someFutureKey": [1, 2] }, "future": {} } }
            """;

        var target = Fixture.Empty(Sub("t"));
        Import(json, null, target);

        Assert.Equal(3, target.Settings.RefreshIntervalSeconds);
    }

    // ==================================== Encryption ====================================

    [Fact]
    public void Encrypted_RightPasswordOpens_WrongPasswordFails()
    {
        var content = SimpleContent();
        var json = ProfileFile.Write(content, "correct horse", DateTimeOffset.UtcNow, "1.0", FastIterations);

        var header = ProfileFile.ReadHeader(json);
        Assert.True(header.IsEncrypted);
        Assert.Equal([ProfileSections.Settings], header.Sections);
        Assert.DoesNotContain("refreshInterval", json, StringComparison.Ordinal);

        Assert.Equal(2, ProfileFile.Open(header, "correct horse").Payload["settings"]!["refreshInterval"]!.GetValue<double>());
        Assert.Equal(ProfileError.WrongPassword, Assert.Throws<ProfileException>(() => ProfileFile.Open(header, "wrong horse")).Error);
        Assert.Equal(ProfileError.PasswordRequired, Assert.Throws<ProfileException>(() => ProfileFile.Open(header, null)).Error);
    }

    [Fact]
    public void Encrypted_TamperedByte_FailsTheTagCheck()
    {
        var json = ProfileFile.Write(SimpleContent(), "password1", DateTimeOffset.UtcNow, "1.0", FastIterations);
        var root = JsonNode.Parse(json)!.AsObject();
        var bytes = Convert.FromBase64String(root["ciphertext"]!.GetValue<string>());
        bytes[3] ^= 0x01;
        root["ciphertext"] = Convert.ToBase64String(bytes);

        var header = ProfileFile.ReadHeader(root.ToJsonString());
        Assert.Equal(ProfileError.WrongPassword, Assert.Throws<ProfileException>(() => ProfileFile.Open(header, "password1")).Error);
    }

    [Fact]
    public void Encrypted_AuthenticatesTheAdditionalData()
    {
        // Same key and nonce, sealed without the "netfluss-profile/1" AAD: must not open.
        var json = ProfileFile.Write(SimpleContent(), "password1", DateTimeOffset.UtcNow, "1.0", FastIterations);
        var root = JsonNode.Parse(json)!.AsObject();
        var encryption = root["encryption"]!.AsObject();
        var salt = Convert.FromBase64String(encryption["salt"]!.GetValue<string>());
        var nonce = Convert.FromBase64String(encryption["nonce"]!.GetValue<string>());
        var key = System.Security.Cryptography.Rfc2898DeriveBytes.Pbkdf2(
            Encoding.UTF8.GetBytes("password1"), salt, FastIterations, System.Security.Cryptography.HashAlgorithmName.SHA256, 32);
        var plaintext = Encoding.UTF8.GetBytes("""{"settings":{"refreshInterval":2}}""");
        var sealedBytes = new byte[plaintext.Length + 16];
        using (var aes = new System.Security.Cryptography.AesGcm(key, 16))
        {
            aes.Encrypt(nonce, plaintext, sealedBytes.AsSpan(0, plaintext.Length), sealedBytes.AsSpan(plaintext.Length));
        }

        root["ciphertext"] = Convert.ToBase64String(sealedBytes);
        var header = ProfileFile.ReadHeader(root.ToJsonString());
        Assert.Throws<ProfileException>(() => ProfileFile.Open(header, "password1"));
    }

    [Theory]
    [InlineData(99_999, false)]
    [InlineData(100_000, true)]
    [InlineData(10_000_001, false)]
    public void Encrypted_IterationsOutsideBounds_AreRefused(int iterations, bool accepted)
    {
        var json = ProfileFile.Write(SimpleContent(), "password1", DateTimeOffset.UtcNow, "1.0", FastIterations);
        var root = JsonNode.Parse(json)!.AsObject();
        root["encryption"]!["iterations"] = iterations;
        var header = ProfileFile.ReadHeader(root.ToJsonString());

        if (accepted)
        {
            Assert.NotNull(ProfileFile.Open(header, "password1"));
        }
        else
        {
            Assert.Equal(ProfileError.WrongPassword, Assert.Throws<ProfileException>(() => ProfileFile.Open(header, "password1")).Error);
        }

        Assert.Throws<ArgumentOutOfRangeException>(() => ProfileFile.Write(SimpleContent(), "p", DateTimeOffset.UtcNow, "1", 99_999));
    }

    [Fact]
    public void Encrypted_WritesTheSpecifiedParameters()
    {
        var json = ProfileFile.Write(SimpleContent(), "password1", DateTimeOffset.UtcNow, "1.0");
        var encryption = JsonNode.Parse(json)!["encryption"]!;

        Assert.Equal("pbkdf2-sha256", encryption["kdf"]!.GetValue<string>());
        Assert.Equal(600_000, encryption["iterations"]!.GetValue<int>());
        Assert.Equal("aes-256-gcm", encryption["cipher"]!.GetValue<string>());
        Assert.Equal(16, Convert.FromBase64String(encryption["salt"]!.GetValue<string>()).Length);
        Assert.Equal(12, Convert.FromBase64String(encryption["nonce"]!.GetValue<string>()).Length);
    }

    // ===================================== Settings =====================================

    [Fact]
    public void KeyMap_ExportsMacNamesAndValues()
    {
        var settings = new AppSettings
        {
            Language = AppLanguage.TraditionalChinese,
            TrayIconGlyph = "antenna",
            ConnectionMode = ConnectionDisplayMode.None,
            LastConnectionMode = ConnectionDisplayMode.List,
            ShowDnsSwitcher = true,
            UniFiUseApiKey = true,
            RefreshIntervalSeconds = 0.5,
        };

        var block = ProfileSettings.ExportShared(settings);

        Assert.Equal("zh-Hant", (string?)block["appLanguage"]);
        Assert.Equal("antenna.radiowaves.left.and.right", (string?)block["menuBarIconSymbol"]);
        Assert.Equal("none", (string?)block["connectionStatusMode"]);
        Assert.Equal("list", (string?)block["lastConnectionStatusMode"]);
        Assert.True((bool)block["showDNSSwitcher"]!);
        Assert.True((bool)block["unifiUseAPIKey"]!);
        Assert.Equal(0.5, (double)block["refreshInterval"]!);
        Assert.False(block.ContainsKey("SpeedTestMLabConsent"));
        Assert.False(block.ContainsKey("speedTestMLabConsentAccepted"));
        Assert.False(block.ContainsKey("DnsAdapterId"));

        var windows = ProfileSettings.ExportWindows(settings);
        Assert.Equal(
            ["MeterStyle", "ShowArrows", "EnforceContrast", "MeterSurface", "ReadoutStyle", "ShowFloatingWidget", "HideTrayIcon", "PopoverWidth", "ThemeId", "AutomaticallyInstallUpdates"],
            windows.Select(p => p.Key));
    }

    [Fact]
    public void KeyMap_ImportsMacValues()
    {
        var settings = new AppSettings();
        var block = JsonNode.Parse("""
            {
              "appLanguage": "zh-Hans", "menuBarIconSymbol": "arrow.up.arrow.down", "connectionStatusMode": "flow",
              "lastConnectionStatusMode": "list", "lookUpPublicIP": false, "menuBarVPNIndicator": "globe",
              "menuBarRateAlignment": "right", "downloadColor": "custom", "downloadColorHex": "FF8800",
              "wifiLimitCount": 12, "pinnedWifiSSIDs": ["Home", "Office"], "popoverSectionOrder": ["dns", "totals"],
              "speedTestProvider": "cloudflare", "opnsenseHost": "10.0.0.1", "menuBarFontSize": 13
            }
            """)!.AsObject();

        ProfileSettings.ApplyShared(settings, block);

        Assert.Equal(AppLanguage.SimplifiedChinese, settings.Language);
        Assert.Equal("arrows", settings.TrayIconGlyph);
        Assert.Equal(ConnectionDisplayMode.Flow, settings.ConnectionMode);
        Assert.Equal(ConnectionDisplayMode.List, settings.LastConnectionMode);
        Assert.False(settings.AllowIpLookups);
        Assert.Equal("globe", settings.VpnIndicator);
        Assert.Equal("right", settings.RateAlignment);
        Assert.Equal("custom", settings.DownloadAccent);
        Assert.Equal("FF8800", settings.DownloadCustomHex);
        Assert.Equal(12, settings.WifiLimitCount);
        Assert.Equal(["Home", "Office"], settings.PinnedWifiNetworks);
        Assert.Equal(["dns", "totals"], settings.PopoverSectionOrder);
        Assert.Equal("cloudflare", settings.SpeedTestProvider);
        Assert.Equal("10.0.0.1", settings.OpnSenseHost);
        Assert.Equal(13, settings.ReadoutFontSize);
    }

    [Fact]
    public void KeyMap_ValueThatDoesNotFit_KeepsTheCurrentOne()
    {
        var settings = new AppSettings { RefreshIntervalSeconds = 2, Language = AppLanguage.French, TrayIconGlyph = "wifi", UseBits = true };
        var block = JsonNode.Parse("""
            {
              "refreshInterval": 9, "appLanguage": "klingon", "menuBarIconSymbol": "chart.bar.fill", "useBits": "yes",
              "menuBarVPNIndicator": "rainbow", "downloadColor": "chartreuse", "downloadColorHex": "nothex",
              "wifiLimitCount": 2.5, "hiddenApps": ["a", 3], "menuBarFontSize": 40, "connectionStatusMode": "grid"
            }
            """)!.AsObject();

        var applied = ProfileSettings.ApplyShared(settings, block);

        Assert.Equal(0, applied);
        Assert.Equal(2, settings.RefreshIntervalSeconds);
        Assert.Equal(AppLanguage.French, settings.Language);
        Assert.Equal("wifi", settings.TrayIconGlyph);
        Assert.True(settings.UseBits);
        Assert.Equal("off", settings.VpnIndicator);
        Assert.Equal("system", settings.DownloadAccent);
        Assert.Equal("0078D4", settings.DownloadCustomHex);
        Assert.Equal(10, settings.WifiLimitCount);
        Assert.Empty(settings.HiddenApps);
        Assert.Equal(11, settings.ReadoutFontSize);
    }

    [Fact]
    public void KeyMap_ListImport_RaisesTheChangeTheStoreSavesOn()
    {
        var settings = new AppSettings();
        var raised = new List<string?>();
        settings.PropertyChanged += (_, e) => raised.Add(e.PropertyName);

        ProfileSettings.ApplyShared(settings, JsonNode.Parse("""{ "hiddenApps": ["x.exe"] }""")!.AsObject());

        Assert.Contains(nameof(AppSettings.HiddenApps), raised);
    }

    [Fact]
    public void WindowsBlock_RoundTrips_AndBadEnumKeepsCurrent()
    {
        var source = new AppSettings { MeterSurface = MeterSurface.Tray, ShowArrows = true, PopoverWidth = 500, AutomaticallyInstallUpdates = true };
        var block = ProfileSettings.ExportWindows(source);
        Assert.Equal("Tray", (string?)block["MeterSurface"]);

        var target = new AppSettings();
        ProfileSettings.ApplyWindows(target, block);
        Assert.Equal(MeterSurface.Tray, target.MeterSurface);
        Assert.True(target.ShowArrows);
        Assert.Equal(500, target.PopoverWidth);
        Assert.True(target.AutomaticallyInstallUpdates);

        ProfileSettings.ApplyWindows(target, JsonNode.Parse("""{ "MeterSurface": "Hologram", "ReadoutStyle": "1", "ThemeId": "neon" }""")!.AsObject());
        Assert.Equal(MeterSurface.Tray, target.MeterSurface);
        Assert.Equal(ReadoutStyle.Unified, target.ReadoutStyle);
        Assert.Equal("system", target.ThemeId);
    }

    [Fact]
    public void Adapters_FromTheOtherPlatform_MatchByDisplayName()
    {
        var settings = new AppSettings { AdapterOrder = ["{LOCAL}"] };
        var present = new[] { new ProfileAdapterInfo("{WIFI}", "Wi-Fi"), new ProfileAdapterInfo("{ETH}", "Ethernet"), new ProfileAdapterInfo("{ETH2}", "ethernet") };
        var block = JsonNode.Parse("""
            { "platform": "macos",
              "items": [ { "id": "en0", "displayName": "wi-fi", "customName": "Office", "hidden": false },
                         { "id": "en7", "displayName": "Ethernet", "hidden": true },
                         { "id": "en9", "displayName": "Thunderbolt Bridge", "customName": "Dock", "hidden": true } ],
              "order": ["en9", "en0"] }
            """)!.AsObject();
        var report = new ProfileReport();

        ProfileAdapters.Apply(settings, block, present, report);

        Assert.Equal("Office", settings.AdapterCustomNames["{WIFI}"]);
        Assert.Empty(settings.HiddenAdapters);
        Assert.Equal(["{WIFI}", "{LOCAL}"], settings.AdapterOrder);
        Assert.Equal(2, report.Skipped.Count);
        Assert.Contains(report.Skipped, s => s.Contains("Dock", StringComparison.Ordinal));
    }

    [Fact]
    public void Adapters_FromWindows_UseTheIdOrTheNameOnAnotherPc()
    {
        var settings = new AppSettings();
        var present = new[] { new ProfileAdapterInfo("{HERE}", "Ethernet") };
        var block = JsonNode.Parse("""
            { "platform": "windows",
              "items": [ { "id": "{THERE}", "displayName": "Ethernet", "customName": "Desk", "hidden": false },
                         { "id": "{VPN}", "displayName": "WireGuard", "customName": "Tunnel", "hidden": true } ],
              "order": [] }
            """)!.AsObject();
        var report = new ProfileReport();

        ProfileAdapters.Apply(settings, block, present, report);

        Assert.Equal("Desk", settings.AdapterCustomNames["{HERE}"]);
        Assert.Equal("Tunnel", settings.AdapterCustomNames["{VPN}"]);
        Assert.Contains("{VPN}", settings.HiddenAdapters);
        Assert.Empty(report.Skipped);
    }

    // ======================================== DNS ========================================

    [Fact]
    public void Dns_PresetsAreValidated_IdsKept_NamesDeduplicated()
    {
        var settings = new AppSettings();
        settings.AddDnsPreset("Home", ["192.168.1.2"]);
        var local = settings.CustomDnsPresets[0];
        var block = JsonNode.Parse($$"""
            {
              "customPresets": [
                { "id": "MAC-1", "name": "home", "servers": ["10.0.0.53"] },
                { "id": "MAC-2", "name": "Cloudflare", "servers": ["1.1.1.1"] },
                { "id": "MAC-3", "name": "Bad", "servers": ["1.1.1.1 & calc"] },
                { "id": "MAC-4", "name": "NoServers", "servers": [] },
                { "id": "MAC-5", "name": "BadDoH", "servers": ["9.9.9.9"], "transport": "doh", "endpoint": "http://plain.example" },
                { "id": "MAC-6", "name": "NextDNS", "servers": ["45.90.28.0"], "transport": "doh", "endpoint": "https://dns.nextdns.io/abc123" },
                { "id": "MAC-7", "name": "DoT", "servers": ["9.9.9.9"], "transport": "dot", "endpoint": "DNS.Quad9.net" },
                { "id": "cloudflare", "name": "Shadow", "servers": ["6.6.6.6"] },
                { "id": "MAC-8", "name": "Future", "servers": ["9.9.9.9"], "transport": "doq", "endpoint": "x" },
                { "id": "{{local.Id}}", "name": "Home Renamed", "servers": ["192.168.1.3"] }
              ],
              "rules": [
                { "id": "r1", "ssid": "Home", "presetId": "MAC-1", "enabled": true },
                { "id": "r2", "ssid": "Gone", "presetId": "MAC-3", "enabled": true },
                { "id": "r3", "ssid": "Cafe", "bssid": "aa:bb:cc:dd:ee:ff", "presetId": "quad9-doh", "enabled": false }
              ],
              "presetNames": { "cloudflare": "Work", "MAC-1": "ignored" },
              "hiddenPresets": ["opendns"], "presetOrder": ["MAC-1", "cloudflare"],
              "autoSwitchEnabled": true, "fallbackPresetId": "MAC-404"
            }
            """)!.AsObject();
        var report = new ProfileReport();

        ProfileDns.Apply(settings, block, report);

        var presets = settings.CustomDnsPresets.ToDictionary(p => p.Id);
        Assert.Equal("Home Renamed", presets[local.Id].Name);
        Assert.Equal(["192.168.1.3"], presets[local.Id].Servers);
        Assert.Equal("home (2)", presets["MAC-1"].Name);
        Assert.Equal("Cloudflare (2)", presets["MAC-2"].Name);
        Assert.Equal("dns.quad9.net", presets["MAC-7"].Endpoint);
        Assert.Equal(DnsTransport.Https, presets["MAC-6"].Transport);
        Assert.False(presets.ContainsKey("MAC-3"));
        Assert.False(presets.ContainsKey("MAC-4"));
        Assert.False(presets.ContainsKey("MAC-5"));
        Assert.False(presets.ContainsKey("MAC-8"));
        Assert.False(presets.ContainsKey("cloudflare"));
        Assert.Equal(5, report.Skipped.Count);

        Assert.Equal(["r1", "r3"], settings.DnsRules.Select(r => r.Id));
        Assert.Equal("aa:bb:cc:dd:ee:ff", settings.DnsRules[1].Bssid);
        Assert.Equal(new Dictionary<string, string> { ["cloudflare"] = "Work" }, settings.DnsPresetCustomNames);
        Assert.Equal(["opendns"], settings.HiddenDnsPresets);
        Assert.Equal(string.Empty, settings.DnsRuleFallbackPresetId);
        Assert.True(settings.DnsAutoSwitchEnabled);
        Assert.False(settings.HasUnseenEncryptedDnsBuiltIns);
    }

    [Fact]
    public void Dns_ImportTwice_ChangesNothing()
    {
        var source = Fixture.Populated(Sub("s")).Settings;
        var block = ProfileDns.Export(source);
        var target = new AppSettings();

        ProfileDns.Apply(target, block, new ProfileReport());
        var once = (Describe(target.CustomDnsPresets), target.DnsRules.ToList());
        ProfileDns.Apply(target, block, new ProfileReport());

        Assert.Equal(once.Item1, Describe(target.CustomDnsPresets));
        Assert.Equal(once.Item2, target.DnsRules);
    }

    [Fact]
    public void Dns_Export_WritesStringsTheMacDecodes()
    {
        var settings = new AppSettings();
        var block = ProfileDns.Export(settings);

        Assert.Equal(string.Empty, (string?)block["fallbackPresetId"]);
        Assert.IsType<JsonArray>(block["customPresets"]);
        Assert.IsType<JsonObject>(block["presetNames"]);
    }

    // ======================================= History =======================================

    [Fact]
    public void History_MergeTakesTheMaximum_AndIsIdempotent()
    {
        var archive = new StatisticsArchive();
        archive.AdapterDaily["2026-12-08"] = new() { ["en0"] = new TrafficAmounts { DownloadBytes = 500, UploadBytes = 10 } };
        var statistics = JsonNode.Parse("""
            { "adapterDaily": { "2026-12-08": { "en0": { "downloadBytes": 300, "uploadBytes": 40 } },
                                "2026-12-07": { "en0": { "downloadBytes": 18446744073709551615, "uploadBytes": 1 } },
                                "not-a-key": { "en0": { "downloadBytes": 1, "uploadBytes": 1 } } },
              "adapterHourly": { "2026-12-08": { "en0": { "downloadBytes": 1, "uploadBytes": 1 } } },
              "appDaily": { "2026-12-08": { "Safari": { "downloadBytes": 9, "uploadBytes": 9 } } },
              "nodeDaily": { "2026-12-08": { "HK 01": { "downloadBytes": 4, "uploadBytes": 2 } } } }
            """)!.AsObject();

        Assert.True(ProfileHistory.Merge(archive, statistics, includeApps: false));
        Assert.False(ProfileHistory.Merge(archive, statistics, includeApps: false));

        Assert.Equal(500UL, archive.AdapterDaily["2026-12-08"]["en0"].DownloadBytes);
        Assert.Equal(40UL, archive.AdapterDaily["2026-12-08"]["en0"].UploadBytes);
        Assert.Equal(ulong.MaxValue, archive.AdapterDaily["2026-12-07"]["en0"].DownloadBytes);
        Assert.False(archive.AdapterDaily.ContainsKey("not-a-key"));
        Assert.Empty(archive.AdapterHourly);
        Assert.Empty(archive.AppDaily);
        Assert.Equal(4UL, archive.NodeDaily["2026-12-08"]["HK 01"].DownloadBytes);

        Assert.True(ProfileHistory.Merge(archive, statistics, includeApps: true));
        Assert.Equal(9UL, archive.AppDaily["2026-12-08"]["Safari"].DownloadBytes);
    }

    [Fact]
    public void History_AppBuckets_OnlyFromWindows()
    {
        var source = Fixture.Populated(Sub("s"));
        var block = ProfileHistory.Export(source.HistoryHost, "Europe/Berlin");

        var fromMac = Fixture.Empty(Sub("mac"));
        ProfileHistory.Apply(block, ProfileFile.MacPlatform, fromMac.HistoryHost);
        Assert.Empty(fromMac.Statistics.Snapshot().AppDaily);
        Assert.NotEmpty(fromMac.Statistics.Snapshot().AdapterDaily);

        var fromWindows = Fixture.Empty(Sub("win"));
        ProfileHistory.Apply(block, ProfileFile.WindowsPlatform, fromWindows.HistoryHost);
        Assert.NotEmpty(fromWindows.Statistics.Snapshot().AppDaily);
    }

    [Fact]
    public void History_Import_BacksUpTheArchiveFirst_AndImportTwiceChangesNothing()
    {
        var source = Fixture.Populated(Sub("s"));
        var block = ProfileHistory.Export(source.HistoryHost, "Europe/Berlin");
        var target = Fixture.Empty(Sub("t"));
        var path = Path.Combine(Sub("t"), "statistics.json");

        ProfileHistory.Apply(block, ProfileFile.WindowsPlatform, target.HistoryHost);
        Assert.True(File.Exists(Path.Combine(Sub("t"), "statistics.before-import.json")));
        var once = File.ReadAllText(path);

        ProfileHistory.Apply(block, ProfileFile.WindowsPlatform, target.HistoryHost);
        Assert.Equal(once, File.ReadAllText(path));
        Assert.Single(target.SpeedTests.Results);
    }

    [Fact]
    public void SpeedTests_MergeById_KeepsTheNewestThirty()
    {
        var history = new SpeedTestHistory(null);
        var start = new DateTimeOffset(2026, 1, 1, 0, 0, 0, TimeSpan.Zero);
        for (var i = 0; i < 20; i++)
        {
            history.Add(new SpeedTestResult { StartedAt = start.AddDays(i), FinishedAt = start.AddDays(i) });
        }

        var imported = Enumerable.Range(0, 20)
            .Select(i => new SpeedTestResult { StartedAt = start.AddDays(i).AddHours(1), FinishedAt = start.AddDays(i).AddHours(1) })
            .Concat(history.Results.Take(2))
            .ToList();
        history.Merge(imported);
        history.Merge(imported);

        Assert.Equal(SpeedTestHistory.MaximumCount, history.Results.Count);
        Assert.Equal(history.Results.Count, history.Results.Select(r => r.Id).Distinct().Count());
        Assert.Equal(start.AddDays(19).AddHours(1), history.Results[0].FinishedAt);
    }

    [Fact]
    public void Dates_AreWholeSecondUtc()
    {
        var source = Fixture.Populated(Sub("s"));
        var json = Export(source, ProfileSections.All, "password1", createdAt: new DateTimeOffset(2026, 12, 8, 11, 15, 30, 789, TimeSpan.FromHours(1)));
        var root = JsonNode.Parse(json)!;
        Assert.Equal("2026-12-08T10:15:30Z", (string?)root["createdAt"]);

        var payload = ProfileFile.Open(ProfileFile.ReadHeader(json), "password1").Payload;
        var whole = new Regex(@"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$");
        var test = payload["history"]!["speedTests"]![0]!;
        Assert.Matches(whole, (string?)test["startedAt"]);
        Assert.Matches(whole, (string?)test["finishedAt"]);
        Assert.Matches(whole, (string?)payload["vpn"]!["profiles"]![0]!["createdAt"]);
    }

    // ========================================= VPN =========================================

    [Fact]
    public async Task Vpn_RoundTrip_CarriesFilesCredentialsAndRouterSecrets()
    {
        var source = Fixture.Populated(Sub("s"));
        var exportReport = new ProfileReport();
        var json = ProfileFile.Write(
            ProfileExporter.Build(source.Environment(), ProfileSections.All, encrypted: true, exportReport), "password1", DateTimeOffset.UtcNow, "0.1.0", FastIterations);
        Assert.Contains("System", Assert.Single(exportReport.Skipped), StringComparison.Ordinal);
        var target = Fixture.Empty(Sub("t"));
        target.Vpn.Profiles.Add(new VpnProfile { Name = "Local", Kind = VpnProtocol.WireGuard, Options = new VpnProfileOptions { ConnectOnLaunch = true } });

        var report = await ImportAsync(json, "password1", target);

        var openVpn = Assert.Single(target.Vpn.Profiles, p => p.Kind == VpnProtocol.OpenVpn);
        var original = source.Vpn.Profiles.First(p => p.Kind == VpnProtocol.OpenVpn);
        Assert.Equal(original.Id, openVpn.Id);
        Assert.Equal(original.Servers.Select(s => s.Id), openVpn.Servers.Select(s => s.Id));
        Assert.False(openVpn.Options.ConnectOnLaunch);
        Assert.Equal("custom-pihole", openVpn.Options.DnsPresetId);
        Assert.Equal(["certs/ca.crt", "office.ovpn"], target.Vpn.Store.ReadAllFiles(openVpn.Id).Select(f => f.Name).Order());
        Assert.Equal(("rob", "s3cret"), target.Credentials.Load("vpn", openVpn.CredentialAccount).GetValueOrDefault());
        Assert.Equal(("rob@work", "ikev2-pass"), target.Credentials.Load("vpn", target.Vpn.Profiles.Single(p => p.Kind == VpnProtocol.Ikev2).CredentialAccount).GetValueOrDefault());

        var ikev2 = Assert.Single(target.Vpn.Profiles, p => p.Kind == VpnProtocol.Ikev2);
        Assert.True(ikev2.OwnsNativeEntry);
        Assert.Equal("entry:Work IKEv2", ikev2.NativeEntryName);
        Assert.Equal("vpn.work.example", ikev2.Ikev2Server);

        Assert.DoesNotContain(target.Vpn.Profiles, p => p.Name == "System");
        Assert.Empty(report.Skipped);

        Assert.Equal(("admin", "unifi-pass"), target.Credentials.Load("unifi", "192.168.1.1").GetValueOrDefault());
        Assert.Equal((string.Empty, "KEY"), target.Credentials.Load("unifi-apikey", "192.168.1.1").GetValueOrDefault());
        Assert.Equal(("apikey", "apisecret"), target.Credentials.Load("opnsense", "fw.local:8443").GetValueOrDefault());
        Assert.Equal((string.Empty, "clash"), target.Credentials.Load("clash-api", "secret").GetValueOrDefault());
    }

    [Theory]
    [InlineData("../escape.ovpn")]
    [InlineData("/etc/passwd")]
    [InlineData("certs\\\\ca.crt")]
    [InlineData("C:/Windows/x.ovpn")]
    [InlineData("certs//ca.crt")]
    [InlineData("./office.ovpn")]
    [InlineData("~/office.ovpn")]
    public async Task Vpn_UnsafeFilePaths_AreRefused(string path)
    {
        var target = Fixture.Empty(Sub("t"));
        var json = VpnOnlyFile($$"""
            { "id": "{{Guid.NewGuid()}}", "name": "Evil", "kind": "openvpn", "configFileName": "office.ovpn",
              "servers": [], "selectedServerIndex": 0, "requiresCredentials": false,
              "options": { "autoReconnect": false, "connectOnLaunch": false, "useProfileDNS": false },
              "files": { "office.ovpn": "{{B64("remote x")}}", "{{path}}": "{{B64("x")}}" } }
            """);

        var report = await ImportAsync(json, "password1", target);

        Assert.Empty(target.Vpn.Profiles);
        Assert.Single(report.Skipped);
        Assert.DoesNotContain(Directory.EnumerateFiles(Sub("t"), "*", SearchOption.AllDirectories), f => f.EndsWith("passwd", StringComparison.Ordinal) || f.Contains("escape", StringComparison.Ordinal));
    }

    [Theory]
    [InlineData("""{ "office.ovpn": "eA==" }""", "missing.ovpn", "openvpn")]
    [InlineData("""{ "office.ovpn": "eA==" }""", "office.ovpn", "l2tp")]
    [InlineData("""{ "office.ovpn": "not base64!" }""", "office.ovpn", "openvpn")]
    [InlineData("""{ "office.ovpn": "eA==", "OFFICE.ovpn": "eA==" }""", "office.ovpn", "openvpn")]
    public async Task Vpn_IncompleteOrUnknownProfiles_AreSkipped(string files, string config, string kind)
    {
        var target = Fixture.Empty(Sub("t"));
        var json = VpnOnlyFile($$"""
            { "id": "{{Guid.NewGuid()}}", "name": "Broken", "kind": "{{kind}}", "configFileName": "{{config}}",
              "servers": [], "selectedServerIndex": 0, "requiresCredentials": false, "options": {}, "files": {{files}} }
            """);

        var report = await ImportAsync(json, "password1", target);

        Assert.Empty(target.Vpn.Profiles);
        Assert.Contains("Broken", Assert.Single(report.Skipped), StringComparison.Ordinal);
    }

    [Fact]
    public async Task Vpn_TooManyFiles_AreRefused()
    {
        var target = Fixture.Empty(Sub("t"));
        var files = string.Join(", ", Enumerable.Range(0, ProfileVpn.MaxFiles + 1).Select(i => $"\"f{i}.ovpn\": \"eA==\""));
        var json = VpnOnlyFile($$"""
            { "id": "{{Guid.NewGuid()}}", "name": "Many", "kind": "openvpn", "configFileName": "f0.ovpn",
              "servers": [], "selectedServerIndex": 0, "requiresCredentials": false, "options": {}, "files": { {{files}} } }
            """);

        var report = await ImportAsync(json, "password1", target);

        Assert.Empty(target.Vpn.Profiles);
        Assert.Single(report.Skipped);
    }

    [Fact]
    public async Task Vpn_ConnectedProfile_IsNotReplaced()
    {
        var source = Fixture.Populated(Sub("s"));
        var json = Export(source, [ProfileSections.Vpn], "password1");
        var target = Fixture.Empty(Sub("t"));
        var openVpn = source.Vpn.Profiles.First(p => p.Kind == VpnProtocol.OpenVpn);
        target.Vpn.Profiles.Add(openVpn with { Name = "Mine" });
        target.Vpn.InUse.Add(openVpn.Id);

        var report = await ImportAsync(json, "password1", target);

        Assert.Equal("Mine", target.Vpn.Profiles.First(p => p.Id == openVpn.Id).Name);
        Assert.Contains(report.Skipped, s => s.Contains("Office", StringComparison.Ordinal));
    }

    // ======================================= Fixtures =======================================

    /// <summary>
    /// Every fixture in Tests/Fixtures/SettingsProfile — Windows' own and the Mac's — opens and
    /// applies cleanly. The Mac files are optional until they are committed.
    /// </summary>
    [Fact]
    public async Task Fixtures_OpenAndApplyWithoutErrors()
    {
        var directory = FixtureDirectory();
        Assert.True(File.Exists(Path.Combine(directory, "windows-plain.netfluss")), "windows-plain.netfluss is missing");
        Assert.True(File.Exists(Path.Combine(directory, "windows-encrypted.netfluss")), "windows-encrypted.netfluss is missing");

        foreach (var path in Directory.GetFiles(directory, "*.netfluss").Order(StringComparer.Ordinal))
        {
            var name = Path.GetFileName(path);
            var header = ProfileFile.ReadHeader(File.ReadAllText(path));
            var content = ProfileFile.Open(header, header.IsEncrypted ? FixturePassword : null);
            Assert.Contains(ProfileSections.Settings, header.Sections);
            Assert.Contains(ProfileSections.Dns, header.Sections);
            Assert.Contains(ProfileSections.History, header.Sections);
            if (header.IsEncrypted)
            {
                Assert.Contains(ProfileSections.Vpn, header.Sections);
            }

            var target = Fixture.Empty(Sub(name));
            var report = await ProfileImporter.ApplyAsync(content, header.Sections, target.Environment());

            Assert.Equal(2, target.Settings.RefreshIntervalSeconds);
            Assert.NotEmpty(target.Settings.CustomDnsPresets);
            Assert.NotEmpty(target.SpeedTests.Results);
            Assert.DoesNotContain(report.Skipped, s => s.Contains("DNS", StringComparison.Ordinal));
            Assert.DoesNotContain(report.Skipped, s => s.Contains("VPN", StringComparison.Ordinal));
            if (header.IsEncrypted)
            {
                Assert.Contains(target.Vpn.Profiles, p => p.Kind is VpnProtocol.OpenVpn or VpnProtocol.WireGuard);
            }
        }
    }

    /// <summary>
    /// Writes windows-plain.netfluss and windows-encrypted.netfluss. Runs only with
    /// NETFLUSS_WRITE_PROFILE_FIXTURES=1, so the committed files stay byte-stable otherwise.
    /// </summary>
    [Fact]
    public void Fixtures_WriteWindowsFiles()
    {
        if (Environment.GetEnvironmentVariable("NETFLUSS_WRITE_PROFILE_FIXTURES") != "1")
        {
            return;
        }

        var source = Fixture.Populated(Sub("fixture"));
        var createdAt = new DateTimeOffset(2026, 12, 8, 10, 15, 30, TimeSpan.Zero);
        var directory = FixtureDirectory();
        File.WriteAllText(
            Path.Combine(directory, "windows-plain.netfluss"),
            Export(source, [ProfileSections.Settings, ProfileSections.Dns, ProfileSections.History], null, createdAt) + "\n");
        File.WriteAllText(
            Path.Combine(directory, "windows-encrypted.netfluss"),
            Export(source, ProfileSections.All, FixturePassword, createdAt, ProfileFile.DefaultIterations) + "\n");
    }

    // ======================================== Helpers ========================================

    private string Sub(string name) => Path.Combine(_directory, name);

    private static ProfileContent SimpleContent() => new()
    {
        Platform = ProfileFile.WindowsPlatform,
        Sections = [ProfileSections.Settings],
        Payload = new JsonObject { ["settings"] = new JsonObject { ["refreshInterval"] = 2 } },
    };

    private static string Export(Fixture source, IReadOnlyList<string> sections, string? password, DateTimeOffset? createdAt = null, int iterations = FastIterations)
    {
        var content = ProfileExporter.Build(source.Environment(), sections, encrypted: password is not null, new ProfileReport());
        return ProfileFile.Write(content, password, createdAt ?? DateTimeOffset.UtcNow, "0.1.0", iterations);
    }

    private static ProfileReport Import(string json, string? password, Fixture target)
        => ImportAsync(json, password, target).GetAwaiter().GetResult();

    private static async Task<ProfileReport> ImportAsync(string json, string? password, Fixture target)
    {
        var header = ProfileFile.ReadHeader(json);
        var content = ProfileFile.Open(header, password);
        return await ProfileImporter.ApplyAsync(content, header.Sections, target.Environment());
    }

    private static string VpnOnlyFile(string profile)
    {
        var content = new ProfileContent
        {
            Platform = ProfileFile.MacPlatform,
            Sections = [ProfileSections.Vpn],
            Payload = new JsonObject
            {
                ["vpn"] = JsonNode.Parse($$"""{ "profiles": [ {{profile}} ] }"""),
                ["credentials"] = new JsonObject { ["routers"] = new JsonArray() },
            },
        };
        return ProfileFile.Write(content, "password1", DateTimeOffset.UtcNow, "2.9", FastIterations);
    }

    private static List<string> Describe(IEnumerable<DnsPreset> presets)
        => [.. presets.Select(p => $"{p.Id}|{p.Name}|{string.Join(",", p.Servers)}|{p.Transport}|{p.Endpoint}")];

    private static string B64(string text) => Convert.ToBase64String(Encoding.UTF8.GetBytes(text));

    internal static string FixtureDirectory()
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            if (File.Exists(Path.Combine(directory.FullName, "docs", "SETTINGS-PROFILE.md")) || Directory.Exists(Path.Combine(directory.FullName, "Tests", "Fixtures")))
            {
                var fixtures = Path.Combine(directory.FullName, "Tests", "Fixtures", "SettingsProfile");
                Directory.CreateDirectory(fixtures);
                return fixtures;
            }
        }

        throw new DirectoryNotFoundException("Tests/Fixtures/SettingsProfile not found above " + AppContext.BaseDirectory);
    }

    // ======================================== Fakes ========================================

    private sealed class FakeCredentials : IProfileCredentialStore
    {
        private readonly Dictionary<(string, string), (string, string)> _items = [];

        public (string First, string Second)? Load(string service, string account)
            => _items.TryGetValue((service, account.Trim().ToLowerInvariant()), out var pair) ? pair : null;

        public void Save(string service, string account, string first, string second)
            => _items[(service, account.Trim().ToLowerInvariant())] = (first, second);
    }

    private sealed class FakeVpnHost(string root) : IProfileVpnHost
    {
        public VpnProfileStore Store { get; } = new(root);

        public List<VpnProfile> Profiles { get; } = [];

        public HashSet<Guid> InUse { get; } = [];

        IReadOnlyList<VpnProfile> IProfileVpnHost.Profiles => Profiles;

        public IReadOnlyList<VpnConfigFile> ReadFiles(VpnProfile profile) => Store.ReadAllFiles(profile.Id);

        public bool IsInUse(Guid profileId) => InUse.Contains(profileId);

        public Task<(string? Entry, string? Error)> CreateNativeEntryAsync(string name, string server)
            => Task.FromResult<(string?, string?)>(("entry:" + name, null));

        void IProfileVpnHost.Store(VpnProfile profile, IReadOnlyList<VpnConfigFile> files)
        {
            Store.ReplaceFiles(profile.Id, files);
            var index = Profiles.FindIndex(p => p.Id == profile.Id);
            if (index >= 0)
            {
                Profiles[index] = profile;
            }
            else
            {
                Profiles.Add(profile);
            }
        }
    }

    /// <summary>A NetFluss install in a temporary directory: settings, credentials, VPN, history.</summary>
    private sealed class Fixture
    {
        private Fixture(string root)
        {
            Directory.CreateDirectory(root);
            Statistics = new StatisticsStore(Path.Combine(root, "statistics.json"));
            SpeedTests = new SpeedTestHistory(Path.Combine(root, "speedtest-history.json"));
            Vpn = new FakeVpnHost(Path.Combine(root, "VPN"));
            HistoryHost = new StoreHistoryHost(Statistics, SpeedTests);
        }

        public AppSettings Settings { get; } = new();

        public FakeCredentials Credentials { get; } = new();

        public FakeVpnHost Vpn { get; }

        public StatisticsStore Statistics { get; }

        public SpeedTestHistory SpeedTests { get; }

        public StoreHistoryHost HistoryHost { get; }

        public IReadOnlyList<ProfileAdapterInfo> Adapters { get; init; } = [];

        public static Fixture Empty(string root) => new(root);

        public ProfileEnvironment Environment() => new()
        {
            Settings = Settings,
            Adapters = Adapters,
            Credentials = Credentials,
            RouterAccount = kind => kind switch
            {
                RouterKind.UniFi => "192.168.1.1",
                RouterKind.OpnSense => "fw.local:8443",
                _ => string.Empty,
            },
            Vpn = Vpn,
            History = HistoryHost,
            TimeZone = "Europe/Berlin",
        };

        /// <summary>Something in every section, the way a real install would have it.</summary>
        public static Fixture Populated(string root)
        {
            var fixture = new Fixture(root)
            {
                Adapters = [new ProfileAdapterInfo("{WIFI}", "Wi-Fi"), new ProfileAdapterInfo("{ETH}", "Ethernet")],
            };

            var s = fixture.Settings;
            s.RefreshIntervalSeconds = 2;
            s.UseBits = true;
            s.Language = AppLanguage.German;
            s.TrayIconGlyph = "arrows";
            s.ConnectionMode = ConnectionDisplayMode.List;
            s.SetAppHidden("Teams.exe", true);
            s.MeterStyle = MeterStyle.Icon;
            s.ReadoutStyle = ReadoutStyle.Dashboard;
            s.ThemeId = "dracula";
            s.DownloadAccent = "orange";
            s.ShowVpn = true;
            s.UniFiEnabled = true;
            s.UniFiHost = "192.168.1.1";
            s.CollectStatistics = true;
            s.SetAdapterName("{WIFI}", "Office");
            s.SetAdapterHidden("{ETH}", true);
            s.MoveAdapter(["{WIFI}", "{ETH}"], "{ETH}", 0);

            s.CustomDnsPresets =
            [
                new DnsPreset { Id = "custom-pihole", Name = "Pi-hole", Servers = ["192.168.1.2"] },
                new DnsPreset { Id = "custom-nextdns", Name = "NextDNS", Servers = ["45.90.28.0", "45.90.30.0"], Transport = DnsTransport.Https, Endpoint = "https://dns.nextdns.io/abc123" },
                new DnsPreset { Id = "custom-quad9tls", Name = "Quad9 TLS", Servers = ["9.9.9.9"], Transport = DnsTransport.Tls, Endpoint = "dns.quad9.net" },
            ];
            s.RenameDnsPreset("cloudflare", "Work");
            s.SetDnsPresetHidden("opendns", true);
            s.MoveDnsPreset("custom-pihole", 0);
            s.DnsAutoSwitchEnabled = true;
            s.SetDnsRules(
            [
                new DnsRule { Id = "rule-home", Ssid = "Home", PresetId = "custom-pihole" },
                new DnsRule { Id = "rule-cafe", Ssid = "Cafe", Bssid = "aa:bb:cc:dd:ee:ff", PresetId = "quad9-doh", Enabled = false },
            ]);
            s.DnsRuleFallbackPresetId = "custom-pihole";

            var vpn = fixture.Vpn;
            var openVpn = new VpnProfile
            {
                Name = "Office",
                Kind = VpnProtocol.OpenVpn,
                ConfigFileName = "office.ovpn",
                Servers = [new VpnServer { Label = "Frankfurt", Host = "vpn.example", Port = 1194, Transport = "udp", ConfigFileName = "office.ovpn" }],
                RequiresCredentials = true,
                Options = new VpnProfileOptions { AutoReconnect = true, ConnectOnLaunch = true, UseProfileDns = true, DnsPresetId = "custom-pihole" },
                CreatedAt = new DateTimeOffset(2026, 11, 2, 9, 0, 0, 123, TimeSpan.Zero),
            };
            ((IProfileVpnHost)vpn).Store(openVpn,
            [
                new VpnConfigFile("office.ovpn", Encoding.UTF8.GetBytes("client\ndev tun\nproto udp\nremote vpn.example 1194\nca certs/ca.crt\nauth-user-pass\n")),
                new VpnConfigFile("certs/ca.crt", Encoding.UTF8.GetBytes("-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n")),
            ]);
            fixture.Credentials.Save("vpn", openVpn.CredentialAccount, "rob", "s3cret");

            var wireGuard = new VpnProfile
            {
                Name = "Home WG",
                Kind = VpnProtocol.WireGuard,
                ConfigFileName = "home.conf",
                Servers = [new VpnServer { Label = "home", Host = "wg.example", Port = 51820, ConfigFileName = "home.conf" }],
                CreatedAt = new DateTimeOffset(2026, 11, 3, 9, 0, 0, TimeSpan.Zero),
            };
            ((IProfileVpnHost)vpn).Store(wireGuard,
            [
                new VpnConfigFile("home.conf", Encoding.UTF8.GetBytes("[Interface]\nPrivateKey = aGVsbG8taGVsbG8taGVsbG8taGVsbG8taGVsbG8taGU=\nAddress = 10.8.0.2/32\n\n[Peer]\nPublicKey = d29ybGQtd29ybGQtd29ybGQtd29ybGQtd29ybGQtd28=\nEndpoint = wg.example:51820\nAllowedIPs = 0.0.0.0/0\n")),
            ]);

            var ikev2 = new VpnProfile
            {
                Name = "Work IKEv2",
                Kind = VpnProtocol.Ikev2,
                RequiresCredentials = true,
                NativeEntryName = "Work IKEv2",
                OwnsNativeEntry = true,
                Ikev2Server = "vpn.work.example",
                Ikev2Username = "rob@work",
                CreatedAt = new DateTimeOffset(2026, 11, 4, 9, 0, 0, TimeSpan.Zero),
            };
            ((IProfileVpnHost)vpn).Store(ikev2, []);
            fixture.Credentials.Save("vpn", ikev2.CredentialAccount, "rob@work", "ikev2-pass");

            ((IProfileVpnHost)vpn).Store(new VpnProfile { Name = "System", Kind = VpnProtocol.Ikev2, NativeEntryName = "Corp" }, []);

            fixture.Credentials.Save("unifi", "192.168.1.1", "admin", "unifi-pass");
            fixture.Credentials.Save("unifi-apikey", "192.168.1.1", string.Empty, "KEY");
            fixture.Credentials.Save("opnsense", "fw.local:8443", "apikey", "apisecret");
            fixture.Credentials.Save("clash-api", "secret", string.Empty, "clash");

            fixture.Statistics.RecordAdapterDeltas([new AdapterDelta("{WIFI}", "Wi-Fi", false, 123, 45)], new DateTime(2026, 12, 8, 10, 5, 0));
            fixture.Statistics.RecordAppDeltas([new AppDelta("chrome.exe", 70, 7)], new DateTime(2026, 12, 8, 10, 5, 0));
            fixture.Statistics.Flush(force: true, new DateTime(2026, 12, 8, 10, 6, 0));
            fixture.SpeedTests.Add(new SpeedTestResult
            {
                Provider = SpeedTestProvider.MLab,
                StartedAt = new DateTimeOffset(2026, 12, 7, 9, 33, 20, 456, TimeSpan.Zero),
                FinishedAt = new DateTimeOffset(2026, 12, 7, 9, 33, 50, 999, TimeSpan.Zero),
                DownloadMbps = 512.3,
                UploadMbps = 48.1,
                LatencyMs = 12,
                JitterMs = 1.2,
                ServerName = "mlab1-fra05",
                ServerLocation = "Frankfurt",
                Note = "Fixture",
            });

            return fixture;
        }
    }
}
