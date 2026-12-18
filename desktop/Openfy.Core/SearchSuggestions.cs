using System.Text.RegularExpressions;

namespace Openfy.Core;

public static class SearchSuggestions
{
    public const int MinChars = 2;
    public const int DebounceMs = 300;
    public const int MaxVisible = 4;

    // Shared with the other clients via tests/fixtures/search-suggestions-contract.json.
    private const string Whitespace = @"[\t\n\u000B\f\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]";
    private static string TrimEdges(string value) => Regex.Replace(value, $"^{Whitespace}+|{Whitespace}+$", "");

    public static string Normalize(string value)
        => Regex.Replace(Regex.Replace(TrimEdges(value), Whitespace + "+", " ").ToLowerInvariant()
            .Normalize(System.Text.NormalizationForm.FormD), @"\p{Mn}", "");

    public static IReadOnlyList<string> Visible(string query, IEnumerable<string> suggestions)
    {
        if (TrimEdges(query).Length < MinChars) return [];
        var seen = new HashSet<string>(StringComparer.Ordinal) { "", Normalize(query) };
        return suggestions.Where(term => seen.Add(Normalize(term))).Take(MaxVisible).ToArray();
    }
}
