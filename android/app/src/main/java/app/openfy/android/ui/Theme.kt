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

internal const val ThemeClassic = "classic"
internal const val ThemeLilacGlass = "lilac-glass"
internal const val ThemeLilacClay = "lilac-clay"
internal const val ThemeLilacMaterial = "lilac-material"
internal const val ThemeLilacMinimal = "lilac-minimal"
internal const val ModeSystem = "system"
internal const val ModeLight = "light"
internal const val ModeDark = "dark"

internal enum class OpenfyThemeStyle { Plain, Glass, Clay, Material, Minimal }

internal val ThemePref = stringPreferencesKey("theme")
internal val ThemeModePref = stringPreferencesKey("themeMode")
internal val ThemeDynamicPref = booleanPreferencesKey("themeDynamic")

internal fun normalizeTheme(theme: String?): String = when (theme) {
    ThemeClassic, ThemeLilacGlass, ThemeLilacClay, ThemeLilacMaterial, ThemeLilacMinimal -> theme
    else -> ThemeClassic
}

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

internal data class ResolvedTheme(
    val colors: OpenfyColors,
    val scheme: ColorScheme,
    val dark: Boolean,
    val material: Boolean,
    val liquid: Boolean = true,
    val style: OpenfyThemeStyle = if (material) OpenfyThemeStyle.Material else OpenfyThemeStyle.Plain,
    val clay: OpenfyClayTokens = if (dark) LilacClayClayDark else LilacClayClayLight
)

internal fun resolveTheme(
    theme: String, mode: String, systemDark: Boolean, dynamic: Boolean, sdkInt: Int,
    dynamicScheme: (dark: Boolean) -> ColorScheme?
): ResolvedTheme {
    val dark = resolveMode(theme, mode, systemDark) == ModeDark
    val normalized = normalizeTheme(theme)
    if (normalized == ThemeLilacMaterial) {
        val system = if (dynamic && sdkInt >= Build.VERSION_CODES.S) dynamicScheme(dark) else null
        val scheme = system ?: if (dark) LilacMaterialDark else LilacMaterialLight
        return ResolvedTheme(
            colors = materialOpenfyColors(scheme, dark),
            scheme = scheme,
            dark = dark,
            material = true,
            liquid = false,
            style = OpenfyThemeStyle.Material
        )
    }
    if (normalized == ThemeLilacClay) {
        val colors = if (dark) LilacClayDark else LilacClayLight
        val clay = if (dark) LilacClayClayDark else LilacClayClayLight
        return ResolvedTheme(
            colors = colors,
            scheme = openfyColorScheme(colors, dark),
            dark = dark,
            material = false,
            liquid = false,
            style = OpenfyThemeStyle.Clay,
            clay = clay
        )
    }
    if (normalized == ThemeLilacMinimal) {
        val colors = if (dark) LilacMinimalDark else LilacMinimalLight
        return ResolvedTheme(
            colors = colors,
            scheme = openfyColorScheme(colors, dark),
            dark = dark,
            material = false,
            liquid = false,
            style = OpenfyThemeStyle.Minimal
        )
    }
    val isGlass = normalized == ThemeLilacGlass
    val colors = if (isGlass) {
        if (dark) LilacGlassDark else LilacGlassLight
    } else {
        if (dark) ClassicColors else ClassicLight
    }
    val style = if (isGlass) OpenfyThemeStyle.Glass else OpenfyThemeStyle.Plain
    return ResolvedTheme(colors, openfyColorScheme(colors, dark), dark, material = false, liquid = true, style = style)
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

// Control-outline tokens for Lila Minimal (spec: 3.4:1 light, 3.6:1 dark on bg); the generated palettes carry only the decorative line.
internal val LilacMinimalControlBorderLight = Color(0xff8c8698)
internal val LilacMinimalControlBorderDark = Color(0xff6e697a)
internal fun minimalControlBorderColor(colors: OpenfyColors): Color =
    if (colors == LilacMinimalDark) LilacMinimalControlBorderDark else LilacMinimalControlBorderLight

internal val LocalOpenfyColors = staticCompositionLocalOf { ClassicColors }
internal val LocalOpenfyDark = staticCompositionLocalOf { true }
internal val LocalOpenfyEffects = staticCompositionLocalOf { true }
internal val LocalOpenfyMaterial = staticCompositionLocalOf { false }
internal val LocalOpenfyLiquid = staticCompositionLocalOf { true }
internal val LocalOpenfyStyle = staticCompositionLocalOf { OpenfyThemeStyle.Plain }
internal val LocalOpenfyClay = staticCompositionLocalOf { LilacClayClayDark }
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
    val isMinimal: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyStyle.current == OpenfyThemeStyle.Minimal
    val motionUi: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyMotionUi.current
}

