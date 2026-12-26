using System.Text;
using System.Text.RegularExpressions;

namespace Openfy.Core;

/// <summary>Contact email rules (bug report and suggestion). Pinned by tests/fixtures/contact-report-contract.json.</summary>
public static class ContactReport
{
    public const string Address = "leliezerrivera@gmail.com";
    /// <summary>Windows drops external links over about 2000 characters.</summary>
    public const int MaxMailto = 1900;
    public const int MaxLogChars = 256 * 1024;
    private const int MaxErrors = 5, MaxErrorChars = 160;
    private const RegexOptions Options = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;

    /// <summary>The subject stays in Spanish in every language so the recipient can filter it.</summary>
    public static readonly string[] Platforms = ["Web", "PWA", "Windows", "Android", "iOS", "macOS"];
    public static readonly (string Id, string Label)[] Areas =
    [
        ("playback", "Reproducción"), ("downloads", "Descargas"), ("lyrics", "Letras"), ("mixup", "Mixup"), ("sync", "Sincronización"),
        ("search", "Búsqueda"), ("appearance", "Apariencia"), ("updates", "Actualizaciones"), ("other", "Otro"),
    ];
    public static readonly string[] Frequencies = ["always", "sometimes", "once"];

    private static readonly (Regex Pattern, string Replacement)[] Redactions =
    [
        (new(@"https?://[^\s""'<>)\]\\]*googlevideo\.com[^\s""'<>)\]\\]*", Options), "https://<googlevideo>"),
        (new(@"(https?://)[^\s/@""'<>\\]+@", Options), "$1"),
        (new(@"(https?://[^\s""'<>)\]?#\\]+)[?#](?!<)[^\s""'<>)\]\\]*", Options), "$1?<redacted>"),
        (new(@"Bearer[ \t]+[A-Za-z0-9._~+/=-]+", Options), "Bearer <redacted>"),
        (new(@"\b(sig|signature|token|key|password|secret|cookie|authorization)([""\\]*[ \t]*[=:][ \t]*[""\\]*)[^\s&,;""'<>)\]\\}]+", Options), "$1$2<redacted>"),
        (new(@"[A-Z0-9._%+-]+@[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.[A-Z]{2,}\b", Options), "<email>"),
        (new(@"((?:[A-Z]:)?[\\/]+(?:Users|home)[\\/]+)(?:[^\\/""'\r\n:<>|]+(?=[\\/])|[^\\/\s""':<>|]+)", Options), "$1<user>"),
        (new(@"\b[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.(?:ts\.net|local)\b", Options), "<host>"),
        (new(@"(?<![\d.])(?!127\.0\.0\.1(?!\d))(?:(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(?![\d.]*\d)", Options), "<ip>"),
        (new(@"(?<![\w:])(?:fe80|f[cd][0-9a-f]{2}|2[0-9a-f]{3}):[0-9a-f:]*[0-9a-f](?:%\w+)?", Options), "<ip>"),
    ];

    /// <summary>Removes signed links, credentials, addresses and the account name from a log.</summary>
    public static string Redact(string text)
    {
        foreach (var (pattern, replacement) in Redactions) text = pattern.Replace(text, replacement);
        return text;
    }

    public static string Subject(bool bug, string area, string platform, string version, string build) =>
        "[Openfy] " + (bug ? "Error · " + Areas.First(item => item.Id == area).Label : "Mejora") + $" · {platform} {version} ({build})";

    /// <summary>Answers under their questions; unanswered questions are left out.</summary>
    public static string Message(IEnumerable<(string Label, string Value)> fields) =>
        string.Join("\n\n", fields.Where(field => !string.IsNullOrWhiteSpace(field.Value)).Select(field => field.Label + "\n" + field.Value.Trim()));

    private static string Technical(IEnumerable<(string Label, string Value)> lines) =>
        string.Join("\n", lines.Where(line => !string.IsNullOrWhiteSpace(line.Value)).Select(line => line.Label + ": " + line.Value.Trim()));

    /// <summary>Keeps the end of a long log, starting on a whole line.</summary>
    public static string Tail(string text, int limit = MaxLogChars)
    {
        if (text.Length <= limit) return text;
        var tail = text[^limit..];
        return tail[(tail.IndexOf('\n') + 1)..];
    }

    /// <summary>The last failures of a log, for the summary inside the email.</summary>
    public static string[] RecentErrors(string text) => text.Split('\n').Select(line => line.TrimEnd('\r'))
        .Where(line => line.Contains("\"outcome\":\"failed\"", StringComparison.Ordinal) || Regex.IsMatch(line, @" [EW]/[\w.]+: "))
        .TakeLast(MaxErrors).Select(line => Take(Redact(line.Trim()), MaxErrorChars)).ToArray();

    private static string Take(string text, int count) => string.Concat(text.EnumerateRunes().Take(count));

    private static string Join(params string[] blocks) => string.Join("\n\n", blocks.Where(block => block.Length > 0));

    /// <summary>The attached file.</summary>
    public static string Report(string subject, string message, IEnumerable<(string Label, string Value)> technical, IEnumerable<(string Label, string Value)> logs) =>
        Join([subject, message, Technical(technical), .. logs.Select(log => $"--- {log.Label} ---\n{(log.Value.Trim() is { Length: > 0 } text ? text : "-")}")]) + "\n";

    /// <summary>Drops the oldest errors first and then the end of the message until the draft fits.</summary>
    public static (string Url, bool Truncated) Mailto(string subject, string message, IReadOnlyList<(string Label, string Value)> technical, IReadOnlyList<string> errors)
    {
        var details = Technical(technical);
        string Link(string text, IEnumerable<string> lines) => $"mailto:{Address}?subject={Uri.EscapeDataString(subject)}&body="
            + Uri.EscapeDataString(Join(text, details, string.Join("\n", lines)).Replace("\r\n", "\n").Replace("\n", "\r\n"));
        int skip = 0;
        while (skip < errors.Count && Link(message, errors.Skip(skip)).Length > MaxMailto) skip++;
        var full = Link(message, errors.Skip(skip));
        if (full.Length <= MaxMailto) return (full, false);
        int low = 0, high = message.EnumerateRunes().Count();
        while (low < high)
        {
            int middle = (low + high + 1) / 2;
            if (Link(Take(message, middle) + "…", []).Length <= MaxMailto) low = middle; else high = middle - 1;
        }
        return (Link(Take(message, low) + "…", []), true);
    }
}
