// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Text.Json.Nodes;

namespace NetFluss.Core.SettingsProfile;

/// <summary>Usage history and speed tests, as the profile code sees them.</summary>
public interface IProfileHistoryHost
{
    StatisticsArchive SnapshotStatistics();

    /// <summary>Runs <paramref name="merge"/> on the live archive (backed up first) and saves it if it returns true.</summary>
    void MergeStatistics(Func<StatisticsArchive, bool> merge);

    IReadOnlyList<SpeedTestResult> SpeedTests { get; }

    void MergeSpeedTests(IEnumerable<SpeedTestResult> results);
}

/// <summary>The history host over the real stores.</summary>
public sealed class StoreHistoryHost(StatisticsStore statistics, SpeedTestHistory speedTests) : IProfileHistoryHost
{
    public StatisticsArchive SnapshotStatistics() => statistics.Snapshot();

    public void MergeStatistics(Func<StatisticsArchive, bool> merge) => statistics.Import(merge, DateTime.Now);

    public IReadOnlyList<SpeedTestResult> SpeedTests => speedTests.Results;

    public void MergeSpeedTests(IEnumerable<SpeedTestResult> results) => speedTests.Merge(results);
}

/// <summary>
/// The <c>history</c> section: hourly and daily buckets exactly as in statistics.json, plus
/// the speed test history. Import takes the larger value per bucket and item, so a file
/// imported twice — or a history that both computers share part of — is never counted twice.
/// </summary>
public static class ProfileHistory
{
    private static readonly string[] AdapterAndNodeMaps = ["adapterHourly", "adapterDaily", "nodeHourly", "nodeDaily"];
    private static readonly string[] AppMaps = ["appHourly", "appDaily"];

    /// <summary>This computer's IANA time zone; Windows ids are converted.</summary>
    public static string CurrentTimeZone()
    {
        var local = TimeZoneInfo.Local;
        if (local.HasIanaId)
        {
            return local.Id;
        }

        return TimeZoneInfo.TryConvertWindowsIdToIanaId(local.Id, out var iana) ? iana : local.Id;
    }

    public static JsonObject Export(IProfileHistoryHost host, string timeZone)
    {
        var archive = host.SnapshotStatistics();
        var names = new JsonObject();
        foreach (var (id, name) in archive.AdapterDisplayNames.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            names[id] = name;
        }

        var statistics = new JsonObject
        {
            ["adapterDisplayNames"] = names,
            ["adapterHourly"] = Buckets(archive.AdapterHourly),
            ["adapterDaily"] = Buckets(archive.AdapterDaily),
            ["appHourly"] = Buckets(archive.AppHourly),
            ["appDaily"] = Buckets(archive.AppDaily),
            ["nodeHourly"] = Buckets(archive.NodeHourly),
            ["nodeDaily"] = Buckets(archive.NodeDaily),
        };

        var tests = new JsonArray();
        foreach (var test in host.SpeedTests)
        {
            tests.Add(new JsonObject
            {
                ["id"] = test.Id.ToString("D"),
                ["provider"] = test.Provider.Id(),
                ["startedAt"] = ProfileDates.Format(test.StartedAt),
                ["finishedAt"] = ProfileDates.Format(test.FinishedAt),
                ["downloadMbps"] = test.DownloadMbps,
                ["uploadMbps"] = test.UploadMbps,
                ["latencyMs"] = test.LatencyMs,
                ["jitterMs"] = test.JitterMs,
                ["serverName"] = test.ServerName,
                ["serverLocation"] = test.ServerLocation,
                ["note"] = test.Note,
            });
        }

        return new JsonObject
        {
            ["timeZone"] = timeZone,
            ["statistics"] = statistics,
            ["speedTests"] = tests,
        };
    }

    /// <summary>Merges the section into the host. App buckets only come from a file written on Windows.</summary>
    public static void Apply(JsonObject block, string writerPlatform, IProfileHistoryHost host)
    {
        if (block["statistics"] is JsonObject statistics)
        {
            var includeApps = writerPlatform == ProfileFile.WindowsPlatform;
            host.MergeStatistics(archive => Merge(archive, statistics, includeApps));
        }

        var tests = new List<SpeedTestResult>();
        foreach (var node in block["speedTests"] as JsonArray ?? new JsonArray())
        {
            if (node is JsonObject entry && SpeedTest(entry) is { } test)
            {
                tests.Add(test);
            }
        }

        if (tests.Count > 0)
        {
            host.MergeSpeedTests(tests);
        }
    }

