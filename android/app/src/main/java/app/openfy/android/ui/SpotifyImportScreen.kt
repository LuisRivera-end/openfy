package app.openfy.android.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.work.WorkInfo
import app.openfy.android.spotify.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

private const val SpotifyPrivacyUrl = "https://www.spotify.com/account/privacy/"

@Composable
fun SpotifyImportScreen(vm: OpenfyViewModel, onClose: () -> Unit) {
    val app = vm.app
    val context = LocalContext.current
    val browser = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val workInfos by remember(app) { SpotifyImportWork.observe(app) }.collectAsStateWithLifecycle(initialValue = emptyList())
    var plan by remember { mutableStateOf<SpotifyImportPlan?>(null) }
    var report by remember { mutableStateOf<SpotifyImportReport?>(null) }
    var preview by remember { mutableStateOf<SpotifyLibrary?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val currentPlan = plan
    val currentReport = report
    val selectedFile = preview
    val importWork = currentPlan?.let { current -> workInfos.filter { SpotifyImportWork.matches(current, it) } }.orEmpty()
    val activeWork = importWork.firstOrNull { !it.state.isFinished }
    val groups = remember(currentReport) { currentReport?.takeIf { it.complete }?.let { ImportGroups(it.results) } }
    val disabled = !loaded || busy || activeWork != null

    fun runAction(failure: String, action: suspend () -> Unit) {
        scope.launch {
            error = null
            busy = true
            try {
                action()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                error = failure
            } finally {
                busy = false
            }
        }
    }

    LaunchedEffect(app) {
        try {
            plan = SpotifyImportWork.plan(app)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            error = uiText("android.ui.spotify.errRestore")
        } finally {
            loaded = true
        }
    }
    LaunchedEffect(currentPlan?.id, importWork.map { it.id to it.state }) {
        if (currentPlan == null || activeWork != null) return@LaunchedEffect
        try {
            report = SpotifyImportWork.report(app, currentPlan)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            error = uiText("android.ui.spotify.errReport")
        }
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        runAction(uiText("android.ui.spotify.errRead")) {
            preview = null
            try {
                preview = SpotifyExport.read(context, uri)
            } catch (failure: SpotifyExportException) {
                error = when (failure.reason) {
                    SpotifyExportError.UNSUPPORTED -> uiText("android.ui.spotify.unsupported")
                    SpotifyExportError.TOO_LARGE -> uiText("android.ui.spotify.tooLarge")
                }
            }
        }
    }

    fun importFile() {
        val library = preview ?: return
        runAction(uiText("android.ui.spotify.errStart")) {
            try {
                plan = SpotifyImportWork.start(app, library)
                report = null
                preview = null
                tab = 0
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                val recovered = SpotifyImportWork.plan(app)
                if (recovered?.id != plan?.id) {
                    plan = recovered
                    report = null
                    preview = null
                }
                throw failure
            }
        }
    }

    val notificationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { importFile() }
    fun startImport() {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            importFile()
        }
    }

    fun review(index: Int, candidate: JsonObject?) {
        val current = plan ?: return
        runAction(uiText("android.ui.spotify.errReview")) {
            val decision = SpotifyImportWork.review(app, current, index, candidate)
            if (decision != null) report = report?.let { it.copy(results = it.results + (index to decision)) }
        }
    }

    val colors = OpenfyTheme.colors
    val lilac = OpenfyTheme.isGlass
    val reduced = LocalReducedMotion.current
    var backProgress by remember { mutableFloatStateOf(0f) }
    PredictiveBackHandler(enabled = true) { progress ->
        try {
            progress.collect { event -> backProgress = event.progress }
            backProgress = 0f
            onClose()
        } catch (_: CancellationException) {
            backProgress = 0f
        }
    }
    Box(
        Modifier
            .fillMaxSize()
            .blockUnderlyingTouches()
    ) {
        SystemBarAppearance(dark = OpenfyTheme.isDark, bg = colors.bg)
        Surface(
            Modifier
                .fillMaxSize()
                .graphicsLayer {
                    val p = backProgress
                    if (!reduced && p > 0f) {
                        translationX = p * 36.dp.toPx()
                        val s = 1f - p * 0.04f
                        scaleX = s
                        scaleY = s
                    }
                },
            color = colors.bg,
            tonalElevation = 0.dp,
            shadowElevation = 0.dp
        ) {
            val isMinimal = OpenfyTheme.isMinimal
            Column(Modifier.fillMaxSize().glassAtmosphere(OpenfyTheme.style, OpenfyTheme.tokens, active = lilac).safeDrawingPadding()) {
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(if (OpenfyTheme.style == OpenfyThemeStyle.Clay || isMinimal) 8.dp else 0.dp)
                ) {
                    if (isMinimal) {
                        MinimalIconButton(Icons.AutoMirrored.Filled.ArrowBack, uiText("common.back"), onClick = onClose, outlined = true)
                    } else if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
                        TopBarClayAction(Icons.AutoMirrored.Filled.ArrowBack, uiText("common.back"), onClick = onClose)
                    } else {
                        ActionIcon(Icons.AutoMirrored.Filled.ArrowBack, uiText("common.back"), action = onClose)
                    }
                    Text(uiText("android.settings.importSpotify"), style = MaterialTheme.typography.headlineMedium)
                }
                if (isMinimal) MinimalHairlineDivider(colors.line)
                LazyColumn(
                    Modifier.fillMaxWidth(),
                    contentPadding = PaddingValues(start = Gutter, end = Gutter, top = 12.dp, bottom = 24.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    item {
                        ImportInstructions(enabled = !disabled, onPrivacy = {
                            try {
                                browser.openUri(SpotifyPrivacyUrl)
                            } catch (_: IllegalArgumentException) {
                                error = uiText("android.ui.spotify.errOpen")
                            }
                        }, onPick = { picker.launch(arrayOf("application/zip", "application/json")) })
                    }
                    if (selectedFile != null) item { ImportPreview(selectedFile, !disabled, ::startImport) }
                    if (busy || !loaded) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
                    error?.let { message -> item { Text(message, color = MaterialTheme.colorScheme.error) } }
                    if (selectedFile == null && currentPlan != null) {
                        when {
                            activeWork != null -> item { ImportProgress(activeWork, currentPlan.library.tracks.size) }
                            currentReport?.complete == false -> item {
                                Text(uiText("android.ui.spotify.paused"))
                                val resumeClick: () -> Unit = {
                                    runAction(uiText("android.ui.spotify.errResume")) {
                                        SpotifyImportWork.resume(app, currentPlan)
                                    }
                                }
                                if (isMinimal) MinimalSecondaryButton(enabled = !disabled, onClick = resumeClick) { Text(uiText("spotifyImport.failed.resume")) }
                                else OutlinedButton(enabled = !disabled, onClick = resumeClick) { Text(uiText("spotifyImport.failed.resume")) }
                            }
                            groups != null -> {
                                item {
                                    Text(currentPlan.library.summary(), color = colors.textMuted)
                                    ImportResultTabs(groups, tab, onSelect = { tab = it })
                                    if (groups.omitted > 0) {
                                        Text("${uiText("spotifyImport.progress.omitted")}: ${groups.omitted}", color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
                                    }
                                }
                                val rows = groups.sections[tab]
                                if (rows.isEmpty()) item { Text(groups.emptyMessage(tab), color = colors.textMuted) }
                                items(rows, key = { it.key }) { (index, outcome) ->
                                    val track = currentPlan.library.tracks[index]
                                    ImportResultRow(track, outcome, enabled = !disabled,
                                        onReview = { review(index, it) }, onSearch = {
                                            vm.selectTab(1)
                                            vm.query((listOf(track.title) + track.artists).joinToString(" "), "songs")
                                            onClose()
                                        })
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ImportInstructions(enabled: Boolean, onPrivacy: () -> Unit, onPick: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(uiText("android.ui.spotify.step1"))
        Text(uiText("android.ui.spotify.step2"))
        Text(uiText("android.ui.spotify.step3"))
        TextButton(onClick = onPrivacy) { Text(uiText("android.ui.spotify.openPrivacy")) }
        if (OpenfyTheme.isMinimal) MinimalSecondaryButton(onClick = onPick, enabled = enabled) { Text(uiText("android.ui.spotify.choose")) }
        else OutlinedButton(onClick = onPick, enabled = enabled) { Text(uiText("android.ui.spotify.choose")) }
    }
}

@Composable
private fun ImportPreview(library: SpotifyLibrary, enabled: Boolean, onImport: () -> Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val shape = RoundedCornerShape(if (isMinimal) MinimalPanelRadius else if (isClay) ClaySurfaceRadius else Radii.card)
    val cardMod = when {
        isMinimal -> Modifier
        isClay -> Modifier.clay(shape, colors, OpenfyTheme.clay, backgroundColor = colors.surface, borderColor = colors.line, elevation = 5.dp)
        OpenfyTheme.isGlass -> Modifier.openfyGlass(shape, GlassLevel.Surface)
        else -> Modifier
    }
    Surface(
        modifier = cardMod,
        color = when {
            isMinimal -> colors.surface
            isClay -> Color.Transparent
            OpenfyTheme.isGlass -> colors.surface
            else -> colors.raised
        },
        shape = shape,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
        border = if (isMinimal) BorderStroke(1.dp, colors.line) else null
    ) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(library.summary(), style = MaterialTheme.typography.titleSmall)
            if (library.tracks.isEmpty() && library.playlists.isEmpty()) {
                Text(uiText("android.ui.spotify.nothing"), color = colors.textMuted)
            } else {
                if (isMinimal) MinimalPrimaryButton(onClick = onImport, enabled = enabled) { Text(uiText("common.import")) }
                else if (isClay) ClayPrimaryButton(onClick = onImport, enabled = enabled) { Text(uiText("common.import")) }
                else Button(onClick = onImport, enabled = enabled) { Text(uiText("common.import")) }
            }
        }
    }
}

@Composable
private fun ImportProgress(work: WorkInfo, total: Int) {
    val colors = OpenfyTheme.colors
    val isMinimal = OpenfyTheme.isMinimal
    val processed = work.progress.getInt(SpotifyImportWork.Processed, 0).coerceIn(0, total)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(when {
            work.state == WorkInfo.State.RUNNING -> uiText("android.ui.spotify.running")
            work.runAttemptCount > 0 -> uiText("android.ui.spotify.waitRetry")
            else -> uiText("android.ui.spotify.waitStart")
        }, style = MaterialTheme.typography.titleSmall)
        if (isMinimal) {
            if (total == 0) LinearProgressIndicator(Modifier.fillMaxWidth().height(2.dp), color = colors.accent, trackColor = minimalControlBorderColor(OpenfyTheme.tokens), strokeCap = StrokeCap.Butt)
            else LinearProgressIndicator(progress = { processed.toFloat() / total }, modifier = Modifier.fillMaxWidth().height(2.dp), color = colors.accent, trackColor = minimalControlBorderColor(OpenfyTheme.tokens), strokeCap = StrokeCap.Butt, gapSize = 0.dp, drawStopIndicator = {})
        } else {
            if (total == 0) LinearProgressIndicator(Modifier.fillMaxWidth())
            else LinearProgressIndicator(progress = { processed.toFloat() / total }, modifier = Modifier.fillMaxWidth())
        }
        Text(uiText("spotifyImport.progress.processed", "processed" to processed, "total" to total), color = colors.textMuted)
    }
}

private class ImportGroups(results: Map<Int, SpotifyTrackResult>) {
    private val sorted = results.toSortedMap().entries.toList()
    val sections = listOf(SpotifyTrackStatus.MATCHED, SpotifyTrackStatus.REVIEW, SpotifyTrackStatus.MISSING)
        .map { status -> sorted.filter { it.value.status == status } }
    val omitted = sorted.count { it.value.status == SpotifyTrackStatus.OMITTED }
    fun emptyMessage(tab: Int) = listOf(uiText("android.ui.spotify.noneImported"), uiText("android.ui.spotify.noneReview"), uiText("android.ui.spotify.noneMissing"))[tab]
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ImportResultTabs(groups: ImportGroups, selected: Int, onSelect: (Int) -> Unit) {
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        listOf(uiText("android.ui.spotify.imported"), uiText("spotifyImport.review.title"), uiText("android.ui.spotify.notFound")).forEachIndexed { index, label ->
            val text = "$label · ${groups.sections[index].size}"
            if (isClay || isMinimal) PillChip(text, selected == index) { onSelect(index) }
            else FilterChip(selected == index, onClick = { onSelect(index) }, label = { Text(text) })
        }
    }
}

@Composable
private fun ImportResultRow(
    track: SpotifyTrack,
    result: SpotifyTrackResult,
    enabled: Boolean,
    onReview: (JsonObject?) -> Unit,
    onSearch: () -> Unit
) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val shape = RoundedCornerShape(if (isMinimal) MinimalPanelRadius else if (isClay) ClaySurfaceRadius else Radii.row)
    val cardMod = when {
        isMinimal -> Modifier
        isClay -> Modifier.clay(shape, colors, OpenfyTheme.clay, backgroundColor = colors.surface, borderColor = colors.line, elevation = 5.dp)
        OpenfyTheme.isGlass -> Modifier.openfyGlass(shape, GlassLevel.Surface)
        else -> Modifier
    }
    Surface(
        modifier = cardMod,
        color = when {
            isMinimal -> Color.Transparent
            isClay -> Color.Transparent
            OpenfyTheme.isGlass -> colors.surface
            else -> colors.raised
        },
        shape = shape,
        tonalElevation = 0.dp,
        shadowElevation = 0.dp
    ) {
        Column(Modifier.fillMaxWidth().padding(vertical = 12.dp, horizontal = if (isMinimal) 0.dp else 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(listOf(track.title, track.artists.joinToString(", ")).filter(String::isNotBlank).joinToString(" – "),
                style = MaterialTheme.typography.titleSmall)
            if (result.status == SpotifyTrackStatus.REVIEW) {
                track.album?.let { Text(it, color = colors.textMuted, style = MaterialTheme.typography.bodySmall) }
                result.candidates.forEach { candidate ->
                    val candidateContent: @Composable RowScope.() -> Unit = {
                        Column(Modifier.fillMaxWidth()) {
                            Text((candidate["title"] as? JsonPrimitive)?.contentOrNull ?: uiText("android.ui.spotify.song"))
                            val artists = (candidate["artists"] as? JsonArray).orEmpty()
                                .mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.joinToString(", ")
                            val album = (candidate["album"] as? JsonPrimitive)?.contentOrNull
                            val duration = (candidate["duration"] as? JsonPrimitive)?.intOrNull?.takeIf { it > 0 }?.let {
                                "${it / 60}:${(it % 60).toString().padStart(2, '0')}"
                            }
                            val details = listOfNotNull(artists.takeIf(String::isNotBlank), album, duration).joinToString(" · ")
                            if (details.isNotEmpty()) Text(details, color = colors.textMuted, style = MaterialTheme.typography.bodySmall)
                        }
                    }
                    if (isMinimal) MinimalSecondaryButton(onClick = { onReview(candidate) }, enabled = enabled, modifier = Modifier.fillMaxWidth(), content = candidateContent)
                    else OutlinedButton(onClick = { onReview(candidate) }, enabled = enabled, modifier = Modifier.fillMaxWidth(), content = candidateContent)
                }
                TextButton(onClick = { onReview(null) }, enabled = enabled) { Text(uiText("spotifyImport.review.omit")) }
            } else if (result.status == SpotifyTrackStatus.MISSING) {
                TextButton(onClick = onSearch, enabled = enabled) { Text(uiText("android.ui.spotify.manual")) }
            }
            if (isMinimal) {
                Spacer(Modifier.height(6.dp))
                MinimalHairlineDivider(colors.line)
            }
        }
    }
}

private fun SpotifyLibrary.summary(): String {
    val saved = tracks.count { it.saved }
    return "${uiStrings.tp("android.ui.spotify.saved", saved)} · ${uiStrings.tp("android.ui.spotify.playlists", playlists.size)}"
}
