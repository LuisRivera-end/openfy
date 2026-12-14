package app.openfy.android.playback

/**
 * Process-wide summary of the session, for surfaces that run outside the UI (the live wallpaper).
 * [PlaybackService] publishes it; readers never connect a controller, so they never start the service.
 * [active] means the service is alive: the wallpaper animates while active even when paused, and falls
 * back to its still image once [PlaybackService.onDestroy] clears it. Swiping the app away from Recents
 * always stops the service ([PlaybackService.onTaskRemoved]), sounding or paused, so it closes either way.
 */
internal data class NowPlaying(val songId: String? = null, val playing: Boolean = false, val active: Boolean = false)
