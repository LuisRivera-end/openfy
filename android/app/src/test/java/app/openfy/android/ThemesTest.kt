package app.openfy.android

import androidx.compose.ui.graphics.Color
import app.openfy.android.ui.AmbientVeil
import app.openfy.android.ui.ClassicColors
import app.openfy.android.ui.ClassicDockBackground
import app.openfy.android.ui.FavoriteArtworkColor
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
import app.openfy.android.ui.dockFillColor
import app.openfy.android.ui.glassBorderColor
import app.openfy.android.ui.glassFillColor
import app.openfy.android.ui.glassShadowColor
import app.openfy.android.ui.isGlassTranslucent
import app.openfy.android.ui.lilacFavoritesBackdropTint
import app.openfy.android.ui.resolveMode
import app.openfy.android.ui.resolveThemeColors
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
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

    @Test
    fun glassFillSelectsTranslucentOrSolidAndPreservesClassic() {
        assertEquals(LilacGlassLight.glass, glassFillColor(LilacGlassLight, blurCapable = true))
        assertEquals(LilacGlassLight.glassSolid, glassFillColor(LilacGlassLight, blurCapable = false))
        assertEquals(LilacGlassDark.glass, glassFillColor(LilacGlassDark, blurCapable = true))
        assertEquals(LilacGlassDark.glassSolid, glassFillColor(LilacGlassDark, blurCapable = false))
        assertEquals(ClassicColors.glass, glassFillColor(ClassicColors, blurCapable = true))
        assertEquals(ClassicColors.glassSolid, glassFillColor(ClassicColors, blurCapable = false))

        assertTrue(isGlassTranslucent(effectsEnabled = true, sdkInt = 31))
        assertFalse(isGlassTranslucent(effectsEnabled = true, sdkInt = 30))
        assertFalse(isGlassTranslucent(effectsEnabled = false, sdkInt = 35))

        val tinted = Color(0xff2c1a24)
        assertEquals(ClassicDockBackground, dockFillColor(ClassicColors, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(ClassicDockBackground, dockFillColor(ClassicColors, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))
        assertEquals(tinted, dockFillColor(LilacGlassLight, isTintedPage = true, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(LilacGlassLight.glass, dockFillColor(LilacGlassLight, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(LilacGlassLight.glassSolid, dockFillColor(LilacGlassLight, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))
        assertEquals(LilacGlassDark.glass, dockFillColor(LilacGlassDark, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(LilacGlassDark.glassSolid, dockFillColor(LilacGlassDark, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))

        assertEquals(Color(0x38443264), glassBorderColor(LilacGlassLight))
        assertEquals(Color(0x1fffffff), glassBorderColor(LilacGlassDark))
        assertEquals(ClassicColors.line, glassBorderColor(ClassicColors))
        assertEquals(Color(0x2e271941), glassShadowColor(LilacGlassLight))
        assertEquals(Color(0x9905030a), glassShadowColor(LilacGlassDark))
        assertEquals(FavoriteArtworkColor, lilacFavoritesBackdropTint(ClassicColors))
        assertEquals(LilacGlassLight.accent, lilacFavoritesBackdropTint(LilacGlassLight))
    }
}
