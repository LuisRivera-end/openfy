@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)

package app.openfy.android.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.PlaylistAdd
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.openfy.android.data.Song
import app.openfy.android.recognize.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import kotlin.math.sin

internal sealed interface RecognitionState {
    data object Permission : RecognitionState
    data object Denied : RecognitionState
    data object Listening : RecognitionState
    data object Matching : RecognitionState
    data class Found(val song: Song) : RecognitionState
    data class Review(val songs: List<Song>) : RecognitionState
    data class Failure(val messageKey: String) : RecognitionState
}

private suspend fun match(vm: OpenfyViewModel, track: IdentifiedTrack): RecognitionState {
    val result = vm.app.provider.call("recognizeMatch", track.params())
    return when (result.getValue("status").jsonPrimitive.content) {
        "matched" -> RecognitionState.Found(OpenfyViewModel.remoteSong(result.getValue("song").jsonObject))
        "review" -> RecognitionState.Review(result.getValue("candidates").jsonArray.take(3).map {
            OpenfyViewModel.remoteSong(it.jsonObject)
        })
        else -> RecognitionState.Failure("android.recognition.unmatched")
    }
}

@Composable
internal fun RecognitionSheet(vm: OpenfyViewModel, dismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val library by vm.library.collectAsState()
    var state by remember { mutableStateOf<RecognitionState>(RecognitionState.Permission) }
    var track by remember { mutableStateOf<IdentifiedTrack?>(null) }
    var restore by remember { mutableStateOf<((Boolean) -> Unit)?>(null) }
    var job by remember { mutableStateOf<Job?>(null) }
    var picker by remember { mutableStateOf<Song?>(null) }
    var create by remember { mutableStateOf<Song?>(null) }
    fun finish(resume: Boolean) {
        job?.cancel()
        restore?.invoke(resume)
        restore = null
        dismiss()
    }
    fun listen() {
        job?.cancel()
        track = null
        if (restore == null) restore = vm.pauseForRecognition {
            // A manual play ends our pause. Retrying must pause the new playback afresh.
            restore?.invoke(false)
            restore = null
            if (state == RecognitionState.Listening || state == RecognitionState.Matching) {
                job?.cancel()
                state = RecognitionState.Failure("android.recognition.interrupted")
            }
        }
        state = RecognitionState.Listening
        job = scope.launch {
            try {
                val result = identifyFirst(microphoneSnapshots()) {
                    if (it.size > MAX_SAMPLES - CHUNK) state = RecognitionState.Matching
                    RecognitionClient.identify(vm.app, it)
                }
                ensureActive()
                track = result
                if (result == null) {
                    state = RecognitionState.Failure("android.recognition.missing")
                } else {
                    state = RecognitionState.Matching
                    val found = match(vm, result)
                    ensureActive()
                    state = found
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                ensureActive()
                state = when (e) {
                    is SecurityException -> RecognitionState.Denied
                    is ServiceLimit -> RecognitionState.Failure("android.recognition.limited")
                    is MicrophoneError -> RecognitionState.Failure("android.recognition.microphone")
                    else -> RecognitionState.Failure(if (track == null) "android.recognition.network"
                        else "android.recognition.catalog")
                }
            }
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) listen() else state = RecognitionState.Denied
    }
    fun start() {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) listen()
        else permission.launch(Manifest.permission.RECORD_AUDIO)
    }
    LaunchedEffect(Unit) { start() }
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP && state != RecognitionState.Permission) finish(false)
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            job?.cancel()
            restore?.invoke(true)
            restore = null
        }
    }
    val colors = OpenfyTheme.colors
    ModalBottomSheet(
        onDismissRequest = { finish(true) },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = if (OpenfyTheme.isGlass) colors.glassSolid else colors.surface,
        contentColor = colors.text,
        shape = when {
            OpenfyTheme.isMinimal -> MinimalSheetShape
            OpenfyTheme.style == OpenfyThemeStyle.Clay -> claySheetShape()
            else -> BottomSheetDefaults.ExpandedShape
        }
    ) {
        RecognitionContent(
            state, track, library.songs, onClose = { finish(true) }, onRetry = ::start,
            onSettings = {
                finish(true)
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:${context.packageName}".toUri()))
            },
            onSearch = {
                track?.let { vm.query("${it.title} ${it.artist}", "songs"); vm.submitSearch() }
                finish(true)
            },
            onSelect = { state = RecognitionState.Found(it) },
            onPlay = { finish(false); vm.play(it) },
            onFavorite = { vm.favorite(it) },
            onAdd = { picker = it }
        )
    }
    picker?.let { song ->
        PlaylistPickerSheet(library.playlists, dismiss = { picker = null },
            onSelect = { row -> vm.run { vm.app.repository.addToPlaylist(row, song) } },
            onCreate = { create = song })
    }
    create?.let { song ->
        PlaylistNameDialog(null, dismiss = { create = null }, save = { name ->
            vm.run { vm.app.repository.addToPlaylist(vm.app.repository.createPlaylist(name), song) }
            create = null
        })
    }
}

