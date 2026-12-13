// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace NetFluss.Core.SettingsProfile;

/// <summary>What a profile file says about itself before any password is asked for.</summary>
public sealed class ProfileHeader
{
    public DateTimeOffset? CreatedAt { get; init; }

    /// <summary>"macos" or "windows": the writer.</summary>
    public required string Platform { get; init; }

    public string? AppVersion { get; init; }

    /// <summary>Known sections the file lists, in canonical order.</summary>
    public required IReadOnlyList<string> Sections { get; init; }

    public bool IsEncrypted { get; init; }

    internal JsonObject Root { get; init; } = new();
}

/// <summary>An opened profile: the writer's platform, its sections and the payload.</summary>
public sealed class ProfileContent
{
    public required string Platform { get; init; }

    public required IReadOnlyList<string> Sections { get; init; }

    public required JsonObject Payload { get; init; }
}

/// <summary>
/// The <c>.netfluss</c> envelope (docs/SETTINGS-PROFILE.md): plain JSON with a
/// <c>payload</c>, or an <c>encryption</c> block and a <c>ciphertext</c> holding the
/// payload sealed with AES-256-GCM under a PBKDF2-SHA256 key.
/// </summary>
public static class ProfileFile
{
    public const string FormatName = "netfluss-profile";
    public const int CurrentVersion = 1;
    public const string WindowsPlatform = "windows";
    public const string MacPlatform = "macos";

    public const int DefaultIterations = 600_000;
    public const int MinimumIterations = 100_000;
    public const int MaximumIterations = 10_000_000;

    private const string Kdf = "pbkdf2-sha256";
    private const string Cipher = "aes-256-gcm";
    private const int SaltBytes = 16;
    private const int NonceBytes = 12;
    private const int TagBytes = 16;
    private const int KeyBytes = 32;

    private static readonly byte[] AdditionalData = Encoding.ASCII.GetBytes("netfluss-profile/1");

    private static readonly JsonSerializerOptions Indented = new() { WriteIndented = true };

    /// <summary>Duplicate keys are refused up front rather than throwing halfway through an import.</summary>
    private static readonly JsonDocumentOptions ParseOptions = new() { AllowTrailingCommas = true, AllowDuplicateProperties = false };

    /// <summary>
    /// The whole file. With a password the payload is encrypted; a <c>vpn</c> section is only
    /// ever written that way, so asking for one without a password is a programming error.
    /// </summary>
    public static string Write(ProfileContent content, string? password, DateTimeOffset createdAt, string appVersion, int iterations = DefaultIterations)
    {
        var sections = ProfileSections.Normalize(content.Sections);
        if (string.IsNullOrEmpty(password) && (sections.Contains(ProfileSections.Vpn) || content.Payload.ContainsKey("vpn") || content.Payload.ContainsKey("credentials")))
        {
            throw new InvalidOperationException("VPN profiles and secrets are only written to an encrypted file.");
        }

        if (iterations is < MinimumIterations or > MaximumIterations)
        {
            throw new ArgumentOutOfRangeException(nameof(iterations));
        }

        var root = new JsonObject
        {
            ["format"] = FormatName,
            ["version"] = CurrentVersion,
            ["createdAt"] = ProfileDates.Format(createdAt),
            ["platform"] = content.Platform,
            ["appVersion"] = appVersion,
            ["sections"] = ProfileJson.Array(sections),
        };

        if (string.IsNullOrEmpty(password))
        {
            root["payload"] = content.Payload.DeepClone();
        }
        else
        {
            var plaintext = Encoding.UTF8.GetBytes(content.Payload.ToJsonString());
            var salt = RandomNumberGenerator.GetBytes(SaltBytes);
            var nonce = RandomNumberGenerator.GetBytes(NonceBytes);
            var key = DeriveKey(password, salt, iterations);
            var sealedBytes = new byte[plaintext.Length + TagBytes];
            try
            {
                using var aes = new AesGcm(key, TagBytes);
                aes.Encrypt(nonce, plaintext, sealedBytes.AsSpan(0, plaintext.Length), sealedBytes.AsSpan(plaintext.Length), AdditionalData);
            }
            finally
            {
                CryptographicOperations.ZeroMemory(key);
                CryptographicOperations.ZeroMemory(plaintext);
            }

            root["encryption"] = new JsonObject
            {
                ["kdf"] = Kdf,
                ["iterations"] = iterations,
                ["salt"] = Convert.ToBase64String(salt),
                ["cipher"] = Cipher,
                ["nonce"] = Convert.ToBase64String(nonce),
            };
            root["ciphertext"] = Convert.ToBase64String(sealedBytes);
        }

        return root.ToJsonString(Indented);
    }

