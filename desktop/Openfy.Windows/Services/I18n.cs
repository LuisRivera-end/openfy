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

    public static string ReleaseLabel(string version) =>
        ReleaseInfo.Stage == "pre-release" && version == ReleaseInfo.Current.Version
            ? T("releaseNotes.preReleaseVersion", ("version", version)) : version;

    public static string T(string key, params (string Key, object? Value)[] args) =>
        Locales.T(CurrentLocale, key, args);

    /// <summary>What failed and why, in plain words.</summary>
    public static string Explain(string operation, AlertReason reason) => T("alerts.operations." + operation) + ". " + T(Alerts.ReasonKey(reason));
    public static string Explain(Exception error, string? operation = null) => Explain(operation ?? Alerts.OperationOf(error), Alerts.From(error));

    /// <summary>Whether an exception carries one of our own texts, already meant for the user.</summary>
    public static bool IsText(string message) => Locales.GetDictionary(CurrentLocale).Values.Contains(message);

    public static string Tp(string baseKey, int count, params (string Key, object? Value)[] args) =>
        Locales.Tp(CurrentLocale, baseKey, count, args);
}