@Composable
internal fun RecognitionContent(
    state: RecognitionState, track: IdentifiedTrack?, library: List<Song>,
    onClose: () -> Unit, onRetry: () -> Unit, onSettings: () -> Unit, onSearch: () -> Unit,
    onSelect: (Song) -> Unit, onPlay: (Song) -> Unit, onFavorite: (Song) -> Unit, onAdd: (Song) -> Unit
) {
    val colors = OpenfyTheme.colors
    val strings = LocalStrings.current
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Spacer(Modifier.width(48.dp))
            Text(strings.t("android.recognition.title"), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
            IconButton(onClick = onClose) { Icon(Icons.Rounded.Close, strings.t("common.close")) }
        }
        when (state) {
            RecognitionState.Permission, RecognitionState.Listening, RecognitionState.Matching -> {
                RecognitionWave(state == RecognitionState.Listening)
                Text(when (state) {
                    RecognitionState.Listening -> strings.t("android.recognition.listening")
                    RecognitionState.Matching -> strings.t("common.searching")
                    else -> strings.t("android.recognition.preparing")
                }, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.headlineSmall)
                Text(strings.t("android.recognition.privacy"), color = colors.textMuted, textAlign = TextAlign.Center)
                TextButton(onClick = onClose) { Text(strings.t("common.cancel")) }
            }
            RecognitionState.Denied -> {
                Text(strings.t("android.recognition.denied"), textAlign = TextAlign.Center)
                Button(onClick = onSettings) { Text(strings.t("android.recognition.settings")) }
                TextButton(onClick = onRetry) { Text(strings.t("android.recognition.tryAgain")) }
                TextButton(onClick = onSearch) { Text(strings.t("android.recognition.manual")) }
            }
            is RecognitionState.Failure -> {
                if (track != null) {
                    Text(track.title, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
                    Text(track.artist, color = colors.textMuted)
                }
                Text(strings.t(state.messageKey), textAlign = TextAlign.Center)
                Button(onClick = onRetry) { Text(strings.t("android.recognition.tryAgain")) }
                TextButton(onClick = onSearch) { Text(strings.t("android.recognition.manual")) }
            }
            is RecognitionState.Review -> {
                Text(strings.t("android.recognition.choose"), style = MaterialTheme.typography.titleMedium)
                state.songs.forEach { song ->
                    TextButton(onClick = { onSelect(song) }, modifier = Modifier.fillMaxWidth()) {
                        Cover(song.artwork, Modifier.size(48.dp), 48.dp)
                        Column(Modifier.weight(1f).padding(start = 12.dp)) {
                            Text(song.title, color = colors.text)
                            Text(listOf(song.artist, song.album).filter(String::isNotBlank).joinToString(" · "), color = colors.textMuted)
                        }
                        Icon(Icons.Rounded.ChevronRight, null, tint = colors.textMuted)
                    }
                }
                TextButton(onClick = onSearch) { Text(strings.t("android.recognition.manual")) }
            }
            is RecognitionState.Found -> {
                val song = state.song
                val favorite = library.firstOrNull { it.id == song.id }?.favorite == true
                Cover(song.artwork, Modifier.size(180.dp).clip(MaterialTheme.shapes.large), 180.dp)
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(song.title, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
                    Text(song.artist, color = colors.textMuted, textAlign = TextAlign.Center)
                }
                Button(onClick = { onPlay(song) }, modifier = Modifier.widthIn(max = 300.dp).fillMaxWidth().heightIn(min = 52.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = colors.accent, contentColor = colors.onAccent)) {
                    Icon(Icons.Rounded.PlayArrow, null)
                    Text(strings.t("player.play"), style = MaterialTheme.typography.titleMedium)
                }
                Row(Modifier.fillMaxWidth()) {
                    TextButton({ onFavorite(song) }, Modifier.weight(1f)) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(if (favorite) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder,
                                if (favorite) strings.t("player.unfavorite") else strings.t("player.favorite"), tint = if (favorite) colors.accent else colors.text)
                            Text(strings.t("android.recognition.favorite"), color = colors.text)
                        }
                    }
                    TextButton({ onAdd(song) }, Modifier.weight(1f)) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Icons.AutoMirrored.Rounded.PlaylistAdd, null, tint = colors.text)
                            Text(strings.t("android.recognition.add"), color = colors.text)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun RecognitionWave(listening: Boolean) {
    val phase = if (listening && OpenfyTheme.motionUi && !LocalReducedMotion.current) {
        val transition = rememberInfiniteTransition(label = "recognition")
        val value by transition.animateFloat(0f, 6.283185f, infiniteRepeatable(tween(1200, easing = LinearEasing)), label = "wave")
        value
    } else 0f
    Row(Modifier.height(90.dp), horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        repeat(13) { i ->
            val height = 12 + (30 + 28 * sin(i * 1.4f + phase)) * sin((i + 1) * 3.14159f / 14)
            Box(Modifier.size(6.dp, height.dp).background(OpenfyTheme.colors.accent, CircleShape))
        }
    }
}
