using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Openfy.Core;

public static partial class Locales
{
    public const string SystemPreference = "system";
    public const string FallbackLocale = "es-MX";
    public const string EnglishLocale = "en-US";

    public static readonly string[] SupportedLocales = [FallbackLocale, EnglishLocale];
    public static readonly string[] Preferences = [SystemPreference, FallbackLocale, EnglishLocale];

    private static readonly Lazy<IReadOnlyDictionary<string, IReadOnlyDictionary<string, string>>> dictionaries = new(LoadAll);

    public static bool IsKnownLocale(string? value) =>
        value is FallbackLocale or EnglishLocale;

    public static bool IsKnownPreference(string? value) =>
        value is SystemPreference or FallbackLocale or EnglishLocale;

    /// <summary>
    /// Resolves a preference (`system`, `es-MX`, `en-US`) against the system UI culture.
    /// Any English culture (`en`, `en-US`, `en-GB`, etc.) resolves to `en-US`; everything else falls back to `es-MX`.
    /// </summary>
    public static string Resolve(string? preference, string? systemCultureName = null)
    {
        if (IsKnownLocale(preference)) return preference!;
        var culture = (systemCultureName ?? CultureInfo.CurrentUICulture.Name).Trim().ToLowerInvariant();
        if (culture == "en" || culture.StartsWith("en-") || culture.StartsWith("en_"))
            return EnglishLocale;
        return FallbackLocale;
    }

    public static string T(string locale, string key, params (string Key, object? Value)[] args)
    {
        var resolved = IsKnownLocale(locale) ? locale : FallbackLocale;
        var map = dictionaries.Value;
        string? template = null;
        if (map.TryGetValue(resolved, out var dict))
            dict.TryGetValue(key, out template);
        if (template == null && resolved != FallbackLocale && map.TryGetValue(FallbackLocale, out var fallbackDict))
            fallbackDict.TryGetValue(key, out template);

        var text = template ?? key;
        if (args.Length == 0) return text;

        var values = new Dictionary<string, string>(args.Length, StringComparer.Ordinal);
        foreach (var (k, v) in args)
            values[k] = v?.ToString() ?? "";

        return PlaceholderPattern().Replace(text, match =>
            values.TryGetValue(match.Groups[1].Value, out var replacement) ? replacement : match.Value);
    }

    public static string Tp(string locale, string baseKey, int count, params (string Key, object? Value)[] args)
    {
        var key = $"{baseKey}_{(count == 1 ? "one" : "other")}";
        var merged = new (string Key, object? Value)[args.Length + 1];
        merged[0] = ("count", count);
        Array.Copy(args, 0, merged, 1, args.Length);
        return T(locale, key, merged);
    }

    public static IReadOnlyDictionary<string, string> GetDictionary(string locale)
    {
        var resolved = IsKnownLocale(locale) ? locale : FallbackLocale;
        return dictionaries.Value.TryGetValue(resolved, out var dict) ? dict : new Dictionary<string, string>();
    }

    private static IReadOnlyDictionary<string, IReadOnlyDictionary<string, string>> LoadAll()
    {
        var result = new Dictionary<string, IReadOnlyDictionary<string, string>>(StringComparer.Ordinal);
        foreach (var locale in SupportedLocales)
        {
            var flat = new Dictionary<string, string>(StringComparer.Ordinal);
            using var stream = typeof(Locales).Assembly.GetManifestResourceStream($"Openfy.Locales.{locale}.json");
            if (stream != null)
            {
                using var doc = JsonDocument.Parse(stream);
                Flatten(doc.RootElement, "", flat);
            }
            result[locale] = flat;
        }
        return result;
    }

    private static void Flatten(JsonElement element, string prefix, IDictionary<string, string> target)
    {
        if (element.ValueKind != JsonValueKind.Object) return;
        foreach (var prop in element.EnumerateObject())
        {
            var path = string.IsNullOrEmpty(prefix) ? prop.Name : $"{prefix}.{prop.Name}";
            if (prop.Value.ValueKind == JsonValueKind.String)
                target[path] = prop.Value.GetString() ?? "";
            else if (prop.Value.ValueKind == JsonValueKind.Object)
                Flatten(prop.Value, path, target);
        }
    }

    [GeneratedRegex(@"\{([a-zA-Z0-9_]+)\}")]
    private static partial Regex PlaceholderPattern();
}
