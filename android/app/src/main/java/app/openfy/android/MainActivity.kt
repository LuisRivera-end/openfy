package app.openfy.android

import android.app.SearchManager
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.compose.ui.graphics.toArgb
import androidx.core.view.OneShotPreDrawListener
import androidx.datastore.preferences.core.emptyPreferences
import app.openfy.android.ui.BrandingCatalog
import app.openfy.android.ui.FontPref
import app.openfy.android.ui.FontStore
import app.openfy.android.ui.LauncherIcon
import app.openfy.android.ui.LogoPref
import app.openfy.android.ui.OpenfyApp
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.SocialWire
import app.openfy.android.ui.ThemeColorsPref
import app.openfy.android.ui.ThemeDynamicPref
import app.openfy.android.ui.ThemeModePref
import app.openfy.android.ui.ThemePref
import app.openfy.android.ui.applyEdgeToEdgeBars
import app.openfy.android.ui.normalizeTheme
import app.openfy.android.ui.normalizeThemeColors
import app.openfy.android.ui.resolveTheme
import app.openfy.android.ui.systemColorScheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking

class MainActivity : ComponentActivity() {
    private val model: OpenfyViewModel by viewModels()
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Read the saved theme before the first frame so startup never flashes the wrong palette or bar style.
        // It lives in its own tiny store, so this blocking read does not parse the queue or the home cache.
        val initial = runBlocking(Dispatchers.IO) {
            runCatching { themePreferences.data.first() }.getOrElse { emptyPreferences() }
        }
        val systemDark = (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
        val themeColors = normalizeThemeColors(initial[ThemeColorsPref])
        val theme = resolveTheme(
            initial[ThemePref].orEmpty(),
            initial[ThemeModePref].orEmpty(),
            systemDark,
            initial[ThemeDynamicPref] == true,
            Build.VERSION.SDK_INT,
            themeColors,
        ) { systemColorScheme(this, it) }
        val resolvedThemeId = normalizeTheme(initial[ThemePref])
        (application as OpenfyApplication).desiredLauncherVariant =
            BrandingCatalog.launcherVariant(initial[LogoPref], resolvedThemeId, BrandingCatalog.logos(this))
        FontStore.resolveFontFamily(this, initial[FontPref])
        window.decorView.setBackgroundColor(theme.colors.bg.toArgb())
        applyEdgeToEdgeBars(theme.dark)
        setContent { OpenfyApp(model, initial) }
        if (savedInstanceState == null) handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent) {
        if (intent.action == Intent.ACTION_VIEW) {
            val link = intent.dataString ?: return
            if (SocialWire.socialLink(link)) model.socialLink.value = link
            return
        }
        if (intent.action != MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH) return
        val query = intent.getStringExtra(SearchManager.QUERY)
            ?: intent.getStringExtra(MediaStore.EXTRA_MEDIA_TITLE)
            ?: intent.getStringExtra(MediaStore.EXTRA_MEDIA_ARTIST)
            ?: intent.getStringExtra(MediaStore.EXTRA_MEDIA_ALBUM)
            ?: return
        model.playFromSearch(query)
    }
    private var pendingDraw: OneShotPreDrawListener? = null
    private val refresh = Runnable {
        val app = application as OpenfyApplication
        app.sync.schedule()
        app.updates.scheduleCheck()
    }

    override fun onStart() {
        super.onStart()
        // Let the first traversal finish before scheduling collection sync and update checks.
        val decor = window.decorView
        pendingDraw = OneShotPreDrawListener.add(decor) {
            pendingDraw = null
            decor.post(refresh)
        }
    }

    override fun onStop() {
        pendingDraw?.removeListener()
        pendingDraw = null
        window.decorView.removeCallbacks(refresh)
        super.onStop()
        val app = application as OpenfyApplication
        val variant = app.desiredLauncherVariant ?: return
        app.scope.launch { LauncherIcon.applyIfNeeded(app, variant) }
    }
}
