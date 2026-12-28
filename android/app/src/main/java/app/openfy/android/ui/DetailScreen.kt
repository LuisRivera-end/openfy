@file:OptIn(
    androidx.compose.material3.ExperimentalMaterial3Api::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class,
)
package app.openfy.android.ui

import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.automirrored.rounded.PlaylistPlay
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.Song
import app.openfy.android.provider.YouTubeVideoItem
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*
import kotlin.math.roundToInt

internal fun LazyListScope.detailItems(
    vm: OpenfyViewModel,detail: DetailState,playlist: PlaylistRow?,tracks: List<Song>,
    songMap: Map<String,Song>,currentId: String?,stats: Map<String,List<ListeningRow>>,period: String,onPeriod: (String)->Unit,
    query: String,onQuery: (String)->Unit,onFilters: ()->Unit,requestNotifications: ()->Unit,
    onRename: (PlaylistRow)->Unit,onDelete: (PlaylistRow)->Unit,onShare: (PlaylistRow)->Unit,onSongActions: (Song)->Unit,
    fullTracks: List<Song>,filtersActive: Boolean,onClearFilters: ()->Unit,onHeroTitleMeasured: (Int)->Unit,
    heroTopPadding: Dp,updateNotice: (@Composable ()->Unit)?,
    albumYear: Int? = null,albumArtist: String? = null,artistColors: ArtistPageColors? = null,
    albumTint: AlbumTintColors? = null,albumPresentation: AlbumPresentation? = null,isPlaying: Boolean = false,
    rankingFacet: RankingFacet = RankingFacet.Songs,onRankingFacet: (RankingFacet)->Unit = {},rankingByMinutes: Boolean = false
) {
    val route="detail:${detail.kind}:${detail.id}"
    val isAlbum=detail.kind=="album" || detail.kind=="localalbum"
    val isArtist=detail.kind=="artist" || detail.kind=="localartist"
    val isRemoteArtist=detail.kind=="artist"
    val isFavorites=detail.kind=="favorites"
    val isTop=detail.kind=="top"
    val isFiltered=!isArtist && (query.isNotEmpty() || filtersActive)
    val artwork=detail.artwork?.takeIf { it.isNotBlank() } ?: fullTracks.firstNotNullOfOrNull { it.artwork }
    val title=playlist?.name ?: contextTitle(detail.kind,detail.title)
    val plays=if(isTop) stats.values.sumOf { rows -> rows.sumOf { it.plays.toLong() } } else 0L
    val listenedMs=if(isTop) stats.values.sumOf { rows -> rows.sumOf { it.listenedMs } } else 0L
    val noListening=isTop && plays==0L && listenedMs==0L
    val trackCount=songCount(fullTracks.size)
    val artist=if(isAlbum) {
        albumArtist?.takeIf { it.isNotBlank() } ?: run {
            val distinct = fullTracks.map { it.albumArtist() }.filter(String::isNotBlank).distinct()
            if (distinct.size == 1) distinct.first() else null
        }
    } else null
    val subtitle=when {
        isAlbum -> listOfNotNull(
            uiText("common.album"),
            artist,
            albumYear?.toString(),
            trackCount.takeUnless { detail.loading && fullTracks.isEmpty() }
        ).joinToString(" · ")
        isArtist -> uiText("common.artist")
        else -> "${uiText("common.playlist")} · $trackCount"
    }
    if (artistColors != null) {
        val hasReleases = detail.albums.isNotEmpty() || detail.singles.isNotEmpty() || detail.moreAlbums || detail.moreSingles
        val hasVideos = detail.videos.isNotEmpty()
        val hasDetails = detail.artists.isNotEmpty()
        val releaseStart = "$route:artist-discography"
        val detailsStart = "$route:artist-details"

        item(key = "$route:header") {
            val measurement = remember { HeroTitleMeasurement() }
            val titleModifier = Modifier.onGloballyPositioned {
                measurement.title = it
                measurement.bottomPx()?.let(onHeroTitleMeasured)
            }
            val banner = detail.banner?.takeIf(String::isNotBlank)
            var videoReady by remember(detail.id) { mutableStateOf(false) }
            val hasWideMedia = isRemoteArtist && (banner != null || videoReady)
            // Wide header art runs under the glass toolbar (as on the web); the copy below keeps its place.
            val mediaUnderBar = hasWideMedia && updateNotice == null
            val reducedMotion = LocalReducedMotion.current
            val headerTopPadding by animateDpAsState(
                if (mediaUnderBar) 0.dp else heroTopPadding,
                if (reducedMotion) snap() else tween(300),
                label = "artistHeaderTopPadding"
            )
            val sizeMod = if (reducedMotion) Modifier else Modifier.animateContentSize(tween(300))
            Column(Modifier.fillMaxWidth().onGloballyPositioned {
                measurement.hero = it
                measurement.bottomPx()?.let(onHeroTitleMeasured)
            }.padding(top = headerTopPadding).then(sizeMod)) {
                if (updateNotice != null) {
                    Box(Modifier.padding(horizontal = Gutter)) { updateNotice() }
                    Spacer(Modifier.height(6.dp))
                }
                if (isRemoteArtist) {
                    val albumTitles = remember(detail.albums, detail.singles) {
                        (detail.albums + detail.singles).mapNotNull {
                            (it["title"] ?: it["name"])?.jsonPrimitive?.contentOrNull
                        }
                    }
                    BoxWithConstraints(Modifier.fillMaxWidth()) {
                        val mediaSize = when {
                            mediaUnderBar -> Modifier.height(maxWidth * 9f / 16f + heroTopPadding)
                            hasWideMedia -> Modifier.aspectRatio(16f / 9f)
                            else -> Modifier
                        }
                        Box(Modifier.fillMaxWidth().then(mediaSize)) {
                            MotionArtistArtwork(
                                artist = title, albums = albumTitles, fallback = banner,
                                playing = true, modifier = Modifier.matchParentSize(), artistId = detail.id,
                                onVideoReady = { videoReady = it }
                            )
                            AnimatedContent(
                                targetState = hasWideMedia,
                                transitionSpec = {
                                    if (reducedMotion) fadeIn(snap()) togetherWith fadeOut(snap())
                                    else fadeIn(tween(300)) togetherWith fadeOut(tween(220))
                                },
                                label = "artistHeaderMedia"
                            ) { wide ->
                                if (wide) {
                                    Box(Modifier.fillMaxSize()) {
                                        Box(Modifier.matchParentSize().background(Brush.verticalGradient(
                                            0f to Color.Transparent,
                                            0.36f to Color.Transparent,
                                            0.64f to artistColors.base.copy(alpha = 0.42f),
                                            0.84f to artistColors.base.copy(alpha = 0.88f),
                                            1f to artistColors.base
                                        )))
                                        // A dark top scrim keeps the status bar and glass controls crisp over bright art.
                                        if (mediaUnderBar) Box(Modifier.fillMaxWidth().height(heroTopPadding + 32.dp).background(Brush.verticalGradient(
                                            0f to Color.Black.copy(alpha = 0.58f),
                                            0.55f to Color.Black.copy(alpha = 0.24f),
                                            1f to Color.Transparent
                                        )))
                                    }
                                } else {
                                    ArtistPortraitHeader(title, null, artwork, artistColors, titleModifier)
                                }
                            }
                        }
                    }
                    AnimatedVisibility(
                        visible = hasWideMedia,
                        enter = if (reducedMotion) fadeIn(snap()) else fadeIn(tween(260)),
                        exit = if (reducedMotion) fadeOut(snap()) else fadeOut(tween(180))
                    ) {
                        ArtistHeading(title, null, titleModifier, Modifier.fillMaxWidth().padding(horizontal = Gutter))
                    }
                } else {
                    ArtistPortraitHeader(title, uiText("collection.libraryArtist"), artwork, artistColors, titleModifier)
                }
                Spacer(Modifier.height(16.dp))
                ArtistActions(
                    name = title,
                    biography = detail.subtitle,
                    image = artwork,
                    tracks = tracks,
                    artistColors = artistColors,
                    onPlay = { tracks.firstOrNull()?.let { vm.play(it, tracks) } },
                    onShuffle = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } }
                )
                Spacer(Modifier.height(10.dp))
            }
        }

        val error = detail.error
        if (error != null) gutterItem("$route:error") {
            Text(
                error,
                color = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) OpenfyTheme.colors.textMuted else ArtistSecondaryText,
                style = MaterialTheme.typography.bodyMedium
            )
            ArtistTextButton(uiText("common.retry")) { vm.back(); vm.openRemote(detail.kind, detail.id, detail.title) }
        }
        val latest = if (hasReleases) {
            val allReleases = detail.albums.map { it to uiText("common.album") } + detail.singles.map { it to uiText("catalog.singleEp") }
            allReleases.maxByOrNull { (item, _) -> item["year"]?.jsonPrimitive?.intOrNull ?: 0 }
        } else null
        if (latest != null) gutterItem("$route:latest") {
            ArtistSectionHeading(uiText("android.ui.latestRelease"))
            ArtistLatestRelease(latest.first, latest.second, artistColors, vm::openRemote)
        }
        if (isRemoteArtist && fullTracks.isNotEmpty()) gutterItem("$route:popular") {
            ArtistSectionHeading(
                title = uiText("android.ui.popularSongs"),
                onClick = if (detail.moreSongs && !detail.loading) vm::artistSongs else null
            )
        }
        when {
            detail.loading && fullTracks.isEmpty() -> skeletons("$route:loading")
            tracks.isEmpty() && error == null && !detail.loading -> gutterItem("$route:empty") {
                EmptyCollection(uiText("android.ui.noSongs"))
            }
        }
        songItems(
            tracks, songMap, currentId, { vm.play(it, tracks) }, onSongActions,
            keyPrefix = "$route:song", showFavorite = true, artistColors = artistColors,
            subtitleOverride = if (isRemoteArtist) { song ->
                song.album.takeIf(String::isNotBlank)
                    ?: song.artist.takeIf { !it.equals(title, ignoreCase = true) }
                    ?: song.artist
            } else null,
            isPlaying = isPlaying,
            swipe = SongSwipe(onQueue = { vm.queue(it) }, leading = SongSwipeLeft.Favorite { vm.favorite(it) })
        )
        if (detail.moreSongs) gutterItem("$route:more-songs") {
            ArtistTextButton(uiText("android.ui.moreSongs"), enabled = !detail.loading, action = vm::artistSongs)
        }

        if (hasReleases) {
            item(key = "$route:fade-discography") { Spacer(Modifier.height(28.dp)) }
            artistReleaseShelf(releaseStart, "albums", uiText("library.tabs.albums"), detail.albums, detail.moreAlbums, artistColors, vm)
            artistReleaseShelf(releaseStart, "singles", uiText("catalog.singlesAndEps"), detail.singles, detail.moreSingles, artistColors, vm)
        }
        if (hasVideos) {
            if (!hasReleases) item(key = "$route:fade-videos") { Spacer(Modifier.height(28.dp)) }
            artistVideoShelf(releaseStart, detail.videos, detail.moreVideos, detail.loading, artistColors, vm)
        }
        if (hasDetails) {
            val transition = if (hasReleases || hasVideos) releaseStart else route
            item(key = "$transition:fade-details") { Spacer(Modifier.height(32.dp)) }
            gutterItem("$detailsStart:related-heading") { ArtistSectionHeading(uiText("android.ui.fansAlsoLike")) }
            item(key = "$detailsStart:related") {
                Cards(detail.artists, "artist", vm::openRemote, centerArtistLabel = true, artistSurface = artistColors.surface)
            }
        }
        val last = when {
            hasDetails -> detailsStart
            hasReleases || hasVideos -> releaseStart
            else -> route
        }
        item(key = "$last:fade-end") { Spacer(Modifier.height(48.dp)) }
    } else if (isAlbum) {
        val tint = albumTint ?: albumTint(null)
        val effectiveDescription = albumPresentation?.description?.text?.takeIf(String::isNotBlank)
            ?: detail.subtitle.takeIf(String::isNotBlank)
        val descriptionSource = albumPresentation?.description?.source ?: "youtube"

        item(key = "$route:header") {
            val measurement = remember { HeroTitleMeasurement() }
            val titleModifier = Modifier.onGloballyPositioned {
                measurement.title = it
                measurement.bottomPx()?.let(onHeroTitleMeasured)
            }
            val artistLinks = remember(detail.artistRefs, artist, fullTracks) {
                resolveAlbumArtistLinks(detail, artist, fullTracks)
            }
            val heroModifier = Modifier.onGloballyPositioned {
                measurement.hero = it
                measurement.bottomPx()?.let(onHeroTitleMeasured)
            }
            AlbumHeader(
                title = title,
                artist = artist,
                artistLinks = artistLinks,
                year = albumYear,
                artwork = artwork,
                description = effectiveDescription,
                descriptionSource = descriptionSource,
                albumTint = tint,
                tracks = tracks,
                fullTracks = fullTracks,
                songMap = songMap,
                heroModifier = heroModifier,
                titleModifier = titleModifier,
                heroTopPadding = heroTopPadding,
                updateNotice = updateNotice,
                vm = vm,
                requestNotifications = requestNotifications,
                albumId = detail.id.takeIf { detail.kind == "album" }
            )
        }

        val error = detail.error
        collectionFilterItem("$route:filter", query, onQuery, onFilters, filtersActive, if (isFiltered) tracks.size else null, surfaceColor = tint.surfaceColor)
        if (error != null) {
            gutterItem("$route:error") {
                Retry(error) { vm.back(); vm.openRemote(detail.kind, detail.id, detail.title) }
            }
        }
        when {
            detail.loading && fullTracks.isEmpty() -> skeletons("$route:loading")
            tracks.isEmpty() && error == null && !detail.loading -> {
                if (isFiltered) noCollectionMatches("$route:no-matches", onClearFilters)
                else gutterItem("$route:empty") { EmptyCollection(uiText("android.ui.noSongs")) }
            }
        }

        val trackNumbers = fullTracks.mapIndexed { index, song -> song.id to (index + 1) }.toMap()
        songItems(
            tracks = tracks,
            songMap = songMap,
            currentId = currentId,
            play = { vm.play(it, tracks) },
            onSongActions = onSongActions,
            keyPrefix = "$route:song",
            trackNumbers = trackNumbers,
            showFavorite = true,
            albumTint = tint,
            albumArtist = artist,
            isPlaying = isPlaying,
            swipe = SongSwipe(onQueue = { vm.queue(it) }, leading = SongSwipeLeft.Favorite { vm.favorite(it) })
        )
    } else {
        item(key="$route:header") {
            val rankingArtwork=if(isTop) fullTracks.take(4).mapNotNull { it.artwork } else emptyList()
            val tint=if(isFavorites) rememberUpdatedState(glassFavoritesBackdropTint(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, OpenfyTheme.colors.accent)) else artworkTintState(if(isTop) rankingArtwork.firstOrNull() else artwork)
            val measurement=remember { HeroTitleMeasurement() }
            val titleModifier=Modifier.onGloballyPositioned {
                measurement.title=it
                measurement.bottomPx()?.let(onHeroTitleMeasured)
            }
            val actions: @Composable ()->Unit = {
                if (isArtist) {
                    ArtistActions(
                        name = title,
                        biography = detail.subtitle,
                        image = artwork,
                        tracks = tracks,
                        artistColors = artistColors ?: ArtistPageColors(NEUTRAL),
                        onPlay = { tracks.firstOrNull()?.let { vm.play(it, tracks) } },
                        onShuffle = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } }
                    )
                } else {
                    CollectionActions(vm,playlist,tracks,fullTracks,songMap,requestNotifications,onRename,onDelete,onShare)
                }
            }
            val backdropMod = if (OpenfyTheme.isMinimal) Modifier else Modifier.collectionBackdrop(tint,heroTopPadding,OpenfyTheme.colors.bg)
            Box(Modifier.fillMaxWidth().then(backdropMod).onGloballyPositioned {
                measurement.hero=it
                measurement.bottomPx()?.let(onHeroTitleMeasured)
            }) {
                Column(Modifier.fillMaxWidth().padding(top=heroTopPadding)) {
                    if(updateNotice!=null) {
                        Box(Modifier.padding(horizontal=Gutter)) { updateNotice() }
                        Spacer(Modifier.height(6.dp))
                    }
                    if(isTop) {
                        val recapPeriods by vm.recapPeriods.collectAsStateWithLifecycle()
                        RankingHeader(
                            title = title,
                            artwork = rankingArtwork,
                            period = period,
                            onPeriod = onPeriod,
                            listenedMs = listenedMs,
                            plays = plays,
                            titleModifier = titleModifier,
                            onOpenRecap = if (recapPeriods.isNotEmpty()) ({ vm.openLatestRecap() }) else null,
                            actions = actions,
                        )
                    } else {
                        CollectionHeader(title,subtitle,artwork,isArtist,isFavorites,isAlbum,artist,titleModifier,
                            description=detail.subtitle.takeIf { isArtist && !isRemoteArtist }.orEmpty(),actions=actions)
                    }
                }
            }
        }

        val error=detail.error
        val ranking=when {
            !isTop || rankingFacet==RankingFacet.Songs -> null
            rankingFacet==RankingFacet.Artists -> rankArtists(tracks,stats,rankingByMinutes)
            else -> rankAlbums(tracks,stats,rankingByMinutes)
        }
        if(isTop) gutterItem("$route:facets") {
            val strings=LocalStrings.current
            Row(Modifier.fillMaxWidth().padding(vertical=8.dp).selectableGroup(),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                listOf(RankingFacet.Songs to "library.tabs.songs",RankingFacet.Artists to "library.tabs.artists",RankingFacet.Albums to "library.tabs.albums").forEach { (facet,label) ->
                    PillChip(strings.t(label),rankingFacet==facet) { onRankingFacet(facet) }
                }
            }
        }
        if (!isArtist) collectionFilterItem("$route:filter",query,onQuery,onFilters,filtersActive,if(isFiltered) ranking?.size ?: tracks.size else null,
            countLabel=when { ranking==null -> "counts.song"; rankingFacet==RankingFacet.Artists -> "counts.artist"; else -> "counts.album" })
        if(error!=null) {
            gutterItem("$route:error") {
                Retry(error) { vm.back(); vm.openRemote(detail.kind,detail.id,detail.title) }
            }
        }
        if(isRemoteArtist && fullTracks.isNotEmpty()) {
            gutterItem("$route:popular") { SectionTitle(uiText("android.ui.popularSongs")) }
        }
        when {
            detail.loading && fullTracks.isEmpty() -> skeletons("$route:loading")
            noListening -> gutterItem("$route:no-listening") {
                EmptyCollection(uiText("android.ui.noPlays"),if(period!="all") uiText("android.ui.seeAllTime") else null) { onPeriod("all") }
            }
            tracks.isEmpty() && error==null && !detail.loading -> {
                if(isFiltered) noCollectionMatches("$route:no-matches",onClearFilters)
                else gutterItem("$route:empty") { EmptyCollection(uiText("android.ui.noSongs")) }
            }
        }

        if(isTop && ranking==null && tracks.isNotEmpty()) {
            gutterItem("$route:plays-heading") {
                Box(Modifier.fillMaxWidth(),contentAlignment=Alignment.CenterEnd) { PlayCountHeading() }
            }
        }
        val trackNumbers=if(isAlbum) fullTracks.mapIndexed { index,song -> song.id to (index+1) }.toMap() else emptyMap()
        val detailSwipe = if (playlist != null) {
            SongSwipe(
                onQueue = { vm.queue(it) },
                leading = SongSwipeLeft.RemoveFromPlaylist { vm.removeFromPlaylist(playlist, it) }
            )
        } else {
            SongSwipe(onQueue = { vm.queue(it) }, leading = SongSwipeLeft.Favorite { vm.favorite(it) })
        }
        if(ranking!=null) {
            val artists=rankingFacet==RankingFacet.Artists
            itemsIndexed(ranking,key={ _,group -> "$route:$rankingFacet:${group.key}" },contentType={ _,_ -> "ranking-group" }) { index,group ->
                RankingGroupRow(index+1,group,artists) {
                    val remote=group.remoteId
                    val first=group.songs.first()
                    if(remote!=null) vm.openRemote(if(artists) "artist" else "album",remote,group.title)
                    else if(artists) vm.openLocal("localartist",group.songs.firstOrNull { it.artist==group.title }?.artist ?: first.artist,
                        group.title,group.songs,group.artwork)
                    else {
                        val albumArtist=first.albumArtist()
                        vm.openLocal("localalbum",if(albumArtist.isBlank()) first.album else "$albumArtist\u0000${first.album}",
                            group.title,group.songs,group.artwork,artist=albumArtist)
                    }
                }
            }
        } else songItems(tracks,songMap,currentId,{ vm.play(it,tracks) },onSongActions,if(isTop) stats else emptyMap(),
            keyPrefix="$route:song",trackNumbers=trackNumbers,showFavorite=!isFavorites,isPlaying=isPlaying,swipe=detailSwipe)
        if(detail.moreSongs) gutterItem("$route:more-songs") {
            TextButton(onClick=vm::artistSongs,enabled=!detail.loading) { Text(uiText("android.ui.moreSongs")) }
        }
        if(detail.albums.isNotEmpty()) {
            gutterItem("$route:albums-title") { SectionTitle(uiText("android.ui.albumsAndReleases")) }
            item(key="$route:albums") { Cards(detail.albums,"album",vm::openRemote) }
        }
        if(detail.moreAlbums) gutterItem("$route:more-albums") {
            TextButton(onClick={ vm.artistReleases("albums") }) { Text(uiText("android.ui.moreAlbums")) }
        }
        if(detail.moreSingles) gutterItem("$route:more-singles") {
            TextButton(onClick={ vm.artistReleases("singles") }) { Text(uiText("android.ui.moreSingles")) }
        }
        if (detail.videos.isNotEmpty()) {
            gutterItem("$route:videos-title") {
                val strings = LocalStrings.current
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    SectionTitle(strings.t("catalog.musicVideos"))
                    if (detail.moreVideos) {
                        TextButton(
                            onClick = vm::artistVideos,
                            enabled = !detail.loading,
                            modifier = Modifier.heightIn(min = 48.dp),
                        ) {
                            Text(strings.t("search.seeAll"))
                        }
                    }
                }
            }
            item(key = "$route:videos") {
                ArtistVideoCards(detail.videos, artistSurface = null) { index ->
                    vm.playVideos(detail.videos, index)
                }
            }
        }
        if(detail.artists.isNotEmpty()) {
            gutterItem("$route:artists-title") { SectionTitle(uiText("android.ui.similarArtists")) }
            item(key="$route:artists") { Cards(detail.artists,"artist",vm::openRemote) }
        }
    }
}

