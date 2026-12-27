package app.openfy.android.ui

import app.openfy.android.data.ListeningRow
import app.openfy.android.data.Song

internal enum class RankingFacet { Songs, Artists, Albums }

internal data class RankedGroup(
    val key: String,
    val title: String,
    val subtitle: String,
    val artwork: String?,
    val plays: Int,
    val listenedMs: Long,
    /** YouTube id of the artist or album, or null when it only exists in the library. */
    val remoteId: String?,
    val songs: List<Song>,
)

/** Groups by main artist name, ignoring case. */
internal fun rankArtists(songs: List<Song>, stats: Map<String, List<ListeningRow>>, byMinutes: Boolean): List<RankedGroup> =
    rankGroups(songs, stats, byMinutes, key = { it.motionArtist().trim().lowercase().ifEmpty { null } }) { key, group ->
        val first = group.first()
        val name = first.motionArtist().trim()
        RankedGroup(key, name, "", group.firstNotNullOfOrNull { it.artwork }, 0, 0,
            group.firstNotNullOfOrNull { it.artistId?.takeIf(String::isNotBlank) }, group)
    }

/** Groups by album id, or by title and main artist when there is none. */
internal fun rankAlbums(songs: List<Song>, stats: Map<String, List<ListeningRow>>, byMinutes: Boolean): List<RankedGroup> =
    rankGroups(songs, stats, byMinutes, key = { song ->
        if (song.album.isBlank()) null
        else song.albumId?.takeIf(String::isNotBlank) ?: "${song.album.trim()}|${song.motionArtist()}".lowercase()
    }) { key, group ->
        val first = group.first()
        RankedGroup(key, first.album.trim(), first.motionArtist(), group.firstNotNullOfOrNull { it.artwork }, 0, 0,
            first.albumId?.takeIf(String::isNotBlank), group)
    }

private fun rankGroups(
    songs: List<Song>,
    stats: Map<String, List<ListeningRow>>,
    byMinutes: Boolean,
    key: (Song) -> String?,
    build: (String, List<Song>) -> RankedGroup,
): List<RankedGroup> {
    val groups = linkedMapOf<String, MutableList<Song>>()
    songs.forEach { song -> key(song)?.let { groups.getOrPut(it) { mutableListOf() }.add(song) } }
    val ranked = groups.map { (id, group) ->
        val rows = group.flatMap { stats[it.id].orEmpty() }
        build(id, group).copy(plays = rows.sumOf { it.plays }, listenedMs = rows.sumOf { it.listenedMs })
    }
    val byPlays = compareByDescending<RankedGroup> { it.plays }.thenByDescending { it.listenedMs }.thenBy { it.key }
    return ranked.sortedWith(if (byMinutes) compareByDescending<RankedGroup> { it.listenedMs }.then(byPlays) else byPlays)
}
