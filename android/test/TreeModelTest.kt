import co.burl.droid.TreeModel
import co.burl.droid.TreeModel.Row

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. The tree drawer's rows and badges, as
// android-tree.svg draws them and Paul ruled them (note 1564).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    // The frame's shape: Work > Plans > Active > a plan with 2 open, and
    // Backlog > a plan with 6 open spread over it and its REVIEW child.
    val m = TreeModel(listOf(
        Row(1, "s1", null, "Product", 0),
        Row(2, "s2", null, "Work", 0),
        Row(3, "s3", 2, "Plans", 0),
        Row(4, "s4", 3, "Active", 0),
        Row(5, "s5", 4, "PLAN -- push a fork", 2),
        Row(6, "s6", 3, "Backlog", 0),
        Row(7, "s7", 6, "PLAN -- burl on Android", 1),
        Row(8, "s8", 7, "REVIEW -- the phone frames", 5),
    ))
    fun shown(lines: List<TreeModel.Line>) = lines.map { "${"  ".repeat(it.depth)}${it.row.title}${if (it.badge > 0) " ${it.badge}?" else ""}" }

    check("all collapsed: only roots, Work carrying every question under it",
        shown(m.lines(emptySet())), listOf("Product", "Work 8?"))
    check("the frame: expanded to Active and Backlog, the collapsed plan totals its review, expanded rows show none",
        shown(m.lines(setOf(2, 3, 4, 6))),
        listOf("Product", "Work", "  Plans", "    Active", "      PLAN -- push a fork 2?", "    Backlog",
               "      PLAN -- burl on Android 6?"))
    check("expanding the plan: its own 1, and its review's 5 move onto the review",
        shown(m.lines(setOf(2, 3, 4, 6, 7))).takeLast(2),
        listOf("      PLAN -- burl on Android 1?", "        REVIEW -- the phone frames 5?"))
    check("a leaf shows its own count whatever is expanded", m.badge(5, false), 2)
    check("a collapsed parent with nothing open shows no badge", m.badge(1, false), 0)
    check("lines say which rows have children", m.lines(setOf(2)).map { it.hasKids }, listOf(false, true, true))
    check("ancestors, nearest first", m.ancestors(8), listOf(7L, 6L, 3L, 2L))
    check("by stable id", m.bySid["s5"]?.title, "PLAN -- push a fork")

    check("search: each match with the notes above it, expanded, any case",
        shown(m.matching("plan --")),
        listOf("Work", "  Plans", "    Active", "      PLAN -- push a fork 2?", "    Backlog",
               "      PLAN -- burl on Android 6?"))
    check("search: a match below a match keeps its parent open",
        shown(m.matching("android")) + shown(m.matching("frames")).takeLast(1),
        listOf("Work", "  Plans", "    Backlog", "      PLAN -- burl on Android 6?", "        REVIEW -- the phone frames 5?"))
    check("search: nothing typed, nothing listed", m.matching("  "), emptyList<TreeModel.Line>())
    check("search: no match, nothing listed", m.matching("zzz"), emptyList<TreeModel.Line>())

    val paged = TreeModel(listOf(Row(1, "a", null, "A plan", 0, "notes/A plan.html"),
                                 Row(2, "b", null, "B+C", 0, "notes/B+C.html")))
    check("the page showing, from a file URL with an escaped space and an anchor",
        paged.byPage("file:///data/user/0/co.burl.droid/cache/pages/notes/A%20plan.html#x")?.id, 1L)
    check("a plus in a file name stays a plus", paged.byPage("file:///p/notes/B+C.html")?.id, 2L)
    check("a page that is no note's", paged.byPage("file:///p/index.html"), null)
    check("no page", paged.byPage(null), null)

    // A cycle in parent ids cannot hang ancestors (a damaged copy).
    val loop = TreeModel(listOf(Row(1, "a", 2, "A", 0), Row(2, "b", 1, "B", 0)))
    check("a parent cycle ends", loop.ancestors(1), listOf(2L, 1L))

    // Search by id (Paul, 2026-11-19: "a way to search for a note by id").
    val sid5 = "01a1f1b569d27f018cc196f20de1cb66"
    val idm = TreeModel(listOf(
        Row(1, "01a1000000000000000000000000aaaa", null, "Work", 0, home = 1003),
        Row(2, "01a1000000000000000000000000bbbb", 1, "Plans", 0, home = 1010),
        Row(3, sid5, 2, "SLICE DROID-SCREENS", 2, home = 1564),
        Row(4, "01a1000000000000000000000000cccc", null, "Linked from home", 0, home = null),
    ))
    check("a number is home's id, not the copy's", idm.idHit("1564")?.row?.id, 3L)
    check("its label names it", idm.idHit(" 1564 ")?.label, "NOTE 1564")
    check("and it opens as a link to the note", idm.idHit("1564")?.link, co.burl.droid.BurlLink(sid5, null))
    check("the copy's own id does not answer", idm.idHit("3")?.row, null)
    check("a number the copy lacks: named, not openable", idm.idHit("999")?.let { it.row to it.link }, null to null)
    check("a stable id", idm.idHit(sid5)?.row?.id, 3L)
    check("a burl link with a line keeps the line",
        idm.idHit("burl://note/$sid5#01a1f6626d66714a83f991b92dc289e4")?.link?.line, "01a1f6626d66714a83f991b92dc289e4")
    check("a link's label", idm.idHit("burl://note/$sid5")?.label, "LINK")
    check("a stable id the copy lacks: still openable, to the missing state",
        idm.idHit("01a1ffffffffffffffffffffffffffff")?.let { it.row == null && it.link != null }, true)
    check("words are not an id", idm.idHit("droid"), null)
    check("zero is not an id", idm.idHit("0"), null)
    check("a path, outermost first", idm.path(3), "Work › Plans")

    // DROID-TREENAV (note 1674): where am I, show current, scroll to it.
    check("here: the whole path, the note itself last", m.here(8),
        "Work › Plans › Backlog › PLAN -- burl on Android › REVIEW -- the phone frames")
    check("here: a root is its own title", m.here(2), "Work")
    check("here: a note the copy lacks names nothing", m.here(99), "")
    check("show current opens the ancestors and nothing else",
        shown(m.lines(m.ancestorSet(8))),
        listOf("Product", "Work", "  Plans", "    Active 2?", "    Backlog", "      PLAN -- burl on Android 1?", "        REVIEW -- the phone frames 5?"))
    check("show current does not open the note itself", m.ancestorSet(7).contains(7L), false)
    check("the open note's place in the lines", m.indexOf(m.lines(m.ancestorSet(8)), 8), 6)
    check("a note that is not shown has no place", m.indexOf(m.lines(emptySet()), 8), -1)
    check("no note showing has no place", m.indexOf(m.lines(emptySet()), null), -1)
    check("scroll centers the row", TreeModel.scrollTarget(10, 144, 1200), 912)
    check("scroll never goes above the top", TreeModel.scrollTarget(2, 144, 1200), 0)
    check("an empty list scrolls nowhere", TreeModel.scrollTarget(-1, 144, 1200), 0)
    // The S24 run (note 1680): clearing the search left the list at the top, not at the open note.
    check("clearing a search returns to the open note", TreeModel.returnsToCurrent("Level", ""), true)
    check("clearing a one-space search counts as cleared", TreeModel.returnsToCurrent("Level", "  "), true)
    check("typing more does not scroll", TreeModel.returnsToCurrent("Lev", "Leve"), false)
    check("typing into an empty box does not scroll", TreeModel.returnsToCurrent("", "L"), false)
    check("an empty box staying empty does not scroll", TreeModel.returnsToCurrent("", ""), false)
    // Notes with no row in the tree that owe answers (DROID-CONFLICT-BADGE).
    val owing = TreeModel(listOf(Row(1, "r", null, "Live", 0, "notes/live.html", conflicts = 2, kept = 1)),
        off = listOf(Row(2, "o", null, "Old", 0, "notes/old.html", conflicts = 3)))
    check("the bar counts conflicts, not kept answers, off the tree too", owing.conflicts, 4)
    check("an archived note's page has its row", owing.byPage("file:///p/notes/old.html")?.id, 2L)
    check("a row by id, in the tree or off it", listOf(owing.row(1)?.title, owing.row(2)?.title, owing.row(3)?.title), listOf("Live", "Old", null))


    if (failures > 0) { println("$failures failure(s)"); kotlin.system.exitProcess(1) }
}