private class HeroTitleMeasurement {
    var hero: LayoutCoordinates? = null
    var title: LayoutCoordinates? = null

    fun bottomPx(): Int? {
        val container=hero?.takeIf { it.isAttached } ?: return null
        val heading=title?.takeIf { it.isAttached } ?: return null
        return container.localPositionOf(heading,Offset(0f,heading.size.height.toFloat())).y.roundToInt()
    }
}

@Composable private fun CollectionHeader(
    title: String,subtitle: String,artwork: String?,isArtist: Boolean,isFavorites: Boolean,
    isAlbum: Boolean,albumArtist: String?,titleModifier: Modifier,description: String,actions: @Composable ()->Unit
) {
    val colors=OpenfyTheme.colors
    Column(
        Modifier.fillMaxWidth().padding(horizontal=Gutter).padding(top=16.dp,bottom=8.dp),
        horizontalAlignment=Alignment.CenterHorizontally
    ) {
        val size=if(isArtist) 152.dp else 176.dp
        val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
        val isMinimal = OpenfyTheme.isMinimal
        val clay = OpenfyTheme.clay
        val shape=if(isArtist) CircleShape else if (isMinimal) RoundedCornerShape(MinimalPanelRadius) else if (isClay) clayCardShape(clay) else RoundedCornerShape(Radii.feature)
        val lilac = OpenfyTheme.isGlass
        val artworkModifier=when {
            isMinimal -> Modifier.size(size).clip(shape)
            isClay -> Modifier.size(size)
                .clay(ClayTier.Molded, shape, colors, clay, OpenfyTheme.isDark, moldedVariant = ClayMoldedVariant.Surface)
            lilac -> {
                val shadowTint = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens)
                Modifier.size(size).shadow(12.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
                    .clip(shape).border(1.dp, glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens), shape)
            }
            OpenfyTheme.material -> Modifier.size(size).clip(shape)
            else -> Modifier.size(size).shadow(12.dp,shape)
        }
        when {
            isFavorites -> FavoritesCover(artworkModifier,size)
            isAlbum -> MotionArtwork(artist=albumArtist,album=title,fallback=artwork,playing=true,
                modifier=artworkModifier,shape=shape)
            else -> Cover(artwork,artworkModifier,1024,background=if (isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else if (isClay) clayArtworkFallbackColor(colors, clay, OpenfyTheme.isDark) else if(lilac) glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised) else colors.surface)
        }
        Text(
            title,Modifier.padding(top=16.dp).then(titleModifier),color=colors.text,textAlign=TextAlign.Center,maxLines=2,
            overflow=TextOverflow.Ellipsis,style=collectionTitleStyle()
        )
        Text(
            subtitle,Modifier.padding(top=4.dp),color=colors.textMuted,textAlign=TextAlign.Center,maxLines=2,
            overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.bodySmall.copy(fontSize=13.sp)
        )
        if(description.isNotBlank()) {
            Spacer(Modifier.height(8.dp))
            ExpandableBiography(description,collapsedLines=3,expandLabel=uiText("android.ui.more"))
        }
        Spacer(Modifier.height(12.dp))
        actions()
    }
}

