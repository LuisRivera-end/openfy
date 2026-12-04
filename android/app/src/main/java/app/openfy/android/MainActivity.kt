package app.openfy.android

import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.compose.ui.graphics.toArgb
import androidx.datastore.preferences.core.emptyPreferences
import app.openfy.android.ui.BrandingCatalog
import app.openfy.android.ui.FontPref
import app.openfy.android.ui.FontStore
import app.openfy.android.ui.LauncherIcon
import app.openfy.android.ui.LogoPref
import app.openfy.android.ui.OpenfyApp
import app.openfy.android.ui.OpenfyViewModel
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
    }
    override fun onStart() { super.onStart(); (application as OpenfyApplication).let { it.sync.schedule(); it.updates.scheduleCheck() } }
    override fun onStop() {
        super.onStop()
        val app = application as OpenfyApplication
        val variant = app.desiredLauncherVariant ?: return
        app.scope.launch { LauncherIcon.applyIfNeeded(app, variant) }
    }
}
