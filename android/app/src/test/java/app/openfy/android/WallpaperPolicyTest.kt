package app.openfy.android

import app.openfy.android.ui.MotionVideo
import app.openfy.android.ui.MotionRepository
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class WallpaperPolicyTest {
    @Test fun portraitUsesSeparateCacheAndNeverReplacesPlayerArtwork() {
        assertNotEquals(MotionRepository.key("A", "Album"), MotionRepository.wallpaperKey("A", "Album"))
        assertEquals(listOf("motionDetailTall", "motionTallVideo3x4", "motionDetailSquare", "motionSquareVideo1x1"),
            MotionRepository.albumVideoFields(true))
        assertEquals(listOf("motionDetailSquare", "motionSquareVideo1x1"), MotionRepository.albumVideoFields(false))
        assertEquals(true, MotionRepository.isPortrait(1080, 1440))
        assertEquals(true, MotionRepository.isPortrait(664, 886))
        assertEquals(false, MotionRepository.isPortrait(720, 720))
        assertEquals(false, MotionRepository.isPortrait(720, 1280))
    }

    @Test fun portraitFitsTallAndLandscapeSurfacesWithoutCropping() {
        assertArrayEquals(floatArrayOf(0f, 432f, 1080f, 1872f),
            WallpaperScene.portraitBounds(1080, 1440, 1080, 2400), 0.01f)
        assertArrayEquals(floatArrayOf(795f, 0f, 1605f, 1080f),
            WallpaperScene.portraitBounds(720, 960, 2400, 1080), 0.01f)
        assertEquals(1080 to 1440, WallpaperVideoBridge.bridgeSize(MotionVideo("https://x", 1080, 1440), 2400))
    }

    private val activeWithCover = WallpaperInputs(visible = true, active = true, hasCover = true, hasVideo = false)

    @Test fun liveFlagsWinOverTheStoredDescription() {
        assertEquals(WallpaperTarget.LOCK, WallpaperTarget.resolve(WallpaperTarget.FlagLock, WallpaperTarget.HOME))
        assertEquals(WallpaperTarget.HOME, WallpaperTarget.resolve(WallpaperTarget.FlagSystem, null))
        assertEquals(WallpaperTarget.BOTH, WallpaperTarget.resolve(3, WallpaperTarget.LOCK))
        assertEquals(WallpaperTarget.LOCK, WallpaperTarget.resolve(null, WallpaperTarget.LOCK))
        assertEquals(WallpaperTarget.LOCK, WallpaperTarget.resolve(0, WallpaperTarget.LOCK))
        assertEquals(WallpaperTarget.BOTH, WallpaperTarget.resolve(null, null))
        assertEquals(WallpaperTarget.HOME, WallpaperTarget.of("home"))
        assertEquals(null, WallpaperTarget.of("other"))
    }

    @Test fun sharedWallpaperFollowsTheKeyguard() {
        assertEquals(WallpaperScreen.LOCK, WallpaperTarget.BOTH.screen(keyguardLocked = true))
        assertEquals(WallpaperScreen.HOME, WallpaperTarget.BOTH.screen(keyguardLocked = false))
        assertEquals(WallpaperScreen.LOCK, WallpaperTarget.LOCK.screen(keyguardLocked = false))
        assertEquals(WallpaperScreen.HOME, WallpaperTarget.HOME.screen(keyguardLocked = true))
    }

    @Test fun singleTargetAllowsOnlyItsOwnScreen() {
        assertEquals(true, WallpaperTarget.BOTH.allowsScreen(keyguardLocked = true))
        assertEquals(true, WallpaperTarget.BOTH.allowsScreen(keyguardLocked = false))
        assertEquals(true, WallpaperTarget.LOCK.allowsScreen(keyguardLocked = true))
        assertEquals(false, WallpaperTarget.LOCK.allowsScreen(keyguardLocked = false))
        assertEquals(false, WallpaperTarget.HOME.allowsScreen(keyguardLocked = true))
        assertEquals(true, WallpaperTarget.HOME.allowsScreen(keyguardLocked = false))
        // Off its destination screen the engine stays idle: no animation loop, decoder or fallback frame.
        assertEquals(WallpaperMode.IDLE, wallpaperMode(activeWithCover.copy(onTargetScreen = false)))
        assertEquals(WallpaperMode.IDLE, wallpaperMode(activeWithCover.copy(hasVideo = true, onTargetScreen = false)))
        assertEquals(WallpaperMode.IDLE, wallpaperMode(activeWithCover.copy(active = false, onTargetScreen = false)))
    }

    @Test fun animatesWhileTheSessionIsActiveEvenWithoutACoverYet() {
        // The inputs carry no playing flag on purpose: an active (even paused) session with a
        // cover animates, and only invisibility or a dead session stops it.
        assertEquals(WallpaperMode.AMBIENT, wallpaperMode(activeWithCover))
        assertEquals(WallpaperMode.IDLE, wallpaperMode(activeWithCover.copy(visible = false)))
        assertEquals(WallpaperMode.STILL, wallpaperMode(activeWithCover.copy(hasCover = false)))
    }

    @Test fun motionCoverPlaysWhileActiveAndYieldsToTheFallbackWhenTheSessionEnds() {
        val withVideo = activeWithCover.copy(hasVideo = true)
        assertEquals(WallpaperMode.VIDEO, wallpaperMode(withVideo))
        // No session (app closed / service destroyed / queue cleared): static fallback, whatever is cached.
        assertEquals(WallpaperMode.FALLBACK, wallpaperMode(activeWithCover.copy(active = false)))
        assertEquals(WallpaperMode.FALLBACK, wallpaperMode(withVideo.copy(active = false)))
        // Invisible beats everything: the system is not drawing this engine at all.
        assertEquals(WallpaperMode.IDLE, wallpaperMode(withVideo.copy(visible = false, active = false)))
    }

    @Test fun performancePresetsFallBackToNormalAndShrinkAsTheySpeedUp() {
        assertEquals(WallpaperFps.NORMAL, WallpaperFps.fromPref(null))
        assertEquals(WallpaperFps.NORMAL, WallpaperFps.fromPref(24))
        assertEquals(WallpaperFps.SAVER, WallpaperFps.fromPref(15))
        assertEquals(WallpaperFps.NORMAL, WallpaperFps.fromPref(30))
        assertEquals(WallpaperFps.FLUID, WallpaperFps.fromPref(60))
        assertEquals(15, WallpaperFps.SAVER.prefValue)
        assertEquals(60, WallpaperFps.FLUID.prefValue)
        // Faster preset = shorter frame interval, no longer repost delay, higher video cap.
        assertEquals(true, WallpaperFps.SAVER.intervalNs > WallpaperFps.NORMAL.intervalNs)
        assertEquals(true, WallpaperFps.NORMAL.intervalNs > WallpaperFps.FLUID.intervalNs)
        assertEquals(true, WallpaperFps.SAVER.delayMs > WallpaperFps.NORMAL.delayMs)
        assertEquals(true, WallpaperFps.NORMAL.delayMs > WallpaperFps.FLUID.delayMs)
        assertEquals(15, WallpaperFps.SAVER.videoRate)
        assertEquals(30, WallpaperFps.NORMAL.videoRate)
        assertEquals(60, WallpaperFps.FLUID.videoRate)
    }

    @Test fun fallbackImageIsPerScreenWithTheLegacyOneSharedUntilSplit() {
        assertEquals("fallback-lock.jpg", wallpaperFallbackFileName(WallpaperScreen.LOCK))
        assertEquals("fallback-home.jpg", wallpaperFallbackFileName(WallpaperScreen.HOME))
        // Each screen prefers its own file; the other screen's image never leaks across.
        assertEquals("fallback-lock.jpg", resolveWallpaperFallbackFileName(
            WallpaperScreen.LOCK, lockExists = true, homeExists = true, legacyExists = true))
        assertEquals("fallback-home.jpg", resolveWallpaperFallbackFileName(
            WallpaperScreen.HOME, lockExists = true, homeExists = true, legacyExists = true))
        assertEquals(null, resolveWallpaperFallbackFileName(
            WallpaperScreen.LOCK, lockExists = false, homeExists = true, legacyExists = false))
        assertEquals(null, resolveWallpaperFallbackFileName(
            WallpaperScreen.HOME, lockExists = true, homeExists = false, legacyExists = false))
        // Before the split, the single legacy image seeds both screens.
        assertEquals("fallback.jpg", resolveWallpaperFallbackFileName(
            WallpaperScreen.LOCK, lockExists = false, homeExists = false, legacyExists = true))
        assertEquals("fallback.jpg", resolveWallpaperFallbackFileName(
            WallpaperScreen.HOME, lockExists = false, homeExists = false, legacyExists = true))
        // Nothing stored: the neutral base.
        assertEquals(null, resolveWallpaperFallbackFileName(
            WallpaperScreen.LOCK, lockExists = false, homeExists = false, legacyExists = false))
        assertEquals(null, resolveWallpaperFallbackFileName(
            WallpaperScreen.HOME, lockExists = false, homeExists = false, legacyExists = false))
    }

    @Test fun fallbackCropMatchesTheSurfaceAspect() {
        // 4000x3000 photo on a 1080x2400 surface: crop the sides, keep full height.
        val wide = WallpaperScene.fullBleedCrop(4000, 3000, 1080, 2400)
        assertEquals(3000 * 1080 / 2400, wide[2] - wide[0])
        assertEquals(3000, wide[3] - wide[1])
        assertEquals((4000 - (wide[2] - wide[0])) / 2, wide[0])
        assertEquals(0, wide[1])
        // Tall photo on a wide surface: crop top/bottom instead.
        val tall = WallpaperScene.fullBleedCrop(1000, 4000, 2400, 1080)
        assertEquals(1000, tall[2] - tall[0])
        assertEquals(1000 * 1080 / 2400, tall[3] - tall[1])
        assertEquals(0, tall[0])
    }

    @Test fun videoBridgeSizesKeepEvenDimensionsAndAspectRatio() {
        assertEquals(720 to 720, WallpaperVideoBridge.bridgeSize(MotionVideo("https://x", 1080, 1080), 720))
        assertEquals(720 to 720, WallpaperVideoBridge.bridgeSize(MotionVideo("https://x", 720, 720), 900))
        assertEquals(900 to 506, WallpaperVideoBridge.bridgeSize(MotionVideo("https://x", 1920, 1080), 900))
        assertEquals(512 to 512, WallpaperVideoBridge.bridgeSize(MotionVideo("https://x", 0, 0), 513))
    }
}