@Composable private fun RankingGroupRow(position: Int,group: RankedGroup,artist: Boolean,onClick: ()->Unit) {
    val colors=OpenfyTheme.colors
    val strings=LocalStrings.current
    val rowShape=if(OpenfyTheme.isMinimal) RectangleShape else RoundedCornerShape(Radii.row)
    val coverShape=when {
        artist -> CircleShape
        OpenfyTheme.isMinimal -> RoundedCornerShape(MinimalPanelRadius)
        OpenfyTheme.isClay -> clayArtShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.tile)
    }
    val metric="${strings.tp("counts.play",group.plays)} · ${strings.tp("counts.minute",(group.listenedMs/60_000).toInt())}"
    Column(Modifier.fillMaxWidth().padding(horizontal=Gutter)) {
        Row(Modifier.fillMaxWidth().motionPressScale(MotionPressTier.Row).openfyFocusRing(rowShape).clip(rowShape)
            .clickable(role=Role.Button,onClick=onClick).heightIn(min=64.dp).padding(vertical=8.dp),
            verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
            Text("$position",Modifier.widthIn(min=24.dp),color=colors.textMuted,style=MaterialTheme.typography.labelLarge,textAlign=TextAlign.Center)
            Cover(group.artwork,Modifier.size(48.dp).clip(coverShape),48.dp)
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(2.dp)) {
                Text(group.title,color=colors.text,style=MaterialTheme.typography.titleSmall,maxLines=1,overflow=TextOverflow.Ellipsis)
                Text(listOf(group.subtitle,metric).filter(String::isNotBlank).joinToString(" · "),color=colors.textMuted,
                    style=MaterialTheme.typography.bodySmall,maxLines=2,overflow=TextOverflow.Ellipsis)
            }
        }
        if(OpenfyTheme.isMinimal) MinimalHairlineDivider(colors.line)
    }
}

@Composable private fun RankingHeader(
    title: String,artwork: List<String>,period: String,onPeriod: (String)->Unit,listenedMs: Long,plays: Long,
    titleModifier: Modifier,onOpenRecap: (() -> Unit)? = null,actions: @Composable ()->Unit
) {
    val colors = OpenfyTheme.colors
    val lilac = OpenfyTheme.isGlass
    val isClay = OpenfyTheme.isClay
    val isMinimal = OpenfyTheme.isMinimal
    Column(Modifier.fillMaxWidth().padding(horizontal=Gutter).padding(top=12.dp,bottom=8.dp)) {
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(12.dp)) {
            val titleColor = if(OpenfyTheme.isClassic && OpenfyTheme.isDark) Color.White else colors.text
            Text(title,Modifier.weight(1f).then(titleModifier),color=titleColor,style=collectionTitleStyle(),
                maxLines=2,overflow=TextOverflow.Ellipsis)
            if(artwork.isNotEmpty()) {
                val clay = OpenfyTheme.clay
                val mosaicShape = if (isMinimal) RoundedCornerShape(MinimalPanelRadius) else if (isClay) clayArtShape(clay) else RoundedCornerShape(Radii.card)
                val mosaicMod = when {
                    isMinimal -> Modifier.size(64.dp).clip(mosaicShape)
                    isClay -> Modifier.size(64.dp).clay(
                        tier = ClayTier.Molded,
                        shape = mosaicShape,
                        colors = colors,
                        clay = clay,
                        dark = OpenfyTheme.isDark,
                        moldedVariant = ClayMoldedVariant.Control,
                        backgroundColor = clayArtworkFallbackColor(colors, clay, OpenfyTheme.isDark)
                    )
                    lilac -> Modifier.size(64.dp).clip(mosaicShape).border(1.dp, glassCardBorderColor(OpenfyTheme.style, OpenfyTheme.tokens), mosaicShape)
                    else -> Modifier.size(64.dp).clip(mosaicShape)
                }
                ArtworkMosaic(artwork,mosaicMod,64.dp)
            }
        }
        Spacer(Modifier.height(6.dp))
        Periods(period,onPeriod)
        if (onOpenRecap != null) {
            Spacer(Modifier.height(10.dp))
            RecapRankingLink(onOpenRecap)
        }
        if (isMinimal) {
            Column(Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 12.dp)) {
                MinimalHairlineDivider(colors.line)
                Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                    Box(Modifier.weight(1f)) { Stat("${listenedMs/60_000}", uiText("mostPlayed.minutesListenedLabel")) }
                    Box(Modifier.weight(1f)) { Stat("$plays", uiText("mostPlayed.playsLabel")) }
                }
                MinimalHairlineDivider(colors.line)
            }
        } else if (isClay) {
            val clay = OpenfyTheme.clay
            val statShape = clayCardShape(clay)
            Row(Modifier.fillMaxWidth().padding(top=10.dp,bottom=12.dp),horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                Box(Modifier.weight(1f).clay(ClayTier.Molded, statShape, colors, clay, moldedVariant = ClayMoldedVariant.Surface).padding(12.dp)) {
                    Stat("${listenedMs/60_000}",uiText("mostPlayed.minutesListenedLabel"))
                }
                Box(Modifier.weight(1f).clay(ClayTier.Molded, statShape, colors, clay, moldedVariant = ClayMoldedVariant.Surface).padding(12.dp)) {
                    Stat("$plays",uiText("mostPlayed.playsLabel"))
                }
            }
        } else if (lilac) {
            val statShape = RoundedCornerShape(Radii.card)
            Row(Modifier.fillMaxWidth().padding(top=8.dp,bottom=12.dp),horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                Box(Modifier.weight(1f).openfyGlass(statShape, GlassLevel.Surface).padding(12.dp)) {
                    Stat("${listenedMs/60_000}",uiText("mostPlayed.minutesListenedLabel"))
                }
                Box(Modifier.weight(1f).openfyGlass(statShape, GlassLevel.Surface).padding(12.dp)) {
                    Stat("$plays",uiText("mostPlayed.playsLabel"))
                }
            }
        } else {
            Row(Modifier.fillMaxWidth().padding(top=8.dp,bottom=12.dp),horizontalArrangement=Arrangement.spacedBy(24.dp)) {
                Box(Modifier.weight(1f)) { Stat("${listenedMs/60_000}",uiText("mostPlayed.minutesListenedLabel")) }
                Box(Modifier.weight(1f)) { Stat("$plays",uiText("mostPlayed.playsLabel")) }
            }
        }
        actions()
    }
}

@Composable
private fun RecapRankingLink(onClick: () -> Unit) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val label = strings.t("recap.navButton")
    when {
        OpenfyTheme.isMinimal -> {
            MinimalSecondaryButton(onClick = onClick) {
                Icon(Icons.Default.AutoAwesome, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(label)
            }
        }
        OpenfyTheme.isClay -> {
            val clay = OpenfyTheme.clay
            val shape = clayControlShape(clay)
            Row(
                modifier = Modifier
                    .heightIn(min = 44.dp)
                    .clayPressFeedback(clay, shape, scaleTarget = 0.97f)
                    .clay(ClayTier.Molded, shape, colors, clay, moldedVariant = ClayMoldedVariant.Control, focusable = true)
                    .clickable(role = Role.Button, onClick = onClick)
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Icon(Icons.Default.AutoAwesome, contentDescription = null, tint = colors.accent, modifier = Modifier.size(16.dp))
                Text(label, color = colors.text, style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold))
            }
        }
        else -> {
            OutlinedButton(
                onClick = onClick,
                modifier = Modifier.heightIn(min = 44.dp),
                shape = CircleShape,
                border = BorderStroke(1.dp, colors.accent),
                colors = ButtonDefaults.outlinedButtonColors(
                    containerColor = colors.raised,
                    contentColor = colors.accent,
                ),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
            ) {
                Icon(Icons.Default.AutoAwesome, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(7.dp))
                Text(label, style = MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold))
            }
        }
    }
}

@Composable private fun artworkTintState(artwork: String?): State<Color> {
    val context=LocalContext.current
    val reduced=LocalReducedMotion.current
    var dominant by remember(context,artwork) { mutableStateOf<Int?>(null) }
    LaunchedEffect(context,artwork) {
        dominant=CoverPalette.dominant(context,artwork)
    }
    val target = dominant?.let { Color(it) } ?: OpenfyTheme.colors.raised
    return animateColorAsState(target, if (reduced) snap() else tween(280), label = "collectionTint")
}

private fun Modifier.collectionBackdrop(tintState: State<Color>,heroTopPadding: Dp,bg: Color) = drawBehind {
    val tint = tintState.value
    val dark = bg.luminance() < 0.5f
    val startColor=tint.copy(alpha=if(dark) 0.55f else 0.28f).compositeOver(bg)
    val backdrop=Brush.verticalGradient(
        0f to startColor,
        0.45f to tint.copy(alpha=if(dark) 0.18f else 0.10f).compositeOver(bg),
        1f to bg,
        endY=(heroTopPadding+360.dp).toPx().coerceAtMost(size.height)
    )
    drawRect(backdrop)
    val barHeight=heroTopPadding.toPx().coerceAtMost(size.height)
    val whiteContrast=1.05f/(startColor.luminance()+0.05f)
    if(dark && barHeight>0f && whiteContrast<4.5f) {
        val scrim=Brush.verticalGradient(listOf(bg.copy(alpha=0.35f),bg.copy(alpha=0f)),endY=barHeight)
        drawRect(scrim,size=Size(size.width,barHeight))
    }
}

@Composable private fun collectionTitleStyle() = if (OpenfyTheme.isMinimal) {
    MaterialTheme.typography.headlineMedium.copy(
        fontSize = 26.sp, fontWeight = FontWeight.SemiBold, lineHeight = 31.sp
    ).minimalWrapping(LocalStrings.current.locale)
} else MaterialTheme.typography.headlineMedium.copy(
    fontSize=26.sp,fontWeight=FontWeight.Bold,lineHeight=31.sp
)

@Composable
private fun ArtistPortraitHeader(title: String, label: String?, artwork: String?, colors: ArtistPageColors, titleModifier: Modifier) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val shadowTint = if (isClay) LocalClayTintedPalette.current?.dropContact ?: ClayTintedDropContact else Color.Black
    // Stacked and centred, like Apple Music's mobile artist page: portrait, then name, then the actions below.
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 16.dp)) {
        val coverSize = if (maxWidth < 340.dp) 136.dp else 168.dp
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Cover(
                artwork,
                Modifier.size(coverSize)
                    .then(if (isMinimal) Modifier else Modifier.shadow(if (isClay) 16.dp else 12.dp, CircleShape, ambientColor = shadowTint, spotColor = shadowTint))
                    .clip(CircleShape),
                coverSize,
                colors.surface
            )
            ArtistHeading(title, label, titleModifier, Modifier.fillMaxWidth())
        }
    }
}

@Composable
private fun ArtistHeading(title: String, label: String?, titleModifier: Modifier, modifier: Modifier = Modifier) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val headingStyle = if (isMinimal) {
        MaterialTheme.typography.headlineMedium.copy(
            fontSize = 32.sp, lineHeight = 36.sp, fontWeight = FontWeight.SemiBold
        ).minimalWrapping(LocalStrings.current.locale)
    } else {
        MaterialTheme.typography.headlineMedium.copy(fontSize = 34.sp, lineHeight = 38.sp, fontWeight = FontWeight.ExtraBold)
    }
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        if (!label.isNullOrBlank()) {
            Text(
                label,
                color = if (isClay) OpenfyTheme.colors.textMuted else ArtistSecondaryText,
                style = MaterialTheme.typography.labelMedium,
                textAlign = TextAlign.Center
            )
        }
        Text(
            title, titleModifier,
            color = when {
                isClay -> OpenfyTheme.colors.text
                isMinimal -> TintedPageText
                else -> Color.White
            },
            maxLines = 3, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
            style = headingStyle
        )
    }
}

