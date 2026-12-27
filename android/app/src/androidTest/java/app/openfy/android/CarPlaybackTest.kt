package app.openfy.android

import android.app.SearchManager
import android.content.ComponentName
import android.content.Intent
import android.media.browse.MediaBrowser
import android.media.session.MediaController
import android.provider.MediaStore
import android.service.media.MediaBrowserService
import androidx.media3.session.MediaBrowser as Media3Browser
import androidx.media3.session.SessionToken
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.data.CollectionRules
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.Song
import app.openfy.android.playback.CarCatalog
import app.openfy.android.playback.PlaybackService
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.concurrent.TimeUnit

/** Exercise both browser protocols without a phone Activity or a network connection. */
@RunWith(AndroidJUnit4::class)
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class CarPlaybackTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val app get() = instrumentation.targetContext.applicationContext as OpenfyApplication

    private suspend fun children(browser: MediaBrowser, id: String): List<MediaBrowser.MediaItem> {
        val result = CompletableDeferred<List<MediaBrowser.MediaItem>>()
        withContext(Dispatchers.Main) {
            browser.subscribe(id, object : MediaBrowser.SubscriptionCallback() {
                override fun onChildrenLoaded(parentId: String, children: MutableList<MediaBrowser.MediaItem>) {
                    result.complete(children)
                }
                override fun onError(parentId: String) {
                    result.completeExceptionally(AssertionError("Cannot browse $parentId"))
                }
            })
        }
        return withTimeout(15_000) { result.await() }
    }

    private suspend fun waitFor(condition: () -> Boolean) = withContext(Dispatchers.Main) {
        withTimeout(25_000) { while (!condition()) delay(100) }
    }

    @Test fun browseSelectDuplicateAndPlayFromSearch() = runBlocking {
        val service = ComponentName(app, PlaybackService::class.java)
        val intent = Intent(MediaBrowserService.SERVICE_INTERFACE).setPackage(app.packageName)
        assertEquals(service.className, app.packageManager.resolveService(intent, 0)?.serviceInfo?.name)

        val file = File(app.cacheDir, "car-playback.m4a")
        instrumentation.context.assets.open("fixture.m4a").use { input ->
            file.outputStream().use { input.copyTo(it) }
        }
        val first = Song("local:car-a", "Ruta Boreal", "Openfy", source = "local", path = file.path, favorite = true)
        val second = first.copy(id = "local:car-b", title = "Ruta Austral", favorite = false)
        val playlist = PlaylistRow("test-car", "Prueba del coche",
            CollectionRules.encode(listOf(first.id, second.id, first.id, second.id)))
        val dao = app.database.library()
        dao.putSong(first)
        dao.putSong(second)
        dao.putPlaylist(playlist)

        val connected = CompletableDeferred<Unit>()
        val platform = withContext(Dispatchers.Main) {
            MediaBrowser(app, service, object : MediaBrowser.ConnectionCallback() {
                override fun onConnected() { connected.complete(Unit) }
                override fun onConnectionFailed() { connected.completeExceptionally(AssertionError("Connection failed")) }
            }, null).also { it.connect() }
        }
        withTimeout(20_000) { connected.await() }
        val future = withContext(Dispatchers.Main) {
            Media3Browser.Builder(app, SessionToken(app, service)).buildAsync()
        }
        val player = future.get(20, TimeUnit.SECONDS)
        try {
            val root = withContext(Dispatchers.Main) { platform.root }
            val menu = children(platform, root)
            assertEquals(listOf(CarCatalog.FAVORITES, CarCatalog.PLAYLISTS, CarCatalog.OFFLINE, CarCatalog.SONGS),
                menu.map { it.mediaId })
            assertTrue(menu.all { it.isBrowsable && !it.isPlayable && it.description.iconUri != null })
            assertTrue(children(platform, CarCatalog.FAVORITES).any { it.description.title == first.title })
            assertTrue(children(platform, CarCatalog.OFFLINE).any { it.description.title == second.title })
            val listId = CarCatalog.PLAYLIST + playlist.id
            assertTrue(children(platform, CarCatalog.PLAYLISTS).any { it.mediaId == listId })
            val entries = children(platform, listId)
            assertEquals(4, entries.size)
            assertTrue(entries.all { it.isPlayable && !it.isBrowsable })
            assertNotEquals(entries[0].mediaId, entries[2].mediaId)
            val transport = withContext(Dispatchers.Main) {
                assertFalse(player.playWhenReady)
                MediaController(app, platform.sessionToken).transportControls
            }
            transport.playFromMediaId(entries[2].mediaId!!, null)
            waitFor { player.mediaItemCount == 4 && player.currentMediaItemIndex == 2 &&
                player.currentMediaItem?.mediaId == first.id && player.isPlaying && player.currentPosition > 200 }
            transport.skipToNext()
            waitFor { player.currentMediaItemIndex == 3 && player.currentMediaItem?.mediaId == second.id }
            transport.pause()
            waitFor { !player.playWhenReady }

            val search = withContext(Dispatchers.Main) { player.search("ruta boreal", null) }
            assertEquals(0, search.get(10, TimeUnit.SECONDS).resultCode)
            val results = withContext(Dispatchers.Main) { player.getSearchResult("ruta boreal", 0, 10, null) }
            assertEquals(first.title, results.get(10, TimeUnit.SECONDS).value?.single()?.mediaMetadata?.title)
            transport.playFromSearch("ruta boreal", null)
            waitFor { player.isPlaying && player.mediaItemCount == 1 && player.currentMediaItem?.mediaId == first.id }

            // Some assistants launch the search intent instead of sending a session command.
            val voice = Intent(MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH).setPackage(app.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra(SearchManager.QUERY, "ruta austral")
            assertEquals(MainActivity::class.java.name, voice.resolveActivity(app.packageManager)?.className)
            app.startActivity(voice)
            waitFor { player.isPlaying && player.mediaItemCount == 1 && player.currentMediaItem?.mediaId == second.id }
        } finally {
            withContext(Dispatchers.Main) {
                player.pause()
                player.release()
                platform.disconnect()
            }
            dao.deletePlaylist(playlist.id)
        }
    }
}
