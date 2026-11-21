import co.burl.droid.SheetGeometry

// S24 run 1, defect D4 (note 1564): half open, the answer sheet's last
// options and its Other field sat below the screen and would not scroll
// into view. The sheet's scroll view ends where the panel ends, and the
// panel, moved down by the half-open offset, ended below the screen, so
// the scroll view counted the hidden part as shown. The rule: at either
// height, the scroll view's foot is the screen's foot.
fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    // The S24's window as run 1 measured it (2340 px tall), and a smaller one.
    for (host in listOf(2208, 2340, 1200)) {
        val top = 192
        for (full in listOf(false, true)) {
            val panelTop = top + SheetGeometry.offset(host, top, full)
            val panelHeight = host - top
            val viewportFoot = panelTop + panelHeight - SheetGeometry.bottomPad(host, top, full)
            check("host $host, ${if (full) "full" else "half"}: the scroll view ends at the screen's foot (got $viewportFoot)",
                kotlin.math.abs(viewportFoot - host) <= 1f)
        }
    }

    if (failures > 0) {
        println("$failures failure(s)")
        kotlin.system.exitProcess(1)
    }
}