@Composable
private fun ArtistSectionHeading(title: String, onClick: (() -> Unit)? = null) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val rowMod = Modifier.fillMaxWidth().padding(top = SectionGap, bottom = 12.dp).let { base ->
        if (onClick != null) {
            base
                .heightIn(min = 48.dp)
                .then(
                    when {
                        isMinimal -> Modifier.minimalFocusRing(MinimalControlShape, inward = true, tinted = true)
                            .clickable(
                                interactionSource = null,
                                indication = minimalPressIndication(MinimalControlShape, tinted = true),
                                role = Role.Button,
                                onClick = onClick
                            )
                        isClay -> Modifier.clayFocusRing(RoundedCornerShape(12.dp), focusColor = OpenfyTheme.colors.focus, tinted = true, offset = 3.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .clickable(role = Role.Button, onClick = onClick)
                        else -> Modifier.clip(RoundedCornerShape(8.dp))
                            .clickable(role = Role.Button, onClick = onClick)
                    }
                )
        } else {
            base
        }
    }
    Row(rowMod, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        val style = if (isMinimal) {
            MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold).minimalWrapping(LocalStrings.current.locale)
        } else MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold)
        Text(
            title,
            color = when {
                isClay -> OpenfyTheme.colors.text
                isMinimal -> TintedPageText
                else -> Color.White
            },
            style = style
        )
        if (onClick != null) {
            val chevronTint = when {
                isClay -> OpenfyTheme.colors.textMuted
                isMinimal -> ArtistSecondaryText
                else -> Color.White.copy(alpha = 0.65f)
            }
            Icon(Icons.Default.ChevronRight, contentDescription = null, tint = chevronTint, modifier = Modifier.size(22.dp))
        }
    }
}

@Composable
private fun ArtistTextButton(label: String, enabled: Boolean = true, action: () -> Unit) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val contentColor = when {
        isMinimal -> OpenfyTheme.darkColors.accent
        isClay -> OpenfyTheme.colors.accent
        else -> Color.White
    }
    val focusMod = when {
        isMinimal -> Modifier.minimalFocusRing(MinimalControlShape, inward = false, tinted = true)
        isClay -> Modifier.clayFocusRing(CircleShape, focusColor = OpenfyTheme.colors.focus, tinted = true)
        else -> Modifier
    }
    TextButton(onClick = action, enabled = enabled, modifier = focusMod.heightIn(min = 48.dp), colors = ButtonDefaults.textButtonColors(contentColor = contentColor)) {
        Text(label)
    }
}

private fun LazyListScope.artistReleaseShelf(
    sectionKey: String, kind: String, title: String, cards: List<JsonObject>, more: Boolean,
    artistColors: ArtistPageColors, vm: OpenfyViewModel
) {
    if (cards.isNotEmpty()) {
        gutterItem("$sectionKey:$kind-heading") {
            ArtistSectionHeading(
                title = title,
                onClick = if (more) ({ vm.artistReleases(kind) }) else null
            )
        }
        item(key = "$sectionKey:$kind-cards") {
            Cards(cards, "album", vm::openRemote, showYear = true, artistSurface = artistColors.surface)
        }
    }
    if (more) gutterItem("$sectionKey:$kind-more") {
        val label = if (kind == "albums") uiText("android.ui.moreAlbums") else uiText("android.ui.moreSingles")
        ArtistTextButton(label) { vm.artistReleases(kind) }
    }
}

private fun LazyListScope.artistVideoShelf(
    sectionKey: String,
    videos: List<YouTubeVideoItem>,
    more: Boolean,
    loading: Boolean,
    artistColors: ArtistPageColors,
    vm: OpenfyViewModel,
) {
    if (videos.isEmpty()) return
    gutterItem("$sectionKey:videos-heading") {
        val strings = LocalStrings.current
        val seeAllLabel = strings.t("search.seeAll")
        val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
        val isMinimal = OpenfyTheme.isMinimal
        val headingStyle = if (isMinimal) {
            MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.SemiBold).minimalWrapping(strings.locale)
        } else {
            MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold)
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = SectionGap, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = strings.t("catalog.musicVideos"),
                modifier = Modifier.weight(1f),
                color = when {
                    isClay -> OpenfyTheme.colors.text
                    isMinimal -> TintedPageText
                    else -> Color.White
                },
                style = headingStyle,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (more) {
                ArtistTextButton(label = seeAllLabel, enabled = !loading, action = vm::artistVideos)
            }
        }
    }
    item(key = "$sectionKey:videos-cards") {
        ArtistVideoCards(videos, artistSurface = artistColors.surface) { index ->
            vm.playVideos(videos, index)
        }
    }
}

