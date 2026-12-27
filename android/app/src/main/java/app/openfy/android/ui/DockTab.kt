package app.openfy.android.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

// The order matches OpenfyViewModel.selectTab. Both sizes of the dock and the previews
// use the same 24-unit artwork, including the transparent cutouts in the filled icons.
internal enum class DockTab(val labelKey: String, draw: (Boolean) -> ImageVector) {
    Home("nav.home", ::house),
    Search("nav.search", ::magnifier),
    Library("nav.library", ::books),
    Downloads("nav.downloads", ::downloadCircle);

    private val outline = draw(false)
    private val filled = draw(true)

    fun icon(selected: Boolean) = if (selected) filled else outline
}

private val ink = SolidColor(Color.Black)

private fun symbol(name: String, draw: ImageVector.Builder.() -> Unit) =
    ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f).apply(draw).build()

private fun ImageVector.Builder.line(data: String, width: Float = 1.7f) {
    addPath(
        pathData = addPathNodes(data), stroke = ink, strokeLineWidth = width,
        strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round
    )
}

private fun ImageVector.Builder.solid(data: String) {
    addPath(pathData = addPathNodes(data), fill = ink, pathFillType = PathFillType.EvenOdd)
}

private fun house(selected: Boolean) = symbol("Home") {
    line("M1.5 11.3 L11.3 3.1 Q12 2.5 12.7 3.1 L22.5 11.3", if (selected) 2.2f else 1.8f)
    solid("M17.4 6.9 V4.5 Q17.4 4 18 4 H19.5 Q20 4 20 4.5 V9 Z")
    if (selected) {
        solid("M3.8 11.5 L12 4.7 L20.2 11.5 V19.7 Q20.2 21.5 18.4 21.5 H5.6 Q3.8 21.5 3.8 19.7 Z " +
            "M9.5 19.9 V14.8 Q9.5 14 10.3 14 H13.7 Q14.5 14 14.5 14.8 V19.9 Z")
    } else {
        line("M4.6 11.7 V19.3 Q4.6 20.7 6 20.7 H9.5 V14.8 Q9.5 14 10.3 14 H13.7 Q14.5 14 14.5 14.8 V20.7 H18 Q19.4 20.7 19.4 19.3 V11.7")
    }
}

private fun magnifier(selected: Boolean) = symbol("Search") {
    line("M17.4 10 A7.4 7.4 0 1 1 2.6 10 A7.4 7.4 0 1 1 17.4 10 Z", if (selected) 2.4f else 1.8f)
    line("M15.4 15.4 L21.2 21.2", if (selected) 3f else 2.4f)
}

private fun books(selected: Boolean) = symbol("Library") {
    val spines = "M2 4.5 H4.5 Q5.3 4.5 5.3 5.3 V20.2 Q5.3 21 4.5 21 H2 Q1.2 21 1.2 20.2 V5.3 Q1.2 4.5 2 4.5 Z " +
        "M5.3 8 H12 V21 H5.3 Z " +
        "M12.8 2.6 H15.5 Q16.3 2.6 16.3 3.4 V20.2 Q16.3 21 15.5 21 H12.8 Q12 21 12 20.2 V3.4 Q12 2.6 12.8 2.6 Z " +
        "M17.1 4.9 L19.4 4.5 Q20.2 4.4 20.3 5.2 L22.8 19.6 Q22.9 20.4 22.1 20.5 L19.8 20.9 Q19 21 18.9 20.2 L16.4 5.8 Q16.3 5 17.1 4.9 Z"
    if (selected) {
        solid("M1 4 H4.6 V21 H1 Z M5.9 7 H11.2 V21 H5.9 Z M12.5 2.4 H16.3 V21 H12.5 Z " +
            "M17.6 4.8 L21 4.2 L23.4 20.5 L20 21 Z M7 9 H10.1 V10.4 H7 Z M7 17.6 H10.1 V19 H7 Z")
    } else {
        line(spines, 1.45f)
        line("M7.3 10.6 H10 M7.3 18.4 H10", 1.25f)
    }
}

private fun downloadCircle(selected: Boolean) = symbol("Downloads") {
    val circle = "M22 12 A10 10 0 1 1 2 12 A10 10 0 1 1 22 12 Z"
    if (selected) {
        solid(circle + " M11 7.6 A1 1 0 0 1 13 7.6 V14 L15.2 11.8 A1 1 0 0 1 16.6 13.2 " +
            "L12.7 17.1 Q12 17.8 11.3 17.1 L7.4 13.2 A1 1 0 0 1 8.8 11.8 L11 14 Z")
    } else {
        line(circle)
        line("M12 7.5 V16.6 M8.1 12.7 L12 16.6 L15.9 12.7")
    }
}
