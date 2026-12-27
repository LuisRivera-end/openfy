package app.openfy.android.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun MaterialDock(tab: Int, selectTab: (Int) -> Unit) {
    val strings = LocalStrings.current
    val scheme = MaterialTheme.colorScheme
    val motion = LocalMotionUiConfig.current
    val view = LocalView.current
    NavigationBar(containerColor = scheme.surfaceContainer, tonalElevation = 0.dp) {
        DockTab.entries.forEachIndexed { index, destination ->
            val label = strings.t(destination.labelKey)
            val selected = tab == index
            var wasSelected by remember { mutableStateOf(selected) }
            val iconScale = remember { Animatable(1f) }
            LaunchedEffect(selected, motion.active) {
                if (selected && !wasSelected && motion.active) {
                    iconScale.snapTo(1f)
                    iconScale.animateTo(1.12f, motion.specs.fastSpatial())
                    iconScale.animateTo(1f, motion.specs.defaultSpatial())
                } else if (!motion.active) {
                    iconScale.snapTo(1f)
                }
                wasSelected = selected
            }
            NavigationBarItem(
                selected = selected,
                onClick = {
                    MotionHaptics.tick(view, motion)
                    selectTab(index)
                },
                icon = {
                    // Material 3 adds 16 dp horizontally and 4 dp vertically per side to this slot.
                    Box(
                        Modifier
                            .size(width = 32.dp, height = 24.dp)
                            .graphicsLayer {
                                val s = iconScale.value
                                scaleX = s
                                scaleY = s
                            },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(destination.icon(selected), null, Modifier.size(22.dp))
                    }
                },
                label = { Text(label, fontSize = 10.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium, textAlign = TextAlign.Center, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                alwaysShowLabel = true,
                colors = NavigationBarItemDefaults.colors(
                    selectedIconColor = scheme.onSecondaryContainer,
                    selectedTextColor = scheme.onSurface,
                    indicatorColor = scheme.secondaryContainer,
                    unselectedIconColor = scheme.onSurfaceVariant,
                    unselectedTextColor = scheme.onSurfaceVariant
                ),
                modifier = Modifier.openfyFocusRing(MaterialTheme.shapes.medium, offset = (-2).dp)
            )
        }
    }
}

@Composable
internal fun MaterialIconAction(icon: ImageVector, label: String, action: () -> Unit) {
    FilledTonalIconButton(
        onClick = action,
        modifier = Modifier.size(48.dp).openfyFocusRing(CircleShape, offset = (-1).dp)
    ) { Icon(icon, label, Modifier.size(21.dp)) }
}

@Composable
internal fun MaterialFilterChip(label: String, selected: Boolean, onClick: () -> Unit) {
    FilterChip(
        selected = selected,
        onClick = onClick,
        label = { Text(label) },
        leadingIcon = if (selected) {
            { Icon(Icons.Default.Check, null, Modifier.size(FilterChipDefaults.IconSize)) }
        } else null,
        shape = MaterialTheme.shapes.small,
        border = FilterChipDefaults.filterChipBorder(enabled = true, selected = selected, borderColor = MaterialTheme.colorScheme.outline),
        modifier = Modifier.openfyFocusRing(MaterialTheme.shapes.small)
    )
}

@Composable
internal fun MaterialSwitchRow(title: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit, subtitle: String? = null) {
    val scheme = MaterialTheme.colorScheme
    Surface(color = scheme.surfaceContainer, shape = MaterialTheme.shapes.large) {
        ListItem(
            headlineContent = { Text(title, style = MaterialTheme.typography.bodyMedium) },
            supportingContent = subtitle?.let { { Text(it, style = MaterialTheme.typography.bodySmall) } },
            trailingContent = { Switch(checked = checked, onCheckedChange = null) },
            colors = ListItemDefaults.colors(containerColor = scheme.surfaceContainer),
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .openfyFocusRing(MaterialTheme.shapes.large, offset = (-2).dp)
                .toggleable(value = checked, role = Role.Switch, onValueChange = onCheckedChange)
        )
    }
}

@Composable
internal fun SettingsSecondaryButton(onClick: () -> Unit, enabled: Boolean = true, content: @Composable RowScope.() -> Unit) {
    when {
        OpenfyTheme.material -> FilledTonalButton(onClick, Modifier.heightIn(min = 48.dp), enabled = enabled, content = content)
        OpenfyTheme.style == OpenfyThemeStyle.Clay -> ClaySecondaryButton(onClick, enabled = enabled, content = content)
        OpenfyTheme.isMinimal -> MinimalSecondaryButton(onClick, enabled = enabled, content = content)
        else -> OutlinedButton(onClick, enabled = enabled, content = content)
    }
}
