package co.burl.droid

import kotlin.math.abs

// Plan 1507, SLICE DROID-SCREENS: the four gestures Paul took on REVIEW
// 1588 §3, each beside a button that does the same, so nothing is reachable
// only by a gesture. Each decision is a pure function of where the finger
// went down and how far it moved, in pixels, so the JVM test runs them
// without a phone. MainActivity measures; this decides.
//
// The screen's edges are Android's own: with gesture navigation a swipe
// in from either edge is Back, and a swipe up from the bottom edge is
// Home. So no gesture here starts inside those zones, which the phone
// reports as the system gesture insets.
object Gestures {
    // What a tap on the pill's Tree or its magnifier does to the drawer:
    // opens it, the magnifier with its search box focused, and closes it
    // when it is open. The pill floats over the open drawer as the way out
    // of it (S24 run 1, D1: Paul reached for these to close it, and
    // pressed Back when they did not, which by his ruling on 1564 leaves
    // the app from the drawer).
    enum class Drawer { OPEN, OPEN_SEARCHING, CLOSE }

    fun pillTap(drawerOpen: Boolean, search: Boolean): Drawer = when {
        drawerOpen -> Drawer.CLOSE
        search -> Drawer.OPEN_SEARCHING
        else -> Drawer.OPEN
    }

    // Pull down at the top to sync: the page is scrolled to its top, the
    // finger moved down at least `threshold`, and mostly down.
    fun pullToSync(atTop: Boolean, dx: Float, dy: Float, threshold: Float): Boolean =
        atTop && dy >= threshold && dy > 2 * abs(dx)

    // Swipe right on the page for the tree. Not from an edge (that is
    // Back), and not on something that scrolls sideways under the same
    // finger, a wide table or a code block (1588 §3's own "Fails" line):
    // `onSideScroller` says the finger went down on one.
    fun swipeForTree(startX: Float, width: Float, edge: Float, onSideScroller: Boolean,
                     dx: Float, dy: Float, threshold: Float): Boolean =
        !onSideScroller && startX > edge && startX < width - edge &&
            dx >= threshold && abs(dy) * 2 < dx

    // Swipe up from the pill's Answer to answer. The finger must go down
    // on the Answer target, above the system's home-swipe zone at the very
    // bottom (1588 §3's "Fails" line), and move mostly up.
    fun swipeToAnswer(onAnswer: Boolean, startY: Float, height: Float, homeZone: Float,
                      dx: Float, dy: Float, threshold: Float): Boolean =
        onAnswer && startY < height - homeZone && -dy >= threshold && abs(dx) * 2 < -dy

    // Swipe down on a banner at the foot to close it (FIX B2, REVIEW 1628,
    // Paul: A). The banner sits above the pill, clear of the home-swipe
    // zone, so only the direction and the distance decide.
    fun swipeAwayBanner(dx: Float, dy: Float, threshold: Float): Boolean =
        dy >= threshold && abs(dx) * 2 < dy
}
