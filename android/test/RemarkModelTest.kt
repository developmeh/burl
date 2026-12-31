import co.burl.droid.RemarkModel
import co.burl.droid.RemarkModel.Line
import co.burl.droid.RemarkModel.Mark
import co.burl.droid.RemarkModel.Remark

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Slice REMARKS (Paul, REVIEW 1908 items 5-8).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    val lines = listOf(Line("a", "# Watering plan"), Line("", ""), Line("c", "How often each bed is watered."),
        Line("d", ""), Line("e", "- The neighbor"))
    fun r(id: String, line: String, at: String, mine: Boolean = false, waiting: Boolean = false, retired: Boolean = false) =
        Remark(id, line, if (mine) "a1".repeat(16) else "b2".repeat(16), mine, waiting, at, "", "text $id", retired)
    val remarks = listOf(
        r("r2", "e", "2026-11-27T18:12:00.000Z", mine = true, waiting = true),
        r("r1", "e", "2026-11-26T21:04:00.000Z"),
        r("r3", "c", "2026-11-27T10:00:00.000Z"),
        r("r4", "c", "2026-11-27T11:00:00.000Z", retired = true),
        r("r5", "gone", "2026-11-27T12:00:00.000Z"))

    check("marks: one per line, by source line (index + 1), retired and unknown lines left out",
        RemarkModel.marks(lines, remarks), listOf(Mark(3, 1, false), Mark(5, 2, true)))
    check("a mark is amber only for this phone's own waiting remark",
        RemarkModel.marks(lines, listOf(r("x", "c", "2026-11-27T10:00:00.000Z", mine = false, waiting = true))),
        listOf(Mark(3, 1, false)))
    check("the line at source line 3 is the note's third line", RemarkModel.lineAt(lines, 3)?.sid, "c")
    check("a line with no id cannot be remarked", RemarkModel.lineAt(lines, 2), null)
    check("past the end there is no line", RemarkModel.lineAt(lines, 9), null)
    check("a line's remarks, oldest first, both sides together",
        RemarkModel.onLine(remarks, "e").map { it.id }, listOf("r1", "r2"))
    check("a tie on time orders by id, as every copy does",
        RemarkModel.onLine(listOf(r("z", "c", "2026-11-27T10:00:00.000Z"), r("y", "c", "2026-11-27T10:00:00.000Z")), "c").map { it.id },
        listOf("y", "z"))
    check("a block from source line 3 to 5 holds the lines that can take a remark",
        RemarkModel.block(lines, 3, 5).map { it.sid }, listOf("c", "d", "e"))
    // Item 9: a paragraph of three source lines, 7 to 9, as Garden > Watering plan has.
    val para = listOf(Line("t", "# Watering plan"), Line("", ""), Line("", ""), Line("", ""), Line("", ""), Line("", ""),
        Line("p1", "How often each bed is watered"), Line("p2", "while we are away, and who checks"),
        Line("p3", "the timer on the weekends we are in the hills."))
    RemarkModel.choice(para, 7, 9, 8).let {
        check("item 9: a three-line paragraph lists its three lines", it?.lines?.map { l -> l.sid }, listOf("p1", "p2", "p3"))
        check("item 9: the line the selection began in is picked", it?.picked, 1)
    }
    check("item 9: the last line can be picked", RemarkModel.choice(para, 7, 9, 9)?.picked, 2)
    check("item 9: a line outside the block picks the first", RemarkModel.choice(para, 7, 9, 3)?.picked, 0)
    check("item 9: a one-line block is one choice", RemarkModel.choice(para, 1, 1, 1)?.lines?.size, 1)
    check("item 9: a block with no line to remark on is none", RemarkModel.choice(para, 2, 4, 3), null)
    check("item 9: the sheet's words count the lines", RemarkModel.whichLine(3),
        "This paragraph has 3 lines; the one you selected in is picked.")
    RemarkModel.selected("\"7,9,8\"").let {
        check("item 9: the page's answer reads as first, last and at", listOf(it?.first, it?.last, it?.at), listOf(7, 9, 8))
    }
    check("item 9: an answer outside any block is none", RemarkModel.selected("\"\""), null)
    check("item 9: an at past the block is none", RemarkModel.selected("\"7,9,10\""), null)
    check("item 9: an answer that is not numbers is none", RemarkModel.selected("\"7,x,8\""), null)
    check("item 9: no answer at all is none", RemarkModel.selected(null), null)
    check("a block's remarks: every line's, oldest first",
        RemarkModel.onLines(remarks, listOf("c", "e")).map { it.id }, listOf("r1", "r3", "r2"))
    check("this phone's own remark reads This phone", RemarkModel.author(remarks[0]), "This phone")
    check("another's shows its author as stored (item 7: a device id)", RemarkModel.author(remarks[1]), "b2".repeat(16))
    check("the heading counts", listOf(RemarkModel.heading(1), RemarkModel.heading(2)),
        listOf("1 remark on this line", "2 remarks on this line"))
    check("a time reads as month, day and clock", RemarkModel.stamp("2026-11-26T21:04:00.000Z", java.time.ZoneOffset.UTC), "Nov 26, 21:04")
    check("a time that does not parse reads as stored", RemarkModel.stamp("soon", java.time.ZoneOffset.UTC), "soon")

    val shown = listOf(RemarkModel.Line("l1", "as shown"))
    check("a remark's line still reads the same", RemarkModel.asSeen(shown, "l1", "as shown"), true)
    check("a remark's line reworded", RemarkModel.asSeen(shown, "l1", "as it was"), false)
    check("a remark's line gone", RemarkModel.asSeen(shown, "l2", "as shown"), false)

    if (failures > 0) { println("$failures failures"); System.exit(1) }
    println("all ok")
}
