package co.burl.droid

// Where a bottom sheet (MobileViews.Sheet) sits, in pixels, pure so the
// JVM test checks it. The panel is laid out from `top` to the host's
// bottom and moved down by `offset` when half open (REVIEW 1588 §5 B:
// "opens half-way, pulls up for all").
object SheetGeometry {
    fun offset(hostHeight: Int, top: Int, full: Boolean): Float =
        if (full) 0f else (hostHeight - top) * 0.42f

    // The padding at the panel's foot: the offset itself, so the scroll
    // view inside ends at the screen's foot, at either height, and what it
    // holds below that scrolls into view (S24 run 1, D4: half open, the
    // answer sheet's last options and Other were below the screen and
    // would not scroll, because the panel ran on below it).
    fun bottomPad(hostHeight: Int, top: Int, full: Boolean): Int =
        kotlin.math.round(offset(hostHeight, top, full)).toInt()
}
