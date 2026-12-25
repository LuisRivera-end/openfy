package app.openfy.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.RecentContext
import app.openfy.android.data.Song
import app.openfy.android.recap.RecapPeriod
import app.openfy.android.recap.collectCoverUrls
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

// Retain the existing scaffold call during the parallel screen changes.
@Suppress("UNUSED_PARAMETER")
internal fun LazyListScope.homeItems(
    vm: OpenfyViewModel,
    listening: List<ListeningRow>,
    recents: List<RecentContext>,
    songMap: Map<String, Song>,
    currentId: String?,
    stats: Map<String, List<ListeningRow>>,
    period: String,
    onPeriod: (String) -> Unit,
    suggestions: List<Song>,
    releases: List<JsonObject>,
    importFiles: () -> Unit,
    onSongActions: (Song) -> Unit,
) {
    val library = vm.library.value
    val hasFavorites = songMap.values.any { it.favorite }
    val playlists = library.homePlaylists
    val quick = quickAccess(hasFavorites, recents, playlists)
    if (quick.isNotEmpty()) {
        item(key = "home:quick-access", contentType = "home-grid") {
            HomeQuickAccess(quick, vm::openRecent)
        }
    }

    val year = homeYear()
    val collections = (listOfNotNull(homeFavorites.takeIf { hasFavorites }) + playlists).take(12)
    val shownRecents = homeRecents(recents, collections)
    val currentReleases = distinctReleases(currentYearReleases(releases, year), shownRecents, library.recentSongs,
        quick = if (suggestions.isEmpty()) quick else emptyList())
    item(key = "home:suggestions", contentType = "home-suggestions") {
        val loading by vm.recommendationsLoading.collectAsStateWithLifecycle()
        val failed by vm.recommendationsFailed.collectAsStateWithLifecycle()
        val homeRecapPeriod by vm.homeRecapPeriod.collectAsStateWithLifecycle()
        val homeRecapSummary by vm.homeRecapSummary.collectAsStateWithLifecycle()
        val recapSeenIds by vm.recapSeenIds.collectAsStateWithLifecycle()
        val homeRecapCovers = androidx.compose.runtime.remember(homeRecapSummary) {
            collectCoverUrls(homeRecapSummary, 512, 4)
        }
        val homeRecapSeen = homeRecapPeriod?.id?.let { it in recapSeenIds } ?: false
        if (suggestions.isNotEmpty() || loading || failed || homeRecapPeriod != null) {
            HomeSuggestions(
                songs = suggestions,
                currentId = currentId,
                loading = loading,
                failed = failed,
                followsQuickAccess = quick.isNotEmpty(),
                homeRecapPeriod = homeRecapPeriod,
                homeRecapCovers = homeRecapCovers,
                homeRecapSeen = homeRecapSeen,
                onOpenRecap = { homeRecapPeriod?.let { vm.openRecap(it.id) } },
                refresh = { vm.discover(force = true) },
                play = { vm.play(it, suggestions) },
                onSongActions = onSongActions,
            )
        }
        if (library.ready && songMap.isEmpty() && recents.isEmpty() && suggestions.isEmpty() &&
            currentReleases.isEmpty() && collections.isEmpty() && !loading && homeRecapPeriod == null
        ) {
            HomeEmpty(search = { vm.selectTab(1) }, importFiles = importFiles)
        }
    }

    if (currentReleases.isNotEmpty()) {
        item(key = "home:releases", contentType = "home-shelf") {
            HomeShelf(uiText("home.releasesOfYear", "year" to year)) {
                items(currentReleases, key = { requireNotNull(it.homeAlbumId) }, contentType = { "album" }) { album ->
                    val id = requireNotNull(album.homeAlbumId)
                    val title = (album["title"] as? JsonPrimitive)?.contentOrNull.orEmpty()
                    val artist = (album["artists"] as? JsonArray).orEmpty().mapNotNull { entry ->
                        ((entry as? JsonObject)?.get("name") as? JsonPrimitive)?.contentOrNull
                    }.joinToString(", ")
                    HomeCollectionCard(title, artist, (album["artwork"] as? JsonPrimitive)?.contentOrNull,
                        open = { vm.openRemote("album", id, title) })
                }
            }
        }
    }

    val recentSongs = library.recentSongs
    if (shownRecents.isNotEmpty() || recentSongs.isNotEmpty()) {
        item(key = "home:recent", contentType = "home-shelf") {
            HomeShelf(uiText("home.recentlyPlayed")) {
                if (shownRecents.isNotEmpty()) {
                    items(shownRecents, key = { it.homeKey }, contentType = { it.kind }) { recent ->
                        HomeContextCard(recent, open = { vm.openRecent(recent) })
                    }
                } else {
                    items(recentSongs, key = { it.id }, contentType = { "song" }) { song ->
                        HomeCollectionCard(song.title, song.artist, song.artwork,
                            open = { vm.play(song, recentSongs) }, more = { onSongActions(song) })
                    }
                }
            }
        }
    }

    if (collections.isNotEmpty()) {
        item(key = "home:collections", contentType = "home-shelf") {
            HomeShelf(uiText("home.favoritesAndPlaylists")) {
                items(collections, key = { it.homeKey }, contentType = { it.kind }) { collection ->
                    HomeContextCard(collection, open = { vm.openRecent(collection) })
                }
            }
        }
    }
}

