package app.openfy.android

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import app.openfy.android.ui.AmbientVeil
import app.openfy.android.ui.ClassicColors
import app.openfy.android.ui.ClassicDockBackground
import app.openfy.android.ui.ClassicLight
import app.openfy.android.ui.ClassicLightDockBackground
import app.openfy.android.ui.FavoriteArtworkColor
import app.openfy.android.ui.LilacGlassDark
import app.openfy.android.ui.LilacGlassLight
import app.openfy.android.ui.LilacMaterialDark
import app.openfy.android.ui.LilacMaterialLight
import app.openfy.android.ui.MotionUi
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
import app.openfy.android.ui.ThemeLilacMaterial
import app.openfy.android.ui.dockFillColor
import app.openfy.android.ui.glassBorderColor
import app.openfy.android.ui.glassFillColor
import app.openfy.android.ui.glassShadowColor
import app.openfy.android.ui.isGlassTranslucent
import app.openfy.android.ui.isLilacGlass
import app.openfy.android.ui.lilacFavoritesBackdropTint
import app.openfy.android.ui.materialOpenfyColors
import app.openfy.android.ui.normalizeTheme
import app.openfy.android.ui.normalizeThemeMode
import app.openfy.android.ui.resolveMode
import app.openfy.android.ui.resolveTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemesTest {
    private fun resolveThemeColors(theme: String, mode: String, systemDark: Boolean) =
        resolveTheme(theme, mode, systemDark, dynamic = false, sdkInt = 31) { error("Dynamic colour is off") }.colors

    @Test
    fun normalizesThemeAndMode() {
        for (id in listOf("classic", "lilac-glass", "lilac-material")) assertEquals(id, normalizeTheme(id))
        for (id in listOf(null, "", "unknown")) assertEquals("classic", normalizeTheme(id))
        for (mode in listOf("light", "dark", "system")) assertEquals(mode, normalizeThemeMode(mode))
        for (mode in listOf(null, "", "unknown")) assertEquals("system", normalizeThemeMode(mode))
    }

    @Test
    fun generatedLilacGlassPalettesMatchContract() {
        assertEquals(Color(0xff110e18), LilacGlassDark.bg)
        assertEquals(Color(0xffc3b2ee), LilacGlassDark.accent)
        assertEquals(Color(0xfff5f2fa), LilacGlassLight.bg)
        assertEquals(Color(0xff6e54b5), LilacGlassLight.accent)
    }

    @Test
    fun generatedClassicLightPaletteMatchesContractAndMeetsContrast() {
        assertEquals(Color(0xfff5f5f7), ClassicLight.bg)
        assertEquals(Color(0xff117a37), ClassicLight.accent)
        fun contrastRatio(foreground: Color, background: Color): Double {
            val a = foreground.luminance().toDouble()
            val b = background.luminance().toDouble()
            return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
        }
        for ((surfaceName, surface) in listOf("bg" to ClassicLight.bg, "surface" to ClassicLight.surface, "raised" to ClassicLight.raised)) {
            assertTrue("text on $surfaceName", contrastRatio(ClassicLight.text, surface) >= 4.5)
            assertTrue("textMuted on $surfaceName", contrastRatio(ClassicLight.textMuted, surface) >= 4.5)
        }
        for ((surfaceName, surface) in listOf("bg" to ClassicLight.bg, "surface" to ClassicLight.surface)) {
            assertTrue("accent on $surfaceName", contrastRatio(ClassicLight.accent, surface) >= 3.0)
        }
        assertTrue("onAccent on accent", contrastRatio(ClassicLight.onAccent, ClassicLight.accent) >= 4.5)
    }

    @Test
    fun resolvesModesAcrossThemesAndSystemState() {
        assertEquals("light", resolveMode("classic", "light", false))
        assertEquals("light", resolveMode("classic", "light", true))
        assertEquals("light", resolveMode("classic", "system", false))
        assertEquals("dark", resolveMode("classic", "system", true))
        assertEquals("dark", resolveMode("classic", "dark", false))
        assertEquals("dark", resolveMode("lilac-glass", "system", true))
        assertEquals("light", resolveMode("lilac-glass", "system", false))
        assertEquals("light", resolveMode("lilac-glass", "light", true))
        assertEquals("dark", resolveMode("lilac-glass", "dark", false))
        assertEquals("light", resolveMode("unknown", "light", false))
        assertEquals("dark", resolveMode("lilac-glass", "unknown", true))
        assertEquals("light", resolveMode("lilac-glass", "unknown", false))
        assertEquals("dark", resolveMode(ThemeLilacMaterial, "system", true))
        assertEquals("light", resolveMode(ThemeLilacMaterial, "system", false))
        assertEquals("light", resolveMode(ThemeLilacMaterial, "light", true))
        assertEquals("dark", resolveMode(ThemeLilacMaterial, "dark", false))
    }

    @Test
    fun resolvesPalettesAndFallsBackToClassic() {
        assertEquals(Color(0xff09090b), ClassicColors.bg)
        assertEquals(Color(0xff1ed760), ClassicColors.accent)
        assertEquals(ClassicLight, resolveThemeColors("classic", "light", false))
        assertEquals(ClassicColors, resolveThemeColors("classic", "dark", false))
        assertEquals(ClassicLight, resolveThemeColors("unknown", "light", false))
        assertEquals(ClassicLight, resolveThemeColors("", "light", false))
        assertEquals(ClassicColors, resolveThemeColors("unknown", "system", true))
        assertEquals(LilacGlassDark, resolveThemeColors("lilac-glass", "dark", false))
        assertEquals(LilacGlassLight, resolveThemeColors("lilac-glass", "light", true))
        assertEquals(LilacGlassDark, resolveThemeColors("lilac-glass", "system", true))
        assertEquals(LilacGlassLight, resolveThemeColors("lilac-glass", "system", false))
    }

    @Test
    fun resolvedThemeExposesLiquidSurfaceCapability() {
        assertTrue(resolveTheme("classic", "dark", true, dynamic = false, sdkInt = 31) { null }.liquid)
        assertTrue(resolveTheme("lilac-glass", "light", false, dynamic = false, sdkInt = 31) { null }.liquid)
        assertFalse(resolveTheme(ThemeLilacMaterial, "dark", true, dynamic = false, sdkInt = 31) { null }.liquid)
    }

    @Test
    fun dynamicColourFallsBackAndOnlyMaterialUsesTheProvider() {
        for (sdk in 29..30) {
            for (dark in listOf(false, true)) {
                val resolved = resolveTheme(ThemeLilacMaterial, "system", dark, dynamic = true, sdkInt = sdk) {
                    error("No system scheme before API 31")
                }
                assertSame(if (dark) LilacMaterialDark else LilacMaterialLight, resolved.scheme)
                assertEquals(dark, resolved.dark)
            }
        }
        for (id in listOf("classic", "lilac-glass")) {
            val resolved = resolveTheme(id, "light", false, dynamic = true, sdkInt = 31) { error("Material only") }
            assertFalse(resolved.material)
            assertEquals(if (id == "classic") ClassicLight else LilacGlassLight, resolved.colors)
        }
        val systemLight = LilacMaterialLight.copy(primary = Color(0xff185a3d))
        val resolved = resolveTheme(ThemeLilacMaterial, "light", true, dynamic = true, sdkInt = 31) { dark ->
            assertFalse(dark)
            systemLight
        }
        assertTrue(resolved.material)
        assertSame(systemLight, resolved.scheme)
        assertEquals(systemLight.primary, resolved.colors.accent)
        assertEquals(systemLight.surface, resolved.colors.bg)
        assertFalse(isLilacGlass(resolved.colors))
    }

    @Test
    fun onlyGeneratedGlassPalettesUseGlass() {
        assertTrue(isLilacGlass(LilacGlassDark))
        assertTrue(isLilacGlass(LilacGlassLight))
        assertFalse(isLilacGlass(ClassicColors))
        assertFalse(isLilacGlass(ClassicLight))
        assertFalse(isLilacGlass(materialOpenfyColors(LilacMaterialDark, dark = true)))
        assertFalse(isLilacGlass(materialOpenfyColors(LilacMaterialLight, dark = false)))
    }

    @Test
    fun generatedMaterialSchemesMeetContrastRequirements() {
        for ((mode, scheme) in listOf("light" to LilacMaterialLight, "dark" to LilacMaterialDark)) {
            fun check(role: String, foreground: Color, background: Color, minimum: Double) {
                val a = foreground.luminance().toDouble()
                val b = background.luminance().toDouble()
                val ratio = (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
                assertTrue("$mode $role contrast $ratio < $minimum", ratio >= minimum)
            }
            for (surface in listOf(scheme.surface, scheme.surfaceContainer, scheme.surfaceContainerHigh)) {
                check("text", scheme.onSurface, surface, 4.5)
                check("secondary text", scheme.onSurfaceVariant, surface, 4.5)
                check("primary action and focus indicator", scheme.primary, surface, 3.0)
                check("control border", scheme.outline, surface, 3.0)
            }
            check("primary button label", scheme.onPrimary, scheme.primary, 4.5)
            check("tonal button and selected labels", scheme.onSecondaryContainer, scheme.secondaryContainer, 4.5)
            check("progress line", scheme.primary, scheme.surfaceContainerHighest, 3.0)
        }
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
        assertEquals(ClassicLightDockBackground, dockFillColor(ClassicLight, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(ClassicLightDockBackground, dockFillColor(ClassicLight, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))
        assertEquals(ClassicLight.line, glassBorderColor(ClassicLight))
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

    @Test
    fun motionUiPreferenceKeyMatchesContract() {
        assertEquals("motionUi", MotionUi.name)
    }
}
