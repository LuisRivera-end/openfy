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
import app.openfy.android.ui.minimalControlBorderColor
import app.openfy.android.ui.MotionUi
import app.openfy.android.ui.OpenfyClayTokens
import app.openfy.android.ui.OpenfyThemeStyle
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
import app.openfy.android.ui.ClayTintedDropAmbient
import app.openfy.android.ui.ClayTintedDropContact
import app.openfy.android.ui.ThemeLilacClay
import app.openfy.android.ui.ThemeLilacMaterial
import app.openfy.android.ui.ThemeLilacMinimal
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
import app.openfy.android.ui.glassFillColor
import app.openfy.android.ui.glassShadowColor
import app.openfy.android.ui.isGlassTranslucent
import app.openfy.android.ui.isLilacClayColors
import app.openfy.android.ui.isLilacGlass
import app.openfy.android.ui.lilacClayDarkTheme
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
        for (id in listOf("classic", "lilac-glass", "lilac-clay", "lilac-material", "lilac-minimal")) assertEquals(id, normalizeTheme(id))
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
    fun lilacMinimalResolvesToFlatNonLiquidStyleAndMeetsContrast() {
        assertEquals("lilac-minimal", ThemeLilacMinimal)
        assertEquals(ThemeLilacMinimal, normalizeTheme("lilac-minimal"))
        assertEquals("dark", resolveMode(ThemeLilacMinimal, "system", true))
        assertEquals("light", resolveMode(ThemeLilacMinimal, "system", false))
        val dark = resolveTheme(ThemeLilacMinimal, "dark", false, dynamic = true, sdkInt = 31) { error("Material only") }
        val light = resolveTheme(ThemeLilacMinimal, "light", true, dynamic = true, sdkInt = 31) { error("Material only") }
        assertEquals(LilacMinimalDark, dark.colors)
        assertEquals(LilacMinimalLight, light.colors)
        for (resolved in listOf(dark, light)) {
            assertFalse(resolved.liquid)
            assertFalse(resolved.material)
            assertEquals(OpenfyThemeStyle.Minimal, resolved.style)
            assertFalse(isLilacGlass(resolved.colors))
        }
        for (id in listOf("classic", "lilac-glass")) {
            assertTrue(resolveTheme(id, "dark", true, dynamic = false, sdkInt = 31) { null }.liquid)
        }

        fun contrastRatio(foreground: Color, background: Color): Double {
            val a = foreground.luminance().toDouble()
            val b = background.luminance().toDouble()
            return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
        }
        for ((mode, palette) in listOf("dark" to LilacMinimalDark, "light" to LilacMinimalLight)) {
            val border = minimalControlBorderColor(palette)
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
        assertEquals("light", resolveMode("classic", "light", false))
        assertEquals("light", resolveMode("classic", "light", true))
        assertEquals("light", resolveMode("classic", "system", false))
        assertEquals("dark", resolveMode("classic", "system", true))
        assertEquals("dark", resolveMode("classic", "dark", false))
        assertEquals("dark", resolveMode("lilac-glass", "system", true))
        assertEquals("light", resolveMode("lilac-glass", "system", false))
        assertEquals("light", resolveMode("lilac-glass", "light", true))
        assertEquals("dark", resolveMode("lilac-glass", "dark", false))
        assertEquals("dark", resolveMode(ThemeLilacClay, "system", true))
        assertEquals("light", resolveMode(ThemeLilacClay, "system", false))
        assertEquals("light", resolveMode(ThemeLilacClay, "light", true))
        assertEquals("dark", resolveMode(ThemeLilacClay, "dark", false))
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
        assertEquals(LilacClayDark, resolveThemeColors(ThemeLilacClay, "dark", false))
        assertEquals(LilacClayLight, resolveThemeColors(ThemeLilacClay, "light", true))
        assertEquals(LilacClayDark, resolveThemeColors(ThemeLilacClay, "system", true))
        assertEquals(LilacClayLight, resolveThemeColors(ThemeLilacClay, "system", false))
    }

    @Test
    fun resolvedThemeExposesLiquidSurfaceCapability() {
        val classic = resolveTheme("classic", "dark", true, dynamic = false, sdkInt = 31) { null }
        val glass = resolveTheme("lilac-glass", "light", false, dynamic = false, sdkInt = 31) { null }
        val clayDark = resolveTheme(ThemeLilacClay, "dark", false, dynamic = false, sdkInt = 31) { null }
        val clayLight = resolveTheme(ThemeLilacClay, "light", true, dynamic = false, sdkInt = 31) { null }
        val material = resolveTheme(ThemeLilacMaterial, "dark", true, dynamic = false, sdkInt = 31) { null }

        assertTrue(classic.liquid)
        assertEquals(OpenfyThemeStyle.Plain, classic.style)
        assertTrue(glass.liquid)
        assertEquals(OpenfyThemeStyle.Glass, glass.style)
        assertFalse(clayDark.liquid)
        assertFalse(clayDark.material)
        assertEquals(OpenfyThemeStyle.Clay, clayDark.style)
        assertEquals(LilacClayClayDark, clayDark.clay)
        assertFalse(isLilacGlass(clayDark.colors))
        assertFalse(clayLight.liquid)
        assertFalse(clayLight.material)
        assertEquals(OpenfyThemeStyle.Clay, clayLight.style)
        assertEquals(LilacClayClayLight, clayLight.clay)
        assertFalse(isLilacGlass(clayLight.colors))
        assertFalse(material.liquid)
        assertEquals(OpenfyThemeStyle.Material, material.style)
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
        for (id in listOf("classic", "lilac-glass", ThemeLilacClay)) {
            val resolved = resolveTheme(id, "light", false, dynamic = true, sdkInt = 31) { error("Material only") }
            assertFalse(resolved.material)
            assertEquals(
                when (id) {
                    "classic" -> ClassicLight
                    ThemeLilacClay -> LilacClayLight
                    else -> LilacGlassLight
                },
                resolved.colors
            )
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
        assertFalse(isLilacGlass(LilacClayDark))
        assertFalse(isLilacGlass(LilacClayLight))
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

    @Test
    fun lilacClayTokensDockBoundariesAndIsolationMeetRequirements() {
        assertTrue(isLilacClayColors(LilacClayDark))
        assertTrue(isLilacClayColors(LilacClayLight))
        assertFalse(isLilacClayColors(ClassicColors))
        assertFalse(isLilacClayColors(LilacGlassDark))

        assertEquals(LilacClayClayDark.boundary, clayControlBorderColor(dark = true))
        assertEquals(LilacClayClayLight.boundary, clayControlBorderColor(dark = false))
        assertEquals(LilacClayClayDark.boundary, clayBorderColor(LilacClayDark))
        assertEquals(LilacClayClayLight.boundary, clayBorderColor(LilacClayLight))
        assertEquals(LilacClayClayDark.highlight, clayPreviewBorderColor(isLightClay = false, clayTokens = LilacClayClayDark))
        assertEquals(LilacClayClayLight.boundary.copy(alpha = 0.55f), clayPreviewBorderColor(isLightClay = true, clayTokens = LilacClayClayLight))
        assertEquals(LilacClayClayDark.well, claySelectedChipBackground(LilacClayDark))
        assertEquals(LilacClayClayLight.well, claySelectedChipBackground(LilacClayLight))
        assertEquals(LilacClayDark.accent, claySelectedChipContent(LilacClayDark))
        assertEquals(LilacClayLight.accent, claySelectedChipContent(LilacClayLight))
        assertEquals(LilacClayClayDark.well, claySwitchOffTrackColor(LilacClayDark))
        assertEquals(LilacClayClayLight.well, claySwitchOffTrackColor(LilacClayLight))

        assertEquals(LilacClayDark, lilacClayDarkTheme.colors)
        assertEquals(LilacClayClayDark, lilacClayDarkTheme.clay)
        assertEquals(OpenfyThemeStyle.Clay, lilacClayDarkTheme.style)
        assertFalse(lilacClayDarkTheme.liquid)
        assertFalse(lilacClayDarkTheme.material)
        assertTrue(lilacClayDarkTheme.dark)

        val lightPlain = clayEffectivePalette(LilacClayLight, LilacClayClayLight, tinted = false)
        val lightTinted = clayEffectivePalette(LilacClayLight, LilacClayClayLight, tinted = true)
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
            val dock = clayDockFillColor(palette)
            val playerSurface = clayPlayerSurfaceColor(palette)
            val border = clayBorderColor(palette)
            val offTrack = claySwitchOffTrackColor(palette)
            assertEquals(1f, dock.alpha, 0.001f)
            assertEquals(1f, playerSurface.alpha, 0.001f)

            assertTrue("$mode dock textMuted >= 4.5", contrastRatio(palette.textMuted, dock) >= 4.5)
            assertTrue("$mode dock text >= 4.5", contrastRatio(palette.text, dock) >= 4.5)
            assertTrue("$mode dock accent >= 3.0", contrastRatio(palette.accent, dock) >= 3.0)
            assertTrue("$mode selected chip label >= 4.5", contrastRatio(claySelectedChipContent(palette), claySelectedChipBackground(palette)) >= 4.5)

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
