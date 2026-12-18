package app.openfy.android.ui

import android.app.Activity
import android.content.Context
import android.content.Intent
import app.openfy.android.data.Song
import java.net.URLEncoder

internal object ShareLink {
    fun youTubeMusicUrl(song: Song): String? {
        if (song.source != "youtube" && !song.id.startsWith("youtube:")) return null
        val id = song.id.removePrefix("youtube:")
        if (id.isBlank()) return null
        val encoded = URLEncoder.encode(id, "UTF-8").replace("+", "%20").replace("*", "%2A")
        return "https://music.youtube.com/watch?v=$encoded"
    }

    fun share(context: Context, song: Song, strings: OpenfyStrings): Boolean {
        val url = youTubeMusicUrl(song) ?: return false
        return runCatching {
            val title = "${song.title} · ${song.artist}"
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, url)
                putExtra(Intent.EXTRA_SUBJECT, title)
                putExtra(Intent.EXTRA_TITLE, title)
            }
            val chooser = Intent.createChooser(intent, strings.t("player.shareTitle", "title" to song.title))
            if (context !is Activity) chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(chooser)
        }.isSuccess
    }
}
