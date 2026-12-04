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
    public void DesktopSettingsMigrateLegacyThemesAndKeepColours()
    {
        var settings = JsonSerializer.Deserialize<DesktopSettings>("{\"theme\":\"lilac-clay\",\"themeColors\":{\"clay\":{\"preset\":\"blue\"},\"glass\":{\"custom\":\"1a237e\"},\"minimal\":{\"preset\":\"nope\"}}}", Contracts.Json)!;
        Assert.Equal("clay", settings.Theme);
        Assert.Equal(new ColorChoice(Preset: "blue"), settings.ThemeColors["clay"]);
        Assert.Equal(new ColorChoice(Custom: "#1A237E"), settings.ThemeColors["glass"]);
        Assert.False(settings.ThemeColors.ContainsKey("minimal"));
        var again = JsonSerializer.Deserialize<DesktopSettings>(JsonSerializer.Serialize(settings, Contracts.Json), Contracts.Json)!;
        Assert.Equal(settings.ThemeColors.OrderBy(p => p.Key), again.ThemeColors.OrderBy(p => p.Key));
        Assert.Equal("classic", JsonSerializer.Deserialize<DesktopSettings>("{\"theme\":\"lilac-material\"}", Contracts.Json)!.Theme);
        var tolerant = JsonSerializer.Deserialize<DesktopSettings>("{\"theme\":\"glass\",\"themeMode\":\"light\",\"themeColors\":{\"glass\":\"blue\",\"clay\":{\"preset\":\"red\"},\"minimal\":7}}", Contracts.Json)!;
        Assert.Equal("light", tolerant.ThemeMode);
        Assert.Equal(new ColorChoice(Preset: "red"), Assert.Single(tolerant.ThemeColors).Value);
        Assert.Empty(JsonSerializer.Deserialize<DesktopSettings>("{\"themeColors\":[1,2]}", Contracts.Json)!.ThemeColors);
    }

    [Fact]
    public void ColourLogoKeepsLilaAndRecoloursOtherSeeds()
    {
        Assert.Equal(("#09090B", "#C3B2EE", "#E9E1F7", "#6E54B5"), ThemeColors.ColorLogo(Palette.LilacSeed));
        var blue = ThemeColors.ColorLogo(Palette.Presets.First(p => p.Id == "blue").Seed);
        Assert.NotEqual("#C3B2EE", blue.Accent);
        string svg = ThemeColors.ColorLogoSvg(Palette.Presets.First(p => p.Id == "blue").Seed, light: false);
        Assert.Contains(blue.Accent.ToLowerInvariant(), svg);
        Assert.DoesNotContain("#1ed760", svg, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void SerialisesOnlyTheSetField()
    {
        Assert.Equal("{\"preset\":\"blue\"}", JsonSerializer.Serialize(new ColorChoice(Preset: "blue"), Contracts.Json));
        Assert.Equal("{\"custom\":\"#1A237E\"}", JsonSerializer.Serialize(new ColorChoice(Custom: "#1A237E"), Contracts.Json));
    }
}
