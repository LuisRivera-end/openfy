package app.openfy.android

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import app.openfy.android.ui.ColorChoice
import app.openfy.android.ui.LilacMinimalDark
import app.openfy.android.ui.LilacMinimalLight
import app.openfy.android.ui.MinimalControlRadius
import app.openfy.android.ui.MinimalPanelRadius
import app.openfy.android.ui.MinimalTintedControlBorder
import app.openfy.android.ui.MinimalTintedLine
import app.openfy.android.ui.MinimalTintedPressedBorder
import app.openfy.android.ui.MinimalTintedPressedFill
import app.openfy.android.ui.MotionIndicatorVariant
import app.openfy.android.ui.MotionUiConfig
import app.openfy.android.ui.OpenfyThemeStyle
import app.openfy.android.ui.ThemeMinimal
import app.openfy.android.ui.TintedPageText
import app.openfy.android.ui.albumTint
import app.openfy.android.ui.dockFillColor
import app.openfy.android.ui.isMinimal
import app.openfy.android.ui.isMinimalTheme
import app.openfy.android.ui.lilacMinimalDarkTheme
import app.openfy.android.ui.minimalAccentColor
import app.openfy.android.ui.minimalAccentPressedColor
import app.openfy.android.ui.minimalArtworkFallbackColor
import app.openfy.android.ui.minimalControlBorder
import app.openfy.android.ui.minimalFocusColor
import app.openfy.android.ui.minimalLocaleTag
import app.openfy.android.ui.minimalOnAccentColor
import app.openfy.android.ui.minimalPressIndication
import app.openfy.android.ui.minimalPressedBackground
import app.openfy.android.ui.minimalRegionLineColor
import app.openfy.android.ui.minimalScrimColor
import app.openfy.android.ui.minimalSingleColumn
import app.openfy.android.ui.minimalWrapping
import app.openfy.android.ui.openfyColorScheme
import app.openfy.android.ui.openfyTypography
import app.openfy.android.ui.resolveDraggedTabIndex
import app.openfy.android.ui.resolveTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LilacMinimalTest {

    private fun contrastRatio(foreground: Color, background: Color): Double {
        val blended = if (foreground.alpha < 1f) foreground.compositeOver(background) else foreground
        val a = blended.luminance().toDouble()
        val b = background.luminance().toDouble()
        return (maxOf(a, b) + 0.05) / (minOf(a, b) + 0.05)
    }

    @Test
    fun minimalPredicatesStayStrictlyIsolated() {
        assertTrue(isMinimalTheme(OpenfyThemeStyle.Minimal))
        assertTrue(isMinimal(OpenfyThemeStyle.Minimal))
        for (other in listOf(
            OpenfyThemeStyle.Plain,
            OpenfyThemeStyle.Glass,
            OpenfyThemeStyle.Clay,
            OpenfyThemeStyle.Material
        )) {
            assertFalse(isMinimalTheme(other))
            assertFalse(isMinimal(other))
        }
    }

    @Test
    fun minimalDarkThemeAndSchemesDisableTonalElevationTint() {
        assertEquals(LilacMinimalDark, lilacMinimalDarkTheme.colors)
        assertEquals(OpenfyThemeStyle.Minimal, lilacMinimalDarkTheme.style)
        assertTrue(lilacMinimalDarkTheme.dark)
        assertFalse(lilacMinimalDarkTheme.liquid)
        assertFalse(lilacMinimalDarkTheme.material)

        val darkResolved = resolveTheme(ThemeMinimal, "dark", false, dynamic = false, sdkInt = 31) { null }
        val lightResolved = resolveTheme(ThemeMinimal, "light", true, dynamic = false, sdkInt = 31) { null }
        val darkScheme = openfyColorScheme(darkResolved.colors, dark = true, style = OpenfyThemeStyle.Minimal, tokens = darkResolved.tokens)
        val lightScheme = openfyColorScheme(lightResolved.colors, dark = false, style = OpenfyThemeStyle.Minimal, tokens = lightResolved.tokens)
        assertEquals(Color.Transparent, darkScheme.surfaceTint)
        assertEquals(Color.Transparent, lightScheme.surfaceTint)
        assertEquals(Color(0xff6e697a), darkScheme.outline)
        assertEquals(Color(0xff8c8698), lightScheme.outline)
        assertEquals(LilacMinimalDark.line, darkScheme.outlineVariant)
        assertEquals(LilacMinimalLight.line, lightScheme.outlineVariant)
    }

    @Test
    fun minimalRadiiAndTwoWeightTypographyMatchSpec() {
        assertEquals(4.dp, MinimalControlRadius)
        assertEquals(8.dp, MinimalPanelRadius)

        val minimalType = openfyTypography(minimal = true)
        val allowedWeights = setOf(FontWeight.Normal, FontWeight.SemiBold)
        val styles = listOf(
            minimalType.headlineMedium,
            minimalType.titleLarge,
            minimalType.titleMedium,
            minimalType.titleSmall,
            minimalType.bodyLarge,
            minimalType.bodyMedium,
            minimalType.bodySmall,
            minimalType.labelLarge,
            minimalType.labelMedium,
            minimalType.labelSmall
        )
        for (style in styles) {
            assertTrue("Unexpected weight ${style.fontWeight}", style.fontWeight in allowedWeights)
        }

        // Non-minimal typography keeps existing bold headline weight unchanged.
        assertEquals(FontWeight.Bold, openfyTypography(minimal = false).headlineMedium.fontWeight)
    }

    @Test
    fun controlBordersSelectionAndScrimMeetMinimalContrastContract() {
        val darkResolved = resolveTheme(ThemeMinimal, "dark", false, dynamic = false, sdkInt = 31) { null }
        val lightResolved = resolveTheme(ThemeMinimal, "light", true, dynamic = false, sdkInt = 31) { null }
        for ((mode, resolved) in listOf("dark" to darkResolved, "light" to lightResolved)) {
            val palette = resolved.colors
            val tokens = resolved.tokens
            val restBorder = minimalControlBorder(palette, tokens)
            val selectedBorder = minimalControlBorder(palette, tokens, selected = true)
            assertEquals(palette.text, selectedBorder)
            assertEquals(palette.line, minimalRegionLineColor(palette))
            assertEquals(palette.raised, minimalPressedBackground(palette))

            // Opaque scrim and opaque dock fill regardless of transparency/blur capability.
            val scrim = minimalScrimColor(palette)
            assertEquals(1f, scrim.alpha, 0.001f)
            assertEquals(palette.surface, dockFillColor(palette, OpenfyThemeStyle.Minimal, resolved.dark, isTintedPage = false, tintedGlassBg = Color.Red, blurCapable = true))
            assertEquals(palette.surface, dockFillColor(palette, OpenfyThemeStyle.Minimal, resolved.dark, isTintedPage = false, tintedGlassBg = Color.Red, blurCapable = false))

            for ((surfaceName, surface) in listOf("bg" to palette.bg, "surface" to palette.surface, "raised" to palette.raised)) {
                assertTrue("$mode rest control border on $surfaceName >= 3:1", contrastRatio(restBorder, surface) >= 3.0)
                assertTrue("$mode selected ink border on $surfaceName >= 4.5:1", contrastRatio(selectedBorder, surface) >= 4.5)
            }
            assertTrue(
                "$mode onAccent on accentPressed >= 4.5:1",
                contrastRatio(minimalOnAccentColor(palette), minimalAccentPressedColor(tokens)) >= 4.5
            )
        }

        assertEquals(Color(0xff24222c), minimalArtworkFallbackColor(darkResolved.tokens))
        assertEquals(Color(0xffece9f2), minimalArtworkFallbackColor(lightResolved.tokens))
        assertEquals(Color(0xffbbaaea), minimalAccentPressedColor(darkResolved.tokens))
        assertEquals(Color(0xff43317c), minimalAccentPressedColor(lightResolved.tokens))
    }

    @Test
    fun tintedPageHelpersAlwaysUseDarkAccentFamilyAndHighContrastOutlines() {
        // Even when the active theme is Minimal Light (in any colour), tinted album/artist pages use that colour's dark accent family.
        for (choice in listOf(ColorChoice.Preset("lilac"), ColorChoice.Preset("blue"))) {
            val colorsMap = mapOf(ThemeMinimal to choice)
            val light = resolveTheme(ThemeMinimal, "light", false, dynamic = false, sdkInt = 31, themeColors = colorsMap) { null }
            val dark = resolveTheme(ThemeMinimal, "dark", true, dynamic = false, sdkInt = 31, themeColors = colorsMap) { null }
            for (resolved in listOf(light, dark)) {
                assertEquals(dark.colors.accent, minimalAccentColor(resolved.colors, resolved.darkColors, tinted = true))
                assertEquals(dark.colors.onAccent, minimalOnAccentColor(resolved.colors, resolved.darkColors, tinted = true))
                assertEquals(dark.tokens.accentPressed, minimalAccentPressedColor(resolved.tokens, resolved.darkTokens, tinted = true))
                assertEquals(dark.colors.focus, minimalFocusColor(resolved.colors, resolved.darkColors, tinted = true))
                assertEquals(MinimalTintedLine, minimalRegionLineColor(resolved.colors, tinted = true))
                assertEquals(MinimalTintedControlBorder, minimalControlBorder(resolved.colors, resolved.tokens, tinted = true))
                assertEquals(MinimalTintedPressedBorder, minimalControlBorder(resolved.colors, resolved.tokens, tinted = true, pressed = true))
                assertEquals(MinimalTintedPressedBorder, minimalControlBorder(resolved.colors, resolved.tokens, tinted = true, selected = true))
                assertEquals(MinimalTintedPressedFill, minimalPressedBackground(resolved.colors, tinted = true))
            }
        }

        val sampleTints = listOf(
            albumTint("#C91A2B"),
            albumTint("#1A5EC9"),
            albumTint("#E6A817"),
            albumTint("#1E8C4F"),
            albumTint("#FFFFFF"),
            albumTint("#FFFF00"),
            albumTint("#00FFFF"),
            albumTint("#FF00FF"),
            albumTint("#FF8000"),
            albumTint(null)
        )
        for (tint in sampleTints) {
            val bg = tint.backgroundColor
            val surface = tint.surfaceColor // Tinted chrome surface: 92 % tint + 8 % white.
            val pressedSurface = MinimalTintedPressedFill.compositeOver(surface)
            assertTrue("Tinted text on bg >= 4.5:1", contrastRatio(TintedPageText, bg) >= 4.5)
            assertTrue("Tinted text on surface >= 4.5:1", contrastRatio(TintedPageText, surface) >= 4.5)
            assertTrue("Tinted control outline #FFFFFF73 on bg >= 3:1", contrastRatio(MinimalTintedControlBorder, bg) >= 3.0)
            assertTrue(
                "Tinted control outline #FFFFFF73 on tinted chrome surface (${tint.surface}) >= 3:1",
                contrastRatio(MinimalTintedControlBorder, surface) >= 3.0
            )
            assertTrue("Tinted pressed outline #F4F4F5 on pressed surface >= 3:1", contrastRatio(MinimalTintedPressedBorder, pressedSurface) >= 3.0)
            assertTrue("Tinted dark accent on surface >= 3:1", contrastRatio(LilacMinimalDark.accent, surface) >= 3.0)
            assertTrue("Tinted dark focus on surface >= 3:1", contrastRatio(LilacMinimalDark.focus, surface) >= 3.0)
        }
    }

    @Test
    fun minimalGridRuleAndHyphenationRespect360DpLargeFont() {
        // 360 dp viewport with 20 dp gutters -> 320 dp available width: (320 - 12)/2 = 154 dp < 160 dp -> single column.
        assertTrue(minimalSingleColumn(availableWidth = 320.dp, fontScale = 1.0f))
        assertTrue(minimalSingleColumn(availableWidth = 360.dp, fontScale = 1.5f))
        assertTrue(minimalSingleColumn(availableWidth = 400.dp, fontScale = 1.31f))
        // Pixel 7 Pro / 390 dp phone with 20 dp gutters -> 350 dp available width: (350 - 12)/2 = 169 dp >= 160 dp -> 2x2.
        assertFalse(minimalSingleColumn(availableWidth = 350.dp, fontScale = 1.0f))
        assertFalse(minimalSingleColumn(availableWidth = 350.dp, fontScale = 1.3f))

        assertEquals("es", minimalLocaleTag("es-MX"))
        assertEquals("es", minimalLocaleTag("es"))
        assertEquals("en", minimalLocaleTag("en-US"))

        val wrappedEs = TextStyle().minimalWrapping("es-MX")
        assertEquals(Hyphens.Auto, wrappedEs.hyphens)
        assertEquals(Locale("es"), wrappedEs.localeList?.get(0))

        val wrappedEn = TextStyle().minimalWrapping("en-US")
        assertEquals(Hyphens.Auto, wrappedEn.hyphens)
        assertEquals(Locale("en"), wrappedEn.localeList?.get(0))

        // Value equality required by IndicationNodeFactory so recomposition does not recreate the press node.
        assertEquals(minimalPressIndication(), minimalPressIndication())
        assertEquals(minimalPressIndication(tinted = true, outlined = true), minimalPressIndication(tinted = true, outlined = true))
        assertFalse(minimalPressIndication(tinted = false) == minimalPressIndication(tinted = true))
    }

    @Test
    fun minimalMotionIndicatorVariantRespectsMotionUiAndReducedMotion() {
        val active = MotionUiConfig(
            userEnabled = true,
            reducedMotion = false,
            isLiquid = false,
            style = OpenfyThemeStyle.Minimal
        )
        assertTrue(active.active)
        assertTrue(active.hapticsActive)
        assertFalse(active.liquidDropletActive)
        assertEquals(MotionIndicatorVariant.Minimal, active.indicatorVariant)

        val userOff = active.copy(userEnabled = false)
        assertFalse(userOff.active)
        assertFalse(userOff.hapticsActive)
        assertEquals(MotionIndicatorVariant.None, userOff.indicatorVariant)

        val reduced = active.copy(reducedMotion = true)
        assertFalse(reduced.active)
        assertFalse(reduced.hapticsActive)
        assertEquals(MotionIndicatorVariant.None, reduced.indicatorVariant)

        // Mid-bar drag in LTR and RTL resolves continuously between tab centers.
        assertEquals(1.5f, resolveDraggedTabIndex(200f, 400f, 0f, 4, LayoutDirection.Ltr), 0.001f)
        assertEquals(1.5f, resolveDraggedTabIndex(200f, 400f, 0f, 4, LayoutDirection.Rtl), 0.001f)
        assertEquals(1.0f, resolveDraggedTabIndex(150f, 400f, 0f, 4, LayoutDirection.Ltr), 0.001f)
        assertEquals(2.0f, resolveDraggedTabIndex(150f, 400f, 0f, 4, LayoutDirection.Rtl), 0.001f)
    }
}
