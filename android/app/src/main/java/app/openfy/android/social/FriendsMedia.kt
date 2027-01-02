package app.openfy.android.social

import android.content.Context
import android.graphics.*
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.util.Base64
import android.webkit.MimeTypeMap
import kotlinx.serialization.json.*
import java.io.ByteArrayOutputStream
import java.io.Closeable
import kotlin.math.*

/** Twin of social/client/crop.ts. The preview and every encoded frame use this same rectangle. */
internal data class FriendsCrop(val x: Double = 50.0, val y: Double = 50.0, val zoom: Double = 1.0) {
    class Box(val x: Double, val y: Double, val width: Double, val height: Double)

    fun place(w: Double, h: Double, width: Double, height: Double): Box {
        val scale = max(width / w, height / h) * zoom.coerceIn(1.0, MAX_ZOOM)
        return Box((width - w * scale) * x.coerceIn(0.0, 100.0) / 100, (height - h * scale) * y.coerceIn(0.0, 100.0) / 100, w * scale, h * scale)
    }

    /** Keeps the point between two fingers in the same place. */
    fun move(w: Double, h: Double, width: Double, height: Double, requested: Double, from: Pair<Double, Double>, to: Pair<Double, Double> = from): FriendsCrop {
        val before = place(w, h, width, height)
        val next = requested.coerceIn(1.0, MAX_ZOOM)
        val ratio = next / zoom
        fun position(space: Double, offset: Double) = if (space < 1e-6) 50.0 else (-offset * 100 / space).coerceIn(0.0, 100.0)
        return FriendsCrop(position(before.width * ratio - width, to.first - (from.first - before.x) * ratio),
            position(before.height * ratio - height, to.second - (from.second - before.y) * ratio), next)
    }

    companion object { const val MAX_ZOOM = 3.0 }
}

/** `code` is one of the reasons that the shared form knows how to explain. */
internal class FriendsMediaException(val code: String) : Exception(code)

