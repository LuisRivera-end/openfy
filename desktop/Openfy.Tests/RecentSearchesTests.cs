using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class RecentSearchesTests
{
    [Fact]
    public void MatchesSharedContract()
    {
        var root = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "recent-searches-contract.json"))).RootElement;
        Assert.Equal(root.GetProperty("maxCount").GetInt32(), RecentSearches.MaxCount);
        foreach (var row in root.GetProperty("key").EnumerateArray())
            Assert.Equal(row.GetProperty("output").GetString(), RecentSearches.Key(row.GetProperty("input").GetString()!));
        void Check(string group, Func<string[], string, string[]> apply)
        {
            foreach (var row in root.GetProperty(group).EnumerateArray())
                Assert.Equal(row.GetProperty("result").Deserialize<string[]>(),
                    apply(row.GetProperty("items").Deserialize<string[]>()!, row.TryGetProperty("query", out var query) ? query.GetString()! : ""));
        }
        Check("record", RecentSearches.Record);
        Check("remove", RecentSearches.Remove);
        Check("restore", (items, _) => RecentSearches.Restore(items));
        Assert.Empty(RecentSearches.Restore(null));
    }

    [Theory]
    [InlineData("Canción", "cancion")]
    [InlineData("Cancion", "CANCIÓN")]
    [InlineData("Björk", " bjork ")]
    [InlineData("Todo", "")]
    public void FiltersIgnoreCaseAndAccents(string text, string query) => Assert.True(SearchText.Contains(text, query));

    [Fact]
    public void ExactFiltersIgnoreCaseAndAccents()
    {
        Assert.True(SearchText.Same("Pop Latino", "pop látino"));
        Assert.False(SearchText.Same("Pop", "Pop Latino"));
    }
}
