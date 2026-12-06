using System.Text.Json;
using Openfy.Core;
using Xunit;

public sealed class BrandingTests
{
    private sealed record FontSample(string Path, string Format, string Family, string LegacyFamily, int Weight);
    private sealed record FontContract(FontSample[] Samples);

    [Fact]
    public void Parses_every_TTF_sample_in_the_shared_contract()
    {
        string baseDir = AppContext.BaseDirectory;
        var contract = JsonSerializer.Deserialize<FontContract>(
            File.ReadAllText(Path.Combine(baseDir, "font-name-contract.json")), Contracts.Json)!;
        foreach (var sample in contract.Samples)
        {
            string file = Path.Combine(baseDir, "fonts", Path.GetFileName(sample.Path));
            var parsed = FontNameReader.ParseFile(file);
            Assert.Equal(sample.Format, parsed.Format);
            Assert.Equal(sample.Family, parsed.Family);
            Assert.Equal(sample.LegacyFamily, parsed.LegacyFamily);
            Assert.Equal(sample.Weight, parsed.Weight);
        }
    }

    [Fact]
    public void Rejects_malformed_and_ttc_fonts()
    {
        Assert.Throws<InvalidDataException>(() => FontNameReader.Parse(new byte[4]));
        byte[] ttc = new byte[32];
        ttc[0] = (byte)'t'; ttc[1] = (byte)'t'; ttc[2] = (byte)'c'; ttc[3] = (byte)'f';
        Assert.Throws<InvalidDataException>(() => FontNameReader.Parse(ttc));
    }

    [Fact]
    public void Builds_valid_multi_resolution_ico_headers()
    {
        byte[] fakePng = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
        byte[] ico = IcoWriter.Build([(16, fakePng), (256, fakePng)]);
        Assert.Equal(1, BitConverter.ToUInt16(ico, 2));
        Assert.Equal(2, BitConverter.ToUInt16(ico, 4));
        Assert.Equal(16, ico[6]);
        Assert.Equal(0, ico[6 + 16]); // 256 is encoded as 0 in ICO directory
    }

    [Fact]
    public void Resolves_branding_catalog_and_settings_roundtrip()
    {
        Assert.Equal(["classic", "lilac"], BrandingCatalog.Logos.Select(l => l.Id));
        Assert.Contains(BrandingCatalog.WindowsFontPresets, f => f.Id == "openfy");

        var (png, ico, variant) = BrandingCatalog.ResolveWindowsAssets("auto", "glass", "light", false);
        Assert.Equal("Openfy-lilac-light.png", png);
        Assert.Equal("Openfy-lilac.ico", ico);
        Assert.Equal("lilac-light", variant);

        var (clayLightPng, clayLightIco, clayLightVariant) = BrandingCatalog.ResolveWindowsAssets("auto", "clay", "light", false);
        Assert.Equal("Openfy-lilac-light.png", clayLightPng);
        Assert.Equal("Openfy-lilac.ico", clayLightIco);
        Assert.Equal("lilac-light", clayLightVariant);

        var (clayDarkPng, clayDarkIco, clayDarkVariant) = BrandingCatalog.ResolveWindowsAssets("auto", "clay", "dark", false);
        Assert.Equal("Openfy-lilac.png", clayDarkPng);
        Assert.Equal("Openfy-lilac.ico", clayDarkIco);
        Assert.Equal("lilac", clayDarkVariant);

        Assert.Equal(("Openfy-lilac-light.png", "Openfy-lilac.ico", "lilac-light"), BrandingCatalog.ResolveWindowsAssets("auto", "minimal", "light", false));
        Assert.Equal(("Openfy-lilac.png", "Openfy-lilac.ico", "lilac"), BrandingCatalog.ResolveWindowsAssets("auto", "minimal", "dark", false));

        var (cPng, cIco, _) = BrandingCatalog.ResolveWindowsAssets("custom", "classic", "dark", true);
        Assert.Equal("custom.png", cPng);
        Assert.Equal("custom.ico", cIco);

        var restored = JsonSerializer.Deserialize<DesktopSettings>(
            """{"theme":"glass","logo":"lilac","font":"custom:0123456789abcdef"}""", Contracts.Json)!;
        Assert.Equal("lilac", restored.Logo);
        Assert.Equal("custom:0123456789abcdef", restored.Font);

        var invalid = JsonSerializer.Deserialize<DesktopSettings>(
            """{"logo":"yellow","font":"custom:bad"}""", Contracts.Json)!;
        Assert.Equal("auto", invalid.Logo);
        Assert.Equal("openfy", invalid.Font);

        var legacy = JsonSerializer.Deserialize<DesktopSettings>("""{"effects":false}""", Contracts.Json)!;
        Assert.Equal("auto", legacy.Logo);
        Assert.Equal("openfy", legacy.Font);

        Assert.Equal("#471408", BrandingCatalog.ResolvePageTintLogoSeed("auto", isCustom: false, "#471408"));
        Assert.Equal("#471408", BrandingCatalog.ResolvePageTintLogoSeed("lilac", isCustom: false, "471408"));
        Assert.Null(BrandingCatalog.ResolvePageTintLogoSeed("classic", isCustom: false, "#471408"));
        Assert.Null(BrandingCatalog.ResolvePageTintLogoSeed("custom", isCustom: true, "#471408"));
        Assert.Equal("#471408", BrandingCatalog.ResolvePageTintLogoSeed("custom", isCustom: false, "#471408"));
        Assert.Null(BrandingCatalog.ResolvePageTintLogoSeed("auto", isCustom: false, null));
    }
}
