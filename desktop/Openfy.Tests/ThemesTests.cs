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
        var dark = Themes.Get("lilac-glass", "dark");
        var light = Themes.Get("lilac-glass", "light");
        Assert.Equal("#110E18", dark.Bg);
        Assert.Equal("#C3B2EE", dark.Accent);
        Assert.Equal("#F5F2FA", light.Bg);
        Assert.Equal("#6E54B5", light.Accent);
        Assert.Equal("#1C1628", light.Overlay);
        Assert.Equal("#FFFFFFCC", light.Glass);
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
    [InlineData("lilac-glass", "system", true, "dark")]
    [InlineData("lilac-glass", "system", false, "light")]
    [InlineData("lilac-glass", "light", true, "light")]
    [InlineData("pink", "light", false, "light")]
    [InlineData("pink", "dark", false, "dark")]
    public void Resolves_modes_like_the_web(string theme, string mode, bool systemDark, string expected) =>
        Assert.Equal(expected, Themes.ResolveMode(theme, mode, systemDark));

    [Fact]
    public void Lists_the_shared_themes() => Assert.Equal(["classic", "lilac-glass"], Themes.Ids);

    [Fact]
    public void Reports_liquid_surface_capability()
    {
        Assert.True(Themes.IsLiquid("classic"));
        Assert.True(Themes.IsLiquid("lilac-glass"));
        Assert.True(Themes.IsLiquid("unknown"));
    }

    [Theory]
    [InlineData("classic", "dark", "classic", "light", false, true)]
    [InlineData("classic", "dark", "classic", "system", false, true)]
    [InlineData("classic", "dark", "classic", "system", true, false)]
    [InlineData("classic", "dark", "classic", "dark", true, false)]
    [InlineData("lilac-glass", "dark", "lilac-glass", "system", true, false)]
    [InlineData("lilac-glass", "dark", "lilac-glass", "light", false, true)]
    [InlineData("classic", "dark", "lilac-glass", "dark", true, true)]
    [InlineData("classic", "dark", "pink", "light", false, true)]
    [InlineData("classic", "dark", "pink", "dark", false, false)]
    public void Detects_when_theme_or_resolved_mode_changes(string fromTheme, string fromResolved, string toTheme, string toMode, bool systemDark, bool expected) =>
        Assert.Equal(expected, Themes.Changes(fromTheme, fromResolved, toTheme, toMode, systemDark));
}
