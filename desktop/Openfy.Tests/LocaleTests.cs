using System.Text.Json;
using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class LocaleTests
{
    [Fact]
    public void BundledLocalesHaveExactKeyParity()
    {
        var es = Locales.GetDictionary(Locales.FallbackLocale);
        var en = Locales.GetDictionary(Locales.EnglishLocale);

        Assert.NotEmpty(es);
        Assert.Equal(es.Keys.OrderBy(k => k), en.Keys.OrderBy(k => k));
    }

    [Theory]
    [InlineData("es-MX", "en-US", "es-MX")]
    [InlineData("en-US", "es-MX", "en-US")]
    [InlineData("system", "en-US", "en-US")]
    [InlineData("system", "en-GB", "en-US")]
    [InlineData("system", "en", "en-US")]
    [InlineData("system", "es-MX", "es-MX")]
    [InlineData("system", "es-ES", "es-MX")]
    [InlineData("system", "fr-FR", "es-MX")]
    [InlineData("system", "", "es-MX")]
    public void ResolvesPreferenceAgainstSystemCulture(string preference, string systemCulture, string expected)
    {
        Assert.Equal(expected, Locales.Resolve(preference, systemCulture));
    }

    [Fact]
    public void TranslatesWithInterpolationAndPluralization()
    {
        Assert.Equal("Ajustes", Locales.T("es-MX", "settings.title"));
        Assert.Equal("Settings", Locales.T("en-US", "settings.title"));
        Assert.Equal("Lanzamientos de 2026", Locales.T("es-MX", "home.releasesOfYear", ("year", 2026)));
        Assert.Equal("2026 releases", Locales.T("en-US", "home.releasesOfYear", ("year", 2026)));
        Assert.Equal("1 canción", Locales.Tp("es-MX", "counts.song", 1));
        Assert.Equal("4 canciones", Locales.Tp("es-MX", "counts.song", 4));
        Assert.Equal("1 song", Locales.Tp("en-US", "counts.song", 1));
        Assert.Equal("4 songs", Locales.Tp("en-US", "counts.song", 4));
    }

    [Fact]
    public void DesktopSettingsRoundTripsLanguageWithSafeFallback()
    {
        var settings = new DesktopSettings { Language = "en-US" };
        var json = JsonSerializer.Serialize(settings);
        var loaded = JsonSerializer.Deserialize<DesktopSettings>(json);
        Assert.NotNull(loaded);
        Assert.Equal("en-US", loaded!.Language);

        var invalid = JsonSerializer.Deserialize<DesktopSettings>("""{"Language":"fr-FR"}""");
        Assert.NotNull(invalid);
        Assert.Equal("system", invalid!.Language);
    }

    [Fact]
    public void SettingsHubAndPersonalizationKeysResolveInBothLocales()
    {
        string[] keys = [
            "desktop.personalization.modeDescription",
            "desktop.personalization.applyErrorTitle",
            "desktop.personalization.restartNow",
            "desktop.personalization.restartFailed",
            "settings.personalization.tabs.theme",
            "settings.personalization.tabs.logo",
            "settings.personalization.tabs.font",
            "settings.personalization.tabs.language",
            "settings.personalization.selectedState",
            "settings.personalization.credit",
            "settings.hub.personalizationDesc",
            "settings.hub.desktopLibraryDesc",
            "settings.hub.desktopPlaybackDesc",
            "settings.hub.shortcutsDesc",
            "settings.hub.androidDesc",
            "settings.hub.systemTitle",
            "settings.hub.systemDesc",
            "settings.hub.transitionsTitle",
            "settings.hub.transitionsDesc",
            "settings.equalizer.transitions.smartDuration",
            "settings.equalizer.transitions.smartDurationDesc",
            "shortcuts.note",
            "shortcuts.or",
        ];

        foreach (string locale in new[] { Locales.FallbackLocale, Locales.EnglishLocale })
        {
            foreach (string key in keys)
            {
                string value = Locales.T(locale, key);
                Assert.NotEqual(key, value);
                Assert.False(string.IsNullOrWhiteSpace(value), $"{locale}:{key} is empty");
            }
        }
    }
}
