using Openfy.Core;
using Xunit;

public sealed class ThemesTests
{
    [Fact]
    public void Classic_comes_from_the_palette_and_matches_its_json()
    {
        Assert.Same(ThemePalette.Classic, Themes.Get("classic", "dark"));
        Assert.Equal(ThemePalette.Classic, Themes.FromJson("classic", "dark"));
        var light = Themes.Get("classic", "light");
        Assert.Equal("#F5F5F7", light.Bg);
        Assert.Equal("#117A37", light.Accent);
        Assert.Equal("#FFFFFF", light.OnAccent);
        Assert.Equal(["dark", "light"], Themes.Modes("classic"));
    }

    [Fact]
    public void Lilac_glass_reads_the_shared_values()
    {
        var dark = Themes.Get("glass", "dark");
        var light = Themes.Get("glass", "light");
        Assert.Equal("#110E18", dark.Bg);
        Assert.Equal("#C3B2EE", dark.Accent);
        Assert.Equal("#F5F2FA", light.Bg);
        Assert.Equal("#6E54B5", light.Accent);
        Assert.Equal("#1C1628", light.Overlay);
        Assert.Equal("#FFFFFFCC", light.Glass);
    }

    [Fact]
    public void Lilac_clay_reads_the_shared_values_and_clay_tokens()
    {
        var dark = Themes.Get("clay", "dark");
        var light = Themes.Get("clay", "light");
        Assert.Equal("#211A30", dark.Bg);
        Assert.Equal("#BBA8F0", dark.Accent);
        Assert.Equal("#2D2442", dark.Glass);
        Assert.Equal("#2D2442", dark.GlassSolid);
        Assert.Equal("#E9E2F5", light.Bg);
        Assert.Equal("#6247BA", light.Accent);
        Assert.Equal("#F4EFFB", light.Glass);
        Assert.Equal("#271E3D99", light.GlassBorder);

        var darkClay = Themes.Clay("clay", "dark");
        var lightClay = Themes.Clay("clay", "light");
        Assert.NotNull(darkClay);
        Assert.NotNull(lightClay);
        Assert.Equal(new ClayRadius(28, 22, 14, 999), darkClay!.Radii);
        Assert.Equal(new ClayRadius(28, 22, 14, 999), lightClay!.Radii);
        Assert.Equal(22, darkClay.Radii.Card);
        Assert.Equal("#15101F", darkClay.Well);
        Assert.Equal(Themes.Get("clay", "dark").Raised, darkClay.Raised);
        Assert.Equal(Themes.Get("clay", "light").Raised, lightClay.Raised);
        Assert.Equal("#8E82AA", darkClay.Boundary);
        Assert.Equal("#0B0714B3", darkClay.DropContact);
        Assert.Equal("#0B071473", darkClay.DropAmbient);
        Assert.Equal("#FFFFFF1A", darkClay.Highlight);
        Assert.Equal("#00000059", darkClay.Shade);
        Assert.Equal("#0000008C", darkClay.Pressed);
        Assert.Equal(new ClayPebble("#BBA8F0", "#FFFFFF40", "#B9A6F040"), darkClay.Pebble);
        Assert.Equal("#DDD3EE", lightClay.Well);
        Assert.Equal("#4B3A7A47", lightClay.DropContact);
        Assert.Equal("#6E54B547", lightClay.Pressed);
        Assert.Equal(new ClayPebble("#6247BA", "#FFFFFF59", "#6A4FC059"), lightClay.Pebble);
        Assert.Equal("rubik", Themes.DisplayFont("clay"));
        Assert.Null(Themes.DisplayFont("classic"));
        Assert.Null(Themes.DisplayFont("glass"));
        Assert.Null(Themes.Clay("classic", "dark"));
        Assert.Null(Themes.Clay("glass", "light"));
    }

    [Theory]
    [InlineData("dark", "#121117", "#C3B2EE", "#6E697A")]
    [InlineData("light", "#FBFAFD", "#5B45A0", "#8C8698")]
    public void Lilac_minimal_is_flat_opaque_and_meets_AA(string mode, string bg, string accent, string border)
    {
        var p = Themes.Get("minimal", mode);
        Assert.Equal(bg, p.Bg);
        Assert.Equal(accent, p.Accent);
        Assert.Equal(border, p.GlassBorder);
        foreach (var surface in new[] { p.Bg, p.Surface, p.SurfaceAlt, p.Raised, p.RaisedAlt, p.Glass, p.GlassSolid, p.SidebarGlass, p.PlayerGlass })
            Assert.Equal(7, surface.Length);
        foreach (var ground in new[] { p.Bg, p.Surface, p.Raised })
        {
            Assert.True(Contrast(p.Text, ground) >= 4.5);
            Assert.True(Contrast(p.TextMuted, ground) >= 4.5);
            Assert.True(Contrast(p.GlassBorder, ground) >= 3.0);
            Assert.True(Contrast(p.Focus, ground) >= 3.0);
        }
        Assert.True(Contrast(p.OnAccent, p.Accent) >= 4.5);
    }

