package app.openfy.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** Main action of a screen, drawn with the button of the active style. */
@Composable
internal fun PrimaryActionButton(
    label: String, modifier: Modifier = Modifier, icon: ImageVector? = null, enabled: Boolean = true, onClick: () -> Unit,
) {
    val content: @Composable RowScope.() -> Unit = { ActionButtonContent(label, icon) }
    when {
        OpenfyTheme.isMinimal -> MinimalPrimaryButton(onClick, modifier, enabled, content = content)
        OpenfyTheme.isClay -> ClayPrimaryButton(onClick, modifier, enabled, content = content)
        else -> Button(onClick, modifier.heightIn(min = 48.dp), enabled, content = content)
    }
}

@Composable
internal fun SecondaryActionButton(
    label: String, modifier: Modifier = Modifier, icon: ImageVector? = null, enabled: Boolean = true, onClick: () -> Unit,
) {
    val content: @Composable RowScope.() -> Unit = { ActionButtonContent(label, icon) }
    when {
        OpenfyTheme.isMinimal -> MinimalSecondaryButton(onClick, modifier, enabled, content = content)
        OpenfyTheme.isClay -> ClaySecondaryButton(onClick, modifier, enabled, content = content)
        else -> OutlinedButton(onClick, modifier.heightIn(min = 48.dp), enabled,
            border = BorderStroke(1.dp, OpenfyTheme.colors.textMuted), content = content)
    }
}

@Composable
private fun ActionButtonContent(label: String, icon: ImageVector?) {
    if (icon != null) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(8.dp))
    }
    Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis)
}