@Composable
private fun HomeShelf(title: String, content: LazyListScope.() -> Unit) {
    Column(Modifier.padding(top = SectionGap)) {
        HomeHeading(title, Modifier.padding(start = Gutter, end = Gutter, bottom = 12.dp))
        HomeRail(content = content)
    }
}

@Composable
private fun HomeHeading(title: String, modifier: Modifier = Modifier) {
    val style = if (OpenfyTheme.isMinimal) {
        MaterialTheme.typography.titleLarge.minimalWrapping(LocalStrings.current.locale)
    } else MaterialTheme.typography.titleLarge
    Text(title, modifier.semantics { heading() }, style = style,
        maxLines = 2, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun HomeSuggestions(
    songs: List<Song>,
    currentId: String?,
    loading: Boolean,
    failed: Boolean,
    followsQuickAccess: Boolean,
    homeRecapPeriod: RecapPeriod?,
    homeRecapCovers: List<String>,
    homeRecapSeen: Boolean,
    onOpenRecap: () -> Unit,
    refresh: () -> Unit,
    play: (Song) -> Unit,
    onSongActions: (Song) -> Unit,
) {
    val coldLoading = loading && songs.isEmpty()
    Column(Modifier.padding(top = if (followsQuickAccess) SectionGap else 8.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = Gutter).heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HomeHeading(uiText("home.suggestionsTitle"), Modifier.weight(1f))
            when {
                coldLoading -> Unit
                loading -> Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(
                        Modifier.size(20.dp).semantics { contentDescription = uiText("android.ui.refreshingSuggestions") },
                        strokeWidth = 2.dp,
                    )
                }
                failed -> if (OpenfyTheme.isMinimal) {
                    MinimalSecondaryButton(onClick = refresh) { Text(uiText("common.retry")) }
                } else {
                    TextButton(onClick = refresh, modifier = Modifier.heightIn(min = 48.dp)) { Text(uiText("common.retry")) }
                }
                OpenfyTheme.style == OpenfyThemeStyle.Clay -> ClayIconPillButton(Icons.Default.Refresh, uiText("android.ui.refreshSuggestions"), onClick = refresh)
                OpenfyTheme.isMinimal -> MinimalIconButton(Icons.Default.Refresh, uiText("android.ui.refreshSuggestions"), onClick = refresh, outlined = true)
                else -> ActionIcon(Icons.Default.Refresh, uiText("android.ui.refreshSuggestions"), action = refresh)
            }
        }
        if (songs.isNotEmpty() || homeRecapPeriod != null) {
            Spacer(Modifier.height(4.dp))
            HomeRail {
                if (homeRecapPeriod != null) {
                    item(key = "home:recap:${homeRecapPeriod.id}", contentType = "recap") {
                        RecapHomeCard(
                            period = homeRecapPeriod,
                            covers = homeRecapCovers,
                            seen = homeRecapSeen,
                            onClick = onOpenRecap,
                        )
                    }
                }
                items(songs, key = { it.id }, contentType = { "recommendation" }) { song ->
                    HomeSuggestionCard(song, song.id == currentId, play = { play(song) }, more = { onSongActions(song) })
                }
            }
        } else if (coldLoading) {
            HomeSuggestionsLoading()
        } else if (failed) {
            Text(LocalStrings.current.t("errors.recommendationsFailed"), Modifier.padding(horizontal = Gutter),
                color = OpenfyTheme.colors.textMuted, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun HomeEmpty(search: () -> Unit, importFiles: () -> Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    Column(Modifier.padding(horizontal = Gutter).padding(top = SectionGap), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        HomeHeading(uiText("android.ui.startTitle"))
        Text(uiText("android.ui.startBody"), color = colors.textMuted, style = MaterialTheme.typography.bodyMedium)
        if (isClay) {
            FlowRow(
                Modifier.padding(top = 4.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                ClayPrimaryButton(onClick = search) { Text(uiText("home.searchMusic")) }
                ClaySecondaryButton(onClick = importFiles) { Text(uiText("android.settings.importFiles")) }
            }
        } else if (OpenfyTheme.isMinimal) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                MinimalPrimaryButton(onClick = search) { Text(uiText("home.searchMusic")) }
                MinimalSecondaryButton(onClick = importFiles) { Text(uiText("android.settings.importFiles")) }
            }
        } else {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = search, modifier = Modifier.heightIn(min = 48.dp)) { Text(uiText("home.searchMusic")) }
                OutlinedButton(onClick = importFiles, modifier = Modifier.heightIn(min = 48.dp), border = BorderStroke(1.dp, colors.textMuted)) {
                    Text(uiText("android.settings.importFiles"))
                }
            }
        }
    }
}
