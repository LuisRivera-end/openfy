using System.Globalization;
using System.Text;

namespace Openfy.Core;

/// <summary>Case and accents never matter when searching or filtering.</summary>
public static class SearchText
{
    public static string Fold(string value) => string.Concat(value.Trim().ToLowerInvariant().Normalize(NormalizationForm.FormD)
        .Where(character => CharUnicodeInfo.GetUnicodeCategory(character) != UnicodeCategory.NonSpacingMark));
    public static bool Contains(string text, string query) => Fold(text).Contains(Fold(query), StringComparison.Ordinal);
    public static bool Same(string left, string right) => Fold(left) == Fold(right);
}
