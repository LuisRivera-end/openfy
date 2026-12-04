package app.openfy.android

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.unit.dp
import app.openfy.android.ui.AmbientVeil
import app.openfy.android.ui.ClassicColors
import app.openfy.android.ui.ClassicDockBackground
import app.openfy.android.ui.ClassicLight
import app.openfy.android.ui.ClassicLightDockBackground
import app.openfy.android.ui.ClayTintedDropAmbient
import app.openfy.android.ui.ClayTintedDropContact
import app.openfy.android.ui.FavoriteArtworkColor
import app.openfy.android.ui.LilacClayClayDark
import app.openfy.android.ui.LilacClayClayLight
import app.openfy.android.ui.LilacClayDark
import app.openfy.android.ui.LilacClayLight
import app.openfy.android.ui.LilacGlassDark
import app.openfy.android.ui.LilacGlassLight
import app.openfy.android.ui.LilacMaterialDark
import app.openfy.android.ui.LilacMaterialLight
import app.openfy.android.ui.LilacMinimalDark
import app.openfy.android.ui.LilacMinimalLight
import app.openfy.android.ui.MotionUi
import app.openfy.android.ui.OpenfyThemeStyle
import app.openfy.android.ui.PlayerAccent
import app.openfy.android.ui.PlayerMuted
import app.openfy.android.ui.PlayerSurface
import app.openfy.android.ui.PlayerText
import app.openfy.android.ui.ThemeClassic
import app.openfy.android.ui.ThemeClay
import app.openfy.android.ui.ThemeGlass
import app.openfy.android.ui.ThemeMaterial
import app.openfy.android.ui.ThemeMinimal
import app.openfy.android.ui.TintedPageAccent
import app.openfy.android.ui.TintedPageBg
import app.openfy.android.ui.TintedPageMuted
import app.openfy.android.ui.TintedPageRaised
import app.openfy.android.ui.TintedPageSurface
import app.openfy.android.ui.TintedPageText
import app.openfy.android.ui.clayBorderColor
import app.openfy.android.ui.clayControlBorderColor
import app.openfy.android.ui.clayDockFillColor
import app.openfy.android.ui.clayEffectivePalette
import app.openfy.android.ui.clayPlayerSurfaceColor
import app.openfy.android.ui.clayPreviewBorderColor
import app.openfy.android.ui.claySelectedChipBackground
import app.openfy.android.ui.claySelectedChipContent
import app.openfy.android.ui.claySwitchOffTrackColor
import app.openfy.android.ui.dockFillColor
import app.openfy.android.ui.glassBorderColor
import app.openfy.android.ui.glassFavoritesBackdropTint
import app.openfy.android.ui.glassFillColor
import app.openfy.android.ui.glassShadowColor
import app.openfy.android.ui.isClay
import app.openfy.android.ui.isGlass
import app.openfy.android.ui.isGlassTranslucent
import app.openfy.android.ui.lilacClayDarkTheme
import app.openfy.android.ui.minimalControlBorderColor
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
        for (id in listOf(ThemeClassic, ThemeGlass, ThemeClay, ThemeMaterial, ThemeMinimal)) {
            assertEquals(id, normalizeTheme(id))
        }
        assertEquals(ThemeGlass, normalizeTheme("lilac-glass"))
        assertEquals(ThemeClay, normalizeTheme("lilac-clay"))
        assertEquals(ThemeMaterial, normalizeTheme("lilac-material"))
        assertEquals(ThemeMinimal, normalizeTheme("lilac-minimal"))
        for (id in listOf(null, "", "unknown")) assertEquals(ThemeClassic, normalizeTheme(id))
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
    fun generatedLilacClayPalettesAndClayTokensMatchContractAndMeetContrast() {
        assertEquals(Color(0xff211a30), LilacClayDark.bg)
        assertEquals(Color(0xffbba8f0), LilacClayDark.accent)
        assertEquals(Color(0xff2d2442), LilacClayDark.glass)
        assertEquals(Color(0xff2d2442), LilacClayDark.glassSolid)
        assertEquals(Color(0xffe9e2f5), LilacClayLight.bg)
        assertEquals(Color(0xff6247ba), LilacClayLight.accent)
        assertEquals(Color(0xfff4effb), LilacClayLight.glass)
        assertEquals(Color(0xfff4effb), LilacClayLight.glassSolid)

        assertEquals(28, LilacClayClayDark.radiusShell)
        assertEquals(22, LilacClayClayDark.radiusCard)
        assertEquals(14, LilacClayClayDark.radiusArt)
        assertEquals(999, LilacClayClayDark.radiusControl)
        assertEquals(22.dp, LilacClayClayDark.radiusCard.dp)
        assertEquals(Color(0xff15101f), LilacClayClayDark.well)
        assertEquals(Color(0xff3a2f55), LilacClayClayDark.raised)
        assertEquals(Color(0xff8e82aa), LilacClayClayDark.boundary)
        assertEquals(Color(0xb30b0714), LilacClayClayDark.dropContact)
        assertEquals(Color(0x730b0714), LilacClayClayDark.dropAmbient)
        assertEquals(Color(0x1affffff), LilacClayClayDark.highlight)
        assertEquals(Color(0x59000000), LilacClayClayDark.shade)
        assertEquals(Color(0x8c000000), LilacClayClayDark.pressed)
        assertEquals(Color(0xffbba8f0), LilacClayClayDark.pebbleFill)
        assertEquals(Color(0x40ffffff), LilacClayClayDark.pebbleGloss)
        assertEquals(Color(0x40b9a6f0), LilacClayClayDark.pebbleBounce)
        assertEquals(28, LilacClayClayLight.radiusShell)
        assertEquals(22.dp, LilacClayClayLight.radiusCard.dp)
        assertEquals(Color(0xffddd3ee), LilacClayClayLight.well)
        assertEquals(Color(0xff8072a1), LilacClayClayLight.boundary)
        assertEquals(Color(0x474b3a7a), LilacClayClayLight.dropContact)
        assertEquals(Color(0x476e54b5), LilacClayClayLight.pressed)
        assertEquals(Color(0xff6247ba), LilacClayClayLight.pebbleFill)
        assertEquals(Color(0x59ffffff), LilacClayClayLight.pebbleGloss)
        assertEquals(Color(0x596a4fc0), LilacClayClayLight.pebbleBounce)

        fun contrastRatio(foreground: Color, background: Color): Double {
            val a = foreground.luminance().toDouble()
            val b = background.luminance().toDouble()
            return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
        }
        for ((mode, palette, clay) in listOf(
            Triple("dark", LilacClayDark, LilacClayClayDark),
            Triple("light", LilacClayLight, LilacClayClayLight)
        )) {
            for ((surfaceName, surface) in listOf(
                "bg" to palette.bg,
                "surface" to palette.surface,
                "raised" to palette.raised,
                "glassSolid" to palette.glassSolid,
                "clayFill" to clay.raised
            )) {
                assertTrue("$mode text on $surfaceName", contrastRatio(palette.text, surface) >= 4.5)
                assertTrue("$mode textMuted on $surfaceName", contrastRatio(palette.textMuted, surface) >= 4.5)
            }
            for ((surfaceName, surface) in listOf("bg" to palette.bg, "surface" to palette.surface, "clayFill" to clay.raised)) {
                assertTrue("$mode accent on $surfaceName", contrastRatio(palette.accent, surface) >= 3.0)
                assertTrue("$mode focus on $surfaceName", contrastRatio(palette.focus, surface) >= 3.0)
            }
            assertTrue("$mode onAccent on accent", contrastRatio(palette.onAccent, palette.accent) >= 4.5)
            assertTrue("$mode boundary on well", contrastRatio(clay.boundary, clay.well) >= 3.0)
            assertTrue("$mode boundary on bg", contrastRatio(clay.boundary, palette.bg) >= 3.0)
            assertTrue("$mode boundary on surface", contrastRatio(clay.boundary, palette.surface) >= 3.0)
            assertTrue("$mode boundary on raised", contrastRatio(clay.boundary, palette.raised) >= 3.0)
            assertTrue("$mode accent on well", contrastRatio(palette.accent, clay.well) >= 4.5)
            assertTrue("$mode text on well", contrastRatio(palette.text, clay.well) >= 4.5)
        }
    }

    @Test
    fun minimalResolvesToFlatNonLiquidStyleAndMeetsContrast() {
        assertEquals("minimal", ThemeMinimal)
        assertEquals(ThemeMinimal, normalizeTheme("minimal"))
        assertEquals(ThemeMinimal, normalizeTheme("lilac-minimal"))
        assertEquals("dark", resolveMode(ThemeMinimal, "system", true))
        assertEquals("light", resolveMode(ThemeMinimal, "system", false))
        val dark = resolveTheme(ThemeMinimal, "dark", false, dynamic = true, sdkInt = 31) { error("Material only") }
        val light = resolveTheme(ThemeMinimal, "light", true, dynamic = true, sdkInt = 31) { error("Material only") }
        assertEquals(LilacMinimalDark, dark.colors)
        assertEquals(LilacMinimalLight, light.colors)
        for (resolved in listOf(dark, light)) {
            assertFalse(resolved.liquid)
            assertFalse(resolved.material)
            assertEquals(OpenfyThemeStyle.Minimal, resolved.style)
            assertFalse(isGlass(resolved.style))
        }
        for (id in listOf(ThemeClassic, ThemeGlass)) {
            assertTrue(resolveTheme(id, "dark", true, dynamic = false, sdkInt = 31) { null }.liquid)
        }

        fun contrastRatio(foreground: Color, background: Color): Double {
            val a = foreground.luminance().toDouble()
            val b = background.luminance().toDouble()
            return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
        }
        for ((mode, resolved) in listOf("dark" to dark, "light" to light)) {
            val palette = resolved.colors
            val border = minimalControlBorderColor(resolved.tokens)
            for ((name, surface) in listOf("bg" to palette.bg, "surface" to palette.surface, "raised" to palette.raised)) {
                assertTrue("$mode text on $name", contrastRatio(palette.text, surface) >= 4.5)
                assertTrue("$mode textMuted on $name", contrastRatio(palette.textMuted, surface) >= 4.5)
                assertTrue("$mode control border on $name", contrastRatio(border, surface) >= 3.0)
            }
            for ((name, surface) in listOf("bg" to palette.bg, "surface" to palette.surface)) {
                assertTrue("$mode focus on $name", contrastRatio(palette.focus, surface) >= 3.0)
            }
            assertTrue("$mode onAccent on accent", contrastRatio(palette.onAccent, palette.accent) >= 4.5)
        }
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
        assertEquals("light", resolveMode(ThemeClassic, "light", false))
        assertEquals("light", resolveMode(ThemeClassic, "light", true))
        assertEquals("light", resolveMode(ThemeClassic, "system", false))
        assertEquals("dark", resolveMode(ThemeClassic, "system", true))
        assertEquals("dark", resolveMode(ThemeClassic, "dark", false))
        assertEquals("dark", resolveMode(ThemeGlass, "system", true))
        assertEquals("light", resolveMode(ThemeGlass, "system", false))
        assertEquals("light", resolveMode(ThemeGlass, "light", true))
        assertEquals("dark", resolveMode(ThemeGlass, "dark", false))
        assertEquals("dark", resolveMode(ThemeClay, "system", true))
        assertEquals("light", resolveMode(ThemeClay, "system", false))
        assertEquals("light", resolveMode(ThemeClay, "light", true))
        assertEquals("dark", resolveMode(ThemeClay, "dark", false))
        assertEquals("light", resolveMode("unknown", "light", false))
        assertEquals("dark", resolveMode(ThemeGlass, "unknown", true))
        assertEquals("light", resolveMode(ThemeGlass, "unknown", false))
        assertEquals("dark", resolveMode(ThemeMaterial, "system", true))
        assertEquals("light", resolveMode(ThemeMaterial, "system", false))
        assertEquals("light", resolveMode(ThemeMaterial, "light", true))
        assertEquals("dark", resolveMode(ThemeMaterial, "dark", false))
    }

    @Test
    fun resolvesPalettesAndFallsBackToClassic() {
        assertEquals(Color(0xff09090b), ClassicColors.bg)
        assertEquals(Color(0xff1ed760), ClassicColors.accent)
        assertEquals(ClassicLight, resolveThemeColors(ThemeClassic, "light", false))
        assertEquals(ClassicColors, resolveThemeColors(ThemeClassic, "dark", false))
        assertEquals(ClassicLight, resolveThemeColors("unknown", "light", false))
        assertEquals(ClassicLight, resolveThemeColors("", "light", false))
        assertEquals(ClassicColors, resolveThemeColors("unknown", "system", true))
        assertEquals(LilacGlassDark, resolveThemeColors(ThemeGlass, "dark", false))
        assertEquals(LilacGlassLight, resolveThemeColors(ThemeGlass, "light", true))
        assertEquals(LilacGlassDark, resolveThemeColors("lilac-glass", "system", true))
        assertEquals(LilacGlassLight, resolveThemeColors("lilac-glass", "system", false))
        assertEquals(LilacClayDark, resolveThemeColors(ThemeClay, "dark", false))
        assertEquals(LilacClayLight, resolveThemeColors(ThemeClay, "light", true))
        assertEquals(LilacClayDark, resolveThemeColors("lilac-clay", "system", true))
        assertEquals(LilacClayLight, resolveThemeColors("lilac-clay", "system", false))
    }

    @Test
    fun resolvedThemeExposesLiquidSurfaceCapability() {
        val classic = resolveTheme(ThemeClassic, "dark", true, dynamic = false, sdkInt = 31) { null }
        val glass = resolveTheme(ThemeGlass, "light", false, dynamic = false, sdkInt = 31) { null }
        val clayDark = resolveTheme(ThemeClay, "dark", false, dynamic = false, sdkInt = 31) { null }
        val clayLight = resolveTheme(ThemeClay, "light", true, dynamic = false, sdkInt = 31) { null }
        val material = resolveTheme(ThemeMaterial, "dark", true, dynamic = false, sdkInt = 31) { null }

        assertTrue(classic.liquid)
        assertEquals(OpenfyThemeStyle.Plain, classic.style)
        assertTrue(glass.liquid)
        assertEquals(OpenfyThemeStyle.Glass, glass.style)
        assertFalse(clayDark.liquid)
        assertFalse(clayDark.material)
        assertEquals(OpenfyThemeStyle.Clay, clayDark.style)
        assertEquals(LilacClayClayDark, clayDark.clay)
        assertFalse(isGlass(clayDark.style))
        assertFalse(clayLight.liquid)
        assertFalse(clayLight.material)
        assertEquals(OpenfyThemeStyle.Clay, clayLight.style)
        assertEquals(LilacClayClayLight, clayLight.clay)
        assertFalse(isGlass(clayLight.style))
        assertFalse(material.liquid)
        assertEquals(OpenfyThemeStyle.Material, material.style)
    }

    @Test
    fun dynamicColourFallsBackAndOnlyMaterialUsesTheProvider() {
        for (sdk in 29..30) {
            for (dark in listOf(false, true)) {
                val resolved = resolveTheme(ThemeMaterial, "system", dark, dynamic = true, sdkInt = sdk) {
                    error("No system scheme before API 31")
                }
                assertEquals(dark, resolved.dark)
                assertTrue(resolved.material)
            }
        }
        for (id in listOf(ThemeClassic, ThemeGlass, ThemeClay, ThemeMinimal)) {
            val resolved = resolveTheme(id, "light", false, dynamic = true, sdkInt = 31) { error("Material only") }
            assertFalse(resolved.material)
            assertEquals(
                when (id) {
                    ThemeClassic -> ClassicLight
                    ThemeClay -> LilacClayLight
                    ThemeMinimal -> LilacMinimalLight
                    else -> LilacGlassLight
                },
                resolved.colors
            )
        }
        val systemLight = LilacMaterialLight.copy(primary = Color(0xff185a3d))
        val resolved = resolveTheme(ThemeMaterial, "light", true, dynamic = true, sdkInt = 31) { dark ->
            if (dark) LilacMaterialDark else systemLight
        }
        assertTrue(resolved.material)
        assertSame(systemLight, resolved.scheme)
        assertEquals(systemLight.primary, resolved.colors.accent)
        assertEquals(systemLight.surface, resolved.colors.bg)
        assertFalse(isGlass(resolved.style))
    }

    @Test
    fun onlyGlassStyleUsesGlass() {
        assertTrue(isGlass(OpenfyThemeStyle.Glass))
        assertFalse(isGlass(OpenfyThemeStyle.Plain))
        assertFalse(isGlass(OpenfyThemeStyle.Clay))
        assertFalse(isGlass(OpenfyThemeStyle.Minimal))
        assertFalse(isGlass(OpenfyThemeStyle.Material))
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
        val glassLight = resolveTheme(ThemeGlass, "light", false, dynamic = false, sdkInt = 31) { null }
        val glassDark = resolveTheme(ThemeGlass, "dark", true, dynamic = false, sdkInt = 31) { null }
        val classicDark = resolveTheme(ThemeClassic, "dark", true, dynamic = false, sdkInt = 31) { null }
        val classicLight = resolveTheme(ThemeClassic, "light", false, dynamic = false, sdkInt = 31) { null }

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
        assertEquals(ClassicDockBackground, dockFillColor(ClassicColors, OpenfyThemeStyle.Plain, dark = true, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(ClassicDockBackground, dockFillColor(ClassicColors, OpenfyThemeStyle.Plain, dark = true, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))
        assertEquals(ClassicLightDockBackground, dockFillColor(ClassicLight, OpenfyThemeStyle.Plain, dark = false, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(ClassicLightDockBackground, dockFillColor(ClassicLight, OpenfyThemeStyle.Plain, dark = false, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))
        assertEquals(ClassicLight.line, glassBorderColor(OpenfyThemeStyle.Plain, classicLight.tokens, ClassicLight.line))
        assertEquals(tinted, dockFillColor(LilacGlassLight, OpenfyThemeStyle.Glass, dark = false, isTintedPage = true, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(LilacGlassLight.glass, dockFillColor(LilacGlassLight, OpenfyThemeStyle.Glass, dark = false, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(LilacGlassLight.glassSolid, dockFillColor(LilacGlassLight, OpenfyThemeStyle.Glass, dark = false, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))
        assertEquals(LilacGlassDark.glass, dockFillColor(LilacGlassDark, OpenfyThemeStyle.Glass, dark = true, isTintedPage = false, tintedGlassBg = tinted, blurCapable = true))
        assertEquals(LilacGlassDark.glassSolid, dockFillColor(LilacGlassDark, OpenfyThemeStyle.Glass, dark = true, isTintedPage = false, tintedGlassBg = tinted, blurCapable = false))

        assertEquals(Color(0x38443264), glassBorderColor(OpenfyThemeStyle.Glass, glassLight.tokens, LilacGlassLight.line))
        assertEquals(Color(0x1fffffff), glassBorderColor(OpenfyThemeStyle.Glass, glassDark.tokens, LilacGlassDark.line))
        assertEquals(ClassicColors.line, glassBorderColor(OpenfyThemeStyle.Plain, classicDark.tokens, ClassicColors.line))
        assertEquals(Color(0x2e271941), glassShadowColor(OpenfyThemeStyle.Glass, glassLight.tokens))
        assertEquals(Color(0x9905030a), glassShadowColor(OpenfyThemeStyle.Glass, glassDark.tokens))
        assertEquals(FavoriteArtworkColor, glassFavoritesBackdropTint(OpenfyThemeStyle.Plain, dark = true, classicDark.tokens, ClassicColors.accent))
        assertEquals(LilacGlassLight.accent, glassFavoritesBackdropTint(OpenfyThemeStyle.Glass, dark = false, glassLight.tokens, LilacGlassLight.accent))
        assertEquals(Color(0xff503b8f), glassFavoritesBackdropTint(OpenfyThemeStyle.Glass, dark = true, glassDark.tokens, LilacGlassDark.accent))
    }

    @Test
    fun motionUiPreferenceKeyMatchesContract() {
        assertEquals("motionUi", MotionUi.name)
    }

    @Test
    fun lilacClayTokensDockBoundariesAndIsolationMeetRequirements() {
        assertTrue(isClay(OpenfyThemeStyle.Clay))
        assertFalse(isClay(OpenfyThemeStyle.Plain))
        assertFalse(isClay(OpenfyThemeStyle.Glass))
        assertFalse(isClay(OpenfyThemeStyle.Minimal))
        assertFalse(isClay(OpenfyThemeStyle.Material))

        assertEquals(LilacClayClayDark.boundary, clayControlBorderColor(LilacClayClayDark))
        assertEquals(LilacClayClayLight.boundary, clayControlBorderColor(LilacClayClayLight))
        assertEquals(LilacClayClayDark.boundary, clayBorderColor(LilacClayClayDark))
        assertEquals(LilacClayClayLight.boundary, clayBorderColor(LilacClayClayLight))
        assertEquals(LilacClayClayDark.highlight, clayPreviewBorderColor(isLightClay = false, clayTokens = LilacClayClayDark))
        assertEquals(LilacClayClayLight.boundary.copy(alpha = 0.55f), clayPreviewBorderColor(isLightClay = true, clayTokens = LilacClayClayLight))
        assertEquals(LilacClayClayDark.well, claySelectedChipBackground(LilacClayClayDark))
        assertEquals(LilacClayClayLight.well, claySelectedChipBackground(LilacClayClayLight))
        assertEquals(LilacClayDark.accent, claySelectedChipContent(LilacClayDark))
        assertEquals(LilacClayLight.accent, claySelectedChipContent(LilacClayLight))
        assertEquals(LilacClayClayDark.well, claySwitchOffTrackColor(LilacClayClayDark))
        assertEquals(LilacClayClayLight.well, claySwitchOffTrackColor(LilacClayClayLight))

        assertEquals(LilacClayDark, lilacClayDarkTheme.colors)
        assertEquals(LilacClayClayDark, lilacClayDarkTheme.clay)
        assertEquals(OpenfyThemeStyle.Clay, lilacClayDarkTheme.style)
        assertFalse(lilacClayDarkTheme.liquid)
        assertFalse(lilacClayDarkTheme.material)
        assertTrue(lilacClayDarkTheme.dark)

        val lightPlain = clayEffectivePalette(LilacClayLight, LilacClayClayLight, dark = false, tinted = false)
        val lightTinted = clayEffectivePalette(LilacClayLight, LilacClayClayLight, dark = false, tinted = true)
        assertEquals(LilacClayClayLight.dropContact, lightPlain.dropContact)
        assertEquals(ClayTintedDropContact, lightTinted.dropContact)
        assertEquals(LilacClayClayLight.dropAmbient, lightPlain.dropAmbient)
        assertEquals(ClayTintedDropAmbient, lightTinted.dropAmbient)

        fun contrastRatio(foreground: Color, background: Color): Double {
            val blended = if (foreground.alpha < 1f) foreground.compositeOver(background) else foreground
            val a = blended.luminance().toDouble()
            val b = background.luminance().toDouble()
            return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
        }

        for ((mode, palette, clay) in listOf(
            Triple("dark", LilacClayDark, LilacClayClayDark),
            Triple("light", LilacClayLight, LilacClayClayLight)
        )) {
            val dark = mode == "dark"
            val dock = clayDockFillColor(palette, dark = dark)
            val playerSurface = clayPlayerSurfaceColor(palette)
            val border = clayBorderColor(clay)
            val offTrack = claySwitchOffTrackColor(clay)
            assertEquals(1f, dock.alpha, 0.001f)
            assertEquals(1f, playerSurface.alpha, 0.001f)

            assertTrue("$mode dock textMuted >= 4.5", contrastRatio(palette.textMuted, dock) >= 4.5)
            assertTrue("$mode dock text >= 4.5", contrastRatio(palette.text, dock) >= 4.5)
            assertTrue("$mode dock accent >= 3.0", contrastRatio(palette.accent, dock) >= 3.0)
            assertTrue("$mode selected chip label >= 4.5", contrastRatio(claySelectedChipContent(palette), claySelectedChipBackground(clay)) >= 4.5)

            for ((surfaceName, surface) in listOf(
                "surface" to palette.surface,
                "clayFill" to clay.raised,
                "playerSurface" to playerSurface,
                "switchOffTrack" to offTrack
            )) {
                assertTrue("$mode 3:1 control border on $surfaceName", contrastRatio(border, surface) >= 3.0)
            }
            assertTrue("$mode switch off thumb >= 3.0", contrastRatio(palette.textMuted, offTrack) >= 3.0)
        }
        assertTrue("dark clay muted lyrics >= 4.5", contrastRatio(LilacClayDark.textMuted, LilacClayDark.bg) >= 4.5)
    }
}
