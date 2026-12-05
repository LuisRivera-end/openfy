package app.openfy.android.ui

import android.content.Context
import android.os.Build
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.LocalActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import app.openfy.android.R

internal const val ModeSystem = "system"
internal const val ModeLight = "light"
internal const val ModeDark = "dark"

internal enum class OpenfyThemeStyle { Plain, Glass, Clay, Material, Minimal }

internal val ThemePref = stringPreferencesKey("theme")
internal val ThemeModePref = stringPreferencesKey("themeMode")
internal val ThemeDynamicPref = booleanPreferencesKey("themeDynamic")
internal val ThemeColorsPref = stringPreferencesKey("themeColors")

internal fun normalizeTheme(theme: String?): String = migrateThemeId(theme, "android") ?: ThemeClassic

internal fun normalizeThemeMode(mode: String?): String = when (mode) {
    ModeSystem, ModeLight, ModeDark -> mode
    else -> ModeSystem
}

internal fun resolveMode(theme: String, mode: String, systemDark: Boolean): String {
    normalizeTheme(theme)
    return when (normalizeThemeMode(mode)) {
        ModeLight -> ModeLight
        ModeDark -> ModeDark
        else -> if (systemDark) ModeDark else ModeLight
    }
}

/**
 * Companion tokens derived from [Palette.derive] alongside [OpenfyColors] so styles never rely on
 * hardcoded Lila companion constants.
 */
@Immutable
internal data class OpenfyStyleTokens(
    val glassBorder: Color,
    val cardBorder: Color,
    val glassShadow: Color,
    val tile: Color,
    val accentSoft: Color,
    val accentHover: Color,
    val accentPressed: Color,
    val artworkFallback: Color,
    val frameEdge: Color,
    val favoritesTint: Color,
    val atmosphereGlow: Color,
)

internal fun openfyColorsFromTokens(tokens: Map<String, String>): OpenfyColors = OpenfyColors(
    bg = parsePaletteColor(tokens.getValue("bg")),
    surface = parsePaletteColor(tokens.getValue("surface")),
    raised = parsePaletteColor(tokens.getValue("raised")),
    line = parsePaletteColor(tokens.getValue("line")),
    text = parsePaletteColor(tokens.getValue("text")),
    textMuted = parsePaletteColor(tokens.getValue("textMuted")),
    accent = parsePaletteColor(tokens.getValue("accent")),
    onAccent = parsePaletteColor(tokens.getValue("onAccent")),
    focus = parsePaletteColor(tokens.getValue("focus")),
    overlay = parsePaletteColor(tokens.getValue("overlay")),
    scrim = parsePaletteColor(tokens.getValue("scrim")),
    glass = parsePaletteColor(tokens.getValue("glass")),
    glassSolid = parsePaletteColor(tokens.getValue("glassSolid")),
)

internal fun openfyClayTokensFromPalette(
    tokens: Map<String, String>,
    clay: Map<String, String>,
): OpenfyClayTokens = OpenfyClayTokens(
    radiusShell = LilacClayClayDark.radiusShell,
    radiusCard = LilacClayClayDark.radiusCard,
    radiusArt = LilacClayClayDark.radiusArt,
    radiusControl = LilacClayClayDark.radiusControl,
    well = parsePaletteColor(clay.getValue("well")),
    raised = parsePaletteColor(tokens.getValue("raised")),
    boundary = parsePaletteColor(clay.getValue("boundary")),
    dropContact = parsePaletteColor(clay.getValue("dropContact")),
    dropAmbient = parsePaletteColor(clay.getValue("dropAmbient")),
    highlight = parsePaletteColor(clay.getValue("highlight")),
    shade = parsePaletteColor(clay.getValue("shade")),
    pressed = parsePaletteColor(clay.getValue("pressed")),
    pebbleFill = parsePaletteColor(clay.getValue("pebble.fill")),
    pebbleGloss = parsePaletteColor(clay.getValue("pebble.gloss")),
    pebbleBounce = parsePaletteColor(clay.getValue("pebble.bounce")),
)

