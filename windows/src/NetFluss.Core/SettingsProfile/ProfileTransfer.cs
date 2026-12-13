// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Text.Json.Nodes;

namespace NetFluss.Core.SettingsProfile;

/// <summary>
/// Everything an export reads and an import changes. The app fills it from its services;
/// tests fill it with fakes. A part left null is simply not available (its section is left
/// out of an export and skipped on import).
/// </summary>
public sealed class ProfileEnvironment
{
    public required AppSettings Settings { get; init; }

    /// <summary>
    /// Runs a batch of settings changes — <c>SettingsStore.Batch</c> in the app, so the file
    /// is written and the app re-applied once. Defaults to editing <see cref="Settings"/> directly.
    /// </summary>
    public Action<Action<AppSettings>>? EditSettings { get; init; }

    public IReadOnlyList<ProfileAdapterInfo> Adapters { get; init; } = [];

    public IProfileCredentialStore? Credentials { get; init; }

    /// <summary>The Credential Manager account each router's login is stored under right now.</summary>
    public Func<RouterKind, string>? RouterAccount { get; init; }

    public IProfileVpnHost? Vpn { get; init; }

    public IProfileHistoryHost? History { get; init; }

    public string TimeZone { get; init; } = ProfileHistory.CurrentTimeZone();
}

/// <summary>Builds a profile's payload from the chosen sections.</summary>
public static class ProfileExporter
{
    /// <summary>
    /// The content for <paramref name="sections"/>. The <c>vpn</c> section (VPN profiles,
    /// their passwords, router logins, the Clash secret) needs <paramref name="encrypted"/>:
    /// without a password it is dropped, never written in the clear.
    /// </summary>
    public static ProfileContent Build(ProfileEnvironment environment, IEnumerable<string> sections, bool encrypted, ProfileReport report)
    {
        var chosen = ProfileSections.Normalize(sections).ToList();
        if (!encrypted || environment.Vpn is null || environment.Credentials is null)
        {
            chosen.Remove(ProfileSections.Vpn);
        }

        if (environment.History is null)
        {
            chosen.Remove(ProfileSections.History);
        }

        var settings = environment.Settings;
        var payload = new JsonObject();
        foreach (var section in chosen)
        {
            switch (section)
            {
                case ProfileSections.Settings:
                    payload["settings"] = ProfileSettings.ExportShared(settings);
                    payload["windows"] = ProfileSettings.ExportWindows(settings);
                    payload["adapters"] = ProfileAdapters.Export(settings, environment.Adapters, KnownAdapterNames(environment));
                    break;
                case ProfileSections.Dns:
                    payload["dns"] = ProfileDns.Export(settings);
                    break;
                case ProfileSections.Vpn:
                    payload["vpn"] = ProfileVpn.ExportProfiles(environment.Vpn!, environment.Credentials!, report);
                    payload["credentials"] = ProfileVpn.ExportCredentials(environment.Credentials!, environment.RouterAccount);
                    break;
                case ProfileSections.History:
                    payload["history"] = ProfileHistory.Export(environment.History!, environment.TimeZone);
                    break;
            }
        }

        return new ProfileContent { Platform = ProfileFile.WindowsPlatform, Sections = chosen, Payload = payload };
    }

    private static IReadOnlyDictionary<string, string>? KnownAdapterNames(ProfileEnvironment environment)
    {
        try
        {
            return environment.History?.SnapshotStatistics().AdapterDisplayNames;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }
}

/// <summary>Applies the chosen sections of an opened profile.</summary>
public static class ProfileImporter
{
    /// <summary>
    /// Checked sections replace the local ones — except VPN profiles and custom DNS presets,
    /// which are added or updated by id, and history, which is merged. Nothing local is
    /// deleted. Returns what was skipped, for the summary.
    /// </summary>
    public static async Task<ProfileReport> ApplyAsync(ProfileContent content, IEnumerable<string> sections, ProfileEnvironment environment)
    {
        var report = new ProfileReport();
        var chosen = ProfileSections.Normalize(sections).Where(content.Sections.Contains).ToList();
        var payload = content.Payload;
        var edit = environment.EditSettings ?? (change => change(environment.Settings));

        // Settings and DNS in one batch: one write, one re-apply, and DNS presets in place
        // before VPN profiles that name them are stored.
        var settingsBlock = chosen.Contains(ProfileSections.Settings) ? payload : null;
        var dnsBlock = chosen.Contains(ProfileSections.Dns) ? payload["dns"] as JsonObject : null;
        if (settingsBlock is not null || dnsBlock is not null)
        {
            edit(settings =>
            {
                if (settingsBlock is not null)
                {
                    if (settingsBlock["settings"] is JsonObject shared)
                    {
                        ProfileSettings.ApplyShared(settings, shared);
                    }

                    if (settingsBlock["windows"] is JsonObject windows)
                    {
                        ProfileSettings.ApplyWindows(settings, windows);
                    }

                    if (settingsBlock["adapters"] is JsonObject adapters)
                    {
                        ProfileAdapters.Apply(settings, adapters, environment.Adapters, report);
                    }
                }

                if (dnsBlock is not null)
                {
                    ProfileDns.Apply(settings, dnsBlock, report);
                }
            });
        }

        if (chosen.Contains(ProfileSections.Vpn) && environment.Credentials is { } credentials)
        {
            if (payload["credentials"] is JsonObject secrets)
            {
                ProfileVpn.ApplyCredentials(secrets, credentials);
            }

            if (payload["vpn"] is JsonObject vpn && environment.Vpn is { } host)
            {
                await ProfileVpn.ApplyProfilesAsync(vpn, host, credentials, report);
            }
        }

        if (chosen.Contains(ProfileSections.History) && payload["history"] is JsonObject history && environment.History is { } historyHost)
        {
            try
            {
                ProfileHistory.Apply(history, content.Platform, historyHost);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                report.Skip(Localization.L("The settings could not be imported: {0}", e.Message));
            }
        }

        return report;
    }
}
