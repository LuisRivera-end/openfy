using System.Text.RegularExpressions;

namespace Openfy.Core;

public static class SearchSuggestions
{
    public const int MinChars = 2;
    public const int DebounceMs = 300;
    public const int MaxVisible = 4;

    public static string Normalize(string value)
        => Regex.Replace(Regex.Replace(value.Trim(), @"\s+", " ").ToLowerInvariant()
            .Normalize(System.Text.NormalizationForm.FormD), @"\p{Mn}", "");

    public static IReadOnlyList<string> Visible(string query, IEnumerable<string> suggestions)
    {
        if (query.Trim().Length < MinChars) return [];
        var seen = new HashSet<string>(StringComparer.Ordinal) { "", Normalize(query) };
        return suggestions.Where(term => seen.Add(Normalize(term))).Take(MaxVisible).ToArray();
    }
}