internal fun openfyStyleTokensFromPalette(
    style: OpenfyThemeStyle,
    dark: Boolean,
    tokens: Map<String, String>,
    glassFavoritesTint: Color? = null,
): OpenfyStyleTokens {
    val line = parsePaletteColor(tokens.getValue("line"))
    val accent = parsePaletteColor(tokens.getValue("accent"))
    val glassBorder = parsePaletteColor(tokens["glassBorder"] ?: tokens.getValue("line"), line)
    val cardBorder = if (style == OpenfyThemeStyle.Glass) {
        glassBorder.copy(alpha = if (dark) 0x1a / 255f else 0x26 / 255f)
    } else {
        parsePaletteColor(tokens["frameEdge"] ?: tokens.getValue("line"), line)
    }
    val glassShadow = extractShadowColor(tokens["glassShadow"], Color.Black)
    val tile = parsePaletteColor(tokens["tile"] ?: tokens.getValue("raised"))
    val accentSoft = parsePaletteColor(tokens["accentSoft"] ?: tokens.getValue("accent"), accent)
    val accentHover = parsePaletteColor(tokens["accentHover"] ?: tokens.getValue("accent"), accent)
    val accentPressed = parsePaletteColor(tokens["accentPressed"] ?: tokens.getValue("accent"), accent)
    val artworkFallback = parsePaletteColor(tokens["artworkFallback"] ?: tokens.getValue("raised"))
    val frameEdge = parsePaletteColor(tokens["frameEdge"] ?: tokens.getValue("line"), line)
    val favoritesTint = when {
        style == OpenfyThemeStyle.Plain && dark -> FavoriteArtworkColor
        style == OpenfyThemeStyle.Glass && dark -> glassFavoritesTint ?: accentSoft
        else -> accent
    }
    val atmosphereGlow = when {
        style == OpenfyThemeStyle.Glass && !dark -> accent.copy(alpha = 0.06f)
        style == OpenfyThemeStyle.Glass && dark -> accentSoft.copy(alpha = 0.16f)
        else -> Color.Transparent
    }
    return OpenfyStyleTokens(
        glassBorder = glassBorder,
        cardBorder = cardBorder,
        glassShadow = glassShadow,
        tile = tile,
        accentSoft = accentSoft,
        accentHover = accentHover,
        accentPressed = accentPressed,
        artworkFallback = artworkFallback,
        frameEdge = frameEdge,
        favoritesTint = favoritesTint,
        atmosphereGlow = atmosphereGlow,
    )
}

internal fun defaultStyleTokens(
    style: OpenfyThemeStyle,
    dark: Boolean,
    colors: OpenfyColors,
): OpenfyStyleTokens {
    val paletteKey = when (style) {
        OpenfyThemeStyle.Glass -> ThemeGlass
        OpenfyThemeStyle.Clay -> ThemeClay
        OpenfyThemeStyle.Minimal -> ThemeMinimal
        else -> null
    }
    if (paletteKey != null) {
        val mode = if (dark) ModeDark else ModeLight
        val derived = Palette.derive(paletteKey, mode, Palette.LILAC_SEED)
        val glassFav = if (style == OpenfyThemeStyle.Glass) {
            val lightDerived = if (!dark) derived else Palette.derive(ThemeGlass, ModeLight, Palette.LILAC_SEED)
            parsePaletteColor(lightDerived.tokens["accentPressed"].orEmpty(), colors.accent)
        } else null
        return openfyStyleTokensFromPalette(style, dark, derived.tokens, glassFav)
    }
    return OpenfyStyleTokens(
        glassBorder = colors.line,
        cardBorder = Color.Transparent,
        glassShadow = Color.Black,
        tile = colors.raised,
        accentSoft = colors.accent,
        accentHover = colors.accent,
        accentPressed = colors.accent,
        artworkFallback = colors.raised,
        frameEdge = colors.line,
        favoritesTint = if (style == OpenfyThemeStyle.Plain && dark) FavoriteArtworkColor else colors.accent,
        atmosphereGlow = Color.Transparent,
    )
}

