// Copyright (C) 2026 Rana GmbH — GPLv3. See LICENSE at the repository root.

using System.Globalization;
using System.Text.Json.Nodes;

namespace NetFluss.Core.SettingsProfile;

/// <summary>
/// The four parts a settings profile can carry. The names are the file's <c>sections</c>
/// values (docs/SETTINGS-PROFILE.md) and are shared with the macOS app.
/// </summary>
public static class ProfileSections
{
    public const string Settings = "settings";
    public const string Dns = "dns";
    public const string Vpn = "vpn";
    public const string History = "history";

    /// <summary>Every section, in the order the dialogs list them.</summary>
    public static readonly IReadOnlyList<string> All = [Settings, Dns, Vpn, History];

    /// <summary>The shared string-catalogue key naming a section.</summary>
    public static string TitleKey(string section) => section switch
    {
        Settings => "Settings and appearance",
        Dns => "DNS presets and rules",
        Vpn => "VPN profiles and passwords",
        _ => "Usage history and speed tests",
    };

    /// <summary>Known sections out of <paramref name="names"/>, de-duplicated, in canonical order.</summary>
    public static IReadOnlyList<string> Normalize(IEnumerable<string> names)
    {
        var set = names.ToHashSet(StringComparer.Ordinal);
        return [.. All.Where(set.Contains)];
    }
}

/// <summary>Why a profile could not be read.</summary>
public enum ProfileError
{
    /// <summary>Not JSON, or not a <c>netfluss-profile</c> document.</summary>
    NotAProfile,

    /// <summary>A format version this build does not know.</summary>
    NewerVersion,

    /// <summary>The tag check failed, or the encryption block is out of bounds.</summary>
    WrongPassword,

    /// <summary>The file is encrypted and no password was given.</summary>
    PasswordRequired,
}

public sealed class ProfileException(ProfileError error) : Exception(error.ToString())
{
    public ProfileError Error { get; } = error;

    /// <summary>The shared catalogue wording for the error, localized.</summary>
    public string Describe() => Error switch
    {
        ProfileError.NotAProfile => Localization.L("This file isn't a NetFluss settings file."),
        ProfileError.NewerVersion => Localization.L("This file was made by a newer version of NetFluss."),
        ProfileError.PasswordRequired => Localization.L("Enter the password for this file."),
        _ => Localization.L("Wrong password or damaged file."),
    };
}

/// <summary>
/// Dates in a profile: ISO 8601, UTC, whole seconds, "Z" — the Mac's <c>.iso8601</c> form.
/// System.Text.Json would write seven fractional digits, which is why profile JSON is built
/// by hand rather than serialized from the app's own models.
/// </summary>
public static class ProfileDates
{
    public static string Format(DateTimeOffset date)
        => date.ToUniversalTime().ToString("yyyy'-'MM'-'dd'T'HH':'mm':'ss'Z'", CultureInfo.InvariantCulture);

    /// <summary>Lenient on read: fractional seconds and offsets are accepted too.</summary>
    public static DateTimeOffset? Parse(string? text)
        => !string.IsNullOrWhiteSpace(text) &&
           DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var date)
            ? date
            : null;
}

/// <summary>Type-checked reads from a parsed profile: a value of the wrong type reads as absent.</summary>
internal static class ProfileJson
{
    internal static string? String(JsonNode? node)
        => node is JsonValue value && value.TryGetValue<string>(out var text) ? text : null;

    internal static bool? Bool(JsonNode? node)
        => node is JsonValue value && value.TryGetValue<bool>(out var flag) ? flag : null;

    internal static double? Number(JsonNode? node)
        => node is JsonValue value && value.TryGetValue<double>(out var number) && double.IsFinite(number) ? number : null;

    /// <summary>A whole number, written either as <c>3</c> or <c>3.0</c>.</summary>
    internal static int? Int(JsonNode? node)
        => Number(node) is { } number && number == Math.Floor(number) && number is >= int.MinValue and <= int.MaxValue ? (int)number : null;

    internal static ulong? UInt64(JsonNode? node)
    {
        if (node is not JsonValue value)
        {
            return null;
        }

        if (value.TryGetValue<ulong>(out var exact))
        {
            return exact;
        }

        // A writer that went through a double ("1.0e3") still means a byte count.
        return value.TryGetValue<double>(out var number) && number >= 0 && number < 1.8e19 && number == Math.Floor(number) ? (ulong)number : null;
    }

    /// <summary>An array of strings; null when it is not an array or holds anything else.</summary>
    internal static List<string>? Strings(JsonNode? node)
    {
        if (node is not JsonArray array)
        {
            return null;
        }

        var result = new List<string>(array.Count);
        foreach (var item in array)
        {
            if (String(item) is not { } text)
            {
                return null;
            }

            result.Add(text);
        }

        return result;
    }

    internal static JsonArray Array(IEnumerable<string> items) => new([.. items.Select(item => (JsonNode?)JsonValue.Create(item))]);

    internal static JsonValue? Value(string? text) => text is null ? null : JsonValue.Create(text);
}
