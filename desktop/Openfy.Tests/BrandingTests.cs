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
    public void Resolves_branding_catalog_and_settings_roundtrip()
    {
        Assert.Contains(BrandingCatalog.WindowsFontPresets, f => f.Id == "openfy");

        var restored = JsonSerializer.Deserialize<DesktopSettings>(
            """{"theme":"glass","logo":"lilac","font":"custom:0123456789abcdef"}""", Contracts.Json)!;
        Assert.Equal("custom:0123456789abcdef", restored.Font);

        var invalid = JsonSerializer.Deserialize<DesktopSettings>(
            """{"logo":"custom","font":"custom:bad"}""", Contracts.Json)!;
        Assert.Equal("openfy", invalid.Font);

        var legacy = JsonSerializer.Deserialize<DesktopSettings>("""{"effects":false}""", Contracts.Json)!;
        Assert.Equal("openfy", legacy.Font);

        // The saved logo choice of older versions is ignored and disappears on the next save.
        Assert.DoesNotContain("logo", JsonSerializer.Serialize(restored, Contracts.Json));
    }
}