internal data class ResolvedTheme(
    val colors: OpenfyColors,
    val scheme: ColorScheme,
    val dark: Boolean,
    val material: Boolean,
    val liquid: Boolean = true,
    val style: OpenfyThemeStyle = if (material) OpenfyThemeStyle.Material else OpenfyThemeStyle.Plain,
    val clay: OpenfyClayTokens = if (dark) LilacClayClayDark else LilacClayClayLight,
    val tokens: OpenfyStyleTokens = defaultStyleTokens(style, dark, colors),
    val darkColors: OpenfyColors = colors,
    val darkTokens: OpenfyStyleTokens = tokens,
    val darkClay: OpenfyClayTokens = clay,
    val adjusted: Boolean = false,
    val seed: String = Palette.LILAC_SEED,
) {
    /** Dark counterpart for fixed-dark zones (tinted album/artist pages and FullPlayer). */
    fun darkResolvedTheme(): ResolvedTheme = if (dark) this else ResolvedTheme(
        colors = darkColors,
        scheme = openfyColorScheme(darkColors, dark = true, style = style, tokens = darkTokens),
        dark = true,
        material = material,
        liquid = liquid,
        style = style,
        clay = darkClay,
        tokens = darkTokens,
        darkColors = darkColors,
        darkTokens = darkTokens,
        darkClay = darkClay,
        adjusted = adjusted,
        seed = seed,
    )
}

internal fun resolveTheme(
    theme: String,
    mode: String,
    systemDark: Boolean,
    dynamic: Boolean,
    sdkInt: Int,
    dynamicScheme: (dark: Boolean) -> ColorScheme?,
): ResolvedTheme = resolveTheme(
    theme = theme,
    mode = mode,
    systemDark = systemDark,
    dynamic = dynamic,
    sdkInt = sdkInt,
    themeColors = emptyMap(),
    dynamicScheme = dynamicScheme,
)

internal fun resolveTheme(
    theme: String,
    mode: String,
    systemDark: Boolean,
    dynamic: Boolean,
    sdkInt: Int,
    themeColors: ThemeColors,
    dynamicScheme: (dark: Boolean) -> ColorScheme?,
): ResolvedTheme {
    val dark = resolveMode(theme, mode, systemDark) == ModeDark
    val normalized = normalizeTheme(theme)
    if (normalized == ThemeMaterial) {
        val choice = colorChoiceFor(themeColors, ThemeMaterial)
        val seed = colorSeed(choice)
        val system = if (dynamic && sdkInt >= Build.VERSION_CODES.S) dynamicScheme(dark) else null
        val scheme = system ?: materialColorSchemeFromSeed(seed, dark)
        val darkScheme = if (dark) {
            scheme
        } else {
            (if (dynamic && sdkInt >= Build.VERSION_CODES.S) dynamicScheme(true) else null)
                ?: materialColorSchemeFromSeed(seed, true)
        }
        val colors = materialOpenfyColors(scheme, dark)
        val darkColors = materialOpenfyColors(darkScheme, true)
        val tokens = defaultStyleTokens(OpenfyThemeStyle.Material, dark, colors)
        val darkTokens = defaultStyleTokens(OpenfyThemeStyle.Material, true, darkColors)
        return ResolvedTheme(
            colors = colors,
            scheme = scheme,
            dark = dark,
            material = true,
            liquid = false,
            style = OpenfyThemeStyle.Material,
            tokens = tokens,
            darkColors = darkColors,
            darkTokens = darkTokens,
            adjusted = false,
            seed = seed,
        )
    }
    if (normalized == ThemeClay || normalized == ThemeMinimal || normalized == ThemeGlass) {
        val style = when (normalized) {
            ThemeClay -> OpenfyThemeStyle.Clay
            ThemeMinimal -> OpenfyThemeStyle.Minimal
            else -> OpenfyThemeStyle.Glass
        }
        val choice = colorChoiceFor(themeColors, normalized)
        val seed = colorSeed(choice)
        val modeName = if (dark) ModeDark else ModeLight
        val derived = Palette.derive(normalized, modeName, seed)
        val darkDerived = if (dark) derived else Palette.derive(normalized, ModeDark, seed)
        val glassFav = if (style == OpenfyThemeStyle.Glass) {
            val lightDerived = if (!dark) derived else Palette.derive(ThemeGlass, ModeLight, seed)
            parsePaletteColor(lightDerived.tokens["accentPressed"].orEmpty(), parsePaletteColor(darkDerived.tokens.getValue("accent")))
        } else null
        val colors = openfyColorsFromTokens(derived.tokens)
        val darkColors = openfyColorsFromTokens(darkDerived.tokens)
        val tokens = openfyStyleTokensFromPalette(style, dark, derived.tokens, glassFav)
        val darkTokens = openfyStyleTokensFromPalette(style, true, darkDerived.tokens, glassFav)
        val clay = if (style == OpenfyThemeStyle.Clay) {
            openfyClayTokensFromPalette(derived.tokens, derived.clay!!)
        } else {
            if (dark) LilacClayClayDark else LilacClayClayLight
        }
        val darkClay = if (style == OpenfyThemeStyle.Clay) {
            openfyClayTokensFromPalette(darkDerived.tokens, darkDerived.clay!!)
        } else {
            LilacClayClayDark
        }
        return ResolvedTheme(
            colors = colors,
            scheme = openfyColorScheme(colors, dark, style, tokens),
            dark = dark,
            material = false,
            liquid = style == OpenfyThemeStyle.Glass,
            style = style,
            clay = clay,
            tokens = tokens,
            darkColors = darkColors,
            darkTokens = darkTokens,
            darkClay = darkClay,
            adjusted = derived.adjusted,
            seed = seed,
        )
    }
    val colors = if (dark) ClassicColors else ClassicLight
    val tokens = defaultStyleTokens(OpenfyThemeStyle.Plain, dark, colors)
    val darkTokens = defaultStyleTokens(OpenfyThemeStyle.Plain, true, ClassicColors)
    return ResolvedTheme(
        colors = colors,
        scheme = openfyColorScheme(colors, dark, OpenfyThemeStyle.Plain, tokens),
        dark = dark,
        material = false,
        liquid = true,
        style = OpenfyThemeStyle.Plain,
        tokens = tokens,
        darkColors = ClassicColors,
        darkTokens = darkTokens,
        adjusted = false,
        seed = Palette.LILAC_SEED,
    )
}

