package app.openfy.android

import androidx.compose.material3.ColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import app.openfy.android.ui.ClassicColors
import app.openfy.android.ui.ClassicLight
import app.openfy.android.ui.ColorChoice
import app.openfy.android.ui.CustomColorDispatchKind
import app.openfy.android.ui.CustomColorLiveSession
import app.openfy.android.ui.CustomColorLiveThrottleMs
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
import app.openfy.android.ui.Palette
import app.openfy.android.ui.ThemeClassic
import app.openfy.android.ui.ThemeClay
import app.openfy.android.ui.ThemeGlass
import app.openfy.android.ui.ThemeMaterial
import app.openfy.android.ui.ThemeMinimal
import app.openfy.android.ui.colorSeed
import app.openfy.android.ui.materialColorSchemeFromSeed
import app.openfy.android.ui.migrateThemeId
import app.openfy.android.ui.normalizeThemeColors
import app.openfy.android.ui.parseColorChoiceArg
import app.openfy.android.ui.resolveTheme
import app.openfy.android.ui.serializeThemeColors
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemeColorsTest {
    private val fixture: JsonObject by lazy {
        val stream = javaClass.classLoader!!.getResourceAsStream("theme-migration-contract.json")
            ?: error("Missing theme-migration-contract.json on test classpath")
        stream.bufferedReader().use { Json.parseToJsonElement(it.readText()).jsonObject }
    }

    private fun contrastRatio(a: Color, b: Color): Double {
        val la = a.luminance().toDouble()
        val lb = b.luminance().toDouble()
        return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
    }

    @Test
    fun matchesSharedMigrationAndThemeColorsContract() {
        val themes = fixture.getValue("themes").jsonArray
        assertTrue(themes.isNotEmpty())
        for (item in themes) {
            val obj = item.jsonObject
            val inputEl = obj["input"]
            val input = if (inputEl == null || inputEl is JsonNull) null else inputEl.jsonPrimitive.contentOrNull
            val expectedWeb = obj["web"]?.let { if (it is JsonNull) null else it.jsonPrimitive.contentOrNull }
            val expectedAndroid = obj["android"]?.let { if (it is JsonNull) null else it.jsonPrimitive.contentOrNull }
            assertEquals("migrateThemeId($input, web)", expectedWeb, migrateThemeId(input, "web"))
            assertEquals("migrateThemeId($input, android)", expectedAndroid, migrateThemeId(input, "android"))
        }

        val colorCases = fixture.getValue("colors").jsonArray
        assertTrue(colorCases.isNotEmpty())
        for (item in colorCases) {
            val obj = item.jsonObject
            val inputEl = obj["input"]
            val actual = normalizeThemeColors(inputEl)
            val expectedObj = obj.getValue("expected").jsonObject
            val expectedMap = expectedObj.mapValues { (_, v) ->
                val choiceObj = v.jsonObject
                when {
                    choiceObj.containsKey("preset") -> ColorChoice.Preset(choiceObj.getValue("preset").jsonPrimitive.content)
                    choiceObj.containsKey("custom") -> ColorChoice.Custom(choiceObj.getValue("custom").jsonPrimitive.content)
                    else -> error("Unexpected fixture choice: $choiceObj")
                }
            }
            assertEquals("normalizeThemeColors($inputEl)", expectedMap, actual)
        }

        val seedCases = fixture.getValue("seeds").jsonArray
        assertTrue(seedCases.isNotEmpty())
        for (item in seedCases) {
            val obj = item.jsonObject
            val inputEl = obj["choice"]
            val choice: ColorChoice? = when {
                inputEl == null || inputEl is JsonNull -> null
                inputEl is JsonObject -> {
                    val preset = (inputEl["preset"] as? JsonPrimitive)?.contentOrNull
                    val custom = (inputEl["custom"] as? JsonPrimitive)?.contentOrNull
                    when {
                        preset != null -> ColorChoice.Preset(preset)
                        custom != null -> ColorChoice.Custom(custom)
                        else -> null
                    }
                }
                else -> null
            }
            val expected = obj.getValue("seed").jsonPrimitive.content
            assertEquals("colorSeed($inputEl)", expected, colorSeed(choice))
        }
    }

    @Test
    fun serializeThemeColorsRoundTripsAndParsesQaArgs() {
        val map = mapOf(
            ThemeGlass to ColorChoice.Preset("blue"),
            ThemeClay to ColorChoice.Custom("#1A237E"),
            ThemeMinimal to ColorChoice.Preset("red"),
            ThemeMaterial to ColorChoice.Custom("#0F766E"),
            ThemeClassic to ColorChoice.Preset("blue"),
        )
        val json = serializeThemeColors(map)
        val parsed = normalizeThemeColors(json)
        assertEquals(4, parsed.size)
        assertEquals(ColorChoice.Preset("blue"), parsed[ThemeGlass])
        assertEquals(ColorChoice.Custom("#1A237E"), parsed[ThemeClay])
        assertEquals(ColorChoice.Preset("red"), parsed[ThemeMinimal])
        assertEquals(ColorChoice.Custom("#0F766E"), parsed[ThemeMaterial])
        assertNull(parsed[ThemeClassic])

        assertEquals(ColorChoice.Preset("blue"), parseColorChoiceArg("blue"))
        assertEquals(ColorChoice.Preset("lilac"), parseColorChoiceArg(" LILAC "))
        assertEquals(ColorChoice.Custom("#1A237E"), parseColorChoiceArg("#1a237e"))
        assertEquals(ColorChoice.Custom("#1A237E"), parseColorChoiceArg("1a237e"))
        assertNull(parseColorChoiceArg("not-a-color"))
        assertNull(parseColorChoiceArg(""))
        assertNull(parseColorChoiceArg(null))
    }

    @Test
    fun resolveThemeWithLilacSeedEqualsGeneratedLilacConstantsExactly() {
        val glassDark = resolveTheme(ThemeGlass, "dark", true, dynamic = false, sdkInt = 31) { null }
        val glassLight = resolveTheme(ThemeGlass, "light", false, dynamic = false, sdkInt = 31) { null }
        assertEquals(LilacGlassDark, glassDark.colors)
        assertEquals(LilacGlassLight, glassLight.colors)
        assertEquals(Color(0x1fffffff), glassDark.tokens.glassBorder)
        assertEquals(Color(0x38443264), glassLight.tokens.glassBorder)
        assertEquals(Color(0x9905030a), glassDark.tokens.glassShadow)
        assertEquals(Color(0x2e271941), glassLight.tokens.glassShadow)
        assertFalse(glassDark.adjusted)
        assertFalse(glassLight.adjusted)

        val clayDark = resolveTheme(ThemeClay, "dark", true, dynamic = false, sdkInt = 31) { null }
        val clayLight = resolveTheme(ThemeClay, "light", false, dynamic = false, sdkInt = 31) { null }
        assertEquals(LilacClayDark, clayDark.colors)
        assertEquals(LilacClayLight, clayLight.colors)
        assertEquals(LilacClayClayDark, clayDark.clay)
        assertEquals(LilacClayClayLight, clayLight.clay)
        assertFalse(clayDark.adjusted)
        assertFalse(clayLight.adjusted)

        val minimalDark = resolveTheme(ThemeMinimal, "dark", true, dynamic = false, sdkInt = 31) { null }
        val minimalLight = resolveTheme(ThemeMinimal, "light", false, dynamic = false, sdkInt = 31) { null }
        assertEquals(LilacMinimalDark, minimalDark.colors)
        assertEquals(LilacMinimalLight, minimalLight.colors)
        assertEquals(Color(0xff6e697a), minimalDark.tokens.glassBorder)
        assertEquals(Color(0xff8c8698), minimalLight.tokens.glassBorder)
        assertEquals(Color(0xffbbaaea), minimalDark.tokens.accentPressed)
        assertEquals(Color(0xff43317c), minimalLight.tokens.accentPressed)
        assertEquals(Color(0xff24222c), minimalDark.tokens.artworkFallback)
        assertEquals(Color(0xffece9f2), minimalLight.tokens.artworkFallback)
        assertFalse(minimalDark.adjusted)
        assertFalse(minimalLight.adjusted)
    }

    @Test
    fun coloursAreIsolatedPerStyleAndDarkCounterpartUsesSameSeed() {
        val choices = mapOf(
            ThemeGlass to ColorChoice.Preset("blue"),
            ThemeClay to ColorChoice.Custom("#1A237E"),
            ThemeMinimal to ColorChoice.Preset("red"),
            ThemeMaterial to ColorChoice.Preset("teal"),
        )
        val glassBlue = resolveTheme(ThemeGlass, "dark", true, dynamic = false, sdkInt = 31, themeColors = choices) { null }
        val clayCustomDark = resolveTheme(ThemeClay, "dark", true, dynamic = false, sdkInt = 31, themeColors = choices) { null }
        val clayCustomLight = resolveTheme(ThemeClay, "light", false, dynamic = false, sdkInt = 31, themeColors = choices) { null }
        val minimalRedLight = resolveTheme(ThemeMinimal, "light", false, dynamic = false, sdkInt = 31, themeColors = choices) { null }
        val minimalRedDark = resolveTheme(ThemeMinimal, "dark", true, dynamic = false, sdkInt = 31, themeColors = choices) { null }
        val classicDark = resolveTheme(ThemeClassic, "dark", true, dynamic = false, sdkInt = 31, themeColors = choices) { null }
        val classicLight = resolveTheme(ThemeClassic, "light", false, dynamic = false, sdkInt = 31, themeColors = choices) { null }

        assertNotEquals(LilacGlassDark.accent, glassBlue.colors.accent)
        assertNotEquals(LilacClayDark.accent, clayCustomDark.colors.accent)
        assertTrue("Very dark/saturated custom #1A237E should be marked adjusted", clayCustomDark.adjusted)
        assertNotEquals(LilacMinimalLight.accent, minimalRedLight.colors.accent)
        assertEquals(ClassicColors, classicDark.colors)
        assertEquals(ClassicLight, classicLight.colors)

        // Light mode dark counterpart must carry the active colour's dark family, never hardcoded Lila.
        assertEquals(clayCustomDark.colors, clayCustomLight.darkColors)
        assertEquals(clayCustomDark.clay, clayCustomLight.darkClay)
        assertEquals(clayCustomDark.colors, clayCustomLight.darkResolvedTheme().colors)
        assertEquals(minimalRedDark.colors, minimalRedLight.darkColors)
        assertEquals(minimalRedDark.tokens, minimalRedLight.darkTokens)
        assertEquals(minimalRedDark.colors, minimalRedLight.darkResolvedTheme().colors)
    }

    @Test
    fun materialSchemeTonalSpotReproducesGeneratedLilacMaterialSchemes() {
        fun roles(s: ColorScheme): List<Pair<String, Color>> = listOf(
            "primary" to s.primary,
            "onPrimary" to s.onPrimary,
            "primaryContainer" to s.primaryContainer,
            "onPrimaryContainer" to s.onPrimaryContainer,
            "inversePrimary" to s.inversePrimary,
            "secondary" to s.secondary,
            "onSecondary" to s.onSecondary,
            "secondaryContainer" to s.secondaryContainer,
            "onSecondaryContainer" to s.onSecondaryContainer,
            "tertiary" to s.tertiary,
            "onTertiary" to s.onTertiary,
            "tertiaryContainer" to s.tertiaryContainer,
            "onTertiaryContainer" to s.onTertiaryContainer,
            "background" to s.background,
            "onBackground" to s.onBackground,
            "surface" to s.surface,
            "onSurface" to s.onSurface,
            "surfaceVariant" to s.surfaceVariant,
            "onSurfaceVariant" to s.onSurfaceVariant,
            "surfaceTint" to s.surfaceTint,
            "inverseSurface" to s.inverseSurface,
            "inverseOnSurface" to s.inverseOnSurface,
            "error" to s.error,
            "onError" to s.onError,
            "errorContainer" to s.errorContainer,
            "onErrorContainer" to s.onErrorContainer,
            "outline" to s.outline,
            "outlineVariant" to s.outlineVariant,
            "scrim" to s.scrim,
            "surfaceBright" to s.surfaceBright,
            "surfaceDim" to s.surfaceDim,
            "surfaceContainer" to s.surfaceContainer,
            "surfaceContainerHigh" to s.surfaceContainerHigh,
            "surfaceContainerHighest" to s.surfaceContainerHighest,
            "surfaceContainerLow" to s.surfaceContainerLow,
            "surfaceContainerLowest" to s.surfaceContainerLowest,
        )

        for ((label, dark, expected) in listOf(
            Triple("dark", true, LilacMaterialDark),
            Triple("light", false, LilacMaterialLight),
        )) {
            val actual = materialColorSchemeFromSeed(Palette.LILAC_SEED, dark)
            val expRoles = roles(expected)
            val actRoles = roles(actual)
            assertEquals(expRoles.size, actRoles.size)
            for (i in expRoles.indices) {
                val (name, expColor) = expRoles[i]
                val actColor = actRoles[i].second
                val expArgb = expColor.toArgb()
                val actArgb = actColor.toArgb()
                assertEquals(
                    "Material $label role $name: expected=#${Integer.toHexString(expArgb)} actual=#${Integer.toHexString(actArgb)}",
                    expColor,
                    actColor
                )
            }
        }
    }

    @Test
    fun materialRuntimeSeedProducesAccessibleDistinctSchemeAndRespectsDynamicOverride() {
        val blueChoice = mapOf(ThemeMaterial to ColorChoice.Preset("blue"))
        val darkBlue = resolveTheme(ThemeMaterial, "dark", true, dynamic = false, sdkInt = 31, themeColors = blueChoice) { null }
        val lightBlue = resolveTheme(ThemeMaterial, "light", false, dynamic = false, sdkInt = 31, themeColors = blueChoice) { null }

        assertNotEquals(LilacMaterialDark.primary, darkBlue.scheme.primary)
        assertNotEquals(LilacMaterialLight.primary, lightBlue.scheme.primary)
        for ((mode, s) in listOf("dark" to darkBlue.scheme, "light" to lightBlue.scheme)) {
            assertTrue("$mode onPrimary on primary >= 4.5", contrastRatio(s.onPrimary, s.primary) >= 4.5)
            assertTrue("$mode onSurface on surface >= 4.5", contrastRatio(s.onSurface, s.surface) >= 4.5)
        }

        // Dynamic system colours override seed on SDK >= 31, and fall back to seed on SDK < 31.
        val systemScheme = LilacMaterialDark.copy(primary = Color(0xFF228855))
        val overridden = resolveTheme(ThemeMaterial, "dark", true, dynamic = true, sdkInt = 31, themeColors = blueChoice) { systemScheme }
        assertEquals(systemScheme.primary, overridden.scheme.primary)

        val preApi31 = resolveTheme(ThemeMaterial, "dark", true, dynamic = true, sdkInt = 30, themeColors = blueChoice) {
            error("Should not call system scheme below API 31")
        }
        assertEquals(darkBlue.scheme.primary, preApi31.scheme.primary)
    }

    @Test
    fun customColorLiveSessionLeavesChoiceUntouchedUntilUserInteracts() {
        val session = CustomColorLiveSession()
        assertFalse(session.hasInteracted)

        val dismissNoOp = session.onDismiss(nowMs = 100L)
        assertEquals(CustomColorDispatchKind.None, dismissNoOp.kind)
        assertNull(dismissNoOp.choice)
        assertFalse(session.hasInteracted)

        val dragEndNoOp = session.onDragEnd(nowMs = 120L)
        assertEquals(CustomColorDispatchKind.None, dragEndNoOp.kind)
        assertNull(dragEndNoOp.choice)
    }

    @Test
    fun customColorLiveSessionThrottlesDragPreviewsAndCommitsOnlyOnEnd() {
        val session = CustomColorLiveSession(throttleMs = CustomColorLiveThrottleMs)

        // First move emits an in-memory app preview immediately, never a DataStore commit.
        val first = session.onDragMove("#ff0000", nowMs = 1000L)
        assertTrue(session.hasInteracted)
        assertEquals(CustomColorDispatchKind.PreviewApp, first.kind)
        assertEquals(ColorChoice.Custom("#FF0000"), first.choice)
        assertEquals(0L, first.scheduleTrailingDelayMs)

        // Rapid frames inside the 150 ms throttle window stay local to the sheet preview.
        val frame2 = session.onDragMove("#ff1100", nowMs = 1016L)
        assertEquals(CustomColorDispatchKind.None, frame2.kind)
        assertNull(frame2.choice)
        assertEquals(134L, frame2.scheduleTrailingDelayMs)

        val frame3 = session.onDragMove("#ff2200", nowMs = 1060L)
        assertEquals(CustomColorDispatchKind.None, frame3.kind)
        assertEquals(90L, frame3.scheduleTrailingDelayMs)

        val frame4 = session.onDragMove("#ff3300", nowMs = 1140L)
        assertEquals(CustomColorDispatchKind.None, frame4.kind)
        assertEquals(10L, frame4.scheduleTrailingDelayMs)

        // Trailing flush delivers the latest candidate once the 150 ms window elapses (still no commit).
        val trailing = session.onTrailingTick(nowMs = 1150L)
        assertEquals(CustomColorDispatchKind.PreviewApp, trailing.kind)
        assertEquals(ColorChoice.Custom("#FF3300"), trailing.choice)

        // Next move after another >= 150 ms updates app preview again.
        val nextWindow = session.onDragMove("#ff4400", nowMs = 1305L)
        assertEquals(CustomColorDispatchKind.PreviewApp, nextWindow.kind)
        assertEquals(ColorChoice.Custom("#FF4400"), nextWindow.choice)

        // Final frame inside window is kept pending until drag end.
        val finalFrame = session.onDragMove("#ff5500", nowMs = 1320L)
        assertEquals(CustomColorDispatchKind.None, finalFrame.kind)
        assertEquals(135L, finalFrame.scheduleTrailingDelayMs)

        // Drag end writes DataStore once with the final candidate.
        val commit = session.onDragEnd(nowMs = 1330L)
        assertEquals(CustomColorDispatchKind.Commit, commit.kind)
        assertEquals(ColorChoice.Custom("#FF5500"), commit.choice)

        // Dismissing after drag end keeps the committed value without another write.
        val dismissAfterCommit = session.onDismiss(nowMs = 1400L)
        assertEquals(CustomColorDispatchKind.None, dismissAfterCommit.kind)
    }

    @Test
    fun customColorLiveSessionHandlesHexApplyRevertToCommittedAndMidDragDismiss() {
        val session = CustomColorLiveSession(throttleMs = 150L)

        // Discrete apply (IME Done / "Aplicar" / 2D tap) commits immediately and normalizes case.
        val applied = session.onImmediateApply("#1a237e", nowMs = 500L)
        assertEquals(CustomColorDispatchKind.Commit, applied.kind)
        assertEquals(ColorChoice.Custom("#1A237E"), applied.choice)

        // Re-applying the already committed seed skips redundant DataStore I/O.
        assertEquals(CustomColorDispatchKind.None, session.onImmediateApply("#1A237E", nowMs = 600L).kind)

        // Dragging away and back to the already-committed seed inside one throttle window restores
        // the app preview without triggering an unnecessary DataStore write.
        assertEquals(CustomColorDispatchKind.PreviewApp, session.onDragMove("#00ff00", nowMs = 1000L).kind)
        assertEquals(CustomColorDispatchKind.None, session.onDragMove("#1a237e", nowMs = 1020L).kind)
        val backToCommitted = session.onDragEnd(nowMs = 1030L)
        assertEquals(CustomColorDispatchKind.PreviewApp, backToCommitted.kind)
        assertEquals(ColorChoice.Custom("#1A237E"), backToCommitted.choice)

        // Dismissing mid-drag flushes the uncommitted candidate once and stays idempotent.
        assertEquals(CustomColorDispatchKind.PreviewApp, session.onDragMove("#123456", nowMs = 2000L).kind)
        val flushedOnDismiss = session.onDismiss(nowMs = 2010L)
        assertEquals(CustomColorDispatchKind.Commit, flushedOnDismiss.kind)
        assertEquals(ColorChoice.Custom("#123456"), flushedOnDismiss.choice)
        assertEquals(CustomColorDispatchKind.None, session.onDismiss(nowMs = 2020L).kind)
    }
}
