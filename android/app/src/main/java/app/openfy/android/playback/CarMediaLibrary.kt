package app.openfy.android.playback

import android.content.Context
import androidx.core.net.toUri
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaConstants
import androidx.media3.session.MediaLibraryService.LibraryParams
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSession.ControllerInfo
import androidx.media3.session.MediaSession.MediaItemsWithStartPosition
import androidx.media3.session.SessionError
import androidx.room.withTransaction
import app.openfy.android.R
import app.openfy.android.data.LibraryDatabase
import app.openfy.android.data.Song
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.takeWhile
import kotlinx.coroutines.withContext

/** Android Auto and Media3 share one session. Only local database records can become audio sources. */
@androidx.annotation.OptIn(UnstableApi::class)
internal open class CarMediaLibrary(
    private val context: Context,
    private val database: LibraryDatabase,
    private val scope: CoroutineScope,
    private val awaitRestore: suspend () -> Unit,
    private val onCarQueue: (List<MediaItem>) -> Unit,
) : MediaLibrarySession.Callback {
    private val root = folder(CarCatalog.ROOT, "Openfy")
    private val folders = listOf(
        folder(CarCatalog.FAVORITES, context.getString(R.string.car_favorites), R.drawable.ic_car_favorites),
        folder(CarCatalog.PLAYLISTS, context.getString(R.string.car_playlists), R.drawable.ic_car_playlists),
        folder(CarCatalog.OFFLINE, context.getString(R.string.car_offline), R.drawable.ic_car_offline),
        folder(CarCatalog.SONGS, context.getString(R.string.car_songs), R.drawable.ic_car_songs),
    )
    private val subscriptions = mutableSetOf<String>()
    private var observation: Job? = null

    private fun folder(id: String, title: String, icon: Int? = null) = MediaItem.Builder()
        .setMediaId(id)
        .setMediaMetadata(MediaMetadata.Builder()
            .setTitle(title)
            .setMediaType(MediaMetadata.MEDIA_TYPE_FOLDER_MIXED)
            .setIsBrowsable(true).setIsPlayable(false)
            .setArtworkUri(icon?.let { "android.resource://${context.packageName}/$it".toUri() })
            .build())
        .build()

    private fun track(id: String, song: Song) = MediaItem.Builder()
        .setMediaId(id)
        .setMediaMetadata(MediaMetadata.Builder()
            .setTitle(song.title).setArtist(song.artist).setAlbumTitle(song.album)
            .setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC)
            .setIsBrowsable(false).setIsPlayable(true)
            .build())
        .build()

    private fun <T : Any> future(block: suspend () -> T): ListenableFuture<T> {
        val result = SettableFuture.create<T>()
        val job = scope.launch {
            try {
                result.set(block())
            } catch (error: Exception) {
                result.setException(error)
            }
        }
        job.invokeOnCompletion { if (it != null) result.cancel(false) }
        result.addListener({ if (result.isCancelled) job.cancel() }, { it.run() })
        return result
    }

    private suspend fun catalog(): CarCatalog = database.withTransaction {
        val dao = database.library()
        CarCatalog(dao.songs(), dao.playlists().sortedBy { it.name.lowercase() })
    }

    // Legacy MediaBrowser blocks on the root result. Do not wait for Room or restoration here.
    override fun onGetLibraryRoot(session: MediaLibrarySession, browser: ControllerInfo, params: LibraryParams?) =
        Futures.immediateFuture(LibraryResult.ofItem(root, params))

    override fun onGetItem(session: MediaLibrarySession, browser: ControllerInfo, mediaId: String) = future {
        val item = when {
            mediaId == root.mediaId -> root
            mediaId.startsWith(CarCatalog.PLAYLIST) -> database.library().playlist(mediaId.removePrefix(CarCatalog.PLAYLIST))
                ?.let { folder(mediaId, it.name) }
            mediaId.startsWith(CarCatalog.TRACK) -> withContext(Dispatchers.Default) {
                catalog().resolve(mediaId)?.let { track(mediaId, it.songs[it.index]) }
            }
            mediaId.startsWith(RANGE) -> range(mediaId)?.let { (offset, _) -> folder(mediaId, "${offset + 1}…") }
            else -> folders.find { it.mediaId == mediaId }
        }
        if (item == null) LibraryResult.ofError(SessionError.ERROR_BAD_VALUE) else LibraryResult.ofItem(item, null)
    }

    override fun onSubscribe(
        session: MediaLibrarySession, browser: ControllerInfo, parentId: String, params: LibraryParams?,
    ): ListenableFuture<LibraryResult<Void>> {
        subscriptions.add(parentId)
        if (observation == null) observation = scope.launch {
            database.invalidationTracker.createFlow("songs", "playlists", emitInitialState = false).takeWhile {
                subscriptions.removeAll { session.getSubscribedControllers(it).isEmpty() }
                subscriptions.isNotEmpty()
            }.collect {
                subscriptions.forEach { session.notifyChildrenChanged(it, Int.MAX_VALUE, null) }
            }
            observation = null
        }
        return super.onSubscribe(session, browser, parentId, params)
    }

    override fun onGetChildren(
        session: MediaLibrarySession, browser: ControllerInfo, parentId: String, page: Int, pageSize: Int,
        params: LibraryParams?,
    ) = future {
        val items = if (parentId == root.mediaId) {
            val limit = browser.connectionHints.getInt(MediaConstants.EXTRAS_KEY_ROOT_CHILDREN_LIMIT, folders.size)
            CarCatalog.page(limit.coerceIn(1, folders.size), page, pageSize).map { folders[it] }
        } else withContext(Dispatchers.Default) {
            val chunk = range(parentId)
            val parent = chunk?.second ?: parentId
            if (parent == CarCatalog.PLAYLISTS) {
                val lists = database.library().playlists().sortedBy { it.name.lowercase() }
                browse(parent, lists.size, chunk?.first, page, pageSize) {
                    folder(CarCatalog.PLAYLIST + lists[it].id, lists[it].name)
                }
            } else {
                val songs = catalog().songs(parent)
                browse(parent, songs.size, chunk?.first, page, pageSize) {
                    track(CarCatalog.Entry(parent, it, songs[it].id).id, songs[it])
                }
            }
        }
        LibraryResult.ofItemList(items, params)
    }

    // The platform browser often requests the entire collection in one Binder transaction.
    private fun browse(
        parent: String, count: Int, offset: Int?, page: Int, size: Int, row: (Int) -> MediaItem,
    ): List<MediaItem> {
        if (offset == null && size == Int.MAX_VALUE && count > GROUP_SIZE) {
            if (page != 0) return emptyList()
            return (0 until count step GROUP_SIZE).map {
                folder("$RANGE$it/$parent", "${it + 1} – ${minOf(it + GROUP_SIZE, count)}")
            }
        }
        val start = offset ?: 0
        val length = if (offset == null) count else minOf(GROUP_SIZE, count - start)
        return CarCatalog.page(length, page, size).map { row(start + it) }
    }

    private fun range(id: String): Pair<Int, String>? {
        if (!id.startsWith(RANGE)) return null
        val parts = id.removePrefix(RANGE).split('/', limit = 2)
        val offset = parts[0].toIntOrNull()?.takeIf { it >= 0 && it % GROUP_SIZE == 0 } ?: return null
        return offset to (parts.getOrNull(1) ?: return null)
    }

    override fun onSearch(session: MediaLibrarySession, browser: ControllerInfo, query: String, params: LibraryParams?) =
        future {
            val count = withContext(Dispatchers.Default) { catalog().songs(CarCatalog.SEARCH + query).size }
            session.notifySearchResultChanged(browser, query, count, params)
            LibraryResult.ofVoid(params)
        }

    override fun onGetSearchResult(
        session: MediaLibrarySession, browser: ControllerInfo, query: String, page: Int, pageSize: Int,
        params: LibraryParams?,
    ) = future {
        withContext(Dispatchers.Default) {
            val parent = CarCatalog.SEARCH + query
            val songs = catalog().songs(parent)
            val indices = CarCatalog.page(songs.size, page, pageSize)
            val results = (if (pageSize == Int.MAX_VALUE) indices.take(GROUP_SIZE) else indices).map {
                track(CarCatalog.Entry(parent, it, songs[it].id).id, songs[it])
            }
            LibraryResult.ofItemList(results, params)
        }
    }

    override fun onSetMediaItems(
        mediaSession: MediaSession, controller: ControllerInfo, mediaItems: List<MediaItem>,
        startIndex: Int, startPositionMs: Long,
    ): ListenableFuture<MediaItemsWithStartPosition> {
        val item = mediaItems.singleOrNull()
        val query = item?.requestMetadata?.searchQuery
        if (item == null || (query == null && !item.mediaId.startsWith(CarCatalog.TRACK))) {
            return super.onSetMediaItems(mediaSession, controller, mediaItems, startIndex, startPositionMs)
        }
        return future {
            awaitRestore()
            val result = withContext(Dispatchers.Default) {
                val library = catalog()
                val selection = if (query != null) {
                    CarCatalog.Selection(library.songs(CarCatalog.SEARCH + query), 0)
                } else requireNotNull(library.resolve(item.mediaId))
                require(selection.songs.isNotEmpty())
                val queue = selection.songs.map { PlaybackService.mediaItem(it, allowCounterpart = false) }
                MediaItemsWithStartPosition(queue, selection.index, startPositionMs)
            }
            onCarQueue(result.mediaItems)
            result
        }
    }

    override fun onPlaybackResumption(mediaSession: MediaSession, controller: ControllerInfo, isForPlayback: Boolean) =
        future {
            awaitRestore()
            val player = mediaSession.player
            if (player.mediaItemCount > 0) {
                MediaItemsWithStartPosition(List(player.mediaItemCount) { player.getMediaItemAt(it) },
                    player.currentMediaItemIndex, player.currentPosition)
            } else withContext(Dispatchers.Default) {
                require(isForPlayback)
                val songs = catalog().songs(CarCatalog.SONGS)
                require(songs.isNotEmpty())
                MediaItemsWithStartPosition(songs.map { PlaybackService.mediaItem(it, allowCounterpart = false) },
                    0, C.TIME_UNSET)
            }
        }

    private companion object {
        const val RANGE = "car/range/"
        const val GROUP_SIZE = 100
    }
}
