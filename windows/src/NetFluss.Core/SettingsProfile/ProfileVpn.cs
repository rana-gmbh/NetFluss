// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Text.Json.Nodes;
using NetFluss.Core.Vpn;

namespace NetFluss.Core.SettingsProfile;

/// <summary>Credential Manager, as the profile code sees it: pairs under a service and an account.</summary>
public interface IProfileCredentialStore
{
    (string First, string Second)? Load(string service, string account);

    void Save(string service, string account, string first, string second);
}

/// <summary>
/// The VPN client, as the profile code sees it. The app's <c>VpnManager</c> implements it;
/// tests use a fake over a temporary <see cref="VpnProfileStore"/>.
/// </summary>
public interface IProfileVpnHost
{
    IReadOnlyList<VpnProfile> Profiles { get; }

    /// <summary>Every file in the profile's folder.</summary>
    IReadOnlyList<VpnConfigFile> ReadFiles(VpnProfile profile);

    /// <summary>Whether the profile is connected or connecting, so must not be replaced now.</summary>
    bool IsInUse(Guid profileId);

    /// <summary>Creates a Windows IKEv2 connection; returns its entry name, or the error.</summary>
    Task<(string? Entry, string? Error)> CreateNativeEntryAsync(string name, string server);

    /// <summary>Adds the profile, or replaces the one with its id; its folder becomes exactly <paramref name="files"/>.</summary>
    void Store(VpnProfile profile, IReadOnlyList<VpnConfigFile> files);
}

/// <summary>What an import or export left out, in the words the summary shows.</summary>
public sealed class ProfileReport
{
    private readonly List<string> _skipped = [];

    public IReadOnlyList<string> Skipped => _skipped;

    public void Skip(string message) => _skipped.Add(message);
}

/// <summary>
/// The <c>vpn</c> and <c>credentials</c> blocks — only ever in an encrypted file. Config
/// files travel inline (base64) with the stored username and password; router logins and
/// the Clash API secret go in <c>credentials</c>.
/// </summary>
public static class ProfileVpn
{
    /// <summary>The Credential Manager service VPN passwords live under (account <c>vpn.&lt;id&gt;</c>).</summary>
    public const string VpnCredentialService = "vpn";

    /// <summary>The UniFi API-key service: <c>RouterService.ApiKeyService</c> in the app.</summary>
    public const string UniFiApiKeyService = "unifi-apikey";

    /// <summary><c>StatisticsService</c>'s Clash API secret.</summary>
    public const string ClashSecretService = "clash-api";

    public const string ClashSecretAccount = "secret";

    public const int MaxFiles = 2000;
    public const int MaxFileBytes = 5 * 1024 * 1024;

    // ======================================= Export =======================================

