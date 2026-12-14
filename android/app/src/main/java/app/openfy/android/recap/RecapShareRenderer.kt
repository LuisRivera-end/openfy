package app.openfy.android.recap

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.text.TextPaint
import androidx.core.content.FileProvider
import androidx.core.content.res.ResourcesCompat
import app.openfy.android.R
import app.openfy.android.ui.ArtworkUrls
import app.openfy.android.ui.CoverPalette
import app.openfy.android.ui.OpenfyStrings
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.io.FileOutputStream
import kotlin.math.min
import kotlin.math.roundToInt

internal data class StoryToneHexPalette(
    val bgTop: Int,
    val bgMid: Int,
    val bgBot: Int,
    val bgOrb: Int,
    val surface: Int,
    val surfaceRaised: Int,
    val border: Int,
    val hairline: Int,
    val text: Int,
    val textMuted: Int,
    val accent: Int,
    val accentAlt: Int,
    val barMuted: Int,
    val onAccent: Int,
)

internal fun tonePalette(tone: StoryTone): StoryToneHexPalette = when (tone) {
    StoryTone.Emerald -> StoryToneHexPalette(
        bgTop = 0xFF166B5B.toInt(), bgMid = 0xFF0C3D38.toInt(), bgBot = 0xFF081C22.toInt(), bgOrb = 0xFF472882.toInt(),
        surface = 0xFF0F3B37.toInt(), surfaceRaised = 0xFF15524C.toInt(), border = 0xFF6EE7C8.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFDCF7EF.toInt(),
        accent = 0xFF6CF5BA.toInt(), accentAlt = 0xFFD5C4FF.toInt(), barMuted = 0xFF76C9B4.toInt(), onAccent = 0xFF062216.toInt(),
    )
    StoryTone.Violet -> StoryToneHexPalette(
        bgTop = 0xFF5829A8.toInt(), bgMid = 0xFF2D1666.toInt(), bgBot = 0xFF11092B.toInt(), bgOrb = 0xFF14635C.toInt(),
        surface = 0xFF281557.toInt(), surfaceRaised = 0xFF391F78.toInt(), border = 0xFFB99EFF.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFEBE3FF.toInt(),
        accent = 0xFF6CF5BA.toInt(), accentAlt = 0xFFD9C8FF.toInt(), barMuted = 0xFFB4A1F5.toInt(), onAccent = 0xFF0A1F15.toInt(),
    )
    StoryTone.Indigo -> StoryToneHexPalette(
        bgTop = 0xFF2841B8.toInt(), bgMid = 0xFF16246E.toInt(), bgBot = 0xFF090F33.toInt(), bgOrb = 0xFF4D228F.toInt(),
        surface = 0xFF172469.toInt(), surfaceRaised = 0xFF203187.toInt(), border = 0xFF8CB2FF.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFE0EBFF.toInt(),
        accent = 0xFF8CE5FF.toInt(), accentAlt = 0xFFD5C4FF.toInt(), barMuted = 0xFF80A5FF.toInt(), onAccent = 0xFF081C29.toInt(),
    )
    StoryTone.Crimson -> StoryToneHexPalette(
        bgTop = 0xFF912147.toInt(), bgMid = 0xFF4F1128.toInt(), bgBot = 0xFF1D0610.toInt(), bgOrb = 0xFF5E1966.toInt(),
        surface = 0xFF451124.toInt(), surfaceRaised = 0xFF611833.toInt(), border = 0xFFFF9BB8.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFFFE0E8.toInt(),
        accent = 0xFFFFB8A1.toInt(), accentAlt = 0xFFFFD6E4.toInt(), barMuted = 0xFFF58CB0.toInt(), onAccent = 0xFF29090D.toInt(),
    )
    StoryTone.Forest -> StoryToneHexPalette(
        bgTop = 0xFF1B6B33.toInt(), bgMid = 0xFF0F3D1E.toInt(), bgBot = 0xFF061A0D.toInt(), bgOrb = 0xFF124C5C.toInt(),
        surface = 0xFF113B1E.toInt(), surfaceRaised = 0xFF185229.toInt(), border = 0xFF7EE695.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFDFFAE5.toInt(),
        accent = 0xFFC2F768.toInt(), accentAlt = 0xFF78F5AD.toInt(), barMuted = 0xFF72CF89.toInt(), onAccent = 0xFF0C2105.toInt(),
    )
    StoryTone.Amber -> StoryToneHexPalette(
        bgTop = 0xFF943C14.toInt(), bgMid = 0xFF542009.toInt(), bgBot = 0xFF210B03.toInt(), bgOrb = 0xFF701F3B.toInt(),
        surface = 0xFF471C09.toInt(), surfaceRaised = 0xFF66280D.toInt(), border = 0xFFFFAB73.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFFFE5D4.toInt(),
        accent = 0xFFFFCB77.toInt(), accentAlt = 0xFFFFE2B3.toInt(), barMuted = 0xFFF29A63.toInt(), onAccent = 0xFF291403.toInt(),
    )
    StoryTone.Ocean -> StoryToneHexPalette(
        bgTop = 0xFF106482.toInt(), bgMid = 0xFF0C3852.toInt(), bgBot = 0xFF181445.toInt(), bgOrb = 0xFF4E2A8C.toInt(),
        surface = 0xFF0D384F.toInt(), surfaceRaised = 0xFF144D6B.toInt(), border = 0xFF73D7F5.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFDCF4FC.toInt(),
        accent = 0xFF5EF2CB.toInt(), accentAlt = 0xFFD0BFFF.toInt(), barMuted = 0xFF7CC4EB.toInt(), onAccent = 0xFF05241C.toInt(),
    )
    StoryTone.Signature -> StoryToneHexPalette(
        bgTop = 0xFF166B5B.toInt(), bgMid = 0xFF103242.toInt(), bgBot = 0xFF1B1140.toInt(), bgOrb = 0xFF5528A3.toInt(),
        surface = 0xFF123E42.toInt(), surfaceRaised = 0xFF164F4D.toInt(), border = 0xFF78F0C8.toInt(),
        hairline = 0x33FFFFFF, text = 0xFFFFFFFF.toInt(), textMuted = 0xFFDCF7EF.toInt(),
        accent = 0xFF6CF5BA.toInt(), accentAlt = 0xFFD5C4FF.toInt(), barMuted = 0xFF76C9B4.toInt(), onAccent = 0xFF062216.toInt(),
    )
}

