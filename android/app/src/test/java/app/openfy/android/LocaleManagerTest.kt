package app.openfy.android

import app.openfy.android.ui.LocaleEnUs
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.LocaleManager
import app.openfy.android.ui.LocaleSystem
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.Locale

class LocaleManagerTest {
    @Test
    fun resolvesPreferenceAgainstSystemLocale() {
        assertEquals(LocaleEsMx, LocaleManager.resolveLocale(LocaleEsMx, Locale.US))
        assertEquals(LocaleEnUs, LocaleManager.resolveLocale(LocaleEnUs, Locale.forLanguageTag("es-MX")))
        assertEquals(LocaleEnUs, LocaleManager.resolveLocale(LocaleSystem, Locale.US))
        assertEquals(LocaleEnUs, LocaleManager.resolveLocale(LocaleSystem, Locale.UK))
        assertEquals(LocaleEsMx, LocaleManager.resolveLocale(LocaleSystem, Locale.forLanguageTag("es-MX")))
        assertEquals(LocaleEsMx, LocaleManager.resolveLocale(LocaleSystem, Locale.FRANCE))
    }

    @Test
    fun translatesWithInterpolationAndPluralization() {
        val esJson = """{"settings":{"title":"Ajustes"},"counts":{"song_one":"{count} canción","song_other":"{count} canciones"}}"""
        val enJson = """{"settings":{"title":"Settings"},"counts":{"song_one":"{count} song","song_other":"{count} songs"}}"""

        val es = LocaleManager.stringsFromJson(LocaleEsMx, esJson)
        val en = LocaleManager.stringsFromJson(LocaleEnUs, enJson, esJson)

        assertEquals("Ajustes", es.t("settings.title"))
        assertEquals("Settings", en.t("settings.title"))
        assertEquals("1 canción", es.tp("counts.song", 1))
        assertEquals("3 canciones", es.tp("counts.song", 3))
        assertEquals("1 song", en.tp("counts.song", 1))
        assertEquals("3 songs", en.tp("counts.song", 3))
    }
}
