package app.openfy.android

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.openfy.android.ui.OpenfyTheme
import app.openfy.android.ui.OpenfyThemeStyle
import app.openfy.android.ui.PlayLoadingRing
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PlayLoadingRingUiTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun circularAndMinimalRingsAppearOnlyWhileBuffering() {
        var buffering by mutableStateOf(true)
        var rounded by mutableStateOf(false)

        compose.setContent {
            OpenfyTheme(style = if (rounded) OpenfyThemeStyle.Minimal else OpenfyThemeStyle.Plain) {
                Box(Modifier.size(72.dp), contentAlignment = Alignment.Center) {
                    PlayLoadingRing(
                        active = buffering,
                        color = Color.White,
                        modifier = Modifier.matchParentSize(),
                        cornerRadius = if (rounded) 6.dp else null,
                    )
                }
            }
        }

        compose.onNodeWithTag("play-loading-ring").assertIsDisplayed()

        compose.runOnIdle { rounded = true }
        compose.onNodeWithTag("play-loading-ring").assertIsDisplayed()

        compose.runOnIdle { buffering = false }
        compose.waitForIdle()
        assert(compose.onAllNodesWithTag("play-loading-ring").fetchSemanticsNodes().isEmpty())
    }
}