internal fun systemColorScheme(context: Context, dark: Boolean): ColorScheme? = when {
    Build.VERSION.SDK_INT < Build.VERSION_CODES.S -> null
    dark -> dynamicDarkColorScheme(context)
    else -> dynamicLightColorScheme(context)
}

// Material roles already encode the mode in the supplied scheme.
@Suppress("UNUSED_PARAMETER")
internal fun materialOpenfyColors(scheme: ColorScheme, dark: Boolean) = OpenfyColors(
    bg = scheme.surface, surface = scheme.surfaceContainer, raised = scheme.surfaceContainerHigh,
    line = scheme.outlineVariant, text = scheme.onSurface, textMuted = scheme.onSurfaceVariant,
    accent = scheme.primary, onAccent = scheme.onPrimary, focus = scheme.primary,
    overlay = scheme.onSurface, scrim = scheme.scrim, glass = scheme.surfaceContainer,
    glassSolid = scheme.surfaceContainerHigh
)

@Immutable data class OpenfyColors(
    val bg: Color, val surface: Color, val raised: Color, val line: Color,
    val text: Color, val textMuted: Color, val accent: Color, val onAccent: Color,
    val focus: Color, val overlay: Color, val scrim: Color, val glass: Color, val glassSolid: Color
)

internal val ClassicColors = OpenfyColors(
    bg = Color(0xff09090b), surface = Color(0xff151518), raised = Color(0xff202024),
    line = Color(0xff303034), text = Color(0xfff4f4f5), textMuted = Color(0xffa1a1aa), accent = Color(0xff1ed760),
    onAccent = Color(0xff09090b), focus = Color(0xff6ded9a), overlay = Color.White, scrim = Color.Black,
    glass = Color(0xd9202024), glassSolid = Color(0xff202024)
)

internal fun minimalControlBorderColor(tokens: OpenfyStyleTokens): Color = tokens.glassBorder