internal object Radii {
    val tile=6.dp
    val row=8.dp
    val card=12.dp
    val feature=16.dp
    val player=18.dp
}

internal val Gutter=20.dp
internal val SectionGap=28.dp

private val classicColorScheme=darkColorScheme(primary=ClassicColors.accent,onPrimary=ClassicColors.onAccent,secondary=ClassicColors.accent,tertiary=ClassicColors.accent,
    secondaryContainer=Color(0xff1c3528),onSecondaryContainer=ClassicColors.accent,surfaceTint=ClassicColors.accent,outline=ClassicColors.line,
    background=ClassicColors.bg,surface=ClassicColors.surface,onSurface=ClassicColors.text,onBackground=ClassicColors.text)

internal val classicTheme = ResolvedTheme(ClassicColors, classicColorScheme, dark = true, material = false)

internal fun openfyColorScheme(colors: OpenfyColors, dark: Boolean): ColorScheme = when {
    colors == ClassicColors && dark -> classicColorScheme
    colors == LilacMinimalDark || colors == LilacMinimalLight -> {
        val controlBorder = minimalControlBorderColor(colors)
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
internal val InterFontFamily=FontFamily(
    Font(R.font.inter_regular,FontWeight.Normal),
    Font(R.font.inter_medium,FontWeight.Medium),
    Font(R.font.inter_semibold,FontWeight.SemiBold),
    Font(R.font.inter_bold,FontWeight.Bold)
)

// Rubik Variable (SIL Open Font License 1.1, packaged in provider/NOTICE.txt) for Lila Clay display, headline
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
            headlineMedium=headlineMedium.copy(fontSize=28.sp,fontWeight=FontWeight.SemiBold,letterSpacing=(-0.5).sp),
            titleLarge=titleLarge.copy(fontSize=20.sp,fontWeight=FontWeight.SemiBold),
            titleMedium=titleMedium.copy(fontSize=18.sp,fontWeight=FontWeight.SemiBold,lineHeight=24.sp),
            titleSmall=titleSmall.copy(fontSize=15.sp,fontWeight=FontWeight.SemiBold),
            bodyLarge=bodyLarge.copy(fontSize=16.sp,fontWeight=FontWeight.Normal),
            bodyMedium=bodyMedium.copy(fontSize=14.sp,fontWeight=FontWeight.Normal),
            bodySmall=bodySmall.copy(fontSize=12.sp,fontWeight=FontWeight.Normal),
            labelLarge=labelLarge.copy(fontSize=14.sp,fontWeight=FontWeight.SemiBold),
            labelMedium=labelMedium.copy(fontSize=13.sp,fontWeight=FontWeight.Normal),
            labelSmall=labelSmall.copy(fontSize=11.sp,fontWeight=FontWeight.Normal)
        )
    } else {
        copy(
            headlineMedium=headlineMedium.copy(fontSize=30.sp,fontWeight=FontWeight.Bold,letterSpacing=(-0.5).sp),
            titleLarge=titleLarge.copy(fontSize=22.sp,fontWeight=FontWeight.SemiBold),
            titleMedium=titleMedium.copy(fontSize=20.sp,fontWeight=FontWeight.SemiBold,lineHeight=26.sp),
            titleSmall=titleSmall.copy(fontSize=15.sp,fontWeight=FontWeight.Medium),
            bodyMedium=bodyMedium.copy(fontSize=14.sp),
            bodySmall=bodySmall.copy(fontSize=12.sp),
            labelSmall=labelSmall.copy(fontSize=11.sp)
        )
    }
}

@Composable internal fun OpenfyTheme(
    colors: OpenfyColors = ClassicColors,
    dark: Boolean = true,
    effects: Boolean = true,
    motionUi: Boolean = true,
    fontFamily: FontFamily = InterFontFamily,
    isDefaultFont: Boolean = fontFamily === InterFontFamily,
    content: @Composable ()->Unit
) {
    val scheme = remember(colors, dark) { openfyColorScheme(colors, dark) }
    val style = when {
        isLilacGlass(colors) -> OpenfyThemeStyle.Glass
        colors == LilacClayDark || colors == LilacClayLight -> OpenfyThemeStyle.Clay
        colors == LilacMinimalDark || colors == LilacMinimalLight -> OpenfyThemeStyle.Minimal
        else -> OpenfyThemeStyle.Plain
    }
    val clay = if (dark) LilacClayClayDark else LilacClayClayLight
    OpenfyTheme(
        ResolvedTheme(
            colors = colors,
            scheme = scheme,
            dark = dark,
            material = false,
            liquid = style == OpenfyThemeStyle.Plain || style == OpenfyThemeStyle.Glass,
            style = style,
            clay = clay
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
        LocalOpenfyMotionUi provides motionUi
    ) {
        MaterialTheme(colorScheme=theme.scheme,typography=typography,content=content)
    }
}
