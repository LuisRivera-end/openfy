using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class ThemeColorsTests
{
    private static JsonElement Fixture() => JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "theme-migration-contract.json")));

    [Fact]
    public void MigratesThemeIds()
    {
        foreach (var c in Fixture().GetProperty("themes").EnumerateArray())
        {
            string? input = c.GetProperty("input").ValueKind == JsonValueKind.Null ? null : c.GetProperty("input").GetString();
            string? web = c.GetProperty("web").ValueKind == JsonValueKind.Null ? null : c.GetProperty("web").GetString();
            string? android = c.GetProperty("android").ValueKind == JsonValueKind.Null ? null : c.GetProperty("android").GetString();
            Assert.True(web == ThemeColors.MigrateThemeId(input, "windows"), $"windows {input}");
            Assert.True(android == ThemeColors.MigrateThemeId(input, "android"), $"android {input}");
        }
    }

    [Fact]
    public void NormalisesColours()
    {
        foreach (var c in Fixture().GetProperty("colors").EnumerateArray())
        {
            var actual = ThemeColors.Normalize(c.GetProperty("input"));
            var expected = c.GetProperty("expected").Deserialize<Dictionary<string, ColorChoice>>(Contracts.Json)!;
            Assert.Equal(expected.OrderBy(p => p.Key), actual.OrderBy(p => p.Key));
        }
    }

    [Fact]
    public void ResolvesSeeds()
    {
        foreach (var c in Fixture().GetProperty("seeds").EnumerateArray())
        {
            var choice = c.GetProperty("choice").ValueKind == JsonValueKind.Null ? null : c.GetProperty("choice").Deserialize<ColorChoice>(Contracts.Json);
            Assert.Equal(c.GetProperty("seed").GetString(), ThemeColors.Seed(choice));
        }
    }

    [Fact]
    public void SerialisesOnlyTheSetField()
    {
        Assert.Equal("{\"preset\":\"blue\"}", JsonSerializer.Serialize(new ColorChoice(Preset: "blue"), Contracts.Json));
        Assert.Equal("{\"custom\":\"#1A237E\"}", JsonSerializer.Serialize(new ColorChoice(Custom: "#1A237E"), Contracts.Json));
    }
}
