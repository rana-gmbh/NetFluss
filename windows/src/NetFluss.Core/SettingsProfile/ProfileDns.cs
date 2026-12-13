// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Text.Json.Nodes;

namespace NetFluss.Core.SettingsProfile;

/// <summary>
/// The <c>dns</c> section: custom presets, built-in names, visibility, order and the
/// per-network rules. Custom preset ids are kept as they are, so the rules, the fallback and
/// VPN profiles that point at them go on working after the move.
/// </summary>
public static class ProfileDns
{
    public static JsonObject Export(AppSettings settings)
    {
        var presets = new JsonArray();
        foreach (var preset in settings.CustomDnsPresets)
        {
            presets.Add(new JsonObject
            {
                ["id"] = preset.Id,
                ["name"] = preset.Name,
                ["servers"] = ProfileJson.Array(preset.Servers),
                ["transport"] = preset.Transport is { } transport && preset.IsEncrypted ? DnsTransports.ToWire(transport) : null,
                ["endpoint"] = preset.IsEncrypted ? preset.Endpoint : null,
            });
        }

        var names = new JsonObject();
        foreach (var (id, name) in settings.DnsPresetCustomNames.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            names[id] = name;
        }

        var rules = new JsonArray();
        foreach (var rule in settings.DnsRules)
        {
            rules.Add(new JsonObject
            {
                ["id"] = rule.Id,
                ["ssid"] = rule.Ssid,
                ["bssid"] = string.IsNullOrEmpty(rule.Bssid) ? null : rule.Bssid,
                ["presetId"] = rule.PresetId,
                ["enabled"] = rule.Enabled,
            });
        }

        return new JsonObject
        {
            ["customPresets"] = presets,
            ["presetNames"] = names,
            ["hiddenPresets"] = ProfileJson.Array(settings.HiddenDnsPresets),
            ["presetOrder"] = ProfileJson.Array(settings.DnsPresetOrder),
            ["autoSwitchEnabled"] = settings.DnsAutoSwitchEnabled,
            ["rules"] = rules,

            // A string, never null: the Mac decodes it as one.
            ["fallbackPresetId"] = settings.DnsRuleFallbackPresetId,
        };
    }

    /// <summary>
    /// Adds or replaces custom presets (each through the Add DNS panel's own validation),
    /// adds or replaces rules, and replaces names, visibility, order and the fallback.
    /// </summary>
    public static void Apply(AppSettings settings, JsonObject block, ProfileReport report)
    {
        var builtInIds = DnsPreset.BuiltIn.Select(p => p.Id).ToHashSet(StringComparer.Ordinal);
        var presets = settings.CustomDnsPresets.ToList();

        foreach (var node in block["customPresets"] as JsonArray ?? new JsonArray())
        {
            if (node is not JsonObject entry)
            {
                continue;
            }

            var label = ProfileJson.String(entry["name"]) ?? string.Empty;
            if (Preset(entry, builtInIds) is not { } preset)
            {
                report.Skip(Localization.L("DNS preset “{0}” is not valid.", label));
                continue;
            }

            // Unique among every preset but the one this replaces, built-ins included — the
            // rule the Add DNS panel enforces.
            var taken = DnsPreset.BuiltIn.Select(p => p.Name)
                .Concat(presets.Where(p => p.Id != preset.Id).Select(p => p.Name))
                .ToHashSet(StringComparer.OrdinalIgnoreCase);
            if (taken.Contains(preset.Name))
            {
                var number = 2;
                while (taken.Contains($"{preset.Name} ({number})"))
                {
                    number++;
                }

                preset = preset with { Name = $"{preset.Name} ({number})" };
            }

            var index = presets.FindIndex(p => p.Id == preset.Id);
            if (index >= 0)
            {
                presets[index] = preset;
            }
            else
            {
                presets.Add(preset);
            }
        }

        settings.CustomDnsPresets = presets;
        settings.NotifyReplaced(nameof(AppSettings.CustomDnsPresets));

        var known = builtInIds.Concat(presets.Select(p => p.Id)).ToHashSet(StringComparer.Ordinal);
        var rules = settings.DnsRules.ToList();
        foreach (var node in block["rules"] as JsonArray ?? new JsonArray())
        {
            if (node is not JsonObject entry ||
                ProfileJson.String(entry["ssid"]) is not { Length: > 0 } ssid ||
                ProfileJson.String(entry["presetId"]) is not { } presetId ||
                !known.Contains(presetId))
            {
                continue;
            }

            var id = ProfileJson.String(entry["id"]) is { Length: > 0 } given ? given : Guid.NewGuid().ToString();
            var bssid = ProfileJson.String(entry["bssid"]);
            var rule = new DnsRule
            {
                Id = id,
                Ssid = ssid,
                Bssid = string.IsNullOrEmpty(bssid) ? null : bssid,
                PresetId = presetId,
                Enabled = ProfileJson.Bool(entry["enabled"]) ?? true,
            };

            var index = rules.FindIndex(r => r.Id == id);
            if (index >= 0)
            {
                rules[index] = rule;
            }
            else
            {
                rules.Add(rule);
            }
        }

        settings.SetDnsRules(rules);

        if (block["presetNames"] is JsonObject names)
        {
            var renamed = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var (id, value) in names)
            {
                if (builtInIds.Contains(id) && ProfileJson.String(value)?.Trim() is { Length: > 0 } name)
                {
                    renamed[id] = name;
                }
            }

            settings.DnsPresetCustomNames = renamed;
            settings.NotifyReplaced(nameof(AppSettings.DnsPresetCustomNames));
        }

