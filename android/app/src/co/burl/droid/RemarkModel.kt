package co.burl.droid

// Remarks on the phone (slice REMARKS; Paul, REVIEW 1908 items 5-8): which
// lines of the page carry a mark, a line's remarks in order, and the words
// each remark shows. Lines are found by source line, the `data-sourcepos`
// the phone's pages carry: line i of the note (Engine.lines) is source
// line i + 1.
//
// No Android types here, so the build's JVM tests run it.
object RemarkModel {
    class Line(val sid: String, val text: String)

    class Remark(val id: String, val line: String, val author: String, val mine: Boolean,
                 val waiting: Boolean, val at: String, val lineText: String, val text: String, val retired: Boolean)

    // A line's mark: its source line, how many remarks, and whether one of
    // this phone's waits to go home (amber, item 5).
    data class Mark(val source: Int, val count: Int, val waiting: Boolean)

    fun marks(lines: List<Line>, remarks: List<Remark>): List<Mark> {
        val index = lines.withIndex().filter { it.value.sid.isNotEmpty() }.associate { it.value.sid to it.index }
        return remarks.filter { !it.retired }.groupBy { it.line }.mapNotNull { (sid, on) ->
            index[sid]?.let { Mark(it + 1, on.size, on.any { r -> r.mine && r.waiting }) }
        }.sortedBy { it.source }
    }

    // The line at `source`, or null when there is none to remark on.
    fun lineAt(lines: List<Line>, source: Int): Line? =
        lines.getOrNull(source - 1)?.takeIf { it.sid.isNotEmpty() }

    // The lines a page block holds, source lines `first` to `last`, that can
    // take a remark. Consecutive lines of markdown are one paragraph, so a
    // mark and its list are a block's, not always one line's.
    fun block(lines: List<Line>, first: Int, last: Int): List<Line> =
        (first..maxOf(first, last)).mapNotNull { lineAt(lines, it) }

    // Item 9 (Paul, REVIEW 1908): a remark started in the block from source
    // line `first` to `last` can go on any of its lines. The write sheet
    // lists them when there are two or more, with the line at `at` picked
    // (the line the selection began in), or the first when `at` is not one
    // of them. Null when the block has no line to remark on.
    class Choice(val lines: List<Line>, val picked: Int)

    fun choice(lines: List<Line>, first: Int, last: Int, at: Int): Choice? {
        val block = block(lines, first, last)
        if (block.isEmpty()) return null
        val want = lineAt(lines, at)?.sid
        return Choice(block, block.indexOfFirst { it.sid == want }.coerceAtLeast(0))
    }

    // Whether line `sid` still reads as a person saw it.
    fun asSeen(now: List<Line>, sid: String, text: String): Boolean = now.any { it.sid == sid && it.text == text }

    fun whichLine(count: Int) = "This paragraph has $count lines; the one you selected in is picked."

    // What MainActivity.SELECTED_LINE_JS answers, as evaluateJavascript hands
    // it over (a JSON string): "first,last,at", or "" outside any block.
    // Null when it is not three source lines with first <= at <= last.
    class Selected(val first: Int, val last: Int, val at: Int)

    fun selected(raw: String?): Selected? {
        val parts = raw?.trim()?.removeSurrounding("\"")?.split(',') ?: return null
        val n = parts.map { it.trim().toIntOrNull() ?: return null }
        if (n.size != 3) return null
        val (a, b, at) = n
        return if (a in 1..at && at <= b) Selected(a, b, at) else null
    }

    // One line's live remarks, oldest first, both sides together (item 7):
    // by time, then by id, as every copy orders a tie.
    fun onLine(remarks: List<Remark>, sid: String): List<Remark> = onLines(remarks, listOf(sid))

    fun onLines(remarks: List<Remark>, sids: List<String>): List<Remark> =
        remarks.filter { it.line in sids && !it.retired }.sortedWith(compareBy({ it.at }, { it.id }))

    // Who wrote it: this phone's own read "This phone"; any other shows its
    // author as stored (Paul, item 7: the author is a device id).
    fun author(r: Remark): String = if (r.mine) "This phone" else r.author

    fun heading(count: Int): String = if (count == 1) "1 remark on this line" else "$count remarks on this line"

    const val WAITS = "waits here; goes home on the next sync"
    const val SAVED_LINE = "Saved on this phone at once; goes home on the next sync."

    // "Nov 26, 21:04" in `zone`, or the stored text when it does not parse.
    fun stamp(at: String, zone: java.time.ZoneId): String = try {
        java.time.format.DateTimeFormatter.ofPattern("MMM d, HH:mm", java.util.Locale.US)
            .format(java.time.Instant.parse(at).atZone(zone))
    } catch (e: Exception) {
        at
    }
}
