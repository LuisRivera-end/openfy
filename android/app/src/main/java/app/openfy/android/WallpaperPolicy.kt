package app.openfy.android

/** Destination the user chose in the system picker, persisted on Android 16+ in the wallpaper description. */
internal enum class WallpaperTarget(val id: String) {
    LOCK("lock"), HOME("home"), BOTH("both");

    companion object {
        // WallpaperManager.FLAG_SYSTEM and FLAG_LOCK, kept here so the policy runs in JVM tests.
        const val FlagSystem = 1
        const val FlagLock = 2

        fun of(id: String?): WallpaperTarget? = entries.firstOrNull { it.id == id }

        fun fromFlags(which: Int): WallpaperTarget? = when (which and (FlagSystem or FlagLock)) {
            FlagSystem -> HOME
            FlagLock -> LOCK
            FlagSystem or FlagLock -> BOTH
            else -> null
        }

        /** Live flags (API 34+) win over the persisted description, which only records the original choice. */
        fun resolve(flags: Int?, described: WallpaperTarget?): WallpaperTarget =
            flags?.let(::fromFlags) ?: described ?: BOTH
    }
}

/** What one engine paints right now: the full cover on the lock screen, a dimmed version at home. */
internal enum class WallpaperScreen { LOCK, HOME }

/** The single idle image from before per-screen fallbacks existed; it seeds both screens once. */
internal const val LegacyWallpaperFallbackFileName = "fallback.jpg"

/** Each screen keeps its own idle image, like the system wallpaper pickers offer. */
internal fun wallpaperFallbackFileName(screen: WallpaperScreen): String = when (screen) {
    WallpaperScreen.LOCK -> "fallback-lock.jpg"
    WallpaperScreen.HOME -> "fallback-home.jpg"
}

/**
 * Which stored image a screen shows: its own file when it has one, otherwise the legacy shared
 * image (until the first per-screen import or clear materializes it for the other screen), else
 * null for the neutral base. One screen's image never leaks onto the other.
 */
internal fun resolveWallpaperFallbackFileName(
    screen: WallpaperScreen,
    lockExists: Boolean,
    homeExists: Boolean,
    legacyExists: Boolean,
): String? = when (screen) {
    WallpaperScreen.LOCK -> when {
        lockExists -> wallpaperFallbackFileName(WallpaperScreen.LOCK)
        legacyExists -> LegacyWallpaperFallbackFileName
        else -> null
    }
    WallpaperScreen.HOME -> when {
        homeExists -> wallpaperFallbackFileName(WallpaperScreen.HOME)
        legacyExists -> LegacyWallpaperFallbackFileName
        else -> null
    }
}

internal fun WallpaperTarget.screen(keyguardLocked: Boolean): WallpaperScreen = when (this) {
    WallpaperTarget.LOCK -> WallpaperScreen.LOCK
    WallpaperTarget.HOME -> WallpaperScreen.HOME
    WallpaperTarget.BOTH -> if (keyguardLocked) WallpaperScreen.LOCK else WallpaperScreen.HOME
}

/**
 * Whether this destination may animate on the screen showing right now. A single-target engine the
 * system (re)shows on the other screen — lock inheriting the home wallpaper when it has none of its
 * own, or crossfades while unlocking — must stay still there instead of animating its version
 * everywhere; previews are exempt in the engine, which paints the picked version on purpose.
 */
internal fun WallpaperTarget.allowsScreen(keyguardLocked: Boolean): Boolean = when (this) {
    WallpaperTarget.LOCK -> keyguardLocked
    WallpaperTarget.HOME -> !keyguardLocked
    WallpaperTarget.BOTH -> true
}

/**
 * How the engine spends frames. [AMBIENT] runs a draw loop; [VIDEO] also runs a muted decoder into the
 * cover card; [FALLBACK] draws one still image (the user's chosen idle image, or the neutral base) and
 * stops: the loop never runs at 0 FPS, the surface simply keeps that frame.
 */
internal enum class WallpaperMode { IDLE, FALLBACK, STILL, AMBIENT, VIDEO }

/**
 * Everything the mode depends on. Playback state is deliberately absent: while the session is [active]
 * the wallpaper animates even when paused, and the in-app «Movimiento ambiental»/«Portadas animadas»
 * switches and the system reduced-motion setting do not gate the wallpaper (see the settings panel note).
 */
internal data class WallpaperInputs(
    val visible: Boolean,
    /** The playback service is alive (any song queued, playing or paused). */
    val active: Boolean,
    val hasCover: Boolean,
    val hasVideo: Boolean,
    /** The destination allows this screen (see [allowsScreen]); previews pass true. */
    val onTargetScreen: Boolean = true
)

internal fun wallpaperMode(input: WallpaperInputs): WallpaperMode = with(input) {
    when {
        !visible -> WallpaperMode.IDLE
        !onTargetScreen -> WallpaperMode.IDLE
        !active -> WallpaperMode.FALLBACK
        hasVideo -> WallpaperMode.VIDEO
        hasCover -> WallpaperMode.AMBIENT
        else -> WallpaperMode.STILL
    }
}

/**
 * Draw-rate presets picked in Ajustes → Fondo animado. [intervalNs] caps the drawn frames (also on
 * 90/120 Hz panels) and sits half a millisecond under the exact period: a nominal 16,666,667 ns at
 * 60 FPS is a hair above the real 60.000004 Hz vsync period, which would defer every other frame and
 * halve the rate. [delayMs] is the Choreographer repost delay after a drawn frame (25 ms at 30 FPS
 * lands on every second vsync of a 60 Hz panel, as before); [videoRate] caps the Motion decoder output.
 * The ambient phase always advances by real elapsed time, so the light moves at the same speed at
 * every preset — only the sampling changes.
 */
/** Public because [app.openfy.android.ui.OpenfyViewModel] exposes it in its wallpaper FPS flow. */
enum class WallpaperFps(val prefValue: Int, val intervalNs: Long, val delayMs: Long, val videoRate: Int) {
    SAVER(15, 66_166_667L, 50L, 15),
    NORMAL(30, 32_833_333L, 25L, 30),
    FLUID(60, 16_166_667L, 0L, 60);

    companion object {
        fun fromPref(value: Int?): WallpaperFps = entries.firstOrNull { it.prefValue == value } ?: NORMAL
    }
}