    [Fact]
    public void Lilac_clay_boundary_stays_visible_on_raised_chrome()
    {
        foreach (var mode in new[] { "dark", "light" })
        {
            var raised = Themes.Get("clay", mode).Raised;
            var boundary = Themes.Clay("clay", mode)!.Boundary;
            Assert.True(Contrast(boundary, raised) >= 3.0, $"{mode} boundary on raised: {Contrast(boundary, raised):F2}");
        }
    }

    private static double Contrast(string foreground, string background)
    {
        var a = RelativeLuminance(foreground);
        var b = RelativeLuminance(background);
        return (System.Math.Max(a, b) + 0.05) / (System.Math.Min(a, b) + 0.05);
    }

    private static double RelativeLuminance(string hex)
    {
        static double Channel(string h, int offset)
        {
            var c = System.Convert.ToInt32(h.Substring(offset, 2), 16) / 255.0;
            return c <= 0.04045 ? c / 12.92 : System.Math.Pow((c + 0.055) / 1.055, 2.4);
        }
        return 0.2126 * Channel(hex, 1) + 0.7152 * Channel(hex, 3) + 0.0722 * Channel(hex, 5);
    }

    [Fact]
    public void Unknown_themes_fall_back_to_classic()
    {
        Assert.Same(ThemePalette.Classic, Themes.Get("pink", "dark"));
        Assert.Equal(Themes.Get("classic", "light"), Themes.Get("pink", "light"));
    }

    [Theory]
    [InlineData("classic", "light", false, "light")]
    [InlineData("classic", "system", false, "light")]
    [InlineData("classic", "system", true, "dark")]
    [InlineData("classic", "dark", false, "dark")]
    [InlineData("glass", "system", true, "dark")]
    [InlineData("glass", "system", false, "light")]
    [InlineData("glass", "light", true, "light")]
    [InlineData("clay", "system", true, "dark")]
    [InlineData("clay", "system", false, "light")]
    [InlineData("clay", "light", true, "light")]
    [InlineData("minimal", "system", true, "dark")]
    [InlineData("minimal", "system", false, "light")]
    [InlineData("minimal", "dark", false, "dark")]
    [InlineData("pink", "light", false, "light")]
    [InlineData("pink", "dark", false, "dark")]
    public void Resolves_modes_like_the_web(string theme, string mode, bool systemDark, string expected) =>
        Assert.Equal(expected, Themes.ResolveMode(theme, mode, systemDark));

    [Fact]
    public void Lists_the_shared_themes() => Assert.Equal(["classic", "clay", "glass", "minimal"], Themes.Ids);

    [Fact]
    public void Reports_liquid_surface_capability()
    {
        Assert.True(Themes.IsLiquid("classic"));
        Assert.True(Themes.IsLiquid("glass"));
        Assert.False(Themes.IsLiquid("clay"));
        Assert.True(Themes.IsLiquid("unknown"));
        Assert.True(Themes.IsClay("clay"));
        Assert.False(Themes.IsClay("classic"));
        Assert.False(Themes.IsClay("glass"));
        Assert.False(Themes.IsClay("unknown"));
        Assert.Equal("clay", Themes.Style("clay"));
        Assert.Equal("clay", Themes.Surface("clay"));
        Assert.Null(Themes.Style("classic"));
        Assert.Null(Themes.Style("glass"));
        Assert.False(Themes.IsLiquid("minimal"));
        Assert.False(Themes.IsClay("minimal"));
        Assert.True(Themes.IsMinimal("minimal"));
        Assert.False(Themes.IsMinimal("classic"));
        Assert.False(Themes.IsMinimal("glass"));
        Assert.False(Themes.IsMinimal("clay"));
        Assert.False(Themes.IsMinimal("unknown"));
        Assert.Equal("minimal", Themes.Surface("minimal"));
        Assert.Equal("minimal", Themes.Style("minimal"));
        Assert.Null(Themes.Clay("minimal", "dark"));
    }

    [Theory]
    [InlineData("classic", "dark", "classic", "light", false, true)]
    [InlineData("classic", "dark", "classic", "system", false, true)]
    [InlineData("classic", "dark", "classic", "system", true, false)]
    [InlineData("classic", "dark", "classic", "dark", true, false)]
    [InlineData("glass", "dark", "glass", "system", true, false)]
    [InlineData("glass", "dark", "glass", "light", false, true)]
    [InlineData("clay", "dark", "clay", "system", true, false)]
    [InlineData("clay", "dark", "clay", "light", false, true)]
    [InlineData("classic", "dark", "glass", "dark", true, true)]
    [InlineData("classic", "dark", "clay", "dark", true, true)]
    [InlineData("classic", "dark", "pink", "light", false, true)]
    [InlineData("classic", "dark", "pink", "dark", false, false)]
    public void Detects_when_theme_or_resolved_mode_changes(string fromTheme, string fromResolved, string toTheme, string toMode, bool systemDark, bool expected) =>
        Assert.Equal(expected, Themes.Changes(fromTheme, fromResolved, toTheme, toMode, systemDark));
}