internal object RecapShareRenderer {
    private const val WIDTH = 1080
    private const val HEIGHT = 1920
    private const val PAD_X = 76f

    suspend fun shareSlide(
        context: Context,
        summary: RecapSummary,
        slide: RecapSlideSpec,
        strings: OpenfyStrings,
        artistPortraits: Map<String, String>,
    ): Result<Unit> = runCatching {
        val file = renderToFile(context, summary, slide, strings, artistPortraits)
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", file)
        val periodLabel = formatPeriodLabel(summary.periodId, summary.partial, strings.locale, strings)
        val shareIntent = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_TEXT, "${strings.t("recap.title")} · $periodLabel")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(shareIntent, strings.t("recap.actions.share")).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(chooser)
    }

    internal suspend fun renderToFile(
        context: Context,
        summary: RecapSummary,
        slide: RecapSlideSpec,
        strings: OpenfyStrings,
        artistPortraits: Map<String, String>,
    ): File = withContext(Dispatchers.Default) {
        val bitmap = renderBitmap(context, summary, slide, strings, artistPortraits)
        try {
            val dir = File(context.cacheDir, "recap-share").apply { mkdirs() }
            dir.listFiles()?.forEach { old -> if (old.isFile && System.currentTimeMillis() - old.lastModified() > 3600_000L) old.delete() }
            val prefix = strings.t("recap.story.summaryShareFilePrefix")
            val suffix = if (slide.id == RecapSlideKind.Summary) "" else "-${slide.id.id}"
            val file = File(dir, "$prefix-${summary.periodId}$suffix.png")
            withContext(Dispatchers.IO) {
                FileOutputStream(file).use { out ->
                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
                }
            }
            file
        } finally {
            bitmap.recycle()
        }
    }

    private suspend fun renderBitmap(
        context: Context,
        summary: RecapSummary,
        slide: RecapSlideSpec,
        strings: OpenfyStrings,
        artistPortraits: Map<String, String>,
    ): Bitmap {
        val bitmap = Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val pal = tonePalette(slide.tone)
        val regularFace = runCatching { ResourcesCompat.getFont(context, R.font.inter_regular) }.getOrNull() ?: Typeface.SANS_SERIF
        val boldFace = runCatching { ResourcesCompat.getFont(context, R.font.inter_bold) }.getOrNull() ?: Typeface.create(regularFace, Typeface.BOLD)
        val locale = strings.locale
        val periodLabel = formatPeriodLabel(summary.periodId, summary.partial, locale, strings)
        val periodLower = formatPeriodReadySubject(summary.periodId, locale)

        when (slide.id) {
            RecapSlideKind.TopTracks -> {
                val trackColors = summary.top.tracks.take(5).mapIndexed { idx, track ->
                    val fallback = listOf("#166b5b", "#4d228f", "#7a5210", "#2b4f6e", "#106482")[idx % 5]
                    val dom = CoverPalette.albumDominant(context, track.artwork) ?: fallback
                    parseColorHex(normalizeTrackGradientColor(dom))
                }
                drawVerticalMultiGradient(canvas, trackColors.ifEmpty { listOf(pal.bgTop, pal.bgBot) })
                canvas.drawRect(0f, 0f, WIDTH.toFloat(), HEIGHT.toFloat(), Paint().apply { color = 0x55060910 })
            }
            RecapSlideKind.TopArtist, RecapSlideKind.TopAlbum, RecapSlideKind.TopTrack -> {
                val artSource = when (slide.id) {
                    RecapSlideKind.TopArtist -> summary.top.artists.firstOrNull()?.let { artistPortraits[it.name] }
                    RecapSlideKind.TopAlbum -> summary.top.albums.firstOrNull()?.artwork
                    else -> summary.top.tracks.firstOrNull()?.artwork
                }
                val dom = CoverPalette.albumDominant(context, artSource)?.let(::parseColorHex) ?: pal.bgTop
                drawStageBackground(canvas, pal.copy(bgTop = dom))
                val scrimPaint = Paint().apply {
                    shader = LinearGradient(
                        0f, 0f, 0f, HEIGHT.toFloat(),
                        intArrayOf(0x88060910.toInt(), 0x55060910, 0xCC060910.toInt(), 0xEE060910.toInt()),
                        floatArrayOf(0f, 0.45f, 0.82f, 1f),
                        Shader.TileMode.CLAMP,
                    )
                }
                canvas.drawRect(0f, 0f, WIDTH.toFloat(), HEIGHT.toFloat(), scrimPaint)
            }
            else -> drawStageBackground(canvas, pal)
        }

        val kickerPaint = textPaint(boldFace, 34f, pal.accent)
        val titlePaint = textPaint(boldFace, 78f, pal.text)
        val subPaint = textPaint(regularFace, 38f, pal.textMuted)
        val bodyBoldPaint = textPaint(boldFace, 40f, pal.text)
        val bodyMutedPaint = textPaint(regularFace, 32f, pal.textMuted)

        canvas.drawText(periodLabel, PAD_X, 118f, kickerPaint)

        when (slide.id) {
            RecapSlideKind.Intro -> {
                val covers = collectCoverUrls(summary, 512, 3).map { loadBitmap(context, it, 512) }
                drawArtworkBox(canvas, covers.getOrNull(0), PAD_X, 240f, 520f, 520f, 48f, pal, pal.accent)
                drawArtworkBox(canvas, covers.getOrNull(1) ?: covers.getOrNull(0), WIDTH - PAD_X - 360f, 190f, 360f, 360f, 38f, pal, pal.accentAlt)
                drawArtworkBox(canvas, covers.getOrNull(2) ?: covers.getOrNull(0), WIDTH - PAD_X - 330f, 590f, 330f, 330f, 36f, pal, pal.border)
                covers.forEach { it?.recycle() }

                val year = parsePeriodParts(summary.periodId).year
                val title = if (summary.partial) strings.t("recap.story.introTitleYearPartial", "year" to year)
                else strings.t("recap.story.introTitleYear", "year" to year)
                val nextY = drawWrappedText(canvas, title, PAD_X, 1080f, WIDTH - PAD_X * 2, titlePaint, 90f, 2)
                drawWrappedText(canvas, strings.t("recap.story.introSub"), PAD_X, nextY + 26f, WIDTH - PAD_X * 2, subPaint, 52f, 3)

                val range = formatDateRange(summary.from, summary.to, locale)
                val days = strings.tp("recap.meta.activeDay", summary.totals.activeDays, "count" to formatInteger(summary.totals.activeDays, locale))
                canvas.drawText("$range · $days", PAD_X, HEIGHT - 230f, textPaint(boldFace, 32f, pal.textMuted))
            }

            RecapSlideKind.Minutes -> {
                var y = drawWrappedText(canvas, strings.t("recap.story.minutesTitle"), PAD_X, 220f, WIDTH - PAD_X * 2, titlePaint, 90f, 2)
                val hm = formatHoursMinutesParts(summary.totals.listenedMs, locale, strings)
                val sub = if (hm.hasHours) strings.t("recap.story.minutesSubHours", "hours" to hm.hoursText, "minutes" to hm.minutesText)
                else strings.t("recap.story.minutesSubShort", "minutes" to hm.minutesText)
                y = drawWrappedText(canvas, sub, PAD_X, y + 20f, WIDTH - PAD_X * 2, subPaint, 52f, 2)

                drawCard(canvas, PAD_X, 640f, WIDTH - PAD_X * 2, 460f, 56f, pal.surface, pal.border, 4f)
                canvas.drawText(formatMinutes(summary.totals.listenedMs, locale), PAD_X + 56f, 890f, textPaint(boldFace, 210f, pal.text))
                canvas.drawText(strings.t("recap.sections.minutesListened"), PAD_X + 56f, 990f, textPaint(boldFace, 48f, pal.accent))

                val cells = listOf(
                    formatInteger(summary.totals.plays, locale) to strings.t("recap.sections.plays"),
                    formatInteger(summary.totals.distinctTracks, locale) to strings.t("recap.sections.tracksShort"),
                    formatInteger(summary.totals.distinctArtists, locale) to strings.t("recap.sections.artistsShort"),
                )
                val cellGap = 22f
                val cellW = (WIDTH - PAD_X * 2 - cellGap * 2) / 3f
                cells.forEachIndexed { idx, (value, label) ->
                    val cx = PAD_X + idx * (cellW + cellGap)
                    drawCard(canvas, cx, 1170f, cellW, 220f, 36f, pal.surface, pal.border, 3f)
                    canvas.drawText(value, cx + 32f, 1275f, textPaint(boldFace, 62f, pal.text))
                    drawEllipsisText(canvas, label, cx + 32f, 1345f, cellW - 64f, bodyMutedPaint)
                }
            }

            RecapSlideKind.TopTrack -> {
                val track = summary.top.tracks.firstOrNull()
                var y = drawWrappedText(canvas, strings.t("recap.story.topTrackTitle"), PAD_X, 220f, WIDTH - PAD_X * 2, titlePaint, 90f, 2)
                if (track != null) {
                    val sub = if (track.plays > 0) {
                        strings.t("recap.story.topTrackSubPlays", "plays" to strings.tp("recap.meta.playFull", track.plays, "count" to formatInteger(track.plays, locale)), "period" to periodLower)
                    } else {
                        strings.t("recap.story.topTrackSubMinutes", "minutes" to formatMinutesText(minutesFromMs(track.listenedMs), locale, strings), "period" to periodLower)
                    }
                    drawWrappedText(canvas, sub, PAD_X, y + 20f, WIDTH - PAD_X * 2, subPaint, 52f, 2)
                    val bmp = loadBitmap(context, track.artwork, 512)
                    drawArtworkBox(canvas, bmp, (WIDTH - 640f) / 2f, 520f, 640f, 640f, 56f, pal, pal.accent)
                    bmp?.recycle()

                    drawCard(canvas, PAD_X, 1250f, WIDTH - PAD_X * 2, 340f, 44f, 0xCC0A0E16.toInt(), pal.border, 3f)
                    val ty = drawWrappedText(canvas, track.title, PAD_X + 44f, 1340f, WIDTH - PAD_X * 2 - 88f, textPaint(boldFace, 58f, pal.text), 66f, 2)
                    drawEllipsisText(canvas, track.artist, PAD_X + 44f, ty + 20f, WIDTH - PAD_X * 2 - 88f, textPaint(boldFace, 40f, pal.accent))
                    val albumLabel = track.album?.let { strings.t("recap.meta.albumPrefix", "album" to it) } ?: strings.t("recap.meta.singleLabel")
                    drawEllipsisText(canvas, "$albumLabel · ${strings.t("recap.meta.minuteShort", "count" to formatMinutes(track.listenedMs, locale))}", PAD_X + 44f, 1545f, WIDTH - PAD_X * 2 - 88f, bodyMutedPaint)
                }
            }

            RecapSlideKind.TopTracks -> {
                val y = drawWrappedText(canvas, strings.t("recap.story.topTracksTitle", "count" to summary.top.tracks.size), PAD_X, 210f, WIDTH - PAD_X * 2, titlePaint, 88f, 2)
                drawWrappedText(canvas, strings.t("recap.story.topTracksSub", "period" to periodLower), PAD_X, y + 14f, WIDTH - PAD_X * 2, subPaint, 50f, 2)
                drawRankedList(
                    canvas = canvas,
                    context = context,
                    items = summary.top.tracks.map { RankedShareRow(it.title, it.artist, it.artwork, it.listenedMs, it.plays, false, null) },
                    pal = pal,
                    strings = strings,
                    boldFace = boldFace,
                    regularFace = regularFace,
                    darkSurface = true,
                )
            }

            RecapSlideKind.TopArtist -> {
                val artist = summary.top.artists.firstOrNull()
                val bmp = artist?.let { loadBitmap(context, artistPortraits[it.name], 1024) }
                drawArtworkBox(canvas, bmp, (WIDTH - 700f) / 2f, 360f, 700f, 700f, 84f, pal, 0x44FFFFFF, fallbackInitial = artist?.name)
                bmp?.recycle()
                canvas.drawText(strings.t("recap.story.topArtistTitle"), PAD_X, 1210f, textPaint(boldFace, 40f, pal.accent))
                if (artist != null) {
                    val ny = drawWrappedText(canvas, artist.name, PAD_X, 1315f, WIDTH - PAD_X * 2, textPaint(boldFace, 98f, pal.text), 108f, 2)
                    val meta = "${strings.t("recap.meta.minuteShort", "count" to formatMinutes(artist.listenedMs, locale))} · ${strings.t("recap.meta.playShort", "count" to formatInteger(artist.plays, locale))}"
                    drawEllipsisText(canvas, meta, PAD_X, min(1580f, ny + 26f), WIDTH - PAD_X * 2, subPaint)
                }
            }

            RecapSlideKind.TopArtists -> {
                val y = drawWrappedText(canvas, strings.t("recap.story.topArtistsTitleYear"), PAD_X, 210f, WIDTH - PAD_X * 2, titlePaint, 88f, 2)
                drawWrappedText(
                    canvas,
                    strings.t("recap.story.topArtistsSub", "total" to formatInteger(summary.totals.distinctArtists, locale), "count" to summary.top.artists.size),
                    PAD_X, y + 14f, WIDTH - PAD_X * 2, subPaint, 50f, 2,
                )
                drawRankedList(
                    canvas = canvas,
                    context = context,
                    items = summary.top.artists.map {
                        RankedShareRow(it.name, strings.t("recap.meta.playShort", "count" to formatInteger(it.plays, locale)), artistPortraits[it.name], it.listenedMs, it.plays, true, it.name)
                    },
                    pal = pal,
                    strings = strings,
                    boldFace = boldFace,
                    regularFace = regularFace,
                    darkSurface = false,
                )
            }

            RecapSlideKind.TopAlbum -> {
                val album = summary.top.albums.firstOrNull()
                val bmp = album?.let { loadBitmap(context, it.artwork, 512) }
                drawArtworkBox(canvas, bmp, (WIDTH - 720f) / 2f, 380f, 720f, 720f, 48f, pal, 0x4DFFFFFF)
                bmp?.recycle()
                canvas.drawText(strings.t("recap.story.topAlbumTitle"), PAD_X, 1220f, textPaint(regularFace, 40f, pal.textMuted))
                if (album != null) {
                    val ny = drawWrappedText(canvas, album.name, PAD_X, 1320f, WIDTH - PAD_X * 2, textPaint(boldFace, 88f, pal.text), 98f, 2)
                    val mins = strings.t("recap.meta.minuteShort", "count" to formatMinutes(album.listenedMs, locale))
                    val plays = strings.t("recap.meta.playShort", "count" to formatInteger(album.plays, locale))
                    val meta = if (album.subtitle.isNotBlank()) "${album.subtitle} · $mins · $plays" else "$mins · $plays"
                    drawEllipsisText(canvas, meta, PAD_X, min(1580f, ny + 26f), WIDTH - PAD_X * 2, textPaint(boldFace, 36f, pal.accent))
                }
            }

            RecapSlideKind.TopAlbums -> {
                val y = drawWrappedText(canvas, strings.t("recap.story.topAlbumsTitle"), PAD_X, 210f, WIDTH - PAD_X * 2, titlePaint, 88f, 2)
                drawWrappedText(canvas, strings.t("recap.story.topAlbumsSub"), PAD_X, y + 14f, WIDTH - PAD_X * 2, subPaint, 50f, 2)
                drawRankedList(
                    canvas = canvas,
                    context = context,
                    items = summary.top.albums.map { RankedShareRow(it.name, it.subtitle, it.artwork, it.listenedMs, it.plays, false, null) },
                    pal = pal,
                    strings = strings,
                    boldFace = boldFace,
                    regularFace = regularFace,
                    darkSurface = false,
                )
            }

            RecapSlideKind.TopGenres -> {
                val topGenre = summary.top.genres.firstOrNull()
                val sumMs = summary.top.genres.sumOf { it.listenedMs }.coerceAtLeast(1L)
                val maxMs = summary.top.genres.maxOfOrNull { it.listenedMs }?.coerceAtLeast(1L) ?: 1L
                val pct = if (topGenre != null) ((topGenre.listenedMs.toDouble() / sumMs) * 100.0).roundToInt() else 0
                val y = drawWrappedText(canvas, strings.t("recap.story.topGenresTitle", "genre" to (topGenre?.name ?: "")), PAD_X, 220f, WIDTH - PAD_X * 2, titlePaint, 88f, 2)
                drawWrappedText(canvas, strings.t("recap.story.topGenresSub", "pct" to pct), PAD_X, y + 18f, WIDTH - PAD_X * 2, subPaint, 50f, 2)

                drawCard(canvas, PAD_X, 500f, WIDTH - PAD_X * 2, 1080f, 48f, pal.surface, pal.border, 3f)
                summary.top.genres.take(5).forEachIndexed { idx, genre ->
                    val gy = 590f + idx * 195f
                    val isFirst = idx == 0
                    canvas.drawText("${idx + 1}. ${genre.name}", PAD_X + 44f, gy, textPaint(boldFace, if (isFirst) 48f else 40f, if (isFirst) pal.accent else pal.text))
                    val minStr = strings.t("recap.meta.minuteShort", "count" to formatMinutes(genre.listenedMs, locale))
                    val minPaint = textPaint(boldFace, 36f, pal.textMuted).apply { textAlign = Paint.Align.RIGHT }
                    canvas.drawText(minStr, WIDTH - PAD_X - 44f, gy, minPaint)
                    val trackY = gy + 36f
                    val barH = if (isFirst) 40f else 30f
                    val barW = WIDTH - PAD_X * 2 - 88f
                    drawCard(canvas, PAD_X + 44f, trackY, barW, barH, barH / 2f, pal.bgBot, pal.border, 2f)
                    val fillW = maxOf(barH, barW * (genre.listenedMs.toFloat() / maxMs.toFloat()))
                    drawCard(canvas, PAD_X + 44f, trackY, fillW, barH, barH / 2f, if (isFirst) pal.accent else pal.accentAlt, null, 0f)
                }
            }

            RecapSlideKind.Hour, RecapSlideKind.Weekday -> {
                val favWeekday = summary.habits.favoriteWeekday ?: 0
                val weekdayTitle = strings.t("recap.story.weekdayTitle", "weekday" to strings.t("recap.weekdays.plural$favWeekday"))
                val y = drawWrappedText(canvas, weekdayTitle, PAD_X, 220f, WIDTH - PAD_X * 2, titlePaint, 88f, 2)
                val weekdayMins = summary.habits.weekdays.map(::minutesFromMs)
                val maxMins = weekdayMins.maxOrNull()?.coerceAtLeast(1) ?: 1
                val favName = strings.t("recap.weekdays.full$favWeekday")
                val sub = strings.t("recap.story.weekdaySubSingle", "minutes" to formatMinutesText(weekdayMins.getOrElse(favWeekday) { 0 }, locale, strings), "weekday" to favName)
                drawWrappedText(canvas, sub, PAD_X, y + 18f, WIDTH - PAD_X * 2, subPaint, 50f, 2)

                drawCard(canvas, PAD_X, 540f, WIDTH - PAD_X * 2, 1020f, 48f, pal.surface, pal.border, 3f)
                val colW = (WIDTH - PAD_X * 2 - 80f) / 7f
                val maxBarH = 720f
                val baseBarY = 1420f
                weekdayMins.take(7).forEachIndexed { day, mins ->
                    val isPeak = day == favWeekday
                    val barH = if (mins > 0) maxOf(28f, maxBarH * (mins.toFloat() / maxMins.toFloat())) else 18f
                    val bx = PAD_X + 40f + day * colW + 14f
                    val bw = colW - 28f
                    drawCard(canvas, bx, baseBarY - barH, bw, barH, 18f, if (isPeak) pal.accent else pal.barMuted, null, 0f)
                    val numPaint = textPaint(boldFace, 30f, if (isPeak) pal.accent else pal.textMuted).apply { textAlign = Paint.Align.CENTER }
                    canvas.drawText(formatInteger(mins, locale), bx + bw / 2f, baseBarY - barH - 22f, numPaint)
                    val lblPaint = textPaint(boldFace, 32f, if (isPeak) pal.text else pal.textMuted).apply { textAlign = Paint.Align.CENTER }
                    canvas.drawText(strings.t("recap.weekdays.short$day"), bx + bw / 2f, baseBarY + 64f, lblPaint)
                }
            }

            RecapSlideKind.Streak -> {
                val streak = summary.habits.longestStreak
                val biggest = summary.habits.biggestDay
                canvas.drawText(strings.tp("recap.meta.day", streak?.days ?: 0, "count" to (streak?.days ?: 0)), PAD_X, 280f, textPaint(boldFace, 140f, pal.text))
                val y = drawWrappedText(canvas, strings.t("recap.story.streakTitle"), PAD_X, 375f, WIDTH - PAD_X * 2, titlePaint, 88f, 2)
                if (streak != null) {
                    val (fromLabel, toLabel) = formatStreakSpan(streak.from, streak.to, locale)
                    drawWrappedText(canvas, strings.t("recap.story.streakSub", "from" to fromLabel, "to" to toLabel), PAD_X, y + 14f, WIDTH - PAD_X * 2, subPaint, 50f, 2)
                }
                val cal = streakCalendarMonth(summary)
                drawCard(canvas, PAD_X, 620f, WIDTH - PAD_X * 2, 740f, 44f, pal.surface, pal.border, 3f)
                val calTitle = capitalizeFirst(formatPeriodLabel("${cal.year}-${cal.month.toString().padStart(2, '0')}", false, locale, strings), locale)
                canvas.drawText(calTitle, PAD_X + 40f, 695f, textPaint(boldFace, 36f, pal.textMuted))
                val cellSize = (WIDTH - PAD_X * 2 - 80f - 6 * 14f) / 7f
                for (d in 1..cal.count) {
                    val idx = d - 1
                    val col = idx % 7
                    val row = idx / 7
                    val iso = "${cal.year}-${cal.month.toString().padStart(2, '0')}-${d.toString().padStart(2, '0')}"
                    val inStreak = streak != null && iso >= streak.from && iso <= streak.to
                    val isBiggest = biggest?.day == iso
                    val cx = PAD_X + 40f + col * (cellSize + 14f)
                    val cy = 740f + row * 105f
                    drawCard(
                        canvas, cx, cy, cellSize, 88f, 18f,
                        if (inStreak) pal.accent else 0x1AFFFFFF,
                        if (isBiggest) pal.text else if (inStreak) pal.accent else 0x33FFFFFF,
                        if (isBiggest) 4f else 2f,
                    )
                    val dayPaint = textPaint(boldFace, 32f, if (inStreak) pal.onAccent else pal.textMuted).apply { textAlign = Paint.Align.CENTER }
                    canvas.drawText(d.toString(), cx + cellSize / 2f, cy + 56f, dayPaint)
                }
                if (biggest != null) {
                    drawCard(canvas, PAD_X, 1410f, WIDTH - PAD_X * 2, 180f, 36f, pal.surfaceRaised, pal.accent, 3f)
                    drawEllipsisText(canvas, strings.t("recap.story.streakBiggestTitle", "date" to formatDayMonth(biggest.day, locale)), PAD_X + 36f, 1485f, WIDTH - PAD_X * 2 - 260f, bodyBoldPaint)
                    val minPaint = textPaint(boldFace, 48f, pal.accent).apply { textAlign = Paint.Align.RIGHT }
                    canvas.drawText(strings.t("recap.meta.minuteShort", "count" to formatMinutes(biggest.listenedMs, locale)), WIDTH - PAD_X - 36f, 1515f, minPaint)
                }
            }

            RecapSlideKind.Discoveries -> {
                val y = drawWrappedText(canvas, strings.t("recap.story.discoveriesTitle"), PAD_X, 220f, WIDTH - PAD_X * 2, titlePaint, 88f, 2)
                drawWrappedText(canvas, strings.t("recap.story.discoveriesSub", "period" to periodLower), PAD_X, y + 16f, WIDTH - PAD_X * 2, subPaint, 50f, 2)
                val boxW = (WIDTH - PAD_X * 2 - 24f) / 2f
                drawCard(canvas, PAD_X, 500f, boxW, 250f, 40f, pal.surfaceRaised, pal.border, 3f)
                canvas.drawText(formatInteger(summary.discoveries.newTracks, locale), PAD_X + 36f, 630f, textPaint(boldFace, 108f, pal.accent))
                canvas.drawText(strings.t("recap.story.discoveriesNewSongs"), PAD_X + 36f, 705f, textPaint(boldFace, 34f, pal.textMuted))

                drawCard(canvas, PAD_X + boxW + 24f, 500f, boxW, 250f, 40f, pal.surfaceRaised, pal.border, 3f)
                canvas.drawText(formatInteger(summary.discoveries.newArtists, locale), PAD_X + boxW + 60f, 630f, textPaint(boldFace, 108f, pal.accent))
                canvas.drawText(strings.t("recap.story.discoveriesNewArtists"), PAD_X + boxW + 60f, 705f, textPaint(boldFace, 34f, pal.textMuted))

                drawRankedList(
                    canvas = canvas,
                    context = context,
                    items = summary.discoveries.topNew.map { RankedShareRow(it.title, it.artist, it.artwork, it.listenedMs, it.plays, false, null) },
                    pal = pal,
                    strings = strings,
                    boldFace = boldFace,
                    regularFace = regularFace,
                    darkSurface = false,
                    startY = 840f,
                )
            }

            RecapSlideKind.Summary -> {
                val y = drawWrappedText(canvas, strings.t("recap.story.summaryTitle", "period" to periodLower), PAD_X, 200f, WIDTH - PAD_X * 2, titlePaint, 84f, 2)
                drawWrappedText(canvas, strings.t("recap.story.summarySub"), PAD_X, y + 14f, WIDTH - PAD_X * 2, subPaint, 48f, 2)

                drawCard(canvas, PAD_X, 450f, WIDTH - PAD_X * 2, 1180f, 52f, 0xFF0C2A30.toInt(), pal.border, 4f)
                canvas.drawText(formatMinutes(summary.totals.listenedMs, locale), PAD_X + 48f, 630f, textPaint(boldFace, 130f, pal.text))
                canvas.drawText(strings.t("recap.sections.minutesListened"), PAD_X + 48f, 695f, textPaint(boldFace, 36f, pal.accent))

                val covers = collectCoverUrls(summary, 256, 4).map { loadBitmap(context, it, 256) }
                val mx = WIDTH - PAD_X - 48f - 260f
                val my = 500f
                for (i in 0 until 4) {
                    val col = i % 2
                    val row = i / 2
                    drawArtworkBox(canvas, covers.getOrNull(i) ?: covers.getOrNull(0), mx + col * 134f, my + row * 134f, 122f, 122f, 20f, pal, 0x40FFFFFF)
                }
                covers.forEach { it?.recycle() }

                val topTrack = summary.top.tracks.firstOrNull()
                val topArtist = summary.top.artists.firstOrNull()
                val topGenre = summary.top.genres.firstOrNull()
                val topAlbum = summary.top.albums.firstOrNull()
                val favWeekday = summary.habits.favoriteWeekday?.let { capitalizeFirst(strings.t("recap.weekdays.full$it"), locale) } ?: "—"
                val kvItems = listOf(
                    strings.t("recap.story.summaryTopTrack") to (topTrack?.title ?: "—"),
                    strings.t("recap.story.summaryTopArtist") to (topArtist?.name ?: "—"),
                    (if (topGenre != null) strings.t("recap.story.summaryTopGenre") else strings.t("recap.story.summaryTopAlbum")) to (topGenre?.name ?: topAlbum?.name ?: "—"),
                    strings.t("recap.story.summaryFavDay") to favWeekday,
                    strings.t("recap.story.summaryStreak") to strings.tp("recap.meta.day", summary.habits.longestStreak?.days ?: 0, "count" to (summary.habits.longestStreak?.days ?: 0)),
                    strings.t("recap.story.summaryNewTracks") to formatInteger(summary.discoveries.newTracks, locale),
                )
                val colW = (WIDTH - PAD_X * 2 - 96f - 28f) / 2f
                kvItems.forEachIndexed { idx, (label, value) ->
                    val col = idx % 2
                    val row = idx / 2
                    val kx = PAD_X + 48f + col * (colW + 28f)
                    val ky = 840f + row * 210f
                    drawEllipsisText(canvas, label, kx, ky, colW, textPaint(regularFace, 30f, pal.textMuted))
                    drawEllipsisText(canvas, value, kx, ky + 56f, colW, textPaint(boldFace, 44f, pal.text))
                }
                canvas.drawLine(PAD_X + 48f, 1490f, WIDTH - PAD_X - 48f, 1490f, Paint().apply { color = pal.hairline; strokeWidth = 3f })
                canvas.drawText("Openfy", PAD_X + 48f, 1565f, textPaint(boldFace, 36f, pal.text))
                val periodRightPaint = textPaint(boldFace, 34f, pal.textMuted).apply { textAlign = Paint.Align.RIGHT }
                canvas.drawText(periodLabel, WIDTH - PAD_X - 48f, 1565f, periodRightPaint)
            }
        }

        drawFooter(canvas, pal, "${strings.t("recap.title")} · $periodLabel", boldFace)
        return bitmap
    }

    private data class RankedShareRow(
        val title: String,
        val subtitle: String,
        val artwork: String?,
        val listenedMs: Long,
        val plays: Int,
        val circle: Boolean,
        val initial: String?,
    )

    private suspend fun drawRankedList(
        canvas: Canvas,
        context: Context,
        items: List<RankedShareRow>,
        pal: StoryToneHexPalette,
        strings: OpenfyStrings,
        boldFace: Typeface,
        regularFace: Typeface,
        darkSurface: Boolean,
        startY: Float = 470f,
    ) {
        val locale = strings.locale
        items.take(5).forEachIndexed { idx, row ->
            val y = startY + idx * 214f
            val bg = if (darkSurface) 0xC6080C16.toInt() else if (idx == 0) pal.surfaceRaised else pal.surface
            val border = if (idx == 0) pal.accent else if (darkSurface) 0x3DFFFFFF else pal.border
            drawCard(canvas, PAD_X, y, WIDTH - PAD_X * 2, 186f, 36f, bg, border, if (idx == 0) 4f else 2f)
            val numPaint = textPaint(boldFace, 44f, pal.accent).apply { textAlign = Paint.Align.CENTER }
            canvas.drawText("${idx + 1}", PAD_X + 52f, y + 108f, numPaint)

            val bmp = loadBitmap(context, row.artwork, 256)
            drawArtworkBox(canvas, bmp, PAD_X + 94f, y + 33f, 120f, 120f, if (row.circle) 60f else 22f, pal, pal.border, circle = row.circle, fallbackInitial = row.initial)
            bmp?.recycle()

            val copyX = PAD_X + 240f
            val maxCopyW = WIDTH - PAD_X * 2 - 470f
            drawEllipsisText(canvas, row.title, copyX, y + 82f, maxCopyW, textPaint(boldFace, 38f, pal.text))
            drawEllipsisText(canvas, row.subtitle, copyX, y + 132f, maxCopyW, textPaint(regularFace, 32f, pal.textMuted))

            val valPaint = textPaint(boldFace, 36f, pal.text).apply { textAlign = Paint.Align.RIGHT }
            val subValPaint = textPaint(boldFace, 30f, pal.accent).apply { textAlign = Paint.Align.RIGHT }
            canvas.drawText(strings.t("recap.meta.minuteShort", "count" to formatMinutes(row.listenedMs, locale)), WIDTH - PAD_X - 36f, y + 82f, valPaint)
            canvas.drawText(strings.t("recap.meta.playShort", "count" to formatInteger(row.plays, locale)), WIDTH - PAD_X - 36f, y + 130f, subValPaint)
        }
    }

    private fun drawStageBackground(canvas: Canvas, pal: StoryToneHexPalette) {
        val base = Paint().apply {
            shader = LinearGradient(0f, 0f, WIDTH * 0.15f, HEIGHT.toFloat(), pal.bgMid, pal.bgBot, Shader.TileMode.CLAMP)
        }
        canvas.drawRect(0f, 0f, WIDTH.toFloat(), HEIGHT.toFloat(), base)
        drawRadialGlow(canvas, WIDTH * 0.16f, HEIGHT * 0.1f, WIDTH * 0.85f, pal.bgTop)
        drawRadialGlow(canvas, WIDTH * 0.88f, HEIGHT * 0.9f, WIDTH * 0.8f, pal.bgOrb)

        val arcPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        arcPaint.color = (pal.accent and 0x00FFFFFF) or 0x2E000000
        arcPaint.strokeWidth = 3f
        canvas.drawCircle(WIDTH * 0.85f, HEIGHT * 0.14f, WIDTH * 0.36f, arcPaint)
        arcPaint.color = 0x1AFFFFFF
        arcPaint.strokeWidth = 2f
        canvas.drawCircle(WIDTH * 0.85f, HEIGHT * 0.14f, WIDTH * 0.52f, arcPaint)
        arcPaint.color = (pal.accentAlt and 0x00FFFFFF) or 0x2B000000
        arcPaint.strokeWidth = 3f
        canvas.drawCircle(WIDTH * 0.14f, HEIGHT * 0.9f, WIDTH * 0.42f, arcPaint)
    }

    private fun drawVerticalMultiGradient(canvas: Canvas, colors: List<Int>) {
        val stops = if (colors.size == 1) listOf(colors[0], colors[0]) else colors
        val paint = Paint().apply {
            shader = LinearGradient(0f, 0f, 0f, HEIGHT.toFloat(), stops.toIntArray(), null, Shader.TileMode.CLAMP)
        }
        canvas.drawRect(0f, 0f, WIDTH.toFloat(), HEIGHT.toFloat(), paint)
    }

    private fun drawRadialGlow(canvas: Canvas, cx: Float, cy: Float, radius: Float, color: Int) {
        val paint = Paint().apply {
            shader = RadialGradient(cx, cy, radius, intArrayOf(color, color and 0x00FFFFFF), null, Shader.TileMode.CLAMP)
        }
        canvas.drawCircle(cx, cy, radius, paint)
    }

    private fun drawFooter(canvas: Canvas, pal: StoryToneHexPalette, rightText: String, boldFace: Typeface) {
        val y = HEIGHT - 170f
        canvas.drawLine(PAD_X, y, WIDTH - PAD_X, y, Paint().apply { color = 0x38FFFFFF; strokeWidth = 2f })
        drawCard(canvas, PAD_X, y + 28f, 52f, 52f, 12f, 0xFF09090B.toInt(), null, 0f)
        val dotPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = pal.accent }
        canvas.drawCircle(PAD_X + 26f, y + 54f, 16f, dotPaint)
        canvas.drawCircle(PAD_X + 26f, y + 54f, 6f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFF09090B.toInt() })
        canvas.drawText("Openfy", PAD_X + 70f, y + 66f, textPaint(boldFace, 34f, pal.text))
        val rightPaint = textPaint(boldFace, 28f, pal.textMuted).apply { textAlign = Paint.Align.RIGHT }
        drawEllipsisText(canvas, rightText, WIDTH - PAD_X, y + 64f, WIDTH - PAD_X * 2 - 240f, rightPaint)
    }

    private fun drawCard(
        canvas: Canvas,
        x: Float,
        y: Float,
        w: Float,
        h: Float,
        r: Float,
        fill: Int,
        border: Int?,
        borderWidth: Float,
    ) {
        val rect = RectF(x, y, x + w, y + h)
        canvas.drawRoundRect(rect, r, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fill })
        if (border != null && borderWidth > 0f) {
            canvas.drawRoundRect(
                rect, r, r,
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    style = Paint.Style.STROKE
                    color = border
                    strokeWidth = borderWidth
                },
            )
        }
    }

    private fun drawArtworkBox(
        canvas: Canvas,
        bmp: Bitmap?,
        x: Float,
        y: Float,
        w: Float,
        h: Float,
        r: Float,
        pal: StoryToneHexPalette,
        borderColor: Int?,
        circle: Boolean = false,
        fallbackInitial: String? = null,
    ) {
        val rect = RectF(x, y, x + w, y + h)
        val clipPath = Path().apply {
            if (circle) addOval(rect, Path.Direction.CW)
            else addRoundRect(rect, r, r, Path.Direction.CW)
        }
        canvas.save()
        canvas.clipPath(clipPath)
        if (bmp != null && bmp.width > 0 && bmp.height > 0) {
            val scale = maxOf(w / bmp.width.toFloat(), h / bmp.height.toFloat())
            val dw = bmp.width * scale
            val dh = bmp.height * scale
            val dst = RectF(x + (w - dw) / 2f, y + (h - dh) / 2f, x + (w + dw) / 2f, y + (h + dh) / 2f)
            canvas.drawBitmap(bmp, null, dst, Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
        } else {
            val grad = Paint().apply {
                shader = LinearGradient(x, y, x + w, y + h, intArrayOf(pal.bgTop, pal.surfaceRaised, pal.bgOrb), null, Shader.TileMode.CLAMP)
            }
            canvas.drawRect(rect, grad)
            val ch = fallbackInitial?.trim()?.take(1)?.uppercase()
            if (!ch.isNullOrEmpty()) {
                val p = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = 0xFFF2FFFFFF.toInt()
                    textSize = min(w, h) * 0.44f
                    typeface = Typeface.DEFAULT_BOLD
                    textAlign = Paint.Align.CENTER
                }
                val baseline = y + h / 2f - (p.descent() + p.ascent()) / 2f
                canvas.drawText(ch, x + w / 2f, baseline, p)
            }
        }
        canvas.restore()
        if (borderColor != null) {
            val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                color = borderColor
                strokeWidth = 4f
            }
            canvas.drawPath(clipPath, strokePaint)
        }
    }

    private fun textPaint(face: Typeface, size: Float, color: Int): TextPaint =
        TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = face
            textSize = size
            this.color = color
        }

    private fun drawEllipsisText(canvas: Canvas, text: String, x: Float, y: Float, maxW: Float, paint: TextPaint) {
        val ellipsized = android.text.TextUtils.ellipsize(text, paint, maxW.coerceAtLeast(1f), android.text.TextUtils.TruncateAt.END).toString()
        canvas.drawText(ellipsized, x, y, paint)
    }

    private fun drawWrappedText(
        canvas: Canvas,
        text: String,
        x: Float,
        y: Float,
        maxW: Float,
        paint: TextPaint,
        lineHeight: Float,
        maxLines: Int,
    ): Float {
        val words = text.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (words.isEmpty()) return y
        val lines = mutableListOf<String>()
        var current = words[0]
        for (i in 1 until words.size) {
            val candidate = "$current ${words[i]}"
            if (paint.measureText(candidate) <= maxW) {
                current = candidate
            } else {
                lines += current
                current = words[i]
                if (lines.size == maxLines - 1) {
                    val rest = words.subList(i, words.size).joinToString(" ")
                    current = android.text.TextUtils.ellipsize(rest, paint, maxW, android.text.TextUtils.TruncateAt.END).toString()
                    break
                }
            }
        }
        lines += current
        var cursorY = y
        for (line in lines.take(maxLines)) {
            canvas.drawText(line, x, cursorY, paint)
            cursorY += lineHeight
        }
        return cursorY
    }

    private suspend fun loadBitmap(context: Context, source: String?, sizePx: Int): Bitmap? {
        if (source.isNullOrBlank()) return null
        val sized = ArtworkUrls.sized(source, sizePx) ?: return null
        val data: Any = File(sized).takeIf { it.isAbsolute && it.exists() } ?: sized
        return withTimeoutOrNull(4_000L) {
            val req = ImageRequest.Builder(context).data(data).size(sizePx).allowHardware(false).build()
            (SingletonImageLoader.get(context).execute(req) as? SuccessResult)?.image?.toBitmap()
        }
    }

    private fun parseColorHex(hex: String): Int =
        ((0xFFL shl 24) or (hex.trim().removePrefix("#").toLongOrNull(16) ?: 0x166B5BL)).toInt()
}
