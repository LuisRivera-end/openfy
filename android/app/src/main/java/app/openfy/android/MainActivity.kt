package app.openfy.android

import android.content.res.Configuration
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.compose.ui.graphics.toArgb
import androidx.datastore.preferences.core.emptyPreferences
import app.openfy.android.ui.ModeDark
import app.openfy.android.ui.OpenfyApp
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.ThemeModePref
import app.openfy.android.ui.ThemePref
import app.openfy.android.ui.applyEdgeToEdgeBars
import app.openfy.android.ui.resolveMode
import app.openfy.android.ui.resolveThemeColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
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
        val theme = initial[ThemePref].orEmpty()
        val mode = initial[ThemeModePref].orEmpty()
        val dark = resolveMode(theme, mode, systemDark) == ModeDark
        val colors = resolveThemeColors(theme, mode, systemDark)
        window.decorView.setBackgroundColor(colors.bg.toArgb())
        applyEdgeToEdgeBars(dark)
        setContent { OpenfyApp(model, initial) }
    }
    override fun onStart() { super.onStart(); (application as OpenfyApplication).let { it.sync.schedule(); it.updates.scheduleCheck() } }
}
