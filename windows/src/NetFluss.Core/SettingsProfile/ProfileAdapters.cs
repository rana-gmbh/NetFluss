// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Text.Json.Nodes;

namespace NetFluss.Core.SettingsProfile;

/// <summary>An adapter present on this computer: its interface id and the name Windows shows.</summary>
public sealed record ProfileAdapterInfo(string Id, string DisplayName);

/// <summary>
/// The <c>adapters</c> block: custom names, hidden adapters and the order. Interface ids
/// only mean something on the machine that wrote them, so a file from the other platform is
/// matched by the adapter's display name instead.
/// </summary>
public static class ProfileAdapters
{
    public static JsonObject Export(AppSettings settings, IReadOnlyList<ProfileAdapterInfo> present, IReadOnlyDictionary<string, string>? knownNames = null)
    {
        var ids = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var id in settings.AdapterOrder
                     .Concat(settings.AdapterCustomNames.Keys.Order(StringComparer.Ordinal))
                     .Concat(settings.HiddenAdapters))
        {
            if (seen.Add(id))
            {
                ids.Add(id);
            }
        }

        var items = new JsonArray();
        foreach (var id in ids)
        {
            var displayName = present.FirstOrDefault(a => string.Equals(a.Id, id, StringComparison.OrdinalIgnoreCase))?.DisplayName
                              ?? (knownNames is not null && knownNames.TryGetValue(id, out var known) ? known : null)
                              ?? id;
            var custom = settings.AdapterCustomNames.TryGetValue(id, out var name) && !string.IsNullOrWhiteSpace(name) ? name : null;
            items.Add(new JsonObject
            {
                ["id"] = id,
                ["displayName"] = displayName,
                ["customName"] = custom,
                ["hidden"] = settings.IsAdapterHidden(id),
            });
        }

        return new JsonObject
        {
            ["platform"] = ProfileFile.WindowsPlatform,
            ["items"] = items,
            ["order"] = ProfileJson.Array(settings.AdapterOrder),
        };
    }

    /// <summary>Applies names, hidden state and order to the adapters that match; reports the rest.</summary>
    public static void Apply(AppSettings settings, JsonObject block, IReadOnlyList<ProfileAdapterInfo> present, ProfileReport report)
    {
        var samePlatform = ProfileJson.String(block["platform"]) == ProfileFile.WindowsPlatform;
        var names = new Dictionary<string, string>(settings.AdapterCustomNames, StringComparer.OrdinalIgnoreCase);
        var hidden = settings.HiddenAdapters.ToList();
        var mapped = new Dictionary<string, string>(StringComparer.Ordinal);

        string? LocalId(string id, string displayName)
        {
            var byName = present.Where(a => string.Equals(a.DisplayName, displayName, StringComparison.OrdinalIgnoreCase)).ToList();
            if (samePlatform)
            {
                // Windows interface ids are per machine. On the PC that wrote the file the id is
                // the answer; on another PC only the adapter's name can be, and an id that matches
                // nothing here is still kept, so a restore onto the same PC covers adapters that
                // are absent right now.
                return present.Any(a => string.Equals(a.Id, id, StringComparison.OrdinalIgnoreCase)) || byName.Count != 1
                    ? id
                    : byName[0].Id;
            }

            return byName.Count == 1 ? byName[0].Id : null;
        }

        foreach (var node in block["items"] as JsonArray ?? new JsonArray())
        {
            if (node is not JsonObject item || ProfileJson.String(item["id"]) is not { Length: > 0 } id)
            {
                continue;
            }

            var displayName = ProfileJson.String(item["displayName"]) ?? id;
            var customName = ProfileJson.String(item["customName"])?.Trim();
            if (LocalId(id, displayName) is not { } local)
            {
                report.Skip(Localization.L("Adapter “{0}” was not found on this computer.", string.IsNullOrEmpty(customName) ? displayName : customName));
                continue;
            }

            mapped[id] = local;
            if (string.IsNullOrEmpty(customName))
            {
                names.Remove(local);
            }
            else
            {
                names[local] = customName;
            }

            hidden.RemoveAll(h => string.Equals(h, local, StringComparison.OrdinalIgnoreCase));
            if (ProfileJson.Bool(item["hidden"]) == true)
            {
                hidden.Add(local);
            }
        }

        var order = (ProfileJson.Strings(block["order"]) ?? [])
            .Select(id => mapped.TryGetValue(id, out var local) ? local : null)
            .OfType<string>()
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToList();
        if (order.Count > 0)
        {
            settings.AdapterOrder = [.. order, .. settings.AdapterOrder.Where(id => !order.Contains(id, StringComparer.OrdinalIgnoreCase))];
            settings.NotifyReplaced(nameof(AppSettings.AdapterOrder));
        }

        settings.AdapterCustomNames = names;
        settings.HiddenAdapters = hidden;
        settings.NotifyReplaced(nameof(AppSettings.AdapterCustomNames));
        settings.NotifyReplaced(nameof(AppSettings.HiddenAdapters));
    }
}
