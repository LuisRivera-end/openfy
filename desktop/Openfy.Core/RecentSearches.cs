namespace Openfy.Core;

/// <summary>Recent searches, newest first and stored per device. Pinned by tests/fixtures/recent-searches-contract.json.</summary>
public static class RecentSearches
{
    public const int MaxCount = 20;

    public static string Key(string query) => SearchText.Fold(query);

    public static string[] Remove(IEnumerable<string> items, string query)
    {
        string key = Key(query);
        return items.Where(item => Key(item) != key).ToArray();
    }

    public static string[] Record(IEnumerable<string> items, string query)
    {
        string trimmed = query.Trim();
        return trimmed.Length == 0 ? items.ToArray() : Remove(items, trimmed).Prepend(trimmed).Take(MaxCount).ToArray();
    }

    /// <summary>Cleans a stored list.</summary>
    public static string[] Restore(IEnumerable<string?>? stored)
    {
        var seen = new HashSet<string> { "" };
        return (stored ?? []).OfType<string>().Select(item => item.Trim()).Where(item => seen.Add(Key(item))).Take(MaxCount).ToArray();
    }
}
