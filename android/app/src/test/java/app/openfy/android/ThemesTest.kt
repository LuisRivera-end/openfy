package app.openfy.android

import androidx.compose.ui.graphics.Color
import app.openfy.android.ui.AmbientVeil
import app.openfy.android.ui.ClassicColors
import app.openfy.android.ui.LilacGlassDark
import app.openfy.android.ui.LilacGlassLight
import app.openfy.android.ui.PlayerAccent
import app.openfy.android.ui.PlayerMuted
import app.openfy.android.ui.PlayerSurface
import app.openfy.android.ui.PlayerText
import app.openfy.android.ui.TintedPageAccent
import app.openfy.android.ui.TintedPageBg
import app.openfy.android.ui.TintedPageMuted
import app.openfy.android.ui.TintedPageRaised
import app.openfy.android.ui.TintedPageSurface
import app.openfy.android.ui.TintedPageText
import app.openfy.android.ui.resolveMode
import app.openfy.android.ui.resolveThemeColors
import org.junit.Assert.assertEquals
import org.junit.Test

class ThemesTest {
    @Test
    fun generatedLilacGlassPalettesMatchContract() {
        assertEquals(Color(0xff110e18), LilacGlassDark.bg)
        assertEquals(Color(0xffc3b2ee), LilacGlassDark.accent)
        assertEquals(Color(0xfff5f2fa), LilacGlassLight.bg)
        assertEquals(Color(0xff6e54b5), LilacGlassLight.accent)
    }

    @Test
    fun resolvesModesAcrossThemesAndSystemState() {
        assertEquals("dark", resolveMode("classic", "light", false))
        assertEquals("dark", resolveMode("classic", "system", false))
        assertEquals("dark", resolveMode("lilac-glass", "system", true))
        assertEquals("light", resolveMode("lilac-glass", "system", false))
        assertEquals("light", resolveMode("lilac-glass", "light", true))
        assertEquals("dark", resolveMode("lilac-glass", "dark", false))
        assertEquals("dark", resolveMode("unknown", "light", false))
        assertEquals("dark", resolveMode("lilac-glass", "unknown", true))
        assertEquals("light", resolveMode("lilac-glass", "unknown", false))
    }

    @Test
    fun resolvesPalettesAndFallsBackToClassic() {
        assertEquals(ClassicColors, resolveThemeColors("classic", "light", false))
        assertEquals(ClassicColors, resolveThemeColors("unknown", "light", false))
        assertEquals(ClassicColors, resolveThemeColors("", "light", false))
        assertEquals(LilacGlassDark, resolveThemeColors("lilac-glass", "dark", false))
        assertEquals(LilacGlassLight, resolveThemeColors("lilac-glass", "light", true))
        assertEquals(LilacGlassDark, resolveThemeColors("lilac-glass", "system", true))
        assertEquals(LilacGlassLight, resolveThemeColors("lilac-glass", "system", false))
    }

    @Test
    fun fixedArtworkColorsMatchClassicValues() {
        assertEquals(ClassicColors.bg, AmbientVeil)
        assertEquals(ClassicColors.surface, PlayerSurface)
        assertEquals(ClassicColors.text, PlayerText)
        assertEquals(ClassicColors.textMuted, PlayerMuted)
        assertEquals(ClassicColors.accent, PlayerAccent)
        assertEquals(ClassicColors.bg, TintedPageBg)
        assertEquals(ClassicColors.surface, TintedPageSurface)
        assertEquals(ClassicColors.raised, TintedPageRaised)
        assertEquals(ClassicColors.text, TintedPageText)
        assertEquals(ClassicColors.textMuted, TintedPageMuted)
        assertEquals(ClassicColors.accent, TintedPageAccent)
    }
}