internal val LocalOpenfyColors = staticCompositionLocalOf { ClassicColors }
internal val LocalOpenfyDark = staticCompositionLocalOf { true }
internal val LocalOpenfyEffects = staticCompositionLocalOf { true }
internal val LocalOpenfyMaterial = staticCompositionLocalOf { false }
internal val LocalOpenfyLiquid = staticCompositionLocalOf { true }
internal val LocalOpenfyStyle = staticCompositionLocalOf { OpenfyThemeStyle.Plain }
internal val LocalOpenfyClay = staticCompositionLocalOf { LilacClayClayDark }
internal val LocalOpenfyTokens = staticCompositionLocalOf { defaultStyleTokens(OpenfyThemeStyle.Plain, true, ClassicColors) }
internal val LocalOpenfyDarkColors = staticCompositionLocalOf { ClassicColors }
internal val LocalOpenfyDarkTokens = staticCompositionLocalOf { defaultStyleTokens(OpenfyThemeStyle.Plain, true, ClassicColors) }
internal val LocalOpenfyDarkClay = staticCompositionLocalOf { LilacClayClayDark }
internal val LocalOpenfyMotionUi = staticCompositionLocalOf { true }

internal object OpenfyTheme {
    val colors: OpenfyColors
        @Composable @ReadOnlyComposable get() = LocalOpenfyColors.current
    val isDark: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyDark.current
    val effects: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyEffects.current
    val material: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyMaterial.current
    val isLiquid: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyLiquid.current
    val style: OpenfyThemeStyle
        @Composable @ReadOnlyComposable get() = LocalOpenfyStyle.current
    val clay: OpenfyClayTokens
        @Composable @ReadOnlyComposable get() = LocalOpenfyClay.current
    val tokens: OpenfyStyleTokens
        @Composable @ReadOnlyComposable get() = LocalOpenfyTokens.current
    val darkColors: OpenfyColors
        @Composable @ReadOnlyComposable get() = LocalOpenfyDarkColors.current
    val darkTokens: OpenfyStyleTokens
        @Composable @ReadOnlyComposable get() = LocalOpenfyDarkTokens.current
    val darkClay: OpenfyClayTokens
        @Composable @ReadOnlyComposable get() = LocalOpenfyDarkClay.current
    val isGlass: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyStyle.current == OpenfyThemeStyle.Glass
    val isClay: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyStyle.current == OpenfyThemeStyle.Clay
    val isMinimal: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyStyle.current == OpenfyThemeStyle.Minimal
    val isClassic: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyStyle.current == OpenfyThemeStyle.Plain
    val motionUi: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyMotionUi.current
}

internal object Radii {
    val tile = 6.dp
    val row = 8.dp
    val card = 12.dp
    val feature = 16.dp
    val player = 18.dp
}

internal val Gutter = 20.dp
internal val SectionGap = 28.dp

private val classicColorScheme = darkColorScheme(
    primary = ClassicColors.accent, onPrimary = ClassicColors.onAccent,
    secondary = ClassicColors.accent, tertiary = ClassicColors.accent,
    secondaryContainer = Color(0xff1c3528), onSecondaryContainer = ClassicColors.accent,
    surfaceTint = ClassicColors.accent, outline = ClassicColors.line,
    background = ClassicColors.bg, surface = ClassicColors.surface,
    onSurface = ClassicColors.text, onBackground = ClassicColors.text
)

internal val classicTheme = ResolvedTheme(ClassicColors, classicColorScheme, dark = true, material = false, style = OpenfyThemeStyle.Plain)

