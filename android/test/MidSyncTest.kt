import co.burl.droid.MidSync
import co.burl.droid.MidSync.Switch

// Plan 1507 M7 (REVIEW 1908 items 4 and 4b): a switch while a sync holds
// the engine shows the notebook's own pages at once; with none on the
// phone it waits; with no sync, or to the notebook syncing, it opens as
// always. The reader file round-trips what a publish left.
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    check("no sync: open as always", MidSync.switch(null, "nb1", hasPages = false), Switch.OPEN)
    check("no sync, pages or not: open as always", MidSync.switch(null, "nb1", hasPages = true), Switch.OPEN)
    check("to the notebook syncing: open as always", MidSync.switch("nb3", "nb3", hasPages = true), Switch.OPEN)
    check("another syncs, pages kept: show them now", MidSync.switch("nb3", "nb1", hasPages = true), Switch.FROM_PAGES)
    check("another syncs, no pages here: wait for the sync", MidSync.switch("nb3", "nb2", hasPages = false), Switch.WAIT)

    val tree = """[{"id":1,"title":"Garden","page":"index.html"}]"""
    val r = MidSync.Reader("/data/cache/books/nb1/pages/index.html", "2026-11-27T19:36:00Z", tree)
    MidSync.read(MidSync.write(r)).let {
        check("the reader file keeps the page", it?.page, r.page)
        check("the reader file keeps the age", it?.held, r.held)
        check("the reader file keeps the tree whole", it?.tree, tree)
    }
    check("a tree holding a newline is kept whole", MidSync.read(MidSync.write(MidSync.Reader("p", "h", "a\nb")))?.tree, "a\nb")
    check("an empty age reads back empty", MidSync.read(MidSync.write(MidSync.Reader("p", "", "t")))?.held, "")
    check("no file is no reader", MidSync.read(null), null)
    check("a file with no page is no reader", MidSync.read("\nheld\ntree"), null)
    check("a cut-off file is no reader", MidSync.read("page\nheld"), null)

    check("p9's strip names the notebook", MidSync.stripName("Trips", "syncing 31.1 of 252 MB"), "Trips · syncing 31.1 of 252 MB")
    check("p9b's words", MidSync.answerAfter("Trips"), "answer after the Trips sync")
    check("a write waits, said", MidSync.writesWait("Trips"), "Answers and remarks wait for the Trips sync.")
    check("a notebook with no pages waits, said", MidSync.opensAfter("Recipes", "Trips"), "Recipes opens when the Trips sync ends.")
    // Phone outcomes review item 2 (plan 1507): Stop from Notebooks, as drawn.
    check("item 2: a stopped sync, said", MidSync.canceledSync("Trips"), "Trips sync canceled")

    // A notebook is drawn from its pages only when the publish that wrote
    // them finished: the engine saves this list last.
    check("a notebook is drawn from pages a publish finished",
        java.io.File("app/src/co/burl/droid/MainActivity.kt").readLines().any { "File(pagesFor(id).path + \".kept\").exists()" in it }, true)

    if (failures > 0) { println("$failures failures"); kotlin.system.exitProcess(1) }
    println("all ok")
}
