package co.burl.droid

// Plan 1507, SLICE DROID-SCREENS: what the tree drawer (android-tree.svg)
// shows, as rows to draw. Pure, so the JVM test runs it without a phone.
//
// The rows come from Engine.tree, parents before children. Which rows show
// depends on what is expanded, which is the drawer's state and not the
// copy's, so the badges are worked out here: every note shows its own open
// questions, and a collapsed parent also shows the total hidden under it
// (Paul, 2026-11-19, on note 1564: "Own count, plus totals when
// collapsed"). One badge per row, own and hidden added together.
class TreeModel(val rows: List<Row>,
                // Every open question in the copy, a note with no row included:
                // the bar's pill.
                val open: Int = 0,
                // Notes owing answers that have no row in the tree (archived
                // ones): their strip is painted from these, and the bar counts them.
                val off: List<Row> = emptyList()) {
    val conflicts: Int get() = (rows + off).sumOf { it.conflicts - it.kept }
    fun row(id: Long): Row? = byId[id] ?: off.firstOrNull { it.id == id }

    // `page` is the note's published page, relative to the publish
    // directory; `home` its id at home (Engine.tree reads the fork's
    // home_ids), null for a note the fork made itself. `updated` is when the
    // note last changed, as stored: a sync compares the rows before and
    // after to list what changed (SyncWords.changed).
    data class Row(val id: Long, val sid: String, val parent: Long?, val title: String, val open: Int,
                   val page: String = "", val home: Long? = null, val updated: String = "",
                   // Lines owed a write-conflict answer (plan 2052 PHONEQUEUE P5).
                   val conflicts: Int = 0,
                   // How many of those are kept answers, not conflicts.
                   val kept: Int = 0)

    // What a search that is an id names (Paul, 2026-11-19: "a way to search
    // for a note by id"): the typed text as a number (home's note id), a
    // stable id, or a burl link. `row` is the note in this copy, or null
    // when the copy lacks it; `link` is how to open it, null only for a
    // number the copy has no note for (nothing names it anywhere else).
    data class IdHit(val label: String, val row: Row?, val link: BurlLink?)

    val byHome: Map<Long, Row> = rows.filter { it.home != null }.associateBy { it.home!! }

    // The id `query` names, or null when it is not shaped like one, so
    // title search alone answers it.
    fun idHit(query: String): IdHit? {
        val q = query.trim()
        q.toLongOrNull()?.takeIf { it > 0 }?.let { n ->
            val row = byHome[n]
            return IdHit("NOTE $n", row, row?.let { BurlLink(it.sid, null) })
        }
        val link = BurlLink.parse(q) ?: BurlLink.parse("burl://note/$q") ?: return null
        val row = bySid[link.note]
        return IdHit(if (q.startsWith("burl://", ignoreCase = true)) "LINK" else "NOTE", row, link)
    }

    // The open note's whole path, itself last (the drawer's "You are here"
    // strip, REVIEW 1677 item 2). Empty for a note the copy lacks.
    fun here(id: Long): String {
        val row = byId[id] ?: return ""
        return (ancestors(id).asReversed().mapNotNull { byId[it]?.title } + row.title).joinToString(" › ")
    }

    // What "Show current" opens: the notes above `id`, and not `id` itself.
    fun ancestorSet(id: Long): Set<Long> = ancestors(id).toSet()

    // Where `id` sits among `lines`, or -1 when it is not shown or none is.
    fun indexOf(lines: List<Line>, id: Long?): Int = if (id == null) -1 else lines.indexOfFirst { it.row.id == id }

    // A row's place: the titles above it, outermost first, joined as the
    // frames join a path ("Plans › Backlog › PLAN -- burl on Android").
    fun path(id: Long): String = ancestors(id).asReversed().mapNotNull { byId[it]?.title }.joinToString(" › ")

    // The row whose page the file:// URL `url` is, so the
    // drawer can mark the note showing.
    fun byPage(url: String?): Row? {
        val tail = PageUrl.path(url) ?: return null
        return (rows + off).firstOrNull { it.page.isNotEmpty() && (tail == it.page || tail.endsWith("/" + it.page)) }
    }

    // One line of the drawer as drawn: the row, how deep it sits, whether
    // it has children and is open, and its badge (0 for none).
    data class Line(val row: Row, val depth: Int, val hasKids: Boolean, val expanded: Boolean, val badge: Int)

    val byId: Map<Long, Row> = rows.associateBy { it.id }
    val bySid: Map<String, Row> = rows.associateBy { it.sid }
    private val kids: Map<Long?, List<Row>> = rows.groupBy { it.parent }

    // Each note's open questions plus every note's under it.
    private val subtree: Map<Long, Int> = HashMap<Long, Int>().also { totals ->
        // Children come after parents in `rows`, so a reverse pass sums
        // each child before its parent.
        for (r in rows.asReversed()) {
            val sum = r.open + kids[r.id].orEmpty().sumOf { totals[it.id] ?: 0 }
            totals[r.id] = sum
        }
    }

    fun children(id: Long?): List<Row> = kids[id].orEmpty()

    // The notes above `id`, nearest first.
    fun ancestors(id: Long): List<Long> {
        val out = mutableListOf<Long>()
        var at = byId[id]?.parent
        while (at != null && at !in out) { out += at; at = byId[at]?.parent }
        return out
    }

    // The badge a row shows: its own, plus what is hidden when collapsed.
    fun badge(id: Long, expanded: Boolean): Int {
        val r = byId[id] ?: return 0
        val hasKids = kids[id].orEmpty().isNotEmpty()
        return if (hasKids && !expanded) subtree[id] ?: r.open else r.open
    }

    // The drawer's lines with `expanded` open.
    fun lines(expanded: Set<Long>): List<Line> {
        val out = mutableListOf<Line>()
        fun walk(parent: Long?, depth: Int) {
            for (r in children(parent)) {
                val hasKids = children(r.id).isNotEmpty()
                val open = hasKids && r.id in expanded
                out += Line(r, depth, hasKids, open, badge(r.id, open))
                if (open) walk(r.id, depth + 1)
            }
        }
        walk(null, 0)
        return out
    }

    // While a title search is typed: every note whose title holds `query`
    // (any case), with the notes above it, all of those expanded. Pending
    // Paul's answer on 1564 about the searching drawer; this is the option
    // recommended there.
    fun matching(query: String): List<Line> {
        val q = query.trim()
        if (q.isEmpty()) return emptyList()
        val hits = rows.filter { it.title.contains(q, ignoreCase = true) }.map { it.id }.toSet()
        val shown = hits.toMutableSet()
        hits.forEach { shown += ancestors(it) }
        val out = mutableListOf<Line>()
        fun walk(parent: Long?, depth: Int) {
            for (r in children(parent)) {
                if (r.id !in shown) continue
                val hasKids = children(r.id).isNotEmpty()
                val open = children(r.id).any { it.id in shown }
                out += Line(r, depth, hasKids, open, badge(r.id, open))
                if (open) walk(r.id, depth + 1)
            }
        }
        walk(null, 0)
        return out
    }
    companion object {
        // The scroll offset that puts row `index` in the middle of a viewport
        // `viewportPx` tall, rows `rowPx` apart; never above the top, and 0
        // for a row that is not there (-1).
        fun scrollTarget(index: Int, rowPx: Int, viewportPx: Int): Int =
            if (index < 0) 0 else maxOf(0, index * rowPx - (viewportPx - rowPx) / 2)

        // Whether a change of the search box takes the list back to the open
        // note: only the change that clears it. A search shows its matches, so
        // typing more scrolls nothing; clearing shows the tree again, and the
        // tree should come back at the note (S24 run, 2026-11-22: it came back
        // at the top).
        fun returnsToCurrent(before: String, after: String): Boolean =
            before.isNotBlank() && after.isBlank()
    }
}