internal fun openfyColorScheme(
    colors: OpenfyColors,
    dark: Boolean,
    style: OpenfyThemeStyle = OpenfyThemeStyle.Plain,
    tokens: OpenfyStyleTokens = defaultStyleTokens(style, dark, colors),
): ColorScheme = when {
    style == OpenfyThemeStyle.Plain && dark -> classicColorScheme
    style == OpenfyThemeStyle.Minimal -> {
        val controlBorder = minimalControlBorderColor(tokens)
        if (dark) darkColorScheme(
            primary = colors.accent, onPrimary = colors.onAccent,
            secondary = colors.accent, onSecondary = colors.onAccent,
            tertiary = colors.accent, onTertiary = colors.onAccent,
            secondaryContainer = colors.raised, onSecondaryContainer = colors.text,
            surfaceTint = Color.Transparent, outline = controlBorder, outlineVariant = colors.line,
            background = colors.bg, onBackground = colors.text,
            surface = colors.surface, onSurface = colors.text,
            surfaceVariant = colors.raised, onSurfaceVariant = colors.textMuted,
            surfaceContainerLowest = colors.bg, surfaceContainerLow = colors.surface,
            surfaceContainer = colors.surface, surfaceContainerHigh = colors.surface,
            surfaceContainerHighest = colors.raised, scrim = colors.scrim
        ) else lightColorScheme(
            primary = colors.accent, onPrimary = colors.onAccent,
            secondary = colors.accent, onSecondary = colors.onAccent,
            tertiary = colors.accent, onTertiary = colors.onAccent,
            secondaryContainer = colors.raised, onSecondaryContainer = colors.text,
            surfaceTint = Color.Transparent, outline = controlBorder, outlineVariant = colors.line,
            background = colors.bg, onBackground = colors.text,
            surface = colors.surface, onSurface = colors.text,
            surfaceVariant = colors.raised, onSurfaceVariant = colors.textMuted,
            surfaceContainerLowest = colors.surface, surfaceContainerLow = colors.bg,
            surfaceContainer = colors.surface, surfaceContainerHigh = colors.surface,
            surfaceContainerHighest = colors.raised, scrim = colors.scrim
        )
    }
    dark -> darkColorScheme(
        primary = colors.accent, onPrimary = colors.onAccent,
        secondary = colors.accent, onSecondary = colors.onAccent,
        tertiary = colors.accent, onTertiary = colors.onAccent,
        secondaryContainer = colors.raised, onSecondaryContainer = colors.accent,
        surfaceTint = colors.accent, outline = colors.textMuted, outlineVariant = colors.line,
        background = colors.bg, onBackground = colors.text,
        surface = colors.surface, onSurface = colors.text,
        surfaceVariant = colors.raised, onSurfaceVariant = colors.textMuted,
        surfaceContainerLowest = colors.bg, surfaceContainerLow = colors.surface,
        surfaceContainer = colors.surface, surfaceContainerHigh = colors.glassSolid,
        surfaceContainerHighest = colors.raised, scrim = colors.scrim
    )
    else -> lightColorScheme(
        primary = colors.accent, onPrimary = colors.onAccent,
        secondary = colors.accent, onSecondary = colors.onAccent,
        tertiary = colors.accent, onTertiary = colors.onAccent,
        secondaryContainer = colors.raised, onSecondaryContainer = colors.accent,
        surfaceTint = colors.accent, outline = colors.textMuted, outlineVariant = colors.line,
        background = colors.bg, onBackground = colors.text,
        surface = colors.surface, onSurface = colors.text,
        surfaceVariant = colors.raised, onSurfaceVariant = colors.textMuted,
        surfaceContainerLowest = colors.surface, surfaceContainerLow = colors.bg,
        surfaceContainer = colors.surface, surfaceContainerHigh = colors.glassSolid,
        surfaceContainerHighest = colors.raised, scrim = colors.scrim
    )
}

internal fun ComponentActivity.applyEdgeToEdgeBars(dark: Boolean) {
    val style = if (dark) SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
    else SystemBarStyle.light(android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT)
    enableEdgeToEdge(statusBarStyle = style, navigationBarStyle = style)
}

@Composable internal fun SystemBarAppearance(dark: Boolean, bg: Color = AmbientVeil, transparentDialogBars: Boolean = false) {
    val view = LocalView.current
    val activity = LocalActivity.current as? ComponentActivity
    LaunchedEffect(view, activity, dark, bg, transparentDialogBars) {
        val dialogWindow = (view.parent as? DialogWindowProvider)?.window
        if (dialogWindow != null) {
            val controller = WindowCompat.getInsetsController(dialogWindow, view)
            controller.isAppearanceLightStatusBars = !dark
            controller.isAppearanceLightNavigationBars = !dark
            @Suppress("DEPRECATION")
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
                val barColor = if (transparentDialogBars) android.graphics.Color.TRANSPARENT else bg.toArgb()
                dialogWindow.statusBarColor = barColor
                dialogWindow.navigationBarColor = barColor
            }
        } else if (activity != null) {
            activity.applyEdgeToEdgeBars(dark)
        }
    }
}