@Composable
private fun ArtistVideoCards(
    videos: List<YouTubeVideoItem>,
    artistSurface: Color?,
    onPlay: (Int) -> Unit,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val clay = OpenfyTheme.clay
    val tinted = artistSurface != null
    val cardWidth = 224.dp
    val coverBg = artistSurface ?: if (isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else colors.raised
    val badgeBg = Color.Black.copy(alpha = 0.78f)

    CardRow {
        itemsIndexed(videos, key = { _, video -> video.videoId }) { index, video ->
            val playLabel = strings.t("catalog.playVideo", "title" to video.title)
            val durationText = video.duration?.takeIf { it.isFinite() && it > 0.0 }
                ?.let { formatTrackDuration((it * 1000.0).toLong()) }
                .orEmpty()
            val metaLine = video.views?.takeIf(String::isNotBlank)
                ?: video.artists.filter(String::isNotBlank).joinToString(", ")

            @Composable
            fun Thumbnail(shape: androidx.compose.ui.graphics.Shape, bg: Color) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .aspectRatio(16f / 9f)
                        .clip(shape)
                        .background(bg),
                ) {
                    Cover(
                        source = video.artwork,
                        modifier = Modifier.fillMaxSize(),
                        sizePx = 512,
                        background = bg,
                    )
                    if (durationText.isNotEmpty()) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.BottomEnd)
                                .padding(6.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .background(badgeBg)
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        ) {
                            Text(
                                text = durationText,
                                color = PlayerText,
                                fontSize = 11.sp,
                                lineHeight = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }

            if (isMinimal) {
                Column(
                    modifier = Modifier
                        .width(cardWidth)
                        .minimalFocusRing(MinimalPanelShape, inward = true, tinted = tinted)
                        .clickable(
                            interactionSource = null,
                            indication = minimalPressIndication(MinimalPanelShape, tinted = tinted),
                            role = Role.Button,
                            onClick = { onPlay(index) },
                        )
                        .semantics(mergeDescendants = true) { contentDescription = playLabel },
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Thumbnail(RoundedCornerShape(MinimalPanelRadius), coverBg)
                    Text(
                        text = video.title,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = if (tinted) TintedPageText else colors.text,
                        style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
                            .minimalWrapping(strings.locale),
                    )
                    if (metaLine.isNotBlank()) {
                        Text(
                            text = metaLine,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            color = if (tinted) ArtistSecondaryText else colors.textMuted,
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                }
            } else if (isClay) {
                val eff = clayEffectivePalette(
                    colors, clay, OpenfyTheme.isDark, tinted, LocalClayTintedPalette.current,
                    OpenfyTheme.darkColors, OpenfyTheme.darkClay,
                )
                val cardShape = clayCardShape(eff.clay)
                Column(
                    modifier = Modifier
                        .width(cardWidth)
                        .clayPressFeedback(eff.clay, cardShape, scaleTarget = 0.97f)
                        .clay(
                            tier = ClayTier.Molded,
                            shape = cardShape,
                            colors = eff.colors,
                            clay = eff.clay,
                            moldedVariant = ClayMoldedVariant.CardLight,
                            tinted = tinted,
                            tintedPalette = eff,
                            focusable = true,
                        )
                        .clickable(role = Role.Button, onClick = { onPlay(index) })
                        .semantics(mergeDescendants = true) { contentDescription = playLabel }
                        .padding(8.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Thumbnail(clayArtShape(eff.clay), clayArtworkFallbackColor(eff.colors, eff.clay, eff.dark))
                    Text(
                        text = video.title,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = eff.colors.text,
                        style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                    )
                    if (metaLine.isNotBlank()) {
                        Text(
                            text = metaLine,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            color = eff.colors.textMuted,
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                }
            } else {
                Column(
                    modifier = Modifier
                        .width(cardWidth)
                        .motionPressScale(MotionPressTier.Card)
                        .clickable(role = Role.Button, onClick = { onPlay(index) })
                        .semantics(mergeDescendants = true) { contentDescription = playLabel },
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Thumbnail(RoundedCornerShape(Radii.card), coverBg)
                    Text(
                        text = video.title,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        color = if (tinted) Color.White else LocalContentColor.current,
                        style = MaterialTheme.typography.titleSmall,
                    )
                    if (metaLine.isNotBlank()) {
                        Text(
                            text = metaLine,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            color = if (tinted) ArtistSecondaryText else colors.textMuted,
                            style = MaterialTheme.typography.bodySmall,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ArtistLatestRelease(item: JsonObject, kindLabel: String, colors: ArtistPageColors, open: (String, String, String) -> Unit) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val eff = if (isClay) clayEffectivePalette(OpenfyTheme.colors, OpenfyTheme.clay, OpenfyTheme.isDark, tinted = true, tintedPalette = LocalClayTintedPalette.current, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay) else null
    val id = item["id"]?.jsonPrimitive?.contentOrNull ?: return
    val title = (item["title"] ?: item["name"])?.jsonPrimitive?.contentOrNull ?: return
    val artwork = item["artwork"]?.jsonPrimitive?.contentOrNull
    val year = item["year"]?.jsonPrimitive?.intOrNull
    if (isMinimal) {
        Column(Modifier.fillMaxWidth()) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .minimalFocusRing(RectangleShape, inward = true, tinted = true)
                    .clickable(
                        interactionSource = null,
                        indication = minimalPressIndication(RectangleShape, tinted = true),
                        onClick = { open("album", id, title) }
                    )
                    .padding(vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Cover(artwork, Modifier.size(72.dp).clip(MinimalPanelShape), 72.dp, colors.surface)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    if (year != null) Text(year.toString(), color = ArtistSecondaryText, style = MaterialTheme.typography.labelSmall)
                    Text(
                        title,
                        color = TintedPageText,
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold)
                            .minimalWrapping(LocalStrings.current.locale),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(kindLabel, color = ArtistSecondaryText, style = MaterialTheme.typography.bodySmall)
                }
                Icon(Icons.Default.ChevronRight, contentDescription = null, tint = ArtistSecondaryText)
            }
            MinimalHairlineDivider(MinimalTintedLine)
        }
        return
    }
    val shape = if (isClay) clayCardShape(eff!!.clay) else RoundedCornerShape(14.dp)
    val rowMod = if (isClay) {
        Modifier.fillMaxWidth()
            .clayPressFeedback(eff!!.clay, shape, scaleTarget = 0.97f)
            .clay(
                tier = ClayTier.Molded,
                shape = shape,
                colors = eff.colors,
                clay = eff.clay,
                moldedVariant = ClayMoldedVariant.Surface,
                tinted = true,
                tintedPalette = eff,
                focusable = true
            )
    } else {
        Modifier.fillMaxWidth().motionPressScale(MotionPressTier.Card).clip(shape)
            .background(Color.White.copy(alpha = 0.06f))
            .border(1.dp, ArtistHairline, shape)
    }
    Row(
        rowMod.clickable { open("album", id, title) }.padding(12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Cover(
            artwork,
            Modifier.size(72.dp).clip(if (isClay) clayArtShape(eff!!.clay) else RoundedCornerShape(8.dp)),
            72.dp,
            if (isClay) clayArtworkFallbackColor(eff!!.colors, eff.clay, eff.dark) else colors.surface
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            if (year != null) Text(
                year.toString(),
                color = if (isClay) eff!!.colors.textMuted else ArtistSecondaryText,
                style = MaterialTheme.typography.labelSmall
            )
            Text(
                title,
                color = if (isClay) eff!!.colors.text else Color.White,
                style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                kindLabel,
                color = if (isClay) eff!!.colors.textMuted else ArtistSecondaryText,
                style = MaterialTheme.typography.bodySmall
            )
        }
        Icon(Icons.Default.ChevronRight, contentDescription = null, tint = if (isClay) eff!!.colors.accent else Color.White.copy(alpha = 0.55f))
    }
}

private val ArtistGlassSize = 44.dp

// Liquid glass lens over the artist backdrop, matching .artist-glass-button on the web: a translucent tint of the
// artist colour, a diagonal specular sheen and a rim that is brighter at the top edge. Compose cannot blur what
// lies behind a view, so the depth comes from the sheen and the rim alone; an
// elevation shadow would show through the translucent fill as a dark disc, so there is none.
@Composable
private fun ArtistGlassButton(
    onClick: () -> Unit,
    label: String,
    artistColors: ArtistPageColors,
    enabled: Boolean = true,
    content: @Composable () -> Unit
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    if (isClay) {
        val eff = clayEffectivePalette(OpenfyTheme.colors, OpenfyTheme.clay, OpenfyTheme.isDark, tinted = true, tintedPalette = LocalClayTintedPalette.current, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay)
        val colors = eff.colors
        val clay = eff.clay
        Box(
            Modifier
                .size(48.dp)
                .clayFocusRing(CircleShape, focusColor = colors.focus, tinted = true, offset = 3.dp)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    enabled = enabled,
                    role = Role.Button,
                    onClick = onClick
                )
                .semantics { contentDescription = label },
            contentAlignment = Alignment.Center
        ) {
            Box(
                Modifier
                    .size(ArtistGlassSize)
                    .clayPressFeedback(clay, CircleShape, enabled = enabled, scaleTarget = 0.97f)
                    .clay(
                        tier = ClayTier.Molded,
                        shape = CircleShape,
                        colors = colors,
                        clay = clay,
                        moldedVariant = ClayMoldedVariant.Control,
                        backgroundColor = if (enabled) colors.raised else colors.surface,
                        tinted = true,
                        tintedPalette = eff,
                        enabled = enabled
                    )
                    .then(if (!enabled) Modifier.border(1.dp, clay.boundary.copy(alpha = 0.65f), CircleShape) else Modifier),
                contentAlignment = Alignment.Center
            ) {
                CompositionLocalProvider(LocalContentColor provides if (enabled) colors.text else colors.textMuted) {
                    content()
                }
            }
        }
        return
    }
    Box(
        Modifier
            .size(ArtistGlassSize)
            .motionPressScale(MotionPressTier.Row, enabled = enabled)
            .alpha(if (enabled) 1f else 0.45f)
            .clip(CircleShape)
            .background(artistColors.deep.copy(alpha = 0.34f))
            .background(
                Brush.linearGradient(
                    0f to Color.White.copy(alpha = 0.22f),
                    0.42f to Color.White.copy(alpha = 0.05f),
                    0.58f to Color.White.copy(alpha = 0.02f),
                    1f to Color.White.copy(alpha = 0.12f),
                    start = Offset(0f, 0f),
                    end = Offset(Float.POSITIVE_INFINITY, Float.POSITIVE_INFINITY)
                )
            )
            .border(
                1.dp,
                Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.45f), Color.White.copy(alpha = 0.10f))),
                CircleShape
            )
            .clickable(enabled = enabled, role = Role.Button, onClickLabel = label, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center
    ) { content() }
}

@Composable
private fun ArtistActions(
    name: String,
    biography: String,
    image: String?,
    tracks: List<Song>,
    artistColors: ArtistPageColors,
    onPlay: () -> Unit,
    onShuffle: () -> Unit
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    var showBioSheet by remember { mutableStateOf(false) }

    if (isMinimal) {
        Column(Modifier.fillMaxWidth().padding(horizontal = Gutter)) {
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                MinimalPrimaryButton(
                    onClick = onPlay,
                    enabled = tracks.isNotEmpty(),
                    tinted = true,
                    modifier = Modifier.weight(1f)
                ) {
                    Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(uiText("player.play"), maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                MinimalSecondaryButton(
                    onClick = onShuffle,
                    enabled = tracks.size > 1,
                    tinted = true
                ) {
                    Icon(Icons.Default.Shuffle, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(uiText("collection.shuffle"), maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                if (biography.isNotBlank()) {
                    MinimalIconButton(
                        icon = Icons.Outlined.Info,
                        label = "${uiText("android.ui.about")} $name",
                        onClick = { showBioSheet = true },
                        tinted = true,
                        outlined = true,
                        boxSize = 44.dp
                    )
                }
            }
            Spacer(Modifier.height(14.dp))
            MinimalHairlineDivider(MinimalTintedLine)
        }
        if (showBioSheet && biography.isNotBlank()) {
            ArtistBiographySheet(
                name = name,
                biography = biography,
                image = image,
                artistColors = artistColors,
                onDismiss = { showBioSheet = false }
            )
        }
        return
    }

    val clayEff = if (isClay) clayEffectivePalette(colors, clay, OpenfyTheme.isDark, tinted = true, tintedPalette = LocalClayTintedPalette.current, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay) else null
    // Apple Music's mobile order: info on the left, play in the middle, shuffle on the right. The info slot keeps
    // its width when there is no biography so play stays on the page's centre line.
    Row(
        Modifier.fillMaxWidth().padding(horizontal = Gutter),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterHorizontally)
    ) {
        if (biography.isNotBlank()) {
            ArtistGlassButton(
                onClick = { showBioSheet = true },
                label = "${uiText("android.ui.about")} $name",
                artistColors = artistColors
            ) {
                Icon(Icons.Outlined.Info, contentDescription = null, tint = if (isClay) clayEff!!.colors.text else Color.White, modifier = Modifier.size(22.dp))
            }
        } else {
            Spacer(Modifier.size(ArtistGlassSize))
        }
        if (isClay) {
            val eff = clayEff!!
            val playEnabled = tracks.isNotEmpty()
            val playInk = if (playEnabled) eff.colors.onAccent else eff.colors.textMuted
            // Page-level primary "Reproducir": accent-filled molded circle (NO gloss, NO bounce glow).
            Box(
                Modifier
                    .size(56.dp)
                    .clayPressFeedback(eff.clay, CircleShape, enabled = playEnabled, scaleTarget = 0.97f)
                    .clay(
                        tier = ClayTier.Molded,
                        shape = CircleShape,
                        colors = eff.colors,
                        clay = eff.clay,
                        moldedVariant = ClayMoldedVariant.Accent,
                        tinted = true,
                        tintedPalette = eff,
                        enabled = playEnabled,
                        focusable = true
                    )
                    .clickable(enabled = playEnabled, role = Role.Button, onClick = onPlay)
                    .semantics { contentDescription = uiText("player.play") },
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Default.PlayArrow, contentDescription = null, tint = playInk, modifier = Modifier.size(32.dp))
            }
        } else {
            val playBg = Color.White
            val playInk = artistColors.deep
            IconButton(
                onClick = onPlay,
                enabled = tracks.isNotEmpty(),
                modifier = Modifier
                    .size(56.dp)
                    .motionPressScale(MotionPressTier.PrimaryFab, enabled = tracks.isNotEmpty(), squircleInMaterial = true)
                    .background(playBg, CircleShape)
                    .semantics { contentDescription = uiText("player.play") }
            ) {
                Icon(Icons.Default.PlayArrow, contentDescription = null, tint = playInk, modifier = Modifier.size(32.dp))
            }
        }
        ArtistGlassButton(
            onClick = onShuffle,
            enabled = tracks.size > 1,
            label = uiText("android.ui.playShuffled"),
            artistColors = artistColors
        ) {
            val shuffleTint = if (isClay) {
                if (tracks.size > 1) clayEff!!.colors.text else clayEff!!.colors.textMuted
            } else Color.White
            Icon(Icons.Default.Shuffle, contentDescription = null, tint = shuffleTint, modifier = Modifier.size(22.dp))
        }
    }

    if (showBioSheet && biography.isNotBlank()) {
        ArtistBiographySheet(
            name = name,
            biography = biography,
            image = image,
            artistColors = artistColors,
            onDismiss = { showBioSheet = false }
        )
    }
}

@Composable
private fun ArtistBiographySheet(
    name: String,
    biography: String,
    image: String?,
    artistColors: ArtistPageColors,
    onDismiss: () -> Unit
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val colors = OpenfyTheme.colors
    val eff = clayEffectivePalette(OpenfyTheme.colors, OpenfyTheme.clay, OpenfyTheme.isDark, tinted = true, tintedPalette = LocalClayTintedPalette.current, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        shape = when {
            isMinimal -> MinimalSheetShape
            isClay -> claySheetShape(eff.clay)
            else -> BottomSheetDefaults.ExpandedShape
        },
        tonalElevation = if (isMinimal) 0.dp else BottomSheetDefaults.Elevation,
        scrimColor = if (isMinimal) minimalScrimColor(colors) else BottomSheetDefaults.ScrimColor,
        containerColor = when {
            isMinimal -> colors.surface
            isClay -> eff.colors.surface
            else -> artistColors.deep
        },
        contentColor = if (isClay) eff.colors.text else TintedPageText,
        dragHandle = when {
            isMinimal -> null
            isClay -> ({ BottomSheetDefaults.DragHandle(color = eff.clay.boundary) })
            else -> ({ BottomSheetDefaults.DragHandle() })
        },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .then(if (isMinimal) Modifier.minimalSheetTopBorder(MinimalTintedControlBorder) else Modifier)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp)
                .padding(top = if (isMinimal) 12.dp else 0.dp, bottom = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            if (isMinimal) {
                Box(Modifier.size(width = 36.dp, height = 2.dp).background(MinimalTintedControlBorder))
            }
            if (!image.isNullOrBlank()) {
                Cover(
                    image,
                    Modifier.size(128.dp).clip(CircleShape),
                    128.dp,
                    if (isClay) clayArtworkFallbackColor(eff.colors, eff.clay, eff.dark) else artistColors.surface
                )
            }
            Text(
                name,
                color = if (isClay) eff.colors.text else Color.White,
                style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold),
                textAlign = TextAlign.Center
            )
            Column(
                Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Text(
                    uiText("android.ui.about"),
                    color = if (isClay) eff.colors.text else Color.White,
                    style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold)
                )
                Text(
                    biography,
                    color = if (isClay) eff.colors.textMuted else ArtistSecondaryText,
                    style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 22.sp)
                )
            }
        }
    }
}

@Composable private fun CollectionActions(
    vm: OpenfyViewModel,playlist: PlaylistRow?,tracks: List<Song>,fullTracks: List<Song>,songMap: Map<String,Song>,
    requestNotifications: ()->Unit,onRename: (PlaylistRow)->Unit,onDelete: (PlaylistRow)->Unit,onShare: (PlaylistRow)->Unit
) {
    val colors=OpenfyTheme.colors
    fun isDownloadable(song: Song) = song.source=="youtube" && !(songMap[song.id]?.offlineReady ?: song.offlineReady)

    val downloadable=remember(tracks,songMap) { tracks.distinctBy { it.id }.filter(::isDownloadable) }
    var pendingDownload by remember { mutableStateOf<List<Song>?>(null) }
    fun downloadSongs(songs: List<Song>) {
        val remaining=songs.filter(::isDownloadable)
        if(remaining.isNotEmpty()) {
            requestNotifications()
            remaining.forEach { vm.download(it) }
        }
    }
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val clay = OpenfyTheme.clay
    val lilac = OpenfyTheme.isGlass
    val translucent = isGlassTranslucent()
    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(if(lilac || isClay || isMinimal) 8.dp else 0.dp)) {
        if (isMinimal) {
            MinimalIconButton(Icons.Default.Shuffle, uiText("collection.shuffle"), enabled = tracks.isNotEmpty(), outlined = true, onClick = {
                tracks.firstOrNull()?.let { vm.play(it, tracks, true) }
            })
            MinimalIconButton(Icons.Default.Download, uiText("collection.download"), enabled = downloadable.isNotEmpty(), outlined = true, onClick = {
                if (downloadable.size > 10) pendingDownload = downloadable
                else downloadSongs(downloadable)
            })
        } else if (isClay) {
            ClayIconPillButton(Icons.Default.Shuffle, uiText("collection.shuffle"), enabled = tracks.isNotEmpty(), onClick = {
                tracks.firstOrNull()?.let { vm.play(it, tracks, true) }
            })
            ClayIconPillButton(Icons.Default.Download, uiText("collection.download"), enabled = downloadable.isNotEmpty(), onClick = {
                if (downloadable.size > 10) pendingDownload = downloadable
                else downloadSongs(downloadable)
            })
        } else if (lilac) {
            CollectionGlassAction(Icons.Default.Shuffle, uiText("collection.shuffle"), tracks.isNotEmpty(), colors, translucent) {
                tracks.firstOrNull()?.let { vm.play(it, tracks, true) }
            }
            CollectionGlassAction(Icons.Default.Download, uiText("collection.download"), downloadable.isNotEmpty(), colors, translucent) {
                if(downloadable.size>10) pendingDownload=downloadable
                else downloadSongs(downloadable)
            }
        } else {
            IconButton(
                onClick={ tracks.firstOrNull()?.let { vm.play(it,tracks,true) } },
                enabled=tracks.isNotEmpty(),modifier=Modifier.size(48.dp)
            ) { Icon(Icons.Default.Shuffle,uiText("collection.shuffle"),Modifier.size(24.dp)) }
            IconButton(
                onClick={
                    if(downloadable.size>10) pendingDownload=downloadable
                    else downloadSongs(downloadable)
                },
                enabled=downloadable.isNotEmpty(),modifier=Modifier.size(48.dp)
            ) { Icon(Icons.Default.Download,uiText("collection.download")) }
        }
        if(playlist!=null) {
            PlaylistActions(playlist,{ onRename(playlist) },{ onDelete(playlist) },{ onShare(playlist) }) {
                val keep=!playlist.keepDownloaded
                if(keep && fullTracks.any(::isDownloadable)) requestNotifications()
                vm.run {
                    vm.app.repository.savePlaylist(playlist.copy(keepDownloaded=keep))
                    if(keep) vm.app.downloads.syncCollections()
                }
            }
        }
        Spacer(Modifier.weight(1f))
        if (isMinimal) {
            MinimalPrimaryButton(
                onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks) } },
                enabled = tracks.isNotEmpty(),
                contentPadding = PaddingValues(horizontal = 18.dp, vertical = 12.dp)
            ) {
                Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(20.dp))
                Spacer(Modifier.width(6.dp))
                Text(uiText("player.play"), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        } else if (isClay) {
            val playEnabled = tracks.isNotEmpty()
            // Page-level primary "Reproducir": accent-filled molded circle (NO gloss, NO bounce glow).
            Box(
                Modifier
                    .size(56.dp)
                    .clayPressFeedback(clay, CircleShape, enabled = playEnabled, scaleTarget = 0.97f)
                    .clay(
                        tier = ClayTier.Molded,
                        shape = CircleShape,
                        colors = colors,
                        clay = clay,
                        moldedVariant = ClayMoldedVariant.Accent,
                        enabled = playEnabled,
                        focusable = true
                    )
                    .clickable(enabled = playEnabled, role = Role.Button) { tracks.firstOrNull()?.let { vm.play(it, tracks) } }
                    .semantics { contentDescription = uiText("player.play") },
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Default.PlayArrow, null, Modifier.size(32.dp), tint = if (playEnabled) colors.onAccent else colors.textMuted)
            }
        } else {
            val playShadow = if (lilac && isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark) && tracks.isNotEmpty()) {
                val shadowTint = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens)
                Modifier.shadow(8.dp, CircleShape, ambientColor = shadowTint, spotColor = shadowTint)
            } else Modifier
            val playModifier = Modifier.size(56.dp).motionPressScale(MotionPressTier.PrimaryFab, enabled = tracks.isNotEmpty(), squircleInMaterial = true)
                .openfyFocusRing(CircleShape).then(playShadow)
            IconButton(
                onClick={ tracks.firstOrNull()?.let { vm.play(it,tracks) } },
                enabled=tracks.isNotEmpty(),
                modifier=playModifier.background(if(tracks.isEmpty()) colors.raised else colors.accent,CircleShape),
                colors=IconButtonDefaults.iconButtonColors(contentColor=colors.onAccent,disabledContentColor=colors.textMuted)
            ) { Icon(Icons.Default.PlayArrow,uiText("player.play"),Modifier.size(32.dp)) }
        }
    }
    pendingDownload?.let { songs ->
        AlertDialog(
            onDismissRequest={ pendingDownload=null },
            modifier=if (isMinimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalDialogShape) else Modifier,
            shape = when {
                isMinimal -> MinimalDialogShape
                isClay -> clayDialogShape(clay)
                else -> AlertDialogDefaults.shape
            },
            tonalElevation = if (isMinimal) 0.dp else AlertDialogDefaults.TonalElevation,
            containerColor=when {
                isMinimal -> colors.surface
                isClay -> colors.surface
                lilac -> colors.glassSolid
                else -> AlertDialogDefaults.containerColor
            },
            titleContentColor = if (isClay || isMinimal) colors.text else AlertDialogDefaults.titleContentColor,
            title={ Text("${uiText("collection.download")} · ${songCount(songs.size)}") },
            confirmButton={
                TextButton(onClick={ pendingDownload=null; downloadSongs(songs) }) { Text(uiText("collection.download")) }
            },
            dismissButton={ TextButton(onClick={ pendingDownload=null }) { Text(uiText("common.cancel")) } }
        )
    }
}

