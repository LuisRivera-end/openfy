using Openfy.Core;

namespace Openfy.Windows.Services;

internal static class I18n
{
    public static string Preference { get; private set; } = Locales.SystemPreference;
    public static string CurrentLocale { get; private set; } = Locales.Resolve(Locales.SystemPreference);

    public static void Select(string? preference)
    {
        Preference = Locales.IsKnownPreference(preference) ? preference! : Locales.SystemPreference;
        CurrentLocale = Locales.Resolve(Preference);
    }

    public static string T(string key, params (string Key, object? Value)[] args) =>
        Locales.T(CurrentLocale, key, args);

    public static string Tp(string baseKey, int count, params (string Key, object? Value)[] args) =>
        Locales.Tp(CurrentLocale, baseKey, count, args);
}
