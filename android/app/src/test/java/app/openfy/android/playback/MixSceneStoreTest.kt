package app.openfy.android.playback

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MixSceneStoreTest {
    private val outgoing = MixSceneTrack(
        mediaId = "youtube:out1",
        title = "Outgoing Track",
        artist = "Artist A",
        artwork = "https://example.com/out.jpg",
        bpm = 124.0,
        camelot = "8A",
    )

    private val incoming = MixSceneTrack(
        mediaId = "youtube:in2",
        title = "Incoming Track",
        artist = "Artist B",
        artwork = "/storage/emulated/0/Music/in.jpg",
        bpm = 126.0,
        camelot = "8B",
    )

    @After
    fun tearDown() {
        MixSceneStore.clear()
        MixSceneStore.setMixesTransitions(false)
    }

    @Test
    fun generationIncrementsOnEveryStart() {
        val first = MixSceneStore.start(
            startElapsedMs = 1_000L,
            durationMs = 6_000L,
            mode = TransitionMode.Crossfade,
            planKind = TransitionKind.Crossfade,
            outgoing = outgoing,
            incoming = incoming,
        )
        val second = MixSceneStore.start(
            startElapsedMs = 10_000L,
            durationMs = 8_000L,
            mode = TransitionMode.Automix,
            planKind = TransitionKind.Beatmatch,
            outgoing = incoming,
            incoming = outgoing,
        )

        assertEquals(first.generation + 1L, second.generation)
        assertEquals(second, MixSceneStore.scene.value)
    }

    @Test
    fun elapsedSecClampsBelowZeroAndAboveDuration() {
        val started = MixSceneStore.start(
            startElapsedMs = 5_000L,
            durationMs = 4_500L,
            mode = TransitionMode.Automix,
            planKind = TransitionKind.Beatmatch,
            outgoing = outgoing,
            incoming = incoming,
        )

        assertEquals(0.0, started.elapsedSec(4_000L), 1e-9)
        assertEquals(0.0, started.elapsedSec(5_000L), 1e-9)
        assertEquals(1.25, started.elapsedSec(6_250L), 1e-9)
        assertEquals(4.5, started.elapsedSec(9_500L), 1e-9)
        assertEquals(4.5, started.elapsedSec(20_000L), 1e-9)
    }

    @Test
    fun clearSetsSceneToNull() {
        MixSceneStore.start(
            startElapsedMs = 2_000L,
            durationMs = 3_000L,
            mode = TransitionMode.Crossfade,
            planKind = TransitionKind.Fade,
            outgoing = outgoing,
            incoming = incoming,
        )
        assertEquals(outgoing, MixSceneStore.scene.value?.outgoing)

        MixSceneStore.clear()
        assertNull(MixSceneStore.scene.value)
    }

    @Test
    fun durationSecReflectsDurationMs() {
        val normal = MixSceneStart(
            generation = 1L,
            startElapsedMs = 0L,
            durationMs = 6_500L,
            mode = TransitionMode.Crossfade,
            planKind = TransitionKind.Crossfade,
            outgoing = outgoing,
            incoming = incoming,
        )
        assertEquals(6.5, normal.durationSec, 1e-9)

        val zero = normal.copy(durationMs = 0L)
        assertEquals(0.0, zero.durationSec, 1e-9)
        assertEquals(0.0, zero.elapsedSec(500L), 1e-9)
    }

    @Test
    fun mixesTransitionsUpdatesStateFlow() {
        MixSceneStore.setMixesTransitions(true)
        assertTrue(MixSceneStore.mixesTransitions.value)

        MixSceneStore.setMixesTransitions(false)
        assertFalse(MixSceneStore.mixesTransitions.value)
    }
}