@Composable private fun CollectionGlassAction(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    enabled: Boolean,
    colors: OpenfyColors,
    translucent: Boolean,
    action: () -> Unit
) {
    IconButton(
        onClick = action,
        enabled = enabled,
        modifier = Modifier.size(48.dp).motionPressScale(MotionPressTier.Row, enabled = enabled).openfyFocusRing(CircleShape, offset = (-1).dp)
    ) {
        Box(
            Modifier.size(42.dp).alpha(if (enabled) 1f else 0.45f)
                .openfyGlass(CircleShape, GlassLevel.Control, translucent),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, label, tint = colors.text, modifier = Modifier.size(21.dp))
        }
    }
}

@Composable private fun PlaylistActions(
    playlist: PlaylistRow,onRename: ()->Unit,onDelete: ()->Unit,onShare: ()->Unit,onKeepDownloaded: ()->Unit
) {
    val colors = OpenfyTheme.colors
    val lilac = OpenfyTheme.isGlass
    val isClay = OpenfyTheme.isClay
    val isMinimal = OpenfyTheme.isMinimal
    var open by remember { mutableStateOf(false) }
    Box {
        if (isMinimal) {
            MinimalIconButton(Icons.Default.MoreHoriz, uiText("android.ui.collectionOptions"), onClick = { open = true }, outlined = true)
        } else if (isClay) {
            ClayIconPillButton(Icons.Default.MoreHoriz,uiText("android.ui.collectionOptions"),onClick={ open=true })
        } else if (lilac) {
            CollectionGlassAction(Icons.Default.MoreHoriz,uiText("android.ui.collectionOptions"),true,colors,isGlassTranslucent()) { open=true }
        } else {
            ActionIcon(Icons.Default.MoreHoriz,uiText("android.ui.collectionOptions")) { open=true }
        }
        DropdownMenu(
            expanded=open,
            onDismissRequest={ open=false },
            shape=if (isMinimal) MinimalControlShape else MenuDefaults.shape,
            tonalElevation=if (isMinimal) 0.dp else MenuDefaults.TonalElevation,
            shadowElevation=if (isMinimal) 0.dp else MenuDefaults.ShadowElevation,
            border=if (isMinimal) BorderStroke(1.dp, minimalControlBorderColor(OpenfyTheme.tokens)) else null,
            containerColor=when {
                isMinimal -> colors.surface
                lilac || isClay -> colors.glassSolid
                else -> MenuDefaults.containerColor
            }
        ) {
            DropdownMenuItem(text={ Text(uiText("common.rename")) },onClick={ open=false; onRename() })
            DropdownMenuItem(text={ Text("Compartir playlist") },onClick={ open=false; onShare() })
            DropdownMenuItem(text={ Text(uiText("common.delete")) },onClick={ open=false; onDelete() })
            DropdownMenuItem(
                text={ Text(uiText("collection.keepDownloaded")) },
                onClick={ open=false; onKeepDownloaded() },
                modifier=Modifier.semantics {
                    stateDescription=if(playlist.keepDownloaded) uiText("common.on") else uiText("common.off")
                },
                trailingIcon={ if(playlist.keepDownloaded) Icon(Icons.Default.Check,null,tint=OpenfyTheme.colors.accent) }
            )
        }
    }
}

@Composable private fun ExpandableBiography(description: String,collapsedLines: Int,expandLabel: String,artist: Boolean = false) {
    var expanded by rememberSaveable(description) { mutableStateOf(false) }
    var hasOverflow by remember(description) { mutableStateOf(false) }
    val reduced = LocalReducedMotion.current
    val sizeMod = if (reduced) Modifier else Modifier.animateContentSize()
    Column(Modifier.fillMaxWidth().then(sizeMod)) {
        val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
        val isMinimal = OpenfyTheme.isMinimal
        Text(
            description,
            color = if (artist && isClay) OpenfyTheme.colors.textMuted else if (artist) ArtistSecondaryText else OpenfyTheme.colors.textMuted,
            style = MaterialTheme.typography.bodyMedium,
            maxLines = if (expanded) Int.MAX_VALUE else collapsedLines,
            overflow = TextOverflow.Ellipsis,
            onTextLayout = { if (!expanded) hasOverflow = it.hasVisualOverflow }
        )
        val focusMod = when {
            isMinimal -> Modifier.minimalFocusRing(MinimalControlShape, inward = false, tinted = artist)
            isClay -> Modifier.clayFocusRing(CircleShape, focusColor = OpenfyTheme.colors.focus, tinted = artist)
            else -> Modifier
        }
        val textBtnColor = when {
            artist && isMinimal -> OpenfyTheme.darkColors.accent
            artist && isClay -> OpenfyTheme.colors.accent
            artist -> Color.White
            else -> MaterialTheme.colorScheme.primary
        }
        if(expanded || hasOverflow) TextButton(onClick={ expanded=!expanded },modifier=focusMod.heightIn(min=48.dp),
            colors=ButtonDefaults.textButtonColors(contentColor=textBtnColor)) {
            Text(if(expanded) uiText("android.ui.readLess") else expandLabel)
        }
    }
}

internal fun LazyListScope.noCollectionMatches(key: String,clear: ()->Unit) {
    gutterItem(key) { EmptyCollection(uiText("android.ui.noMatches"),uiText("library.filters.clearFilters"),clear) }
}

@Composable private fun EmptyCollection(title: String,actionLabel: String? = null,onAction: ()->Unit = {}) {
    val isMinimal = OpenfyTheme.isMinimal
    val clayFocus = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) Modifier.clayFocusRing(CircleShape) else Modifier
    Column(Modifier.padding(vertical=SectionGap),verticalArrangement=Arrangement.spacedBy(if (isMinimal) 8.dp else 6.dp)) {
        Text(title,style=if (isMinimal) MaterialTheme.typography.titleLarge.minimalWrapping(LocalStrings.current.locale) else MaterialTheme.typography.titleLarge)
        if(actionLabel!=null) {
            if (isMinimal) MinimalSecondaryButton(onClick = onAction) { Text(actionLabel) }
            else TextButton(onClick=onAction,modifier=clayFocus.heightIn(min=48.dp)) { Text(actionLabel) }
        }
    }
}

private fun formatAlbumDuration(tracks: List<Song>): String? {
    if (tracks.isEmpty() || tracks.any { it.duration <= 0 }) return null
    val totalMs = tracks.sumOf { it.duration }
    val totalMinutes = totalMs / 60_000
    val hours = totalMinutes / 60
    val minutes = totalMinutes % 60
    return if (hours > 0) {
        if (minutes > 0) "$hours h $minutes min" else "$hours h"
    } else {
        "$minutes min"
    }
}