    /// <summary>The max-merge itself; true when anything grew.</summary>
    public static bool Merge(StatisticsArchive archive, JsonObject statistics, bool includeApps)
    {
        var changed = false;
        if (statistics["adapterDisplayNames"] is JsonObject names)
        {
            foreach (var (id, node) in names)
            {
                if (ProfileJson.String(node) is { Length: > 0 } name && !archive.AdapterDisplayNames.ContainsKey(id))
                {
                    archive.AdapterDisplayNames[id] = name;
                    changed = true;
                }
            }
        }

        foreach (var key in includeApps ? AdapterAndNodeMaps.Concat(AppMaps) : AdapterAndNodeMaps)
        {
            if (statistics[key] is not JsonObject buckets)
            {
                continue;
            }

            var target = key switch
            {
                "adapterHourly" => archive.AdapterHourly,
                "adapterDaily" => archive.AdapterDaily,
                "nodeHourly" => archive.NodeHourly,
                "nodeDaily" => archive.NodeDaily,
                "appHourly" => archive.AppHourly,
                _ => archive.AppDaily,
            };
            var hourly = key.EndsWith("Hourly", StringComparison.Ordinal);
            changed |= MergeBuckets(target, buckets, hourly);
        }

        return changed;
    }

    private static bool MergeBuckets(Dictionary<string, Dictionary<string, TrafficAmounts>> target, JsonObject buckets, bool hourly)
    {
        var changed = false;
        foreach (var (bucketKey, bucketNode) in buckets)
        {
            // Hourly "yyyy-MM-dd-HH", daily "yyyy-MM-dd": anything else is not a bucket.
            if (bucketNode is not JsonObject items || bucketKey.Split('-').Length != (hourly ? 4 : 3) || StatisticsStore.ParseKey(bucketKey) is null)
            {
                continue;
            }

            foreach (var (item, amountsNode) in items)
            {
                if (amountsNode is not JsonObject amounts)
                {
                    continue;
                }

                var download = ProfileJson.UInt64(amounts["downloadBytes"]) ?? 0;
                var upload = ProfileJson.UInt64(amounts["uploadBytes"]) ?? 0;
                if (download == 0 && upload == 0)
                {
                    continue;
                }

                if (!target.TryGetValue(bucketKey, out var bucket))
                {
                    bucket = new Dictionary<string, TrafficAmounts>(StringComparer.Ordinal);
                    target[bucketKey] = bucket;
                }

                if (!bucket.TryGetValue(item, out var current))
                {
                    current = new TrafficAmounts();
                    bucket[item] = current;
                }

                if (download > current.DownloadBytes)
                {
                    current.DownloadBytes = download;
                    changed = true;
                }

                if (upload > current.UploadBytes)
                {
                    current.UploadBytes = upload;
                    changed = true;
                }
            }
        }

        return changed;
    }

    private static JsonObject Buckets(Dictionary<string, Dictionary<string, TrafficAmounts>> storage)
    {
        var result = new JsonObject();
        foreach (var (bucketKey, items) in storage.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            var bucket = new JsonObject();
            foreach (var (item, amounts) in items.OrderBy(p => p.Key, StringComparer.Ordinal))
            {
                bucket[item] = new JsonObject
                {
                    ["downloadBytes"] = amounts.DownloadBytes,
                    ["uploadBytes"] = amounts.UploadBytes,
                };
            }

            result[bucketKey] = bucket;
        }

        return result;
    }

    private static SpeedTestResult? SpeedTest(JsonObject entry)
    {
        if (!Guid.TryParse(ProfileJson.String(entry["id"]), out var id) ||
            ProfileJson.String(entry["provider"]) is not ("mlab" or "cloudflare") ||
            ProfileDates.Parse(ProfileJson.String(entry["startedAt"])) is not { } started ||
            ProfileDates.Parse(ProfileJson.String(entry["finishedAt"])) is not { } finished)
        {
            return null;
        }

        return new SpeedTestResult
        {
            Id = id,
            Provider = SpeedTestProviders.FromId(ProfileJson.String(entry["provider"])),
            StartedAt = started.ToLocalTime(),
            FinishedAt = finished.ToLocalTime(),
            DownloadMbps = ProfileJson.Number(entry["downloadMbps"]),
            UploadMbps = ProfileJson.Number(entry["uploadMbps"]),
            LatencyMs = ProfileJson.Number(entry["latencyMs"]),
            JitterMs = ProfileJson.Number(entry["jitterMs"]),
            ServerName = ProfileJson.String(entry["serverName"]),
            ServerLocation = ProfileJson.String(entry["serverLocation"]),
            Note = ProfileJson.String(entry["note"]),
        };
    }
}
