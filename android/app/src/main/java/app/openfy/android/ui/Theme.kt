package app.openfy.android.ui

import android.os.Build
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.LocalActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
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
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.datastore.preferences.core.stringPreferencesKey
import app.openfy.android.R

internal const val ThemeClassic = "classic"
internal const val ThemeLilacGlass = "lilac-glass"
internal const val ModeSystem = "system"
internal const val ModeLight = "light"
internal const val ModeDark = "dark"

internal val ThemePref = stringPreferencesKey("theme")
internal val ThemeModePref = stringPreferencesKey("themeMode")

internal fun normalizeTheme(theme: String?): String = when (theme) {
    ThemeClassic, ThemeLilacGlass -> theme
    else -> ThemeClassic
}

internal fun normalizeThemeMode(mode: String?): String = when (mode) {
    ModeSystem, ModeLight, ModeDark -> mode
    else -> ModeSystem
}

internal fun resolveMode(theme: String, mode: String, systemDark: Boolean): String {
    if (normalizeTheme(theme) == ThemeClassic) return ModeDark
    return when (normalizeThemeMode(mode)) {
        ModeLight -> ModeLight
        ModeDark -> ModeDark
        else -> if (systemDark) ModeDark else ModeLight
    }
}

internal fun resolveThemeColors(theme: String, mode: String, systemDark: Boolean): OpenfyColors {
    val normalized = normalizeTheme(theme)
    val resolved = resolveMode(normalized, mode, systemDark)
    return when (normalized) {
        ThemeLilacGlass -> if (resolved == ModeLight) LilacGlassLight else LilacGlassDark
        else -> ClassicColors
    }
}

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

internal val LocalOpenfyColors = staticCompositionLocalOf { ClassicColors }
internal val LocalOpenfyDark = staticCompositionLocalOf { true }
internal val LocalOpenfyEffects = staticCompositionLocalOf { true }

internal object OpenfyTheme {
    val colors: OpenfyColors
        @Composable @ReadOnlyComposable get() = LocalOpenfyColors.current
    val isDark: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyDark.current
    val effects: Boolean
        @Composable @ReadOnlyComposable get() = LocalOpenfyEffects.current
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

private fun openfyColorScheme(colors: OpenfyColors, dark: Boolean): ColorScheme = when {
    colors == ClassicColors && dark -> classicColorScheme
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

// This Material3 version has no defaultFontFamily parameter, so every style gets Inter explicitly.
private fun Typography.withFontFamily(family:FontFamily)=Typography(
    displayLarge=displayLarge.copy(fontFamily=family), displayMedium=displayMedium.copy(fontFamily=family),
    displaySmall=displaySmall.copy(fontFamily=family), headlineLarge=headlineLarge.copy(fontFamily=family),
    headlineMedium=headlineMedium.copy(fontFamily=family), headlineSmall=headlineSmall.copy(fontFamily=family),
    titleLarge=titleLarge.copy(fontFamily=family), titleMedium=titleMedium.copy(fontFamily=family),
    titleSmall=titleSmall.copy(fontFamily=family), bodyLarge=bodyLarge.copy(fontFamily=family),
    bodyMedium=bodyMedium.copy(fontFamily=family), bodySmall=bodySmall.copy(fontFamily=family),
    labelLarge=labelLarge.copy(fontFamily=family), labelMedium=labelMedium.copy(fontFamily=family),
    labelSmall=labelSmall.copy(fontFamily=family)
)

private val openfyTypography=Typography().withFontFamily(InterFontFamily).run {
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

@Composable internal fun OpenfyTheme(
    colors: OpenfyColors = ClassicColors,
    dark: Boolean = true,
    effects: Boolean = true,
    content: @Composable ()->Unit
) {
    val scheme = remember(colors, dark) { openfyColorScheme(colors, dark) }
    CompositionLocalProvider(
        LocalOpenfyColors provides colors,
        LocalOpenfyDark provides dark,
        LocalOpenfyEffects provides effects
    ) {
        MaterialTheme(colorScheme=scheme,typography=openfyTypography,content=content)
    }
}