    /// <summary>Reads the envelope. Throws <see cref="ProfileException"/> for anything that is not a version-1 profile.</summary>
    public static ProfileHeader ReadHeader(string json)
    {
        JsonObject root;
        try
        {
            root = JsonNode.Parse(json, documentOptions: ParseOptions) as JsonObject
                   ?? throw new ProfileException(ProfileError.NotAProfile);
        }
        catch (Exception e) when (e is JsonException or ArgumentException or InvalidOperationException)
        {
            throw new ProfileException(ProfileError.NotAProfile);
        }

        if (ProfileJson.String(root["format"]) != FormatName || ProfileJson.Int(root["version"]) is not { } version || version < 1)
        {
            throw new ProfileException(ProfileError.NotAProfile);
        }

        if (version > CurrentVersion)
        {
            throw new ProfileException(ProfileError.NewerVersion);
        }

        var encrypted = root["encryption"] is JsonObject;
        if (!encrypted && root["payload"] is not JsonObject)
        {
            throw new ProfileException(ProfileError.NotAProfile);
        }

        var sections = ProfileSections.Normalize(ProfileJson.Strings(root["sections"]) ?? []);

        // An unencrypted file never carries VPN profiles or secrets, whatever it claims.
        if (!encrypted)
        {
            sections = [.. sections.Where(s => s != ProfileSections.Vpn)];
        }

        return new ProfileHeader
        {
            CreatedAt = ProfileDates.Parse(ProfileJson.String(root["createdAt"])),
            Platform = ProfileJson.String(root["platform"]) ?? string.Empty,
            AppVersion = ProfileJson.String(root["appVersion"]),
            Sections = sections,
            IsEncrypted = encrypted,
            Root = root,
        };
    }

    /// <summary>
    /// The payload, decrypted if need be. A wrong password and a damaged file are the same
    /// failure — the tag check cannot tell them apart, and neither should the message.
    /// </summary>
    public static ProfileContent Open(ProfileHeader header, string? password)
    {
        JsonObject payload;
        if (!header.IsEncrypted)
        {
            payload = (JsonObject)header.Root["payload"]!.DeepClone();
            payload.Remove("vpn");
            payload.Remove("credentials");
        }
        else
        {
            if (string.IsNullOrEmpty(password))
            {
                throw new ProfileException(ProfileError.PasswordRequired);
            }

            payload = Decrypt(header.Root, password);
        }

        return new ProfileContent { Platform = header.Platform, Sections = header.Sections, Payload = payload };
    }

    private static JsonObject Decrypt(JsonObject root, string password)
    {
        var encryption = (JsonObject)root["encryption"]!;
        if (ProfileJson.String(encryption["kdf"]) != Kdf ||
            ProfileJson.String(encryption["cipher"]) != Cipher ||
            ProfileJson.Int(encryption["iterations"]) is not { } iterations ||
            iterations is < MinimumIterations or > MaximumIterations ||
            Base64(encryption["salt"]) is not { Length: SaltBytes } salt ||
            Base64(encryption["nonce"]) is not { Length: NonceBytes } nonce ||
            Base64(root["ciphertext"]) is not { Length: >= TagBytes } sealedBytes)
        {
            throw new ProfileException(ProfileError.WrongPassword);
        }

        var key = DeriveKey(password, salt, iterations);
        var plaintext = new byte[sealedBytes.Length - TagBytes];
        try
        {
            using var aes = new AesGcm(key, TagBytes);
            aes.Decrypt(nonce, sealedBytes.AsSpan(0, plaintext.Length), sealedBytes.AsSpan(plaintext.Length), plaintext, AdditionalData);
            return JsonNode.Parse(plaintext, documentOptions: ParseOptions) as JsonObject ?? throw new ProfileException(ProfileError.WrongPassword);
        }
        catch (Exception e) when (e is CryptographicException or JsonException or ArgumentException)
        {
            throw new ProfileException(ProfileError.WrongPassword);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(key);
            CryptographicOperations.ZeroMemory(plaintext);
        }
    }

    private static byte[] DeriveKey(string password, byte[] salt, int iterations)
        => Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(password), salt, iterations, HashAlgorithmName.SHA256, KeyBytes);

    private static byte[]? Base64(JsonNode? node)
    {
        if (ProfileJson.String(node) is not { } text)
        {
            return null;
        }

        try
        {
            return Convert.FromBase64String(text);
        }
        catch (FormatException)
        {
            return null;
        }
    }
}