// Inter (SIL Open Font License 1.1, https://github.com/rsms/inter) stands in for the web's Segoe UI Variable,
// which is a Microsoft font and cannot be shipped on Android. Files: res/font/inter_*.ttf (static 4.0 cuts).
internal val InterFontFamily = FontFamily(
    Font(R.font.inter_regular, FontWeight.Normal),
    Font(R.font.inter_medium, FontWeight.Medium),
    Font(R.font.inter_semibold, FontWeight.SemiBold),
    Font(R.font.inter_bold, FontWeight.Bold)
)

// Rubik Variable (SIL Open Font License 1.1, packaged in provider/NOTICE.txt) for Clay display, headline
// and title styles when the user keeps the default "openfy" font preset.
@OptIn(ExperimentalTextApi::class)
internal val RubikFontFamily = FontFamily(
    Font(
        resId = R.font.rubik_variable,
        weight = FontWeight.Normal,
        variationSettings = FontVariation.Settings(FontVariation.weight(400))
    ),
    Font(
        resId = R.font.rubik_variable,
        weight = FontWeight.Medium,
        variationSettings = FontVariation.Settings(FontVariation.weight(500))
    ),
    Font(
        resId = R.font.rubik_variable,
        weight = FontWeight.SemiBold,
        variationSettings = FontVariation.Settings(FontVariation.weight(600))
    ),
    Font(
        resId = R.font.rubik_variable,
        weight = FontWeight.Bold,
        variationSettings = FontVariation.Settings(FontVariation.weight(700))
    ),
    Font(
        resId = R.font.rubik_variable,
        weight = FontWeight.ExtraBold,
        variationSettings = FontVariation.Settings(FontVariation.weight(800))
    )
)

internal fun resolveDisplayFontFamily(
    style: OpenfyThemeStyle,
    bodyFontFamily: FontFamily,
    isDefaultFont: Boolean = bodyFontFamily === InterFontFamily,
    clayDisplayFont: FontFamily = RubikFontFamily
): FontFamily = if (style == OpenfyThemeStyle.Clay && isDefaultFont) clayDisplayFont else bodyFontFamily

// This Material3 version has no defaultFontFamily parameter, so every style gets its family explicitly.
private fun Typography.withFontFamilies(bodyFamily: FontFamily, displayFamily: FontFamily) = Typography(
    displayLarge = displayLarge.copy(fontFamily = displayFamily),
    displayMedium = displayMedium.copy(fontFamily = displayFamily),
    displaySmall = displaySmall.copy(fontFamily = displayFamily),
    headlineLarge = headlineLarge.copy(fontFamily = displayFamily),
    headlineMedium = headlineMedium.copy(fontFamily = displayFamily),
    headlineSmall = headlineSmall.copy(fontFamily = displayFamily),
    titleLarge = titleLarge.copy(fontFamily = displayFamily),
    titleMedium = titleMedium.copy(fontFamily = displayFamily),
    titleSmall = titleSmall.copy(fontFamily = displayFamily),
    bodyLarge = bodyLarge.copy(fontFamily = bodyFamily),
    bodyMedium = bodyMedium.copy(fontFamily = bodyFamily),
    bodySmall = bodySmall.copy(fontFamily = bodyFamily),
    labelLarge = labelLarge.copy(fontFamily = bodyFamily),
    labelMedium = labelMedium.copy(fontFamily = bodyFamily),
    labelSmall = labelSmall.copy(fontFamily = bodyFamily)
)

