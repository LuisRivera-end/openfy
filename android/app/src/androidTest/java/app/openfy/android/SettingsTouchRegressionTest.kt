package app.openfy.android

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.openfy.android.ui.LanguagePref
import app.openfy.android.ui.LocaleEsMx
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.blockUnderlyingTouches
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class OverlayTouchIsolationContractTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun overlayAllowsSubSlopScrollAndMicroJitterTapWhileBlockingSiblingBehind() {
        var underlyingClicks = 0
        var childClicks = 0
        lateinit var listState: LazyListState

        compose.setContent {
            listState = rememberLazyListState()
            Box(Modifier.fillMaxSize()) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .testTag("underlying")
                        .clickable { underlyingClicks++ },
                )
                Box(
                    Modifier
                        .fillMaxSize()
                        .testTag("overlay")
                        .blockUnderlyingTouches(),
                ) {
                    Column(Modifier.fillMaxSize()) {
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(64.dp)
                                .testTag("tapTarget")
                                .clickable { childClicks++ },
                            contentAlignment = Alignment.CenterStart,
                        ) {
                            Text("Target")
                        }
                        LazyColumn(
                            state = listState,
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f)
                                .testTag("overlayList"),
                        ) {
                            items(40) { index ->
                                Box(
                                    Modifier
                                        .fillMaxWidth()
                                        .height(64.dp),
                                ) {
                                    Text("Row $index")
                                }
                            }
                        }
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(64.dp)
                                .testTag("emptySpace"),
                        )
                    }
                }
            }
        }

        // Empty space inside the overlay must not let touches reach siblings behind it.
        compose.onNodeWithTag("emptySpace").performTouchInput {
            down(center)
            advanceEventTime(60)
            moveBy(Offset(2f, 2f))
            advanceEventTime(40)
            up()
        }
        compose.waitForIdle()
        assertEquals(0, underlyingClicks)

        // Realistic finger tap with sub-slop intermediate MOVE events must still trigger child clicks.
        compose.onNodeWithTag("tapTarget").performTouchInput {
            down(center)
            advanceEventTime(60)
            moveBy(Offset(2f, 2f))
            advanceEventTime(40)
            up()
        }
        compose.waitForIdle()
        assertEquals(1, childClicks)
        assertEquals(0, underlyingClicks)

        // Sub-slop incremental vertical drag (8 px per step) must scroll LazyColumn cleanly.
        compose.onNodeWithTag("overlayList").performTouchInput {
            down(center)
            repeat(25) {
                advanceEventTime(16)
                moveBy(Offset(0f, -8f))
            }
            advanceEventTime(16)
            up()
        }
        compose.runOnIdle {
            assertTrue(
                "Expected overlay LazyColumn to scroll with sub-slop steps, was index ${listState.firstVisibleItemIndex} offset ${listState.firstVisibleItemScrollOffset}",
                listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset > 0,
            )
            assertEquals(0, underlyingClicks)
        }
    }
}

@RunWith(AndroidJUnit4::class)
class SettingsTouchRegressionTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun settingsHubRespondsToRealisticFingerTapAndScrollWithoutLeakingToHome() {
        val app = compose.activity.application as OpenfyApplication
        val vm = ViewModelProvider(compose.activity)[OpenfyViewModel::class.java]
        val previousLanguage = runBlocking { app.themePreferences.data.first()[LanguagePref] }
        runBlocking { app.themePreferences.edit { it[LanguagePref] = LocaleEsMx } }
        compose.waitForIdle()
        try {
            compose.runOnUiThread { vm.selectTab(0) }
            compose.waitForIdle()
            compose.onNodeWithContentDescription("Ajustes").performClick()
            compose.waitUntil(5000) {
                compose.onAllNodesWithText("Personalización", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
            }

            // Realistic slow scroll with 8 px steps must scroll SettingsHubPage cleanly.
            compose.onNodeWithText("Sincronizar con tu PC").performScrollTo().performTouchInput {
                down(center)
                repeat(25) {
                    advanceEventTime(16)
                    moveBy(Offset(0f, -8f))
                }
                advanceEventTime(16)
                up()
            }
            compose.waitForIdle()
            compose.onNodeWithText("Almacenamiento e información").assertIsDisplayed()

            // Tapping bottom margin where Scaffold's bottom dock sits underneath must not switch tabs.
            compose.onRoot().performTouchInput {
                val bottomArea = Offset(visibleSize.width * 0.65f, visibleSize.height - 24f)
                down(bottomArea)
                advanceEventTime(50)
                up()
            }
            compose.runOnIdle { assertEquals(0, vm.tab.value) }

            // Realistic human tap (100 ms hold + 2 px micro-jitter) must open Personalización.
            compose.onNodeWithText("Personalización").performScrollTo().performTouchInput {
                down(center)
                advanceEventTime(60)
                moveBy(Offset(2f, 2f))
                advanceEventTime(40)
                up()
            }
            compose.waitUntil(5000) {
                compose.onAllNodesWithText("Vista previa", useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithText("Tema").assertIsDisplayed()
        } finally {
            runBlocking {
                app.themePreferences.edit {
                    if (previousLanguage == null) it.remove(LanguagePref) else it[LanguagePref] = previousLanguage
                }
            }
        }
    }
}