@Composable
private fun AlbumHeader(
    title: String,
    artist: String?,
    artistLinks: List<ArtistLinkRef>,
    year: Int?,
    artwork: String?,
    description: String?,
    descriptionSource: String,
    albumTint: AlbumTintColors,
    tracks: List<Song>,
    fullTracks: List<Song>,
    songMap: Map<String, Song>,
    heroModifier: Modifier,
    titleModifier: Modifier,
    heroTopPadding: Dp,
    updateNotice: (@Composable () -> Unit)?,
    vm: OpenfyViewModel,
    requestNotifications: () -> Unit,
    albumId: String?
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    val clayEff = if (isClay) clayEffectivePalette(colors, clay, OpenfyTheme.isDark, tinted = true, tintedPalette = LocalClayTintedPalette.current, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay) else null
    var dialogOpen by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxWidth().then(heroModifier).padding(top = heroTopPadding)) {
        if (updateNotice != null) {
            Box(Modifier.padding(horizontal = Gutter)) { updateNotice() }
            Spacer(Modifier.height(6.dp))
        }

        BoxWithConstraints(
            Modifier.fillMaxWidth(),
            contentAlignment = Alignment.Center
        ) {
            val panelWidth = maxWidth
            val coverSize = minOf(216.dp, panelWidth * 0.56f, (panelWidth - 40.dp).coerceAtLeast(0.dp))
            val shape = if (isMinimal) RoundedCornerShape(MinimalPanelRadius) else if (isClay) clayCardShape(clay) else RoundedCornerShape(12.dp)
            val shadowTint = if (isClay) clayEff!!.dropContact else Color.Black
            val artworkModifier = if (isMinimal) {
                Modifier.size(coverSize).clip(shape)
            } else {
                Modifier.size(coverSize)
                    .shadow(if (isClay) 16.dp else 12.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
                    .clip(shape)
            }

            MotionArtwork(
                artist = artist,
                album = title,
                fallback = artwork,
                playing = !dialogOpen,
                modifier = artworkModifier,
                shape = shape
            )
        }

        Spacer(Modifier.height(16.dp))

        Column(
            Modifier.fillMaxWidth().padding(horizontal = Gutter),
            horizontalAlignment = Alignment.Start
        ) {
            val albumTitleStyle = MaterialTheme.typography.headlineMedium.copy(
                fontSize = 28.sp,
                lineHeight = 32.sp,
                fontWeight = if (isMinimal) FontWeight.SemiBold else FontWeight.Bold
            )
            Text(
                title,
                modifier = titleModifier,
                color = if (isClay) clayEff!!.colors.text else TintedPageText,
                style = if (isMinimal) albumTitleStyle.minimalWrapping(LocalStrings.current.locale) else albumTitleStyle
            )

            val displayArtists = artistLinks.ifEmpty {
                artist?.takeIf { it.isNotBlank() }?.let { listOf(ArtistLinkRef(null, it)) }.orEmpty()
            }
            if (displayArtists.isNotEmpty()) {
                Spacer(Modifier.height(4.dp))
                val artistColor = if (isClay) clayEff!!.colors.text else TintedPageText
                val artistStyle = MaterialTheme.typography.bodyLarge.copy(
                    fontSize = 16.sp,
                    lineHeight = 22.sp,
                    fontWeight = if (isMinimal) FontWeight.SemiBold else FontWeight.Medium
                )
                val librarySongs = songMap.values
                FlowRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                    verticalArrangement = Arrangement.Center
                ) {
                    displayArtists.forEachIndexed { index, ref ->
                        val clickable = vm.canOpenArtistLink(ref, librarySongs)
                        val rowShape = RoundedCornerShape(6.dp)
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = if (clickable) {
                                val focusMod = when {
                                    isMinimal -> Modifier.minimalFocusRing(rowShape, inward = true, tinted = true)
                                    isClay -> Modifier.clayFocusRing(rowShape, focusColor = colors.focus, tinted = true, offset = 2.dp)
                                    else -> Modifier.openfyFocusRing(rowShape)
                                }
                                Modifier
                                    .then(focusMod)
                                    .clip(rowShape)
                                    .clickable(role = Role.Button) { vm.openArtistLink(ref, artwork) }
                                    .padding(vertical = 2.dp)
                            } else {
                                Modifier.padding(vertical = 2.dp)
                            }
                        ) {
                            Text(
                                ref.name,
                                color = artistColor,
                                style = artistStyle
                            )
                            if (clickable) {
                                Icon(
                                    Icons.AutoMirrored.Filled.KeyboardArrowRight,
                                    contentDescription = null,
                                    tint = if (isClay) clayEff!!.colors.textMuted else albumTint.mutedColor,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                        }
                        if (index < displayArtists.lastIndex) {
                            Text(
                                ", ",
                                color = artistColor,
                                style = artistStyle,
                                modifier = Modifier.padding(vertical = 2.dp)
                            )
                        }
                    }
                }
            }

            if (year != null) {
                Spacer(Modifier.height(2.dp))
                Text(
                    year.toString(),
                    color = if (isClay) clayEff!!.colors.textMuted else albumTint.mutedColor,
                    style = MaterialTheme.typography.bodySmall.copy(
                        fontSize = 13.sp,
                        lineHeight = 18.sp
                    )
                )
            }

            if (!description.isNullOrBlank()) {
                Spacer(Modifier.height(12.dp))
                AlbumDescriptionBlock(
                    description = description,
                    albumTint = albumTint,
                    onOpenDialog = { dialogOpen = true }
                )
            }

            Spacer(Modifier.height(20.dp))

            val sheetArtist = displayArtists
                .takeIf { it.isNotEmpty() }
                ?.joinToString(", ") { it.name }
                ?: artist

            AlbumActions(
                vm = vm,
                title = title,
                artist = sheetArtist,
                artwork = artwork,
                tracks = tracks,
                fullTracks = fullTracks,
                songMap = songMap,
                requestNotifications = requestNotifications,
                albumId = albumId,
                albumTint = albumTint,
                onOpenAbout = if (!description.isNullOrBlank()) ({ dialogOpen = true }) else null
            )

            Spacer(Modifier.height(16.dp))

            val trackCountText = songCount(fullTracks.size)
            val durationText = formatAlbumDuration(fullTracks)
            val summary = if (durationText != null) "$trackCountText   $durationText" else trackCountText
            Text(
                summary,
                color = if (isClay) clayEff!!.colors.textMuted else albumTint.mutedColor,
                style = MaterialTheme.typography.bodySmall.copy(
                    fontSize = 13.sp,
                    lineHeight = 18.sp
                )
            )
            Spacer(Modifier.height(8.dp))
            if (isMinimal) {
                MinimalHairlineDivider(MinimalTintedLine)
                Spacer(Modifier.height(8.dp))
            }
        }
    }

    if (dialogOpen && !description.isNullOrBlank()) {
        val attribution = if (descriptionSource == "apple") uiText("android.ui.textApple") else uiText("android.ui.textYouTube")
        AlertDialog(
            onDismissRequest = { dialogOpen = false },
            modifier = if (isMinimal) Modifier.border(1.dp, MinimalTintedControlBorder, MinimalDialogShape) else Modifier,
            shape = when {
                isMinimal -> MinimalDialogShape
                isClay -> clayDialogShape(clayEff!!.clay)
                else -> AlertDialogDefaults.shape
            },
            tonalElevation = if (isMinimal) 0.dp else AlertDialogDefaults.TonalElevation,
            title = {
                Text(
                    title,
                    color = if (isClay) clayEff!!.colors.text else TintedPageText,
                    style = MaterialTheme.typography.titleLarge.copy(fontWeight = if (isMinimal) FontWeight.SemiBold else FontWeight.Bold)
                )
            },
            text = {
                Column(
                    Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(16.dp)
                ) {
                    Text(
                        description,
                        color = if (isClay) clayEff!!.colors.text else TintedPageText,
                        style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 22.sp)
                    )
                    Text(
                        attribution,
                        color = if (isClay) clayEff!!.colors.textMuted else albumTint.mutedColor,
                        style = MaterialTheme.typography.labelMedium
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { dialogOpen = false }) {
                    Text(uiText("common.close"), color = if (isMinimal) OpenfyTheme.darkColors.accent else if (isClay) clayEff!!.colors.accent else TintedPageAccent)
                }
            },
            containerColor = if (isMinimal) colors.surface else if (isClay) clayEff!!.colors.surface else TintedPageSurface
        )
    }
}

@Composable
private fun AlbumDescriptionBlock(
    description: String,
    albumTint: AlbumTintColors,
    onOpenDialog: () -> Unit
) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val eff = if (isClay) clayEffectivePalette(OpenfyTheme.colors, OpenfyTheme.clay, OpenfyTheme.isDark, tinted = true, tintedPalette = LocalClayTintedPalette.current, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay) else null
    val accentColor = if (isMinimal) OpenfyTheme.darkColors.accent else if (isClay) eff!!.colors.accent else Color.White
    var hasOverflow by remember(description) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().widthIn(max = 650.dp)) {
        Text(
            description,
            color = if (isClay) eff!!.colors.textMuted else albumTint.mutedColor,
            style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp, lineHeight = 21.sp),
            maxLines = 3,
            overflow = TextOverflow.Ellipsis,
            onTextLayout = { hasOverflow = it.hasVisualOverflow }
        )
        if (hasOverflow) {
            val focusMod = when {
                isMinimal -> Modifier.minimalFocusRing(MinimalControlShape, inward = false, tinted = true)
                isClay -> Modifier.clayFocusRing(CircleShape, focusColor = eff!!.colors.focus, tinted = true)
                else -> Modifier
            }
            TextButton(
                onClick = onOpenDialog,
                modifier = focusMod.heightIn(min = 48.dp),
                colors = ButtonDefaults.textButtonColors(contentColor = accentColor)
            ) {
                Text(uiText("android.ui.more"))
            }
        }
    }
}