internal fun openfyTypography(
    fontFamily: FontFamily = InterFontFamily,
    displayFontFamily: FontFamily = fontFamily,
    minimal: Boolean = false
) = Typography().withFontFamilies(bodyFamily = fontFamily, displayFamily = displayFontFamily).run {
    if (minimal) {
        copy(
            headlineMedium = headlineMedium.copy(fontSize = 28.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-0.5).sp),
            titleLarge = titleLarge.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold),
            titleMedium = titleMedium.copy(fontSize = 18.sp, fontWeight = FontWeight.SemiBold, lineHeight = 24.sp),
            titleSmall = titleSmall.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
            bodyLarge = bodyLarge.copy(fontSize = 16.sp, fontWeight = FontWeight.Normal),
            bodyMedium = bodyMedium.copy(fontSize = 14.sp, fontWeight = FontWeight.Normal),
            bodySmall = bodySmall.copy(fontSize = 12.sp, fontWeight = FontWeight.Normal),
            labelLarge = labelLarge.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
            labelMedium = labelMedium.copy(fontSize = 13.sp, fontWeight = FontWeight.Normal),
            labelSmall = labelSmall.copy(fontSize = 11.sp, fontWeight = FontWeight.Normal)
        )
    } else {
        copy(
            headlineMedium = headlineMedium.copy(fontSize = 30.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.5).sp),
            titleLarge = titleLarge.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold),
            titleMedium = titleMedium.copy(fontSize = 20.sp, fontWeight = FontWeight.SemiBold, lineHeight = 26.sp),
            titleSmall = titleSmall.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
            bodyMedium = bodyMedium.copy(fontSize = 14.sp),
            bodySmall = bodySmall.copy(fontSize = 12.sp),
            labelSmall = labelSmall.copy(fontSize = 11.sp)
        )
    }
}

@Composable internal fun OpenfyTheme(
    colors: OpenfyColors = ClassicColors,
    dark: Boolean = true,
    style: OpenfyThemeStyle = OpenfyThemeStyle.Plain,
    effects: Boolean = true,
    motionUi: Boolean = true,
    fontFamily: FontFamily = InterFontFamily,
    isDefaultFont: Boolean = fontFamily === InterFontFamily,
    content: @Composable () -> Unit
) {
    val tokens = remember(style, dark, colors) { defaultStyleTokens(style, dark, colors) }
    val scheme = remember(colors, dark, style, tokens) { openfyColorScheme(colors, dark, style, tokens) }
    val clay = if (dark) LilacClayClayDark else LilacClayClayLight
    OpenfyTheme(
        ResolvedTheme(
            colors = colors,
            scheme = scheme,
            dark = dark,
            material = style == OpenfyThemeStyle.Material,
            liquid = style == OpenfyThemeStyle.Plain || style == OpenfyThemeStyle.Glass,
            style = style,
            clay = clay,
            tokens = tokens,
        ),
        effects,
        motionUi,
        fontFamily,
        isDefaultFont,
        content
    )
}

@Composable internal fun OpenfyTheme(
    theme: ResolvedTheme,
    effects: Boolean,
    motionUi: Boolean = true,
    fontFamily: FontFamily = InterFontFamily,
    isDefaultFont: Boolean = fontFamily === InterFontFamily,
    content: @Composable () -> Unit
) {
    val displayFamily = remember(theme.style, fontFamily, isDefaultFont) {
        resolveDisplayFontFamily(theme.style, fontFamily, isDefaultFont)
    }
    val typography = remember(fontFamily, displayFamily, theme.style) {
        openfyTypography(fontFamily, displayFamily, minimal = theme.style == OpenfyThemeStyle.Minimal)
    }
    CompositionLocalProvider(
        LocalOpenfyColors provides theme.colors,
        LocalOpenfyDark provides theme.dark,
        LocalOpenfyEffects provides effects,
        LocalOpenfyMaterial provides theme.material,
        LocalOpenfyLiquid provides theme.liquid,
        LocalOpenfyStyle provides theme.style,
        LocalOpenfyClay provides theme.clay,
        LocalOpenfyTokens provides theme.tokens,
        LocalOpenfyDarkColors provides theme.darkColors,
        LocalOpenfyDarkTokens provides theme.darkTokens,
        LocalOpenfyDarkClay provides theme.darkClay,
        LocalOpenfyMotionUi provides motionUi
    ) {
        MaterialTheme(colorScheme = theme.scheme, typography = typography, content = content)
    }
}
