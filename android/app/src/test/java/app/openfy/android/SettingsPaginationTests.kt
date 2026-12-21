package app.openfy.android

import app.openfy.android.playback.AudioEffectsSettings
import app.openfy.android.playback.TransitionMode
import app.openfy.android.ui.BrandingCatalog
import app.openfy.android.ui.FontStore
import app.openfy.android.ui.LocaleEnUs
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.LocaleManager
import app.openfy.android.ui.ModeDark
import app.openfy.android.ui.ModeLight
import app.openfy.android.ui.ModeSystem
import app.openfy.android.ui.PersonalizationTab
import app.openfy.android.ui.SettingsPage
import app.openfy.android.ui.ThemeClassic
import app.openfy.android.ui.ThemeClay
import app.openfy.android.ui.ThemeGlass
import app.openfy.android.ui.ThemeMaterial
import app.openfy.android.ui.ThemeMinimal
import app.openfy.android.ui.bugReportUrl
import app.openfy.android.ui.formatTransitionSeconds
import app.openfy.android.ui.nextBackSettingsPage
import app.openfy.android.ui.personalizationSummary
import app.openfy.android.ui.themeDisplayName
import app.openfy.android.ui.themeModeDisplayName
import app.openfy.android.ui.transitionsHubSummary
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class SettingsPaginationTests {
    @Test
    fun bugReportUsesAnEditableMailDraftWithoutOtherData() {
        for (strings in listOf(esStrings, enStrings)) {
            val link = bugReportUrl("0.19.1", 42, strings)
            assertEquals("mailto:leliezerrivera@gmail.com", link.substringBefore('?'))
            assertFalse(link.contains('+'))
            val fields = link.substringAfter('?').split('&').map { java.net.URLDecoder.decode(it, "UTF-8") }
            assertEquals(listOf(
                "subject=[Openfy · Android] " + strings.t("settings.bugReport.title"),
                "body=Android · Openfy 0.19.1 (42)\r\n\r\n" +
                    strings.t("settings.bugReport.questions").replace("\n", "\r\n"),
            ), fields)
        }
    }

    private fun repoRoot(): File =
        listOf(File("."), File(".."), File("../.."), File("../../.."))
            .map { it.canonicalFile }
            .firstOrNull { File(it, "shared/locales/es-MX.json").isFile }
            ?: error("Could not locate repository root from ${File(".").canonicalPath}")

    private val esStrings by lazy {
        val raw = File(repoRoot(), "shared/locales/es-MX.json").readText(Charsets.UTF_8)
        LocaleManager.stringsFromJson(LocaleEsMx, raw)
    }

    private val enStrings by lazy {
        val root = repoRoot()
        val esRaw = File(root, "shared/locales/es-MX.json").readText(Charsets.UTF_8)
        val enRaw = File(root, "shared/locales/en-US.json").readText(Charsets.UTF_8)
        LocaleManager.stringsFromJson(LocaleEnUs, enRaw, esRaw)
    }

    @Test
    fun backNavigationReturnsToHubFromEverySubpageAndDismissesFromHub() {
        assertNull(nextBackSettingsPage(SettingsPage.Hub))
        assertEquals(SettingsPage.Hub, nextBackSettingsPage(SettingsPage.Transitions))
        for (page in SettingsPage.entries) {
            if (page != SettingsPage.Hub) {
                assertEquals(SettingsPage.Hub, nextBackSettingsPage(page))
            }
        }
        assertEquals(4, PersonalizationTab.entries.size)
    }

    @Test
    fun transitionsHubSummaryFormatsAllModesAndDurationsInBothLocales() {
        val off = AudioEffectsSettings(transitionMode = TransitionMode.Off)
        assertEquals("Desactivado", transitionsHubSummary(off, esStrings))
        assertEquals("Off", transitionsHubSummary(off, enStrings))

        val crossfadeSmart = AudioEffectsSettings(
            transitionMode = TransitionMode.Crossfade,
            smartDuration = true,
            crossfadeSeconds = 6.0,
        )
        assertEquals("Crossfade · Auto", transitionsHubSummary(crossfadeSmart, esStrings))
        assertEquals("Crossfade · Auto", transitionsHubSummary(crossfadeSmart, enStrings))

        val crossfadeManualInt = AudioEffectsSettings(
            transitionMode = TransitionMode.Crossfade,
            smartDuration = false,
            crossfadeSeconds = 6.0,
        )
        assertEquals("Crossfade · 6 s", transitionsHubSummary(crossfadeManualInt, esStrings))
        assertEquals("Crossfade · 6 s", transitionsHubSummary(crossfadeManualInt, enStrings))

        val crossfadeManualHalf = AudioEffectsSettings(
            transitionMode = TransitionMode.Crossfade,
            smartDuration = false,
            crossfadeSeconds = 6.5,
        )
        assertEquals("Crossfade · 6.5 s", transitionsHubSummary(crossfadeManualHalf, esStrings))
        assertEquals("Crossfade · 6.5 s", transitionsHubSummary(crossfadeManualHalf, enStrings))

        val automixSmart = AudioEffectsSettings(
            transitionMode = TransitionMode.Automix,
            smartDuration = true,
            crossfadeSeconds = 8.0,
        )
        assertEquals("AutoMix · Auto", transitionsHubSummary(automixSmart, esStrings))
        assertEquals("AutoMix · Auto", transitionsHubSummary(automixSmart, enStrings))

        val automixManualInt = AudioEffectsSettings(
            transitionMode = TransitionMode.Automix,
            smartDuration = false,
            crossfadeSeconds = 8.0,
        )
        assertEquals("AutoMix · 8 s", transitionsHubSummary(automixManualInt, esStrings))
        assertEquals("AutoMix · 8 s", transitionsHubSummary(automixManualInt, enStrings))

        val automixManualHalf = AudioEffectsSettings(
            transitionMode = TransitionMode.Automix,
            smartDuration = false,
            crossfadeSeconds = 4.5,
        )
        assertEquals("AutoMix · 4.5 s", transitionsHubSummary(automixManualHalf, esStrings))
        assertEquals("AutoMix · 4.5 s", transitionsHubSummary(automixManualHalf, enStrings))

        assertEquals("2 s", formatTransitionSeconds(2.0, esStrings))
        assertEquals("12 s", formatTransitionSeconds(12.0, enStrings))
        assertEquals("6 s", formatTransitionSeconds(Double.NaN, esStrings))
    }

    @Test
    fun personalizationSummariesResolveEveryThemeAndModeInBothLocales() {
        assertEquals("Clásico", themeDisplayName(ThemeClassic, esStrings))
        assertEquals("Classic", themeDisplayName(ThemeClassic, enStrings))
        assertEquals("Glass", themeDisplayName(ThemeGlass, esStrings))
        assertEquals("Glass", themeDisplayName(ThemeGlass, enStrings))
        assertEquals("Material 3", themeDisplayName(ThemeMaterial, esStrings))
        assertEquals("Material 3", themeDisplayName(ThemeMaterial, enStrings))
        assertEquals("Clay", themeDisplayName(ThemeClay, esStrings))
        assertEquals("Clay", themeDisplayName(ThemeClay, enStrings))
        assertEquals("Minimal", themeDisplayName(ThemeMinimal, esStrings))
        assertEquals("Minimal", themeDisplayName(ThemeMinimal, enStrings))
        assertEquals("Glass", themeDisplayName("lilac-glass", esStrings))
        assertEquals("Clásico", themeDisplayName("unknown-theme", esStrings))

        assertEquals("Claro", themeModeDisplayName(ModeLight, esStrings))
        assertEquals("Dark", themeModeDisplayName(ModeDark, enStrings))
        assertEquals("Sistema", themeModeDisplayName(ModeSystem, esStrings))
        assertEquals("System", themeModeDisplayName("unknown-mode", enStrings))

        assertEquals("Clay · Oscuro", personalizationSummary(ThemeClay, ModeDark, esStrings))
        assertEquals("Clay · Dark", personalizationSummary(ThemeClay, ModeDark, enStrings))
    }

    @Test
    fun paginationAndTabLocaleKeysAreLocalized() {
        val keys = listOf(
            "android.settings.personalizationDesc",
            "android.settings.playbackDesc",
            "android.settings.wallpaperDesc",
            "android.settings.storageCategoryTitle",
            "android.settings.tabTheme",
            "android.settings.tabLogo",
            "android.settings.tabFont",
            "android.settings.tabLanguage",
            "settings.personalization.credit",
            "settings.hub.transitionsTitle",
            "settings.hub.transitionsDesc",
            "settings.equalizer.transitions.description",
            "settings.equalizer.transitions.mode",
            "settings.equalizer.transitions.off",
            "settings.equalizer.transitions.crossfade",
            "settings.equalizer.transitions.automix",
            "settings.equalizer.transitions.smartDuration",
            "settings.equalizer.transitions.smartDurationDesc",
            "settings.equalizer.transitions.manualDuration",
            "settings.equalizer.transitions.autoReadout",
            "settings.equalizer.transitions.autoShort",
            "settings.equalizer.transitions.automixDesc",
            "player.shuffleOff",
            "player.shuffleOn",
            "player.shuffleSmart",
            "player.shuffleState",
        )
        for (key in keys) {
            val es = esStrings.t(key)
            val en = enStrings.t(key)
            assertFalse("Missing es-MX translation for $key", es == key || es.isBlank())
            assertFalse("Missing en-US translation for $key", en == key || en.isBlank())
        }
    }

    @Test
    fun fallbackBrandingCatalogPresetsResolveCleanlyWithoutFrameworkCrash() {
        val logos = BrandingCatalog.logos(null)
        val fonts = BrandingCatalog.androidFonts(null)
        assertTrue(logos.isNotEmpty())
        assertTrue(fonts.isNotEmpty())
        assertTrue(FontStore.isSystemAliasSupported("inter"))
        assertTrue(FontStore.isSystemAliasSupported("sans-serif"))
    }
}