@Composable
private fun AlbumActions(
    vm: OpenfyViewModel,
    title: String,
    artist: String?,
    artwork: String?,
    tracks: List<Song>,
    fullTracks: List<Song>,
    songMap: Map<String, Song>,
    requestNotifications: () -> Unit,
    albumId: String?,
    albumTint: AlbumTintColors,
    onOpenAbout: (() -> Unit)?
) {
    val strings = LocalStrings.current
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val colors = OpenfyTheme.colors
    val clay = OpenfyTheme.clay
    fun isDownloadable(song: Song) = song.source == "youtube" && !(songMap[song.id]?.offlineReady ?: song.offlineReady)
    val downloadable = remember(tracks, songMap) { tracks.distinctBy { it.id }.filter(::isDownloadable) }
    var pendingDownload by remember { mutableStateOf<List<Song>?>(null) }
    var menuOpen by remember { mutableStateOf(false) }
    val keptAlbums by vm.keptAlbums.collectAsState()
    val library by vm.library.collectAsState()
    val saved = albumId != null && library.savedAlbums.any { it.id == albumId }
    val savable = albumId != null && (saved || fullTracks.isNotEmpty())
    val saveLabel = strings.t(if (saved) "collection.removeFromLibrary" else "collection.saveToLibrary")
    val saveIcon = if (saved) Icons.Default.Bookmark else Icons.Default.BookmarkBorder
    val hasMenuActions = tracks.isNotEmpty() || savable || onOpenAbout != null
    fun downloadSongs(songs: List<Song>) {
        val remaining = songs.filter(::isDownloadable)
        if (remaining.isNotEmpty()) {
            requestNotifications()
            remaining.forEach { vm.download(it) }
        }
    }
    fun requestDownload() {
        if (downloadable.size > 10) pendingDownload = downloadable
        else downloadSongs(downloadable)
    }

    if (isMinimal) {
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            BoxWithConstraints(Modifier.weight(1f)) {
                // Beside four icon buttons, a narrow phone has no room for the label.
                val labelled = maxWidth >= 66.dp + 78.dp * LocalDensity.current.fontScale
                MinimalPrimaryButton(
                    onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks) } },
                    enabled = tracks.isNotEmpty(),
                    tinted = true,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Icon(Icons.Default.PlayArrow, contentDescription = if (labelled) null else uiText("player.play"), modifier = Modifier.size(20.dp))
                    if (labelled) {
                        Spacer(Modifier.width(6.dp))
                        Text(uiText("player.play"), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            MinimalIconButton(
                icon = Icons.Default.Shuffle,
                label = uiText("collection.shuffle"),
                enabled = tracks.isNotEmpty(),
                tinted = true,
                outlined = true,
                boxSize = 44.dp,
                onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } }
            )
            if (downloadable.isNotEmpty()) {
                MinimalIconButton(
                    icon = Icons.Default.Download,
                    label = uiText("collection.download"),
                    tinted = true,
                    outlined = true,
                    boxSize = 44.dp,
                    onClick = ::requestDownload
                )
            }
            if (savable) {
                MinimalIconButton(
                    icon = saveIcon,
                    label = saveLabel,
                    tinted = true,
                    outlined = true,
                    boxSize = 44.dp,
                    onClick = { vm.toggleSavedAlbum(albumId) }
                )
            }
            MinimalIconButton(
                icon = Icons.Rounded.MoreHoriz,
                label = strings.t("collection.albumOptions"),
                enabled = hasMenuActions,
                tinted = true,
                outlined = true,
                boxSize = 44.dp,
                onClick = { menuOpen = true }
            )
        }
        pendingDownload?.let { songs ->
            AlertDialog(
                onDismissRequest = { pendingDownload = null },
                modifier = Modifier.border(1.dp, MinimalTintedControlBorder, MinimalDialogShape),
                shape = MinimalDialogShape,
                tonalElevation = 0.dp,
                containerColor = colors.surface,
                titleContentColor = TintedPageText,
                title = { Text("${uiText("collection.download")} · ${songCount(songs.size)}") },
                confirmButton = {
                    TextButton(onClick = { pendingDownload = null; downloadSongs(songs) }) { Text(uiText("collection.download"), color = OpenfyTheme.darkColors.accent) }
                },
                dismissButton = { TextButton(onClick = { pendingDownload = null }) { Text(uiText("common.cancel"), color = TintedPageText) } }
            )
        }
    } else {
        val clayEff = if (isClay) clayEffectivePalette(colors, clay, OpenfyTheme.isDark, tinted = true, tintedPalette = LocalClayTintedPalette.current, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay) else null
        Row(
            Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(if (savable) 12.dp else 16.dp)
        ) {
            if (isClay) {
                val eff = clayEff!!
                val playEnabled = tracks.isNotEmpty()
                val playInk = if (playEnabled) eff.colors.onAccent else eff.colors.textMuted
                // Page-level primary "Reproducir": accent-filled molded circle (NO gloss, NO bounce glow).
                Box(
                    Modifier
                        .size(56.dp)
                        .clayPressFeedback(eff.clay, CircleShape, enabled = playEnabled, scaleTarget = 0.97f)
                        .clay(
                            tier = ClayTier.Molded,
                            shape = CircleShape,
                            colors = eff.colors,
                            clay = eff.clay,
                            moldedVariant = ClayMoldedVariant.Accent,
                            tinted = true,
                            tintedPalette = eff,
                            enabled = playEnabled,
                            focusable = true
                        )
                        .clickable(enabled = playEnabled, role = Role.Button) { tracks.firstOrNull()?.let { vm.play(it, tracks) } }
                        .semantics { contentDescription = uiText("player.play") },
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        Icons.Default.PlayArrow,
                        contentDescription = null,
                        tint = playInk,
                        modifier = Modifier.size(32.dp)
                    )
                }
            } else {
                val playBg = if (tracks.isEmpty()) TintedPageRaised else TintedPageAccent
                val playInk = Color.Black
                IconButton(
                    onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks) } },
                    enabled = tracks.isNotEmpty(),
                    modifier = Modifier
                        .size(56.dp)
                        .motionPressScale(MotionPressTier.PrimaryFab, enabled = tracks.isNotEmpty(), squircleInMaterial = true)
                        .background(playBg, CircleShape)
                        .semantics { contentDescription = uiText("player.play") }
                ) {
                    Icon(
                        Icons.Default.PlayArrow,
                        contentDescription = null,
                        tint = playInk,
                        modifier = Modifier.size(32.dp)
                    )
                }
            }

            // With the save button, a labelled shuffle no longer fits a narrow phone.
            if (savable && isClay) {
                ClayIconPillButton(
                    icon = Icons.Default.Shuffle,
                    label = uiText("collection.shuffle"),
                    enabled = tracks.isNotEmpty(),
                    tinted = true,
                    tintedPalette = clayEff!!,
                    pillSize = 44.dp,
                    onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } }
                )
            } else if (savable) {
                IconButton(
                    onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } },
                    enabled = tracks.isNotEmpty(),
                    modifier = Modifier.size(48.dp).background(albumTint.surfaceColor, CircleShape)
                ) {
                    Icon(Icons.Default.Shuffle, uiText("collection.shuffle"), tint = TintedPageText)
                }
            } else if (isClay) {
                ClaySecondaryButton(
                    onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } },
                    enabled = tracks.isNotEmpty(),
                    tinted = true,
                    tintedPalette = clayEff!!
                ) {
                    Icon(Icons.Default.Shuffle, contentDescription = null, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(uiText("collection.shuffle"))
                }
            } else {
                FilledTonalButton(
                    onClick = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } },
                    enabled = tracks.isNotEmpty(),
                    modifier = Modifier.height(48.dp).motionPressScale(MotionPressTier.Row, enabled = tracks.isNotEmpty()),
                    colors = ButtonDefaults.filledTonalButtonColors(
                        containerColor = albumTint.surfaceColor,
                        contentColor = TintedPageText
                    )
                ) {
                    Icon(Icons.Default.Shuffle, contentDescription = null, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(uiText("collection.shuffle"))
                }
            }

            if (downloadable.isNotEmpty()) {
                if (isClay) {
                    ClayIconPillButton(
                        icon = Icons.Default.Download,
                        label = uiText("collection.download"),
                        tinted = true,
                        tintedPalette = clayEff!!,
                        pillSize = 44.dp,
                        onClick = ::requestDownload
                    )
                } else {
                    IconButton(
                        onClick = ::requestDownload,
                        modifier = Modifier.size(48.dp).background(albumTint.surfaceColor, CircleShape)
                    ) {
                        Icon(Icons.Default.Download, uiText("collection.download"), tint = TintedPageText)
                    }
                }
            }

            if (savable) {
                if (isClay) {
                    ClayIconPillButton(
                        icon = saveIcon,
                        label = saveLabel,
                        tinted = true,
                        tintedPalette = clayEff!!,
                        pillSize = 44.dp,
                        onClick = { vm.toggleSavedAlbum(albumId) }
                    )
                } else {
                    IconButton(
                        onClick = { vm.toggleSavedAlbum(albumId) },
                        modifier = Modifier.size(48.dp).background(albumTint.surfaceColor, CircleShape)
                    ) {
                        Icon(saveIcon, saveLabel, tint = TintedPageText)
                    }
                }
            }

            if (isClay) {
                ClayIconPillButton(
                    icon = Icons.Rounded.MoreHoriz,
                    label = strings.t("collection.albumOptions"),
                    enabled = hasMenuActions,
                    tinted = true,
                    tintedPalette = clayEff!!,
                    pillSize = 44.dp,
                    onClick = { menuOpen = true }
                )
            } else {
                IconButton(
                    onClick = { menuOpen = true },
                    enabled = hasMenuActions,
                    modifier = Modifier.size(48.dp).background(albumTint.surfaceColor, CircleShape)
                ) {
                    Icon(Icons.Rounded.MoreHoriz, strings.t("collection.albumOptions"), tint = TintedPageText)
                }
            }
        }

        pendingDownload?.let { songs ->
            AlertDialog(
                onDismissRequest = { pendingDownload = null },
                shape = if (isClay) clayDialogShape(clayEff!!.clay) else AlertDialogDefaults.shape,
                containerColor = if (isClay) clayEff!!.colors.surface else AlertDialogDefaults.containerColor,
                titleContentColor = if (isClay) clayEff!!.colors.text else AlertDialogDefaults.titleContentColor,
                title = { Text("${uiText("collection.download")} · ${songCount(songs.size)}") },
                confirmButton = {
                    TextButton(onClick = { pendingDownload = null; downloadSongs(songs) }) { Text(uiText("collection.download")) }
                },
                dismissButton = { TextButton(onClick = { pendingDownload = null }) { Text(uiText("common.cancel")) } }
            )
        }
    }

    if (menuOpen) {
        AlbumActionsSheet(
            title = title,
            artist = artist,
            artwork = artwork,
            tracks = tracks,
            hasDownloadable = downloadable.isNotEmpty(),
            dismiss = { menuOpen = false },
            onPlay = { tracks.firstOrNull()?.let { vm.play(it, tracks) } },
            onShuffle = { tracks.firstOrNull()?.let { vm.play(it, tracks, true) } },
            onPlayNext = { vm.playNext(tracks) },
            onAddToQueue = { vm.queue(tracks) },
            onDownload = ::requestDownload,
            kept = albumId?.let { it in keptAlbums },
            onKeepDownloaded = {
                val keep = albumId !in keptAlbums
                if (keep && fullTracks.any(::isDownloadable)) requestNotifications()
                albumId?.let { vm.keepAlbum(it, title, artwork, fullTracks, keep) }
            },
            saveLabel = saveLabel.takeIf { savable },
            saveIcon = saveIcon,
            onToggleSaved = { albumId?.let(vm::toggleSavedAlbum) },
            onOpenAbout = onOpenAbout
        )
    }
}

@Composable
private fun AlbumActionsSheet(
    title: String,
    artist: String?,
    artwork: String?,
    tracks: List<Song>,
    hasDownloadable: Boolean,
    dismiss: () -> Unit,
    onPlay: () -> Unit,
    onShuffle: () -> Unit,
    onPlayNext: () -> Unit,
    onAddToQueue: () -> Unit,
    onDownload: () -> Unit,
    kept: Boolean?,
    onKeepDownloaded: () -> Unit,
    saveLabel: String?,
    saveIcon: androidx.compose.ui.graphics.vector.ImageVector,
    onToggleSaved: () -> Unit,
    onOpenAbout: (() -> Unit)?
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val sheetBg = when {
        isMinimal -> colors.surface
        isClay -> colors.surface
        OpenfyTheme.isGlass -> colors.glassSolid
        else -> colors.surface
    }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun dismissSheet(after: () -> Unit = {}) {
        scope.launch { sheetState.hide() }.invokeOnCompletion {
            dismiss()
            after()
        }
    }
    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = sheetState,
        shape = when {
            isMinimal -> MinimalSheetShape
            isClay -> claySheetShape()
            else -> BottomSheetDefaults.ExpandedShape
        },
        tonalElevation = if (isMinimal) 0.dp else BottomSheetDefaults.Elevation,
        scrimColor = if (isMinimal) minimalScrimColor(colors) else BottomSheetDefaults.ScrimColor,
        containerColor = sheetBg,
        contentColor = colors.text,
        dragHandle = when {
            isMinimal -> null
            isClay -> ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(OpenfyTheme.clay)) })
            else -> ({ BottomSheetDefaults.DragHandle() })
        }
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .then(if (isMinimal) Modifier.minimalSheetTopBorder(minimalControlBorderColor(OpenfyTheme.tokens)) else Modifier)
        ) {
            if (isMinimal) {
                Box(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp), contentAlignment = Alignment.Center) {
                    Box(Modifier.size(width = 36.dp, height = 2.dp).background(minimalControlBorderColor(OpenfyTheme.tokens)))
                }
            }
            val coverShape = when {
                isMinimal -> RoundedCornerShape(MinimalPanelRadius)
                isClay -> RoundedCornerShape(10.dp)
                else -> RoundedCornerShape(8.dp)
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 24.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Cover(
                    source = artwork,
                    modifier = Modifier.size(48.dp).clip(coverShape),
                    size = 48.dp,
                    background = colors.surface
                )
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp)
                ) {
                    Text(
                        text = title,
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.text,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (!artist.isNullOrBlank()) {
                        Text(
                            text = artist,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textMuted,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
            if (isMinimal) MinimalHairlineDivider(colors.line)
            if (tracks.isNotEmpty()) {
                SheetAction(Icons.Default.PlayArrow, strings.t("collection.play")) {
                    onPlay()
                    dismissSheet()
                }
                if (tracks.size > 1) {
                    SheetAction(Icons.Default.Shuffle, strings.t("collection.shuffle")) {
                        onShuffle()
                        dismissSheet()
                    }
                }
                SheetAction(Icons.AutoMirrored.Rounded.PlaylistPlay, strings.t("collection.playNext")) {
                    onPlayNext()
                    dismissSheet()
                }
                SheetAction(Icons.AutoMirrored.Filled.QueueMusic, strings.t("collection.addToQueue")) {
                    onAddToQueue()
                    dismissSheet()
                }
                if (hasDownloadable) {
                    SheetAction(Icons.Default.Download, strings.t("collection.download")) {
                        dismissSheet(onDownload)
                    }
                }
                if (kept != null) {
                    SheetAction(Icons.Default.Download, strings.t("collection.keepDownloaded"), checked = kept) {
                        onKeepDownloaded()
                        dismissSheet()
                    }
                }
            }
            if (saveLabel != null) {
                SheetAction(saveIcon, saveLabel) {
                    onToggleSaved()
                    dismissSheet()
                }
            }
            onOpenAbout?.let { openAbout ->
                SheetAction(Icons.Outlined.Info, strings.t("collection.aboutAlbum")) {
                    dismissSheet(openAbout)
                }
            }
            Spacer(Modifier.height(24.dp))
        }
    }
}
