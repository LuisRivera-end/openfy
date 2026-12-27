using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class SearchSuggestionsContractTests
{
    [Fact]
    public void MatchesSharedContract()
    {
        const string file = "search-suggestions-contract.json";
        var path = Path.Combine(AppContext.BaseDirectory, file);
        if (!File.Exists(path))
            path = Path.Combine(AppContext.BaseDirectory, "../../../../../tests/fixtures", file);
        using var document = JsonDocument.Parse(File.ReadAllText(path));
        var root = document.RootElement;
        Assert.Equal(SearchSuggestions.MinChars, root.GetProperty("minChars").GetInt32());
        Assert.Equal(SearchSuggestions.DebounceMs, root.GetProperty("debounceMs").GetInt32());
        Assert.Equal(SearchSuggestions.MaxVisible, root.GetProperty("maxVisible").GetInt32());
        foreach (var row in root.GetProperty("normalize").EnumerateArray())
            Assert.Equal(row.GetProperty("output").GetString(), SearchSuggestions.Normalize(row.GetProperty("input").GetString()!));
        foreach (var row in root.GetProperty("visible").EnumerateArray())
            Assert.Equal(row.GetProperty("visible").Deserialize<string[]>(),
                SearchSuggestions.Visible(row.GetProperty("query").GetString()!, row.GetProperty("suggestions").Deserialize<string[]>()!));
    }
}
