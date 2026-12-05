package app.openfy.android

import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontListFontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.font.ResourceFont
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.ui.ClayTintedDropAmbient
import app.openfy.android.ui.ClayTintedDropContact
import app.openfy.android.ui.ColorChoice
import app.openfy.android.ui.InterFontFamily
import app.openfy.android.ui.LilacClayClayDark
import app.openfy.android.ui.LilacClayClayLight
import app.openfy.android.ui.LilacClayDark
import app.openfy.android.ui.LilacClayLight
import app.openfy.android.ui.ModeLight
import app.openfy.android.ui.MotionIndicatorVariant
import app.openfy.android.ui.MotionUiConfig
import app.openfy.android.ui.OpenfyThemeStyle
import app.openfy.android.ui.Palette
import app.openfy.android.ui.RubikFontFamily
import app.openfy.android.ui.ThemeClay
import app.openfy.android.ui.clayArtShape
import app.openfy.android.ui.clayArtworkFallbackColor
import app.openfy.android.ui.clayCardShape
import app.openfy.android.ui.clayControlShape
import app.openfy.android.ui.clayDialogShape
import app.openfy.android.ui.clayDockFillColor
import app.openfy.android.ui.clayDockMetrics
import app.openfy.android.ui.clayEffectivePalette
import app.openfy.android.ui.clayInputShape
import app.openfy.android.ui.clayPebbleShape
import app.openfy.android.ui.clayPlayerSurfaceColor
import app.openfy.android.ui.claySearchFieldMetrics
import app.openfy.android.ui.claySheetShape
import app.openfy.android.ui.clayShellShape
import app.openfy.android.ui.clayTint
import app.openfy.android.ui.clayTintedPalette
import app.openfy.android.ui.clayTintedTheme
import app.openfy.android.ui.clayUnresolvedTintedPalette
import app.openfy.android.ui.colorSeed
import app.openfy.android.ui.openfyTypography
import app.openfy.android.ui.resolveDisplayFontFamily
import app.openfy.android.ui.resolveDraggedTabIndex
import app.openfy.android.ui.resolveTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class LilacClayTest {
    private fun contrastRatio(foreground: Color, background: Color): Double {
        val a = foreground.luminance().toDouble()
        val b = background.luminance().toDouble()
        return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
    }

    @Test
    fun effectivePaletteForcesDarkClayAndBlackScrimOverTintedZones() {
        val lightPlain = clayEffectivePalette(LilacClayLight, LilacClayClayLight, dark = false, tinted = false)
        assertEquals(LilacClayLight, lightPlain.colors)
        assertEquals(LilacClayClayLight, lightPlain.clay)
        assertFalse(lightPlain.dark)
        assertEquals(LilacClayClayLight.dropContact, lightPlain.dropContact)
        assertEquals(LilacClayClayLight.dropAmbient, lightPlain.dropAmbient)

        val lightTinted = clayEffectivePalette(LilacClayLight, LilacClayClayLight, dark = false, tinted = true)
        assertEquals(LilacClayDark, lightTinted.colors)
        assertEquals(LilacClayClayDark, lightTinted.clay)
        assertTrue(lightTinted.dark)
        assertEquals(ClayTintedDropContact, lightTinted.dropContact)
        assertEquals(ClayTintedDropAmbient, lightTinted.dropAmbient)

        val darkTinted = clayEffectivePalette(LilacClayDark, LilacClayClayDark, dark = true, tinted = true)
        assertEquals(LilacClayDark, darkTinted.colors)
        assertEquals(LilacClayClayDark, darkTinted.clay)
        assertTrue(darkTinted.dark)
        assertEquals(ClayTintedDropContact, darkTinted.dropContact)
        assertEquals(ClayTintedDropAmbient, darkTinted.dropAmbient)

        // Chrome helpers switch to dark clay when tinted in light mode.
        assertEquals(LilacClayDark.raised, clayDockFillColor(LilacClayLight, dark = false, tinted = true))
        assertEquals(LilacClayDark.raised, clayPlayerSurfaceColor(LilacClayLight, tinted = true))
        assertEquals(LilacClayLight.surface, clayDockFillColor(LilacClayLight, dark = false, tinted = false))
        assertEquals(LilacClayLight.raised, clayPlayerSurfaceColor(LilacClayLight, tinted = false))
    }

    @Test
    fun radiusLadderDistinctAcrossTiersForBothModes() {
        for (tokens in listOf(LilacClayClayLight, LilacClayClayDark)) {
            assertTrue(tokens.radiusShell > tokens.radiusCard)
            assertTrue(tokens.radiusCard > tokens.radiusArt)
            assertTrue(tokens.radiusControl > tokens.radiusShell)
            assertNotEquals(clayShellShape(tokens), clayCardShape(tokens))
            assertNotEquals(clayCardShape(tokens), clayArtShape(tokens))
            assertEquals(clayArtShape(tokens), clayInputShape(tokens))
            assertNotEquals(clayArtShape(tokens), clayControlShape(tokens))
            assertEquals(clayCardShape(tokens), clayDialogShape(tokens))
            assertNotEquals(clayCardShape(tokens), claySheetShape(tokens))
            assertSame(CircleShape, clayPebbleShape())
        }
    }

    @Test
    fun displayTypographyUsesRubikOnlyForClayWithDefaultFont() {
        val rubikSentinel = FontFamily.Serif
        val userFont = FontFamily.Monospace

        // Default preset ("openfy") under Clay uses Rubik for headings.
        assertSame(
            rubikSentinel,
            resolveDisplayFontFamily(OpenfyThemeStyle.Clay, InterFontFamily, isDefaultFont = true, clayDisplayFont = rubikSentinel)
        )
        // Explicit non-default choice (including an explicit "inter" choice with InterFontFamily) stays Inter.
        assertSame(
            InterFontFamily,
            resolveDisplayFontFamily(OpenfyThemeStyle.Clay, InterFontFamily, isDefaultFont = false, clayDisplayFont = rubikSentinel)
        )
        // Explicit custom/system font stays on the user's font.
        assertSame(
            userFont,
            resolveDisplayFontFamily(OpenfyThemeStyle.Clay, userFont, isDefaultFont = false, clayDisplayFont = rubikSentinel)
        )
        // Non-Clay themes never switch to Rubik.
        for (otherStyle in listOf(OpenfyThemeStyle.Plain, OpenfyThemeStyle.Glass, OpenfyThemeStyle.Material)) {
            assertSame(
                InterFontFamily,
                resolveDisplayFontFamily(otherStyle, InterFontFamily, isDefaultFont = true, clayDisplayFont = rubikSentinel)
            )
        }

        val clayTypo = openfyTypography(fontFamily = InterFontFamily, displayFontFamily = rubikSentinel)
        assertSame(rubikSentinel, clayTypo.displayLarge.fontFamily)
        assertSame(rubikSentinel, clayTypo.displayMedium.fontFamily)
        assertSame(rubikSentinel, clayTypo.displaySmall.fontFamily)
        assertSame(rubikSentinel, clayTypo.headlineLarge.fontFamily)
        assertSame(rubikSentinel, clayTypo.headlineMedium.fontFamily)
        assertSame(rubikSentinel, clayTypo.headlineSmall.fontFamily)
        assertSame(rubikSentinel, clayTypo.titleLarge.fontFamily)
        assertSame(rubikSentinel, clayTypo.titleMedium.fontFamily)
        assertSame(rubikSentinel, clayTypo.titleSmall.fontFamily)
        assertSame(InterFontFamily, clayTypo.bodyLarge.fontFamily)
        assertSame(InterFontFamily, clayTypo.bodyMedium.fontFamily)
        assertSame(InterFontFamily, clayTypo.bodySmall.fontFamily)
        assertSame(InterFontFamily, clayTypo.labelLarge.fontFamily)
        assertSame(InterFontFamily, clayTypo.labelMedium.fontFamily)
        assertSame(InterFontFamily, clayTypo.labelSmall.fontFamily)
    }

    @Test
    fun openfyTypographyWithInterIsUnchanged() {
        val typo = openfyTypography(InterFontFamily)
        val styles = listOf(
            typo.displayLarge, typo.displayMedium, typo.displaySmall,
            typo.headlineLarge, typo.headlineMedium, typo.headlineSmall,
            typo.titleLarge, typo.titleMedium, typo.titleSmall,
            typo.bodyLarge, typo.bodyMedium, typo.bodySmall,
            typo.labelLarge, typo.labelMedium, typo.labelSmall
        )
        for (style in styles) {
            assertSame(InterFontFamily, style.fontFamily)
        }
        assertEquals(30.sp, typo.headlineMedium.fontSize)
        assertEquals(FontWeight.Bold, typo.headlineMedium.fontWeight)
        assertEquals((-0.5).sp, typo.headlineMedium.letterSpacing)
        assertEquals(22.sp, typo.titleLarge.fontSize)
        assertEquals(FontWeight.SemiBold, typo.titleLarge.fontWeight)
        assertEquals(20.sp, typo.titleMedium.fontSize)
        assertEquals(FontWeight.SemiBold, typo.titleMedium.fontWeight)
        assertEquals(26.sp, typo.titleMedium.lineHeight)
        assertEquals(15.sp, typo.titleSmall.fontSize)
        assertEquals(FontWeight.Medium, typo.titleSmall.fontWeight)
        assertEquals(14.sp, typo.bodyMedium.fontSize)
        assertEquals(12.sp, typo.bodySmall.fontSize)
        assertEquals(11.sp, typo.labelSmall.fontSize)
    }

    @Test
    fun rubikFontFamilyMapsWeightsToRealVariationAxes() {
        val listFamily = RubikFontFamily as FontListFontFamily
        val byWeight = listFamily.fonts.filterIsInstance<ResourceFont>().associateBy { it.weight }
        val expected = mapOf(
            FontWeight.Normal to 400f,
            FontWeight.Medium to 500f,
            FontWeight.SemiBold to 600f,
            FontWeight.Bold to 700f,
            FontWeight.ExtraBold to 800f
        )
        for ((weight, axisValue) in expected) {
            val font = byWeight[weight]
            assertNotNull("RubikFontFamily must declare $weight", font)
            val wghtSetting = font!!.variationSettings.settings.firstOrNull { it.axisName == "wght" }
            assertNotNull("RubikFontFamily $weight must set wght axis", wghtSetting)
            assertEquals("RubikFontFamily $weight wght axis", axisValue, wghtSetting!!.toVariationValue(null), 0.01f)
        }
    }

    @Test
    fun artworkFallbackAndPebbleContrastMeetV2Contract() {
        for ((mode, palette, clay) in listOf(
            Triple("light", LilacClayLight, LilacClayClayLight),
            Triple("dark", LilacClayDark, LilacClayClayDark)
        )) {
            val dark = mode == "dark"
            val fallback = clayArtworkFallbackColor(palette, clay, dark = dark)
            assertEquals(1f, fallback.alpha, 0.001f)
            assertNotEquals("$mode artwork fallback must stand apart from card surface", palette.surface, fallback)
            assertTrue("$mode onAccent on pebbleFill >= 4.5", contrastRatio(palette.onAccent, clay.pebbleFill) >= 4.5)
            assertTrue("$mode boundary on raised >= 3.0", contrastRatio(clay.boundary, palette.raised) >= 3.0)
            assertTrue("$mode accent on well >= 4.5", contrastRatio(palette.accent, clay.well) >= 4.5)
        }
    }

    @Test
    fun clayDockAndSearchMetricsStayUnchangedAtNormalScaleAndAdaptAtLargeFont() {
        val normalDock = clayDockMetrics(1.0f)
        assertFalse(normalDock.largeFont)
        assertEquals(10.sp, normalDock.fontSize)
        assertEquals(12.sp, normalDock.lineHeight)
        assertEquals(TextUnit.Unspecified, normalDock.letterSpacing)
        assertEquals(6.dp, normalDock.horizontalPadding)
        assertEquals(5.dp, normalDock.selectedBottomPadding)
        assertEquals(20.dp, normalDock.iconSize)
        assertEquals(1, normalDock.maxLines)

        val largeDock = clayDockMetrics(1.5f)
        assertTrue(largeDock.largeFont)
        assertEquals(8.5.sp, largeDock.fontSize)
        assertEquals(10.sp, largeDock.lineHeight)
        assertEquals(0.sp, largeDock.letterSpacing)
        assertEquals(4.dp, largeDock.horizontalPadding)
        assertEquals(6.dp, largeDock.selectedBottomPadding)
        assertEquals(18.dp, largeDock.iconSize)
        assertEquals(2, largeDock.maxLines)
        assertEquals(largeDock, clayDockMetrics(1.3f))
        assertEquals(normalDock, clayDockMetrics(1.15f))

        val normalSearch = claySearchFieldMetrics(1.0f)
        assertFalse(normalSearch.largeFont)
        assertEquals(16.sp, normalSearch.fontSize)
        assertEquals(14.dp, normalSearch.startPadding)
        assertEquals(14.dp, normalSearch.emptyEndPadding)
        assertEquals(10.dp, normalSearch.iconGap)
        assertEquals(1, normalSearch.placeholderMaxLines)

        val largeSearch = claySearchFieldMetrics(1.5f)
        assertTrue(largeSearch.largeFont)
        assertEquals(14.sp, largeSearch.fontSize)
        assertEquals(18.sp, largeSearch.lineHeight)
        assertEquals(0.sp, largeSearch.letterSpacing)
        assertEquals(12.dp, largeSearch.startPadding)
        assertEquals(12.dp, largeSearch.emptyEndPadding)
        assertEquals(8.dp, largeSearch.iconGap)
        assertEquals(2, largeSearch.placeholderMaxLines)
        assertEquals(largeSearch, claySearchFieldMetrics(1.3f))
    }

    @Test
    fun claySwitchOnTrackAndThumbContrastMeetWcagFloorAcrossPalettes() {
        for ((mode, palette) in listOf("dark" to LilacClayDark, "light" to LilacClayLight)) {
            assertTrue(
                "$mode ClaySwitch ON track (accent) vs thumb (raised) >= 3.0",
                contrastRatio(palette.accent, palette.raised) >= 3.0
            )
            assertTrue(
                "$mode ClaySwitch ON track (accent) vs surface >= 3.0",
                contrastRatio(palette.accent, palette.surface) >= 3.0
            )
        }

        val tintedHexes = listOf(
            "#C91A2B", "#1A5EC9", "#E6A817", "#1E8C4F",
            "#FFFFFF", "#000000", "#F2E9D8", "#8A2BE2", null
        )
        for (hex in tintedHexes) {
            val tinted = clayTintedPalette(clayTint(hex))
            assertTrue(
                "tinted($hex) ClaySwitch ON track (accent) vs thumb (raised) >= 3.0",
                contrastRatio(tinted.colors.accent, tinted.colors.raised) >= 3.0
            )
            assertTrue(
                "tinted($hex) ClaySwitch ON track (accent) vs surface >= 3.0",
                contrastRatio(tinted.colors.accent, tinted.colors.surface) >= 3.0
            )
        }
    }

    @Test
    fun motionIndicatorVariantCoversClayAndLiquidAndRespectsOffState() {
        val glass = MotionUiConfig(userEnabled = true, reducedMotion = false, isLiquid = true, style = OpenfyThemeStyle.Glass)
        assertTrue(glass.active)
        assertTrue(glass.liquidDropletActive)
        assertEquals(MotionIndicatorVariant.Liquid, glass.indicatorVariant)

        val plain = MotionUiConfig(userEnabled = true, reducedMotion = false, isLiquid = true, style = OpenfyThemeStyle.Plain)
        assertEquals(MotionIndicatorVariant.Liquid, plain.indicatorVariant)

        val clayActive = MotionUiConfig(userEnabled = true, reducedMotion = false, isLiquid = false, style = OpenfyThemeStyle.Clay)
        assertTrue(clayActive.active)
        assertFalse(clayActive.liquidDropletActive)
        assertEquals(MotionIndicatorVariant.Clay, clayActive.indicatorVariant)

        val clayDisabled = MotionUiConfig(userEnabled = false, reducedMotion = false, isLiquid = false, style = OpenfyThemeStyle.Clay)
        assertFalse(clayDisabled.active)
        assertEquals(MotionIndicatorVariant.None, clayDisabled.indicatorVariant)

        val clayReduced = MotionUiConfig(userEnabled = true, reducedMotion = true, isLiquid = false, style = OpenfyThemeStyle.Clay)
        assertFalse(clayReduced.active)
        assertEquals(MotionIndicatorVariant.None, clayReduced.indicatorVariant)

        val material = MotionUiConfig(userEnabled = true, reducedMotion = false, isLiquid = false, style = OpenfyThemeStyle.Material)
        assertTrue(material.active)
        assertEquals(MotionIndicatorVariant.None, material.indicatorVariant)

        assertEquals(0f, resolveDraggedTabIndex(10f, 400f, 0f, 4, LayoutDirection.Ltr), 0.001f)
        assertEquals(3f, resolveDraggedTabIndex(390f, 400f, 0f, 4, LayoutDirection.Ltr), 0.001f)
        assertEquals(3f, resolveDraggedTabIndex(10f, 400f, 0f, 4, LayoutDirection.Rtl), 0.001f)
    }

    @Test
    fun unresolvedTintedPaletteFollowsActiveSeedInsteadOfHardcodedLilac() {
        val lilacFallback = clayUnresolvedTintedPalette(Palette.LILAC_SEED)
        assertEquals(LilacClayDark, lilacFallback.colors)
        assertEquals(LilacClayClayDark, lilacFallback.clay)
        assertTrue(lilacFallback.dark)
        assertEquals(ClayTintedDropContact, lilacFallback.dropContact)
        assertEquals(ClayTintedDropAmbient, lilacFallback.dropAmbient)

        for (choice in listOf(ColorChoice.Preset("blue"), ColorChoice.Custom("#0F766E"))) {
            val seed = colorSeed(choice)
            val resolvedLight = resolveTheme(
                theme = ThemeClay,
                mode = ModeLight,
                systemDark = false,
                dynamic = false,
                sdkInt = 31,
                themeColors = mapOf(ThemeClay to choice),
            ) { null }
            val bySeed = clayUnresolvedTintedPalette(seed)
            val byTheme = clayUnresolvedTintedPalette(resolvedLight.darkColors, resolvedLight.darkClay)

            assertEquals("Seed-derived unresolved palette must match theme.darkColors/darkClay", bySeed, byTheme)
            assertTrue(bySeed.dark)
            assertEquals(ClayTintedDropContact, bySeed.dropContact)
            assertEquals(ClayTintedDropAmbient, bySeed.dropAmbient)
            assertNotEquals("Unresolved bg for $seed must not stay fixed Lila", LilacClayDark.bg, bySeed.colors.bg)
            assertNotEquals("Unresolved accent for $seed must not stay fixed Lila", LilacClayDark.accent, bySeed.colors.accent)
            assertNotEquals("Unresolved well for $seed must not stay fixed Lila", LilacClayClayDark.well, bySeed.clay.well)
            assertNotEquals("Unresolved pebbleFill for $seed must not stay fixed Lila", LilacClayClayDark.pebbleFill, bySeed.clay.pebbleFill)

            val tintedTheme = clayTintedTheme(byTheme, resolvedLight.darkTokens, resolvedLight.seed)
            assertEquals(resolvedLight.darkTokens, tintedTheme.tokens)
            assertEquals(resolvedLight.seed, tintedTheme.seed)
            assertEquals(byTheme.colors, tintedTheme.colors)
            assertEquals(byTheme.clay, tintedTheme.clay)
        }
    }
}
