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
import app.openfy.android.ui.ClassicColors
import app.openfy.android.ui.ClassicLight
import app.openfy.android.ui.LilacClayDark
import app.openfy.android.ui.LilacClayLight
import app.openfy.android.ui.LilacGlassDark
import app.openfy.android.ui.LilacGlassLight
import app.openfy.android.ui.LilacMaterialDark
import app.openfy.android.ui.LilacMinimalControlBorderDark
import app.openfy.android.ui.LilacMinimalControlBorderLight
import app.openfy.android.ui.LilacMinimalDark
import app.openfy.android.ui.LilacMinimalLight
import app.openfy.android.ui.MinimalAccentPressedDark
import app.openfy.android.ui.MinimalAccentPressedLight
import app.openfy.android.ui.MinimalArtworkFallbackDark
import app.openfy.android.ui.MinimalArtworkFallbackLight
import app.openfy.android.ui.MinimalControlRadius
import app.openfy.android.ui.MinimalPanelRadius
import app.openfy.android.ui.MinimalTintedControlBorder
import app.openfy.android.ui.MinimalTintedLine
import app.openfy.android.ui.MinimalTintedPressedBorder
import app.openfy.android.ui.MinimalTintedPressedFill
import app.openfy.android.ui.MotionIndicatorVariant
import app.openfy.android.ui.MotionUiConfig
import app.openfy.android.ui.OpenfyThemeStyle
import app.openfy.android.ui.TintedPageText
import app.openfy.android.ui.albumTint
import app.openfy.android.ui.dockFillColor
import app.openfy.android.ui.isLilacMinimalColors
import app.openfy.android.ui.isMinimalTheme
import app.openfy.android.ui.lilacMinimalDarkTheme
import app.openfy.android.ui.materialOpenfyColors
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
        for (other in listOf(
            OpenfyThemeStyle.Plain,
            OpenfyThemeStyle.Glass,
            OpenfyThemeStyle.Clay,
            OpenfyThemeStyle.Material
        )) {
            assertFalse(isMinimalTheme(other))
        }

        assertTrue(isLilacMinimalColors(LilacMinimalDark))
        assertTrue(isLilacMinimalColors(LilacMinimalLight))
        for (other in listOf(
            ClassicColors,
            ClassicLight,
            LilacGlassDark,
            LilacGlassLight,
            LilacClayDark,
            LilacClayLight,
            materialOpenfyColors(LilacMaterialDark, dark = true)
        )) {
            assertFalse(isLilacMinimalColors(other))
        }
    }

    @Test
    fun minimalDarkThemeAndSchemesDisableTonalElevationTint() {
        assertEquals(LilacMinimalDark, lilacMinimalDarkTheme.colors)
        assertEquals(OpenfyThemeStyle.Minimal, lilacMinimalDarkTheme.style)
        assertTrue(lilacMinimalDarkTheme.dark)
        assertFalse(lilacMinimalDarkTheme.liquid)
        assertFalse(lilacMinimalDarkTheme.material)

        val darkScheme = openfyColorScheme(LilacMinimalDark, dark = true)
        val lightScheme = openfyColorScheme(LilacMinimalLight, dark = false)
        assertEquals(Color.Transparent, darkScheme.surfaceTint)
        assertEquals(Color.Transparent, lightScheme.surfaceTint)
        assertEquals(LilacMinimalControlBorderDark, darkScheme.outline)
        assertEquals(LilacMinimalControlBorderLight, lightScheme.outline)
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
        for ((mode, palette) in listOf("dark" to LilacMinimalDark, "light" to LilacMinimalLight)) {
            val restBorder = minimalControlBorder(palette)
            val selectedBorder = minimalControlBorder(palette, selected = true)
            assertEquals(palette.text, selectedBorder)
            assertEquals(palette.line, minimalRegionLineColor(palette))
            assertEquals(palette.raised, minimalPressedBackground(palette))

            // Opaque scrim and opaque dock fill regardless of transparency/blur capability.
            val scrim = minimalScrimColor(palette)
            assertEquals(1f, scrim.alpha, 0.001f)
            assertEquals(palette.surface, dockFillColor(palette, isTintedPage = false, tintedGlassBg = Color.Red, blurCapable = true))
            assertEquals(palette.surface, dockFillColor(palette, isTintedPage = false, tintedGlassBg = Color.Red, blurCapable = false))

            for ((surfaceName, surface) in listOf("bg" to palette.bg, "surface" to palette.surface, "raised" to palette.raised)) {
                assertTrue("$mode rest control border on $surfaceName >= 3:1", contrastRatio(restBorder, surface) >= 3.0)
                assertTrue("$mode selected ink border on $surfaceName >= 4.5:1", contrastRatio(selectedBorder, surface) >= 4.5)
            }
            assertTrue(
                "$mode onAccent on accentPressed >= 4.5:1",
                contrastRatio(minimalOnAccentColor(palette), minimalAccentPressedColor(palette)) >= 4.5
            )
        }

        assertEquals(MinimalArtworkFallbackDark, minimalArtworkFallbackColor(LilacMinimalDark))
        assertEquals(MinimalArtworkFallbackLight, minimalArtworkFallbackColor(LilacMinimalLight))
        assertEquals(MinimalAccentPressedDark, minimalAccentPressedColor(LilacMinimalDark))
        assertEquals(MinimalAccentPressedLight, minimalAccentPressedColor(LilacMinimalLight))
    }

    @Test
    fun tintedPageHelpersAlwaysUseDarkAccentFamilyAndHighContrastOutlines() {
        // Even when the active theme is LilacMinimalLight, tinted album/artist pages use dark accent and fixed tinted constants.
        for (palette in listOf(LilacMinimalLight, LilacMinimalDark)) {
            assertEquals(LilacMinimalDark.accent, minimalAccentColor(palette, tinted = true))
            assertEquals(LilacMinimalDark.onAccent, minimalOnAccentColor(palette, tinted = true))
            assertEquals(MinimalAccentPressedDark, minimalAccentPressedColor(palette, tinted = true))
            assertEquals(LilacMinimalDark.focus, minimalFocusColor(palette, tinted = true))
            assertEquals(MinimalTintedLine, minimalRegionLineColor(palette, tinted = true))
            assertEquals(MinimalTintedControlBorder, minimalControlBorder(palette, tinted = true))
            assertEquals(MinimalTintedPressedBorder, minimalControlBorder(palette, tinted = true, pressed = true))
            assertEquals(MinimalTintedPressedBorder, minimalControlBorder(palette, tinted = true, selected = true))
            assertEquals(MinimalTintedPressedFill, minimalPressedBackground(palette, tinted = true))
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
