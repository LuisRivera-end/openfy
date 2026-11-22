package app.openfy.android.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.R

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

internal object OpenfyTheme {
    val colors: OpenfyColors
        @Composable @ReadOnlyComposable get() = LocalOpenfyColors.current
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

private val openfyColors=darkColorScheme(primary=ClassicColors.accent,onPrimary=ClassicColors.onAccent,secondary=ClassicColors.accent,tertiary=ClassicColors.accent,
    secondaryContainer=Color(0xff1c3528),onSecondaryContainer=ClassicColors.accent,surfaceTint=ClassicColors.accent,outline=ClassicColors.line,
    background=ClassicColors.bg,surface=ClassicColors.surface,onSurface=ClassicColors.text,onBackground=ClassicColors.text)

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

@Composable internal fun OpenfyTheme(content: @Composable ()->Unit) {
    CompositionLocalProvider(LocalOpenfyColors provides ClassicColors) {
        MaterialTheme(colorScheme=openfyColors,typography=openfyTypography,content=content)
    }
}