        if (ProfileJson.Strings(block["hiddenPresets"]) is { } hidden)
        {
            settings.HiddenDnsPresets = [.. hidden.Distinct(StringComparer.Ordinal)];
            settings.NotifyReplaced(nameof(AppSettings.HiddenDnsPresets));
        }

        if (ProfileJson.Strings(block["presetOrder"]) is { } order)
        {
            settings.DnsPresetOrder = [.. order.Distinct(StringComparer.Ordinal)];
            settings.NotifyReplaced(nameof(AppSettings.DnsPresetOrder));
        }

        if (ProfileJson.Bool(block["autoSwitchEnabled"]) is { } autoSwitch)
        {
            settings.DnsAutoSwitchEnabled = autoSwitch;
        }

        if (block.ContainsKey("fallbackPresetId"))
        {
            var fallback = ProfileJson.String(block["fallbackPresetId"]);
            settings.DnsRuleFallbackPresetId = fallback is not null && known.Contains(fallback) ? fallback : string.Empty;
        }

        // The file decides which encrypted built-ins are hidden: none of them is "new" here
        // any more, so the next launch must not hide them again.
        settings.DnsSeenEncryptedBuiltIns = [.. DnsPreset.EncryptedBuiltIn.Select(p => p.Id)];
        settings.NotifyReplaced(nameof(AppSettings.DnsSeenEncryptedBuiltIns));
    }

    /// <summary>The preset an entry describes, or null if the Add DNS panel would refuse it.</summary>
    internal static DnsPreset? Preset(JsonObject entry, IReadOnlySet<string> builtInIds)
    {
        if (ProfileJson.String(entry["id"]) is not { Length: > 0 } id || builtInIds.Contains(id) ||
            ProfileJson.Strings(entry["servers"]) is not { } rawServers)
        {
            return null;
        }

        DnsTransport? transport = null;
        if (entry["transport"] is not null)
        {
            transport = DnsTransports.FromWire(ProfileJson.String(entry["transport"]));
            if (transport is null)
            {
                return null;
            }
        }

        var servers = rawServers.Select(s => s.Trim()).Where(s => s.Length > 0).ToList();
        var validation = AppSettings.ValidateDnsPreset(ProfileJson.String(entry["name"]), servers, transport, ProfileJson.String(entry["endpoint"]), out var name, out var endpoint);
        if (!validation.IsValid)
        {
            return null;
        }

        return new DnsPreset { Id = id, Name = name, Servers = servers, Transport = transport, Endpoint = endpoint };
    }
}
