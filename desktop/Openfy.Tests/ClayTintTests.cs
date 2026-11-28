using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using Openfy.Core;
using Xunit;

public sealed partial class ClayTintTests
{
    private static JsonElement Fixture() => JsonSerializer.Deserialize<JsonElement>(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "clay-tint-contract.json")));

    public static IEnumerable<object?[]> TintCases() => Fixture().GetProperty("tints").EnumerateArray()
        .Select(example => new object?[]
        {
            example.GetProperty("name").GetString(),
            example.GetProperty("input").GetString(),
            example.GetProperty("expected").Deserialize<ClayTint>(Contracts.Json)
        });

    [GeneratedRegex("^#[0-9A-F]{6}$")]
    private static partial Regex RgbHex();

    [GeneratedRegex("^#[0-9A-F]{8}$")]
    private static partial Regex RgbaHex();

    private static double Linear(int channel)
    {
        double s = channel / 255.0;
        return s <= 0.04045 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4);
    }

    private static double Luminance(string hex)
    {
        int r = int.Parse(hex.AsSpan(1, 2), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture);
        int g = int.Parse(hex.AsSpan(3, 2), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture);
        int b = int.Parse(hex.AsSpan(5, 2), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture);
        return 0.2126 * Linear(r) + 0.7152 * Linear(g) + 0.0722 * Linear(b);
    }

    private static double Contrast(string a, string b)
    {
        double la = Luminance(a), lb = Luminance(b);
        return (Math.Max(la, lb) + 0.05) / (Math.Min(la, lb) + 0.05);
    }

    private static void AssertContrastFloors(ClayTint tint, string label)
    {
        Assert.True(Luminance(tint.Slab) <= 0.08, $"{label} slab luminance <= 0.08");
        Assert.True(Contrast(tint.Boundary, tint.Well) >= 3, $"{label} boundary on well");
        Assert.True(Contrast(tint.Boundary, tint.Surface) >= 3, $"{label} boundary on surface");
        Assert.True(Contrast(tint.Boundary, tint.Raised) >= 3, $"{label} boundary on raised");
        foreach (string ground in new[] { tint.Well, tint.Slab, tint.Surface, tint.Raised })
        {
            Assert.True(Contrast(tint.Text, ground) >= 4.5, $"{label} text on {ground}");
            Assert.True(Contrast(tint.TextMuted, ground) >= 4.5, $"{label} textMuted on {ground}");
        }
        Assert.True(Contrast(tint.Accent, tint.Slab) >= 4.5, $"{label} accent on slab");
        Assert.True(Contrast(tint.Accent, tint.Well) >= 4.5, $"{label} accent on well");
        Assert.True(Contrast(tint.Accent, tint.Raised) >= 3, $"{label} accent on raised");
        Assert.True(Contrast(tint.OnAccent, tint.Accent) >= 4.5, $"{label} onAccent on accent");
    }

    [Theory]
    [MemberData(nameof(TintCases), DisableDiscoveryEnumeration = true)]
    public void MatchesEverySharedClayTint(string name, string? input, ClayTint expected)
    {
        var actual = ClayTint.From(input);
        Assert.Equal(expected, actual);
        foreach (string hex in new[]
        {
            actual.Slab, actual.Surface, actual.Raised, actual.Well,
            actual.Boundary, actual.Text, actual.TextMuted, actual.Accent, actual.OnAccent
        })
            Assert.Matches(RgbHex(), hex);
        foreach (string hex in new[] { actual.DropContact, actual.DropAmbient, actual.Highlight, actual.Shade })
            Assert.Matches(RgbaHex(), hex);
        AssertContrastFloors(actual, name);
    }

    [Fact]
    public void UsesNeutralDarkBaseAndAcceptsUnprefixedLowercaseHex()
    {
        var neutral = ClayTint.From("#09090B");
        Assert.Equal(neutral, ClayTint.From());
        Assert.Equal(neutral, ClayTint.From(null));
        Assert.Equal(ClayTint.From("#F2E9D8"), ClayTint.From("  f2e9d8  "));
    }

    [Fact]
    public void PreservesDarkSlabsAndClampsBrightInputs()
    {
        Assert.Equal("#211A30", ClayTint.From("#211A30").Slab);
        Assert.Equal("#003B00", ClayTint.From("#003B00").Slab);
        Assert.True(Luminance(ClayTint.From("#FFFFFF").Slab) <= 0.08);
    }

    [Fact]
    public void SatisfiesContrastFloorsAcrossSrgbCube()
    {
        for (int r = 0; r <= 255; r += 51)
        {
            for (int g = 0; g <= 255; g += 51)
            {
                for (int b = 0; b <= 255; b += 51)
                {
                    string hex = $"#{r:x2}{g:x2}{b:x2}";
                    AssertContrastFloors(ClayTint.From(hex), hex);
                }
            }
        }
    }
}
