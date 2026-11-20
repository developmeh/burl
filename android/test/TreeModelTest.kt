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

    if (failures > 0) { println("$failures failure(s)"); kotlin.system.exitProcess(1) }
}
