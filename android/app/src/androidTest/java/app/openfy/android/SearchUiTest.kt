package app.openfy.android

import android.graphics.Bitmap
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.Song
import app.openfy.android.ui.LanguagePref
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.SearchBucket
import app.openfy.android.ui.SearchBucketStatus
import app.openfy.android.ui.SearchState
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File

class SearchUiTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun song(id: String, title: String, artist: String = "Bad Bunny") = Song(
        id = id,
        title = title,
        artist = artist,
        album = "Un Verano Sin Ti",
        duration = 200_000L,
        artwork = null,
        metadata = "{}",
    )

    private fun artistCard(id: String, name: String) = buildJsonObject {
        put("id", id)
        put("name", name)
    }

    private fun albumCard(id: String, title: String, artist: String = "Bad Bunny") = buildJsonObject {
        put("id", id)
        put("title", title)
        put("year", 2022)
        put("artists", buildJsonArray { add(buildJsonObject { put("name", artist) }) })
    }

    private fun capture(name: String) {
        compose.waitForIdle()
        val directory = File(compose.activity.filesDir, "qa").apply { mkdirs() }
        InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot().let { bitmap ->
            File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }

    @Test fun artistsStillScrollAfterReversingDetailTransition() {
        val model = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val artists = List(24) { artistCard("UC" + it.toString().padStart(22, '0'), "Artist $it") }
        compose.runOnIdle {
            model.selectTab(1)
            model.search.value = SearchState(
                query = "artist",
                kind = "artists",
                artistBucket = SearchBucket(items = artists, status = SearchBucketStatus.Success),
            )
        }
        try {
            compose.onNodeWithText("Artist 0").assertIsDisplayed()
            // Reverse the navigation before AnimatedContent has disposed the search list.
            compose.mainClock.autoAdvance = false
            compose.runOnUiThread { model.openLocal("artist", "fixture", "Artist detail", emptyList()) }
            compose.mainClock.advanceTimeBy(96)
            compose.waitForIdle()
            compose.onAllNodesWithText("Artist detail").onFirst().assertExists()
            compose.runOnUiThread { assertTrue(model.back()) }
            compose.mainClock.autoAdvance = true
            compose.waitForIdle()
            // A real drag has to cross a row boundary. A request to scroll by index
            // would bypass touch handling and could hide a stale layout reference.
            val list = compose.onAllNodes(hasScrollToIndexAction()).onFirst()
            fun scrollPosition() = list.fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange].value()
            repeat(2) {
                val before = scrollPosition()
                list.performTouchInput {
                    down(Offset(width * 0.3f, height * 0.75f))
                    repeat(25) { moveBy(Offset(0f, -height * 0.018f), delayMillis = 16) }
                    advanceEventTime(150)
                    up()
                }
                compose.waitForIdle()
                val after = scrollPosition()
                assertTrue("Artists stuck after back: $before -> $after", after > before)
            }
            compose.onNodeWithText("Artist 0").assertIsNotDisplayed()
        } finally {
            compose.mainClock.autoAdvance = true
            compose.runOnIdle {
                model.selectTab(0)
                model.search.value = SearchState()
            }
        }
    }

    @Test fun allCategoryOverviewMatchesWebAndNativeLogic() {
        val app = compose.activity.application as OpenfyApplication
        val model = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val previousLanguage = runBlocking { app.themePreferences.data.first()[LanguagePref] }
        runBlocking { app.themePreferences.edit { it[LanguagePref] = LocaleEsMx } }
        compose.waitForIdle()
        try {
            compose.runOnIdle {
                model.selectTab(1)
                model.search.value = SearchState()
            }
            compose.onNode(hasText("Todo") and isSelected()).assertIsDisplayed()
            compose.onNode(hasText("Canciones") and hasClickAction()).assertIsDisplayed()
            compose.onNode(hasText("Artistas") and hasClickAction()).assertIsDisplayed()
            compose.onNode(hasText("Álbumes") and hasClickAction()).assertIsDisplayed()

            val songs = listOf(
                song("youtube:s1", "Tití Me Preguntó"),
                song("youtube:s2", "Moscow Mule"),
                song("youtube:s3", "Efecto"),
                song("youtube:s4", "Ojitos Lindos"),
                song("youtube:s5", "Quinta Canción Oculta En Todo"),
            )
            val artists = listOf(
                artistCard("UC1234567890123456789012", "Bad Bunny"),
                artistCard("UC2234567890123456789012", "Rauw Alejandro"),
            )
            val albums = listOf(
                albumCard("MPR1", "Un Verano Sin Ti"),
                albumCard("MPR2", "NADIE SABE LO QUE VA A PASAR MAÑANA"),
            )

            compose.runOnIdle {
                model.search.value = SearchState(
                    query = "bad bunny",
                    kind = "all",
                    songBucket = SearchBucket(items = songs, status = SearchBucketStatus.Success),
                    artistBucket = SearchBucket(items = artists, status = SearchBucketStatus.Success),
                    albumBucket = SearchBucket(items = albums, status = SearchBucketStatus.Success),
                )
            }
            compose.onNodeWithText("Resultado más relevante").assertIsDisplayed()
            compose.onNodeWithContentDescription("Reproducir Bad Bunny").assertIsDisplayed()
            compose.onNodeWithText("Ver todas").assertIsDisplayed()
            compose.onNodeWithText("Tití Me Preguntó").assertIsDisplayed()
            compose.onAllNodesWithText("Quinta Canción Oculta En Todo").assertCountEquals(0)
            capture("search-todo-top")
            compose.onAllNodes(hasScrollToIndexAction()).onFirst().performScrollToNode(hasText("Rauw Alejandro"))
            compose.onNodeWithText("Rauw Alejandro").assertIsDisplayed()
            compose.onAllNodes(hasScrollToIndexAction()).onFirst().performScrollToNode(hasText("Un Verano Sin Ti"))
            compose.onNodeWithText("Un Verano Sin Ti").assertIsDisplayed()
            capture("search-todo-bottom")

            // Switching via "Ver todas" shows the full songs list without re-searching.
            compose.onAllNodes(hasScrollToIndexAction()).onFirst().performScrollToIndex(0)
            compose.onNodeWithText("Ver todas").performClick()
            compose.waitForIdle()
            assertEquals("songs", model.search.value.kind)
            compose.onNode(hasText("Canciones") and isSelected()).assertIsDisplayed()
            compose.onAllNodesWithText("Resultado más relevante").assertCountEquals(0)
            compose.onAllNodes(hasScrollToIndexAction()).onFirst().performScrollToNode(hasText("Quinta Canción Oculta En Todo"))
            compose.onNodeWithText("Quinta Canción Oculta En Todo").assertIsDisplayed()

            // Independent bucket failure keeps other categories intact in "Todo".
            compose.runOnIdle {
                model.search.value = SearchState(
                    query = "bad bunny",
                    kind = "all",
                    songBucket = SearchBucket(items = songs, status = SearchBucketStatus.Success),
                    artistBucket = SearchBucket(status = SearchBucketStatus.Error, error = "No se pudo cargar la búsqueda. Puedes reintentar."),
                    albumBucket = SearchBucket(items = albums, status = SearchBucketStatus.Success),
                )
            }
            compose.onNodeWithText("Resultado más relevante").assertIsDisplayed()
            compose.onAllNodesWithText("Tití Me Preguntó").onFirst().assertIsDisplayed()
            compose.onAllNodes(hasScrollToIndexAction()).onFirst().performScrollToNode(hasText("Reintentar"))
            compose.onNodeWithText("Reintentar").assertIsDisplayed()

            // Clearing query resets category back to "Todo".
            compose.runOnIdle { model.selectSearchCategory("albums") }
            compose.onNodeWithContentDescription("Limpiar búsqueda").performClick()
            compose.waitForIdle()
            assertEquals("all", model.search.value.kind)
            compose.onNode(hasText("Todo") and isSelected()).assertIsDisplayed()
        } finally {
            compose.runOnIdle {
                model.selectTab(0)
                model.search.value = SearchState()
            }
            runBlocking {
                app.themePreferences.edit {
                    if (previousLanguage == null) it.remove(LanguagePref) else it[LanguagePref] = previousLanguage
                }
            }
        }
    }
}
