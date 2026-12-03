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

    // Paul, REVIEW 1908 items 1 and 2: the answers sheet. No half stop; it
    // opens full, one drag down past a third returns it to its strip (or
    // closes a sheet with none), a shorter drag springs back, and a drag
    // up from the strip opens it full again.
    run {
        val host = 2340; val down = 240f; val up = 180f
        fun rel(from: SheetGeometry.Stop, dy: Float, peekable: Boolean = true) =
            SheetGeometry.release(from, dy, host, down, up, halfStop = false, peekable = peekable)
        check("answers: a drag down past a third returns it to the strip", rel(SheetGeometry.Stop.FULL, 800f) == SheetGeometry.Stop.PEEK)
        check("answers: a shorter drag springs back to full", rel(SheetGeometry.Stop.FULL, 700f) == SheetGeometry.Stop.FULL)
        check("answers: never a half stop", listOf(100f, 500f, 900f, 2000f).none { rel(SheetGeometry.Stop.FULL, it) == SheetGeometry.Stop.HALF })
        check("a full sheet with no strip closes past a third", rel(SheetGeometry.Stop.FULL, 800f, peekable = false) == SheetGeometry.Stop.CLOSED)
        check("answers: a drag up from the strip opens it full", rel(SheetGeometry.Stop.PEEK, -200f) == SheetGeometry.Stop.FULL)
        check("answers: a drag down on the strip leaves the strip", rel(SheetGeometry.Stop.PEEK, 400f) == SheetGeometry.Stop.PEEK)
        val oldKind = { from: SheetGeometry.Stop, dy: Float -> SheetGeometry.release(from, dy, host, down, up, halfStop = true, peekable = false) }
        check("other sheets keep theirs: full, drag down, half", oldKind(SheetGeometry.Stop.FULL, 300f) == SheetGeometry.Stop.HALF)
        check("other sheets keep theirs: half, drag down, closed", oldKind(SheetGeometry.Stop.HALF, 300f) == SheetGeometry.Stop.CLOSED)
        check("other sheets keep theirs: half, drag up, full", oldKind(SheetGeometry.Stop.HALF, -300f) == SheetGeometry.Stop.FULL)
        val peek = 156; val top = 192
        check("the strip shows `peek` px at the screen's foot",
            top + SheetGeometry.offset(host, top, SheetGeometry.Stop.PEEK, peek) == (host - peek).toFloat())
        check("full is at the top", SheetGeometry.offset(host, top, SheetGeometry.Stop.FULL, peek) == 0f)
        check("at the strip nothing is padded", SheetGeometry.bottomPad(host, top, SheetGeometry.Stop.PEEK, peek) == 0)
    }

    // OTHERSAVE (Paul, 2026-12-02, review 1946 item 3): the answer sheet's
    // Skip and Save sat at the end of its scrolling content, so a question
    // with long options left them below the screen at full height. He
    // picked D, tapped where Save should be, and synced; nothing had been
    // saved. The foot is the panel's own part, after the scroll and
    // outside it, so it is on screen whatever the content's length.
    check("a sheet with a foot pins it below the scroll, outside it",
        SheetGeometry.slots(peek = true, foot = true) == listOf(SheetGeometry.Slot.HANDLE, SheetGeometry.Slot.PEEK, SheetGeometry.Slot.SCROLL, SheetGeometry.Slot.FOOT))
    check("the foot is the panel's last part with or without a strip",
        SheetGeometry.slots(peek = false, foot = true).takeLast(2) == listOf(SheetGeometry.Slot.SCROLL, SheetGeometry.Slot.FOOT))
    check("a sheet with no foot is the handle, its strip and the scroll",
        SheetGeometry.slots(peek = true, foot = false) == listOf(SheetGeometry.Slot.HANDLE, SheetGeometry.Slot.PEEK, SheetGeometry.Slot.SCROLL))
    // PHONEQUEUE P5 (cl-7d-one-strip): the tabs stay put while the page scrolls.
    check("a head is pinned under the strip and above the scroll",
        SheetGeometry.slots(peek = true, foot = true, head = true) == listOf(SheetGeometry.Slot.HANDLE, SheetGeometry.Slot.PEEK,
            SheetGeometry.Slot.HEAD, SheetGeometry.Slot.SCROLL, SheetGeometry.Slot.FOOT))

    if (failures > 0) {
        println("$failures failure(s)")
        kotlin.system.exitProcess(1)
    }
}
