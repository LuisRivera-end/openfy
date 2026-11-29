using Openfy.Core;
using Xunit;

public sealed class ThemePaletteTests
{
    [Fact]
    public void Classic_matches_the_literals_it_replaces()
    {
        var p = ThemePalette.Classic;
        Assert.Equal("#09090B", p.Bg);
        Assert.Equal("#F4F4F5", p.Text);
        Assert.Equal("#A1A1AA", p.TextMuted);
        Assert.Equal("#1ED760", p.Accent);
        Assert.Equal("#4AE37F", p.AccentHover);
        Assert.Equal("#19BD54", p.AccentPressed);
        Assert.Equal("#07160B", p.OnAccent);
        Assert.Equal("#6DED9A", p.Focus);
        Assert.Equal("#101012", p.FrameBackground);
        Assert.Equal("#FFFFFF0B", p.FrameEdge);
        Assert.Equal("#E4E4E7", p.TextSoft);
        Assert.Equal("#DCDCE2", p.TextBody);
        Assert.Equal("#B5B5BF", p.TextSecondary);
        Assert.Equal("#8F8F99", p.TextMeta);
        Assert.Equal("#757581", p.TextFaint);
        Assert.Equal("#E9E9EA", p.ChipSelected);
        Assert.Equal("#131315", p.OnChipSelected);
        Assert.Equal("#26262B", p.Tile);
        Assert.Equal("#25252A", p.ArtworkFallback);
        Assert.Equal("#29292F", p.Skeleton);
        Assert.Equal("#2C2C33", p.DragSurface);
        Assert.Equal("#8AE9AA", p.FocusSoft);
        Assert.Equal("#5BDA87", p.AccentSoft);
        Assert.Equal("#777777", p.StatusOffline);
        Assert.Equal("#383442", p.AvatarFill);
        Assert.Equal("#D5CCE9", p.AvatarInk);
    }

    [Theory]
    [InlineData("#FFFFFF", 0x0B, "#FFFFFF0B")]
    [InlineData("#FFFFFF12", 0x40, "#FFFFFF40")]
    [InlineData("#000000", 0x66, "#00000066")]
    public void WithAlpha_replaces_the_alpha_channel(string color, byte alpha, string expected) =>
        Assert.Equal(expected, ThemePalette.WithAlpha(color, alpha));

    [Theory]
    [InlineData("dark")]
    [InlineData("light")]
    public void Clay_switch_on_thumb_meets_contrast_against_accent_track(string mode)
    {
        var palette = Themes.Get("lilac-clay", mode);
        double ratio = Contrast(palette.Raised, palette.Accent);
        Assert.True(ratio >= 3.0, $"Clay {mode} switch thumb ({palette.Raised}) on track ({palette.Accent}) contrast {ratio:F2} < 3.0");
    }

    private static double Contrast(string foreground, string background)
    {
        static double Channel(string h, int offset)
        {
            var c = Convert.ToInt32(h.Substring(offset, 2), 16) / 255.0;
            return c <= 0.04045 ? c / 12.92 : Math.Pow((c + 0.055) / 1.055, 2.4);
        }
        static double Luminance(string hex) =>
            0.2126 * Channel(hex, 1) + 0.7152 * Channel(hex, 3) + 0.0722 * Channel(hex, 5);
        double a = Luminance(foreground), b = Luminance(background);
        return (Math.Max(a, b) + 0.05) / (Math.Min(a, b) + 0.05);
    }
}
