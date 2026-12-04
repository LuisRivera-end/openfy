using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using Openfy.Core;
using Xunit;

public sealed partial class PaletteTests
{
    private static readonly Dictionary<string, string> StyleThemes = new() { ["glass"] = "lilac-glass", ["clay"] = "lilac-clay", ["minimal"] = "lilac-minimal" };

    private static JsonElement Fixture() => JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "palette-contract.json")));

    public static IEnumerable<object[]> Cases() => Fixture().GetProperty("cases").EnumerateArray()
        .Select((c, i) => new object[] { i, c.GetProperty("style").GetString()!, c.GetProperty("mode").GetString()!, c.GetProperty("name").GetString()! });

    [GeneratedRegex("#[0-9A-Fa-f]{6,8}")]
    private static partial Regex Hex();

    private static int[] Channels(string value) => Hex().Matches(value).SelectMany(m =>
        Enumerable.Range(0, (m.Value.Length - 1) / 2).Select(i => int.Parse(m.Value.AsSpan(1 + i * 2, 2), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture))).ToArray();

    private static Dictionary<string, string> Flat(PaletteResult r)
    {
        var flat = new Dictionary<string, string>(r.Tokens);
        if (r.Clay is { } c)
        {
            flat["clay.well"] = c.Well; flat["clay.boundary"] = c.Boundary;
            flat["clay.dropContact"] = c.DropContact; flat["clay.dropAmbient"] = c.DropAmbient;
            flat["clay.highlight"] = c.Highlight; flat["clay.shade"] = c.Shade; flat["clay.pressed"] = c.Pressed;
            flat["clay.pebble.fill"] = c.Pebble.Fill; flat["clay.pebble.gloss"] = c.Pebble.Gloss; flat["clay.pebble.bounce"] = c.Pebble.Bounce;
        }
        return flat;
    }

    [Theory]
    [MemberData(nameof(Cases))]
    public void MatchesSharedContract(int index, string style, string mode, string name)
    {
        var c = Fixture().GetProperty("cases")[index];
        var (tokens, clay) = Themes.Reference(StyleThemes[style], mode);
        var result = Palette.Transfer(tokens, clay, c.GetProperty("seed").GetString());
        Assert.True(c.GetProperty("adjusted").GetBoolean() == result.Adjusted, $"{style} {mode} {name} adjusted");
        var actual = Flat(result);
        var expected = c.GetProperty("values").EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString()!);
        Assert.Equal(expected.Keys.Order(), actual.Keys.Order());
        foreach (var (key, value) in expected)
        {
            int[] a = Channels(actual[key]), e = Channels(value);
            Assert.True(a.Length == e.Length, $"{name} {key}: {actual[key]} vs {value}");
            if (e.Length == 0) Assert.Equal(value, actual[key]);
            for (int i = 0; i < a.Length; i++) Assert.True(Math.Abs(a[i] - e[i]) <= 1, $"{style} {mode} {name} {key}: {actual[key]} vs {value}");
        }
    }

    [Fact]
    public void LilacSeedReturnsReferenceUnchanged()
    {
        foreach (var theme in StyleThemes.Values)
            foreach (var mode in new[] { "dark", "light" })
            {
                var (tokens, clay) = Themes.Reference(theme, mode);
                var result = Palette.Transfer(tokens, clay, "b5a6d6");
                Assert.Equal(tokens, result.Tokens);
                Assert.Equal(clay, result.Clay);
                Assert.False(result.Adjusted);
            }
    }

    [Fact]
    public void HasTwelveUniquePresets()
    {
        Assert.Equal(12, Palette.Presets.Count);
        Assert.Equal(12, Palette.Presets.Select(p => p.Id).Distinct().Count());
        Assert.Equal("lilac", Palette.DefaultPreset);
        Assert.All(Palette.Presets, p => Assert.Equal(p.Seed, Palette.NormalizeSeed(p.Seed)));
    }
}