/** Opens a chosen picture, GIF or clip and encodes it with the limits of social/client/media.ts. Never on the main thread. */
internal class FriendsMedia private constructor(
    val banner: Boolean, val animated: Boolean, val width: Double, val height: Double, val still: Bitmap, private val seconds: Double,
    @Suppress("DEPRECATION") private val movie: Movie?, private val video: MediaMetadataRetriever?, private val file: ParcelFileDescriptor?,
) : Closeable {
    private var closed = false

    /** Time of the preview in seconds. The result is a new bitmap, except for a still picture. */
    @Synchronized fun frame(at: Double): Bitmap {
        if (closed) throw FriendsMediaException("open")
        movie?.let { gif ->
            return createBitmap().also { target ->
                @Suppress("DEPRECATION") gif.setTime((at * 1000).toInt())
                @Suppress("DEPRECATION") gif.draw(Canvas(target), 0f, 0f)
            }
        }
        if (video == null || at <= 0) return still
        return video.picture(at, width, height) ?: still
    }
    private fun createBitmap() = Bitmap.createBitmap(width.toInt(), height.toInt(), Bitmap.Config.ARGB_8888)
    val length get() = seconds

    fun encode(crop: FriendsCrop, visible: () -> Boolean): JsonObject {
        val moving = banner && animated
        val fps = if (moving) 10 else 1
        val count = if (moving) max(1, ceil(seconds * fps).toInt()) else 1
        var poster: String? = null
        val parts = (0 until count).map { index ->
            if (moving && !visible()) throw FriendsMediaException("hidden")
            val source = frame(index / fps.toDouble())
            if (index == 0 && banner) poster = jpeg(source, crop, 600, 79_000)
            jpeg(source, crop, if (moving) 480 else if (banner) 1200 else 256, if (banner) min(160_000, 895_000 / count) else 34_000)
        }
        return buildJsonObject {
            putJsonArray("parts") { parts.forEach { add(it) } }
            poster?.let { put("poster", it) }
            put("fps", fps)
        }
    }

    private fun jpeg(source: Bitmap, crop: FriendsCrop, size: Int, budget: Int): String {
        val tall = if (banner) (size / 3.0).roundToInt() else size
        val target = Bitmap.createBitmap(size, tall, Bitmap.Config.ARGB_8888)
        val box = crop.place(width, height, size.toDouble(), tall.toDouble())
        // Halve first: a single bilinear step over a large photo leaves jagged edges.
        var picture = source
        while (picture.width > box.width * 2 && picture.height > box.height * 2)
            picture = Bitmap.createScaledBitmap(picture, picture.width / 2, picture.height / 2, true)
        Canvas(target).apply {
            drawColor(Color.BLACK)
            drawBitmap(picture, null, RectF(box.x.toFloat(), box.y.toFloat(), (box.x + box.width).toFloat(), (box.y + box.height).toFloat()),
                Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
        }
        val bytes = ByteArrayOutputStream()
        for (quality in intArrayOf(86, 70, 56, 42, 32, 22)) {
            bytes.reset()
            target.compress(Bitmap.CompressFormat.JPEG, quality, bytes)
            if (bytes.size() <= budget) return Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP)
        }
        throw FriendsMediaException("detail")
    }

    @Synchronized override fun close() {
        closed = true
        runCatching { video?.release() }
        runCatching { file?.close() }
    }

    companion object {
        private val photos = setOf("image/jpeg", "image/png", "image/webp", "image/gif", "image/avif", "image/heic", "image/heif")
        private val videos = setOf("video/mp4", "video/quicktime", "video/webm", "video/ogg")
        private const val MAX_SIDE = 4096

        private fun MediaMetadataRetriever.picture(at: Double, width: Double, height: Double): Bitmap? {
            val shrink = min(1.0, 1920 / max(width, height))
            return getScaledFrameAtTime((at * 1e6).toLong(), MediaMetadataRetriever.OPTION_CLOSEST,
                max(1, (width * shrink).roundToInt()), max(1, (height * shrink).roundToInt()))?.let {
                if (it.config == Bitmap.Config.HARDWARE) it.copy(Bitmap.Config.ARGB_8888, false) else it
            }
        }

        fun open(context: Context, uri: Uri, banner: Boolean): FriendsMedia {
            val resolver = context.contentResolver
            val type = resolver.getType(uri) ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(MimeTypeMap.getFileExtensionFromUrl(uri.toString()))
            val moving = type in videos
            if (type !in photos && !(banner && moving)) throw FriendsMediaException("format")
            val file = resolver.openFileDescriptor(uri, "r") ?: throw FriendsMediaException("open")
            try {
                if (file.statSize > 65_000_000) throw FriendsMediaException("format")
                if (moving) return openVideo(file)
                if (type == "image/gif") openGif(ParcelFileDescriptor.AutoCloseInputStream(file.dup()).use { it.readBytes() }, banner)?.let { file.close(); return it }
                return openPicture(context, uri, banner).also { file.close() }
            } catch (error: Throwable) {
                runCatching { file.close() }
                throw if (error is FriendsMediaException) error else FriendsMediaException("open")
            }
        }

        private fun openVideo(file: ParcelFileDescriptor): FriendsMedia {
            val video = MediaMetadataRetriever()
            try {
                video.setDataSource(file.fileDescriptor)
                fun number(key: Int) = video.extractMetadata(key)?.toDoubleOrNull() ?: 0.0
                var width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                var height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                if (number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION).toInt() % 180 != 0) width = height.also { height = width }
                if (width < 1 || height < 1) throw FriendsMediaException("open")
                if (width * height > 50e6) throw FriendsMediaException("large")
                val seconds = (number(MediaMetadataRetriever.METADATA_KEY_DURATION) / 1000).coerceIn(.1, 6.0)
                val still = video.picture(0.0, width, height) ?: throw FriendsMediaException("open")
                return FriendsMedia(true, true, width, height, still, seconds, null, video, file)
            } catch (error: Throwable) { runCatching { video.release() }; throw error }
        }

        /** Counts the pictures without decoding them. */
        internal fun gifFrames(bytes: ByteArray): Int {
            fun at(index: Int) = bytes.getOrElse(index) { 0 }.toInt() and 0xff
            fun palette(flags: Int) = if (flags and 0x80 != 0) 3 shl (flags and 7) + 1 else 0
            var next = 13 + palette(at(10))
            var count = 0
            while (next < bytes.size) {
                when (at(next)) {
                    0x21 -> next += 2
                    0x2c -> { count++; next += 11 + palette(at(next + 9)) }
                    else -> return count
                }
                while (next < bytes.size && at(next) != 0) next += at(next) + 1
                next++
            }
            return count
        }

        @Suppress("DEPRECATION")
        private fun openGif(bytes: ByteArray, banner: Boolean): FriendsMedia? {
            // Movie is the only system decoder that can draw a GIF at a chosen time.
            val movie = Movie.decodeByteArray(bytes, 0, bytes.size) ?: return null
            val (width, height) = movie.width() to movie.height()
            if (width < 1 || height < 1) return null
            val count = gifFrames(bytes)
            if (width.toDouble() * height > 12e6 || count > 300 || width.toDouble() * height * count > 160e6) throw FriendsMediaException("large")
            val still = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            movie.setTime(0)
            movie.draw(Canvas(still), 0f, 0f)
            return FriendsMedia(banner, movie.duration() > 0, width.toDouble(), height.toDouble(), still,
                (movie.duration() / 1000.0).coerceIn(.1, 6.0), movie.takeIf { it.duration() > 0 }, null, null)
        }

        private fun openPicture(context: Context, uri: Uri, banner: Boolean): FriendsMedia {
            var width = 0
            var height = 0
            // The decoder already applies the orientation of the photo.
            val still = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
                width = info.size.width
                height = info.size.height
                if (width.toDouble() * height > 50e6) throw FriendsMediaException("large")
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val shrink = min(1.0, MAX_SIDE / max(width, height).toDouble())
                if (shrink < 1) decoder.setTargetSize(max(1, (width * shrink).roundToInt()), max(1, (height * shrink).roundToInt()))
                decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            }
            return FriendsMedia(banner, false, width.toDouble(), height.toDouble(), still, 1.0, null, null, null)
        }
    }
}
