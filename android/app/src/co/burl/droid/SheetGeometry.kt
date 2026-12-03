package co.burl.droid

// Where a bottom sheet (MobileViews.Sheet) sits, in pixels, pure so the
// JVM test checks it. The panel is laid out from `top` to the host's
// bottom and moved down by `offset`.
//
// Two kinds of sheet (Paul, REVIEW 1908 items 1 and 2):
// - most sheets open half-way and pull up for all (REVIEW 1588 §5 B);
//   a drag down from full goes to half, and from half closes;
// - the answers sheet has no half stop. It waits at the foot as a strip
//   (PEEK) on a note with open questions, opens at full height, and one
//   drag down past a third of the screen returns it to the strip. A sheet
//   with no strip closes there instead. A shorter drag springs back.
object SheetGeometry {
    enum class Stop { FULL, HALF, PEEK, CLOSED }

    // The panel's parts, top to bottom: the handle, the strip's words, the
    // scrolling content and, for a sheet that has one, its foot (the answer
    // sheet's buttons). The foot is pinned after the scroll, outside it, so
    // it stays on screen however long the content runs (OTHERSAVE, Paul,
    // 2026-12-02: on 1946 item 3's long options Save sat below the screen
    // at full height, and a pick he thought saved was never written). A
    // foot left out of this list scrolls with the content, as it used to.
    // A head (PHONEQUEUE P5, cl-7d-one-strip: the Conflicts and Questions
    // tabs) is pinned above the scroll the same way, under the strip's
    // words, so the tabs stay at the top however far the content scrolls.
    enum class Slot { HANDLE, PEEK, HEAD, SCROLL, FOOT }

    fun slots(peek: Boolean, foot: Boolean, head: Boolean = false): List<Slot> =
        listOfNotNull(Slot.HANDLE, if (peek) Slot.PEEK else null, if (head) Slot.HEAD else null, Slot.SCROLL, if (foot) Slot.FOOT else null)

    fun offset(hostHeight: Int, top: Int, full: Boolean): Float =
        offset(hostHeight, top, if (full) Stop.FULL else Stop.HALF, 0)

    // `peek` is the strip's height, for PEEK.
    fun offset(hostHeight: Int, top: Int, stop: Stop, peek: Int): Float = when (stop) {
        Stop.FULL -> 0f
        Stop.HALF -> (hostHeight - top) * 0.42f
        Stop.PEEK -> (hostHeight - top - peek).toFloat().coerceAtLeast(0f)
        Stop.CLOSED -> hostHeight.toFloat()
    }

    // The padding at the panel's foot: the offset itself, so the scroll
    // view inside ends at the screen's foot, at either height, and what it
    // holds below that scrolls into view (S24 run 1, D4: half open, the
    // answer sheet's last options and Other were below the screen and
    // would not scroll, because the panel ran on below it). At the strip
    // nothing scrolls, so nothing is padded.
    fun bottomPad(hostHeight: Int, top: Int, full: Boolean): Int =
        kotlin.math.round(offset(hostHeight, top, full)).toInt()

    fun bottomPad(hostHeight: Int, top: Int, stop: Stop, peek: Int): Int = when (stop) {
        Stop.PEEK, Stop.CLOSED -> 0
        else -> kotlin.math.round(offset(hostHeight, top, stop, peek)).toInt()
    }

    // Where a drag of `dy` pixels on the handle (down is positive) leaves
    // a sheet that was at `from`. `down` and `up` are the least drags that
    // count (the old sheet's 80 dp down and 60 dp up); `hostHeight` sets
    // the third.
    // `halfStop` is the old kind; `peekable` is a sheet with a strip.
    fun release(from: Stop, dy: Float, hostHeight: Int, down: Float, up: Float, halfStop: Boolean, peekable: Boolean): Stop {
        if (halfStop) return when {
            dy > down -> if (from == Stop.FULL) Stop.HALF else Stop.CLOSED
            dy < -up -> Stop.FULL
            else -> from
        }
        return when (from) {
            Stop.FULL -> if (dy > hostHeight / 3f) (if (peekable) Stop.PEEK else Stop.CLOSED) else Stop.FULL
            Stop.PEEK -> if (dy < -up) Stop.FULL else Stop.PEEK
            else -> from
        }
    }
}