    public static JsonObject ExportProfiles(IProfileVpnHost host, IProfileCredentialStore credentials, ProfileReport report)
    {
        var profiles = new JsonArray();
        foreach (var profile in host.Profiles)
        {
            if (profile.Kind == VpnProtocol.Ikev2 && !profile.OwnsNativeEntry)
            {
                report.Skip(Localization.L("VPN profile “{0}” uses a connection set up outside NetFluss and was not exported.", profile.Name));
                continue;
            }

            var files = new JsonObject();
            if (profile.Kind != VpnProtocol.Ikev2)
            {
                IReadOnlyList<VpnConfigFile> read;
                try
                {
                    read = host.ReadFiles(profile);
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                {
                    report.Skip(Localization.L("VPN profile “{0}”: {1}", profile.Name, e.Message));
                    continue;
                }

                if (read.Count > MaxFiles || read.Any(f => f.Data.Length > MaxFileBytes || !IsSafePath(f.Name)) ||
                    !read.Any(f => f.Name == profile.ConfigFileName))
                {
                    report.Skip(Localization.L("VPN profile “{0}”: {1}", profile.Name, Localization.L("The profile's files are incomplete or unsafe.")));
                    continue;
                }

                foreach (var file in read)
                {
                    files[file.Name] = Convert.ToBase64String(file.Data);
                }
            }

            var servers = new JsonArray();
            foreach (var server in profile.Kind == VpnProtocol.Ikev2 ? Array.Empty<VpnServer>() : profile.Servers)
            {
                servers.Add(new JsonObject
                {
                    ["id"] = server.Id.ToString("D"),
                    ["label"] = server.Label,
                    ["host"] = server.Host,
                    ["port"] = server.Port,
                    ["transport"] = server.Transport,
                    ["configFileName"] = server.ConfigFileName,
                });
            }

            var stored = credentials.Load(VpnCredentialService, profile.CredentialAccount);
            profiles.Add(new JsonObject
            {
                ["id"] = profile.Id.ToString("D"),
                ["name"] = profile.Name,
                ["kind"] = KindName(profile.Kind),
                ["configFileName"] = profile.Kind == VpnProtocol.Ikev2 ? string.Empty : profile.ConfigFileName,
                ["servers"] = servers,
                ["selectedServerIndex"] = profile.SelectedServerIndex,
                ["requiresCredentials"] = profile.RequiresCredentials,

                // Windows keeps no separate remote id: the server name is what it checks the
                // certificate against, which is what the Mac's remote identifier usually is.
                ["ikev2"] = profile.Kind == VpnProtocol.Ikev2
                    ? new JsonObject
                    {
                        ["server"] = profile.Ikev2Server ?? string.Empty,
                        ["remoteId"] = profile.Ikev2Server ?? string.Empty,
                        ["username"] = profile.Ikev2Username ?? stored?.First ?? string.Empty,
                    }
                    : null,
                ["options"] = new JsonObject
                {
                    ["autoReconnect"] = profile.Options.AutoReconnect,
                    ["killSwitch"] = false,
                    ["connectOnLaunch"] = profile.Options.ConnectOnLaunch,
                    ["useProfileDNS"] = profile.Options.UseProfileDns,
                    ["dnsPresetId"] = profile.Options.DnsPresetId,
                },
                ["createdAt"] = ProfileDates.Format(profile.CreatedAt),
                ["files"] = files,
                ["credentials"] = stored is { } pair
                    ? new JsonObject
                    {
                        ["username"] = pair.First.Length > 0 ? pair.First : null,
                        ["password"] = pair.Second,
                    }
                    : null,
            });
        }

        return new JsonObject { ["profiles"] = profiles };
    }

    /// <summary>Router logins for the hosts in use, and the Clash API secret.</summary>
    public static JsonObject ExportCredentials(IProfileCredentialStore credentials, Func<RouterKind, string>? routerAccount)
    {
        var routers = new JsonArray();
        if (routerAccount is not null)
        {
            void Add(string kind, string service, string account, bool keyOnly)
            {
                if (credentials.Load(service, account) is not { } pair || pair.Second.Length == 0)
                {
                    return;
                }

                routers.Add(new JsonObject
                {
                    ["kind"] = kind,
                    ["account"] = account,
                    ["username"] = keyOnly || pair.First.Length == 0 ? null : pair.First,
                    ["password"] = pair.Second,
                });
            }

            foreach (var (kind, name) in new[] { (RouterKind.UniFi, "unifi"), (RouterKind.OpenWrt, "openwrt"), (RouterKind.OpnSense, "opnsense") })
            {
                var account = routerAccount(kind);
                if (account.Length == 0)
                {
                    continue;
                }

                Add(name, kind.CredentialService(), account, keyOnly: false);
                if (kind == RouterKind.UniFi)
                {
                    Add("unifiApiKey", UniFiApiKeyService, account, keyOnly: true);
                }
            }
        }

        var block = new JsonObject { ["routers"] = routers };
        if (credentials.Load(ClashSecretService, ClashSecretAccount) is { Second.Length: > 0 } secret)
        {
            block["clashApiSecret"] = secret.Second;
        }

        return block;
    }

    // ======================================= Import =======================================

    /// <summary>Stores router logins and the Clash secret under the accounts the file names.</summary>
    public static void ApplyCredentials(JsonObject block, IProfileCredentialStore credentials)
    {
        foreach (var node in block["routers"] as JsonArray ?? new JsonArray())
        {
            if (node is not JsonObject entry ||
                ProfileJson.String(entry["account"])?.Trim() is not { Length: > 0 } account ||
                ProfileJson.String(entry["password"]) is not { Length: > 0 } password)
            {
                continue;
            }

            var username = ProfileJson.String(entry["username"])?.Trim() ?? string.Empty;
            switch (ProfileJson.String(entry["kind"]))
            {
                case "unifi":
                    credentials.Save(RouterKind.UniFi.CredentialService(), account, username, password);
                    break;
                case "unifiApiKey":
                    credentials.Save(UniFiApiKeyService, account, string.Empty, password.Trim());
                    break;
                case "openwrt":
                    credentials.Save(RouterKind.OpenWrt.CredentialService(), account, username, password);
                    break;
                case "opnsense":
                    credentials.Save(RouterKind.OpnSense.CredentialService(), account, username, password);
                    break;
            }
        }

        if (ProfileJson.String(block["clashApiSecret"]) is { Length: > 0 } secret)
        {
            credentials.Save(ClashSecretService, ClashSecretAccount, string.Empty, secret);
        }
    }

    /// <summary>
    /// Adds every profile, or replaces the one with the same id; nothing local is removed.
    /// Each profile is checked the way the normal VPN import checks files.
    /// </summary>
    public static async Task ApplyProfilesAsync(JsonObject block, IProfileVpnHost host, IProfileCredentialStore credentials, ProfileReport report)
    {
        var entries = (block["profiles"] as JsonArray ?? new JsonArray()).OfType<JsonObject>().ToList();
        var importedIds = entries.Select(e => ParseGuid(ProfileJson.String(e["id"]))).OfType<Guid>().ToHashSet();

        // One tunnel at a time, so one connect-at-launch profile: a local one that is not being
        // replaced keeps the flag, and otherwise the first imported profile that asks gets it.
        var someoneConnectsOnLaunch = host.Profiles.Any(p => p.Options.ConnectOnLaunch && !importedIds.Contains(p.Id));

        foreach (var entry in entries)
        {
            var name = ProfileJson.String(entry["name"])?.Trim() ?? string.Empty;
            if (name.Length == 0)
            {
                continue;
            }

            void Skip(string reason) => report.Skip(Localization.L("VPN profile “{0}”: {1}", name, reason));
            string Unsafe() => Localization.L("The profile's files are incomplete or unsafe.");

            if (KindFromName(ProfileJson.String(entry["kind"])) is not { } kind)
            {
                Skip(Localization.L("Unsupported profile type."));
                continue;
            }

            var id = ParseGuid(ProfileJson.String(entry["id"])) ?? Guid.NewGuid();
            var existing = host.Profiles.FirstOrDefault(p => p.Id == id);
            if (existing is not null && host.IsInUse(id))
            {
                Skip(Localization.L("Disconnect it first, then import again."));
                continue;
            }

            if (Files(entry["files"] as JsonObject) is not { } files)
            {
                Skip(Unsafe());
                continue;
            }

            var configFileName = ProfileJson.String(entry["configFileName"]) ?? string.Empty;
            var servers = new List<VpnServer>();
            foreach (var node in entry["servers"] as JsonArray ?? new JsonArray())
            {
                if (node is not JsonObject server)
                {
                    continue;
                }

                servers.Add(new VpnServer
                {
                    Id = ParseGuid(ProfileJson.String(server["id"])) ?? Guid.NewGuid(),
                    Label = ProfileJson.String(server["label"]) ?? string.Empty,
                    Host = ProfileJson.String(server["host"]) ?? string.Empty,
                    Port = ProfileJson.Int(server["port"]) is { } port and > 0 and <= 65535 ? port : null,
                    Transport = ProfileJson.String(server["transport"]),
                    ConfigFileName = ProfileJson.String(server["configFileName"]),
                });
            }

            var optionsNode = entry["options"] as JsonObject ?? new JsonObject();
            var connectOnLaunch = ProfileJson.Bool(optionsNode["connectOnLaunch"]) == true && !someoneConnectsOnLaunch;
            someoneConnectsOnLaunch |= connectOnLaunch;
            var options = new VpnProfileOptions
            {
                AutoReconnect = ProfileJson.Bool(optionsNode["autoReconnect"]) ?? false,
                ConnectOnLaunch = connectOnLaunch,
                UseProfileDns = ProfileJson.Bool(optionsNode["useProfileDNS"]) ?? false,
                DnsPresetId = ProfileJson.String(optionsNode["dnsPresetId"]) is { Length: > 0 } preset ? preset : null,
            };

            var stored = entry["credentials"] as JsonObject;
            var username = ProfileJson.String(stored?["username"]);
            var password = ProfileJson.String(stored?["password"]);
            var createdAt = ProfileDates.Parse(ProfileJson.String(entry["createdAt"])) ?? DateTimeOffset.Now;

            VpnProfile profile;
            if (kind == VpnProtocol.Ikev2)
            {
                var ikev2 = entry["ikev2"] as JsonObject;
                if (ProfileJson.String(ikev2?["server"])?.Trim() is not { Length: > 0 } server)
                {
                    Skip(Unsafe());
                    continue;
                }

                var ikev2User = ProfileJson.String(ikev2?["username"])?.Trim() is { Length: > 0 } user ? user : username?.Trim() ?? string.Empty;

                // A replaced profile keeps the Windows connection NetFluss made for it when it
                // still dials the same server; otherwise a new one is created. An old one is
                // left in place — an import never deletes anything local.
                string entryName;
                if (existing is { OwnsNativeEntry: true, NativeEntryName: { } kept } &&
                    string.Equals(existing.Ikev2Server, server, StringComparison.OrdinalIgnoreCase))
                {
                    entryName = kept;
                }
                else
                {
                    var (created, error) = await host.CreateNativeEntryAsync(name, server);
                    if (created is null)
                    {
                        Skip(error ?? Unsafe());
                        continue;
                    }

                    entryName = created;
                }

                profile = new VpnProfile
                {
                    Id = id,
                    Name = name,
                    Kind = kind,
                    RequiresCredentials = true,
                    NativeEntryName = entryName,
                    OwnsNativeEntry = true,
                    Ikev2Server = server,
                    Ikev2Username = ikev2User,
                    Options = options,
                    CreatedAt = createdAt,
                };
                files = [];
                username ??= ikev2User;
            }
            else
            {
                if (!IsSafePath(configFileName) || !files.Any(f => f.Name == configFileName) ||
                    servers.Any(s => s.ConfigFileName is { } file && !files.Any(f => f.Name == file)))
                {
                    Skip(Unsafe());
                    continue;
                }

                var selected = ProfileJson.Int(entry["selectedServerIndex"]) ?? 0;
                profile = new VpnProfile
                {
                    Id = id,
                    Name = name,
                    Kind = kind,
                    ConfigFileName = configFileName,
                    Servers = servers,
                    SelectedServerIndex = selected >= 0 && selected < servers.Count ? selected : 0,
                    RequiresCredentials = ProfileJson.Bool(entry["requiresCredentials"]) ?? false,
                    Options = options,
                    CreatedAt = createdAt,
                };
            }

            try
            {
                host.Store(profile, files);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                Skip(e.Message);
                continue;
            }

            if (!string.IsNullOrEmpty(username) || !string.IsNullOrEmpty(password))
            {
                credentials.Save(VpnCredentialService, profile.CredentialAccount, username ?? string.Empty, password ?? string.Empty);
            }
        }
    }

    /// <summary>
    /// A path inside the profile's folder: relative, '/'-separated, no empty, "." or ".."
    /// segments, nothing a drive letter or stream name could hide behind.
    /// </summary>
    public static bool IsSafePath(string path)
        => path.Length > 0 && !path.Contains('\\') && !path.Contains('\0') && !path.StartsWith('/') && !path.StartsWith('~') &&
           !path.Split('/').Any(part => part.Length == 0) && VpnConfigImporter.IsSafeRelative(path);

    /// <summary>The <c>files</c> map decoded, or null if any entry breaks the import rules.</summary>
    internal static List<VpnConfigFile>? Files(JsonObject? block)
    {
        var files = new List<VpnConfigFile>();
        if (block is null)
        {
            return files;
        }

        if (block.Count > MaxFiles)
        {
            return null;
        }

        foreach (var (path, node) in block)
        {
            if (!IsSafePath(path) || ProfileJson.String(node) is not { } base64)
            {
                return null;
            }

            byte[] data;
            try
            {
                data = Convert.FromBase64String(base64);
            }
            catch (FormatException)
            {
                return null;
            }

            if (data.Length > MaxFileBytes)
            {
                return null;
            }

            files.Add(new VpnConfigFile(path, data));
        }

        // Two names Windows would treat as one file must not overwrite each other.
        return files.Select(f => f.Name).Distinct(StringComparer.OrdinalIgnoreCase).Count() == files.Count ? files : null;
    }

    public static string KindName(VpnProtocol kind) => kind switch
    {
        VpnProtocol.OpenVpn => "openvpn",
        VpnProtocol.WireGuard => "wireguard",
        _ => "ikev2",
    };

    public static VpnProtocol? KindFromName(string? name) => name switch
    {
        "openvpn" => VpnProtocol.OpenVpn,
        "wireguard" => VpnProtocol.WireGuard,
        "ikev2" => VpnProtocol.Ikev2,
        _ => null,
    };

    private static Guid? ParseGuid(string? text) => Guid.TryParse(text, out var id) ? id : null;
}
