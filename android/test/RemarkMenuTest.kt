import co.burl.droid.RemarkMenu

// REVIEW 1908 item 6, after run (d) on the S24 showed no Remark in the page's
// text menu. The WebView's callback is played here by a fake that rebuilds
// its menu from scratch on every prepare, the way the toolbar can when the
// selection moves. Remark must be in the menu after every create and every
// prepare, once, and only on a page that takes remarks.
fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    val remark = "Remark"
    // The WebView's own items, rebuilt on prepare.
    fun webviewCreate(menu: MutableList<String>): Boolean { menu.clear(); menu += listOf("Copy", "Select all", "Translate"); return true }
    fun webviewPrepare(menu: MutableList<String>, rebuild: Boolean): Boolean {
        if (!rebuild) return false
        menu.clear(); menu += listOf("Copy", "Select all", "Translate"); return true
    }

    fun menuFor(wanted: Boolean) = RemarkMenu<MutableList<String>>(
        has = { remark in it }, add = { it += remark }, wanted = { wanted })

    run {
        val m = mutableListOf<String>()
        val rm = menuFor(true)
        check("create: the WebView's answer is passed back", rm.created(m, webviewCreate(m)))
        check("create: Remark is added", m.count { it == remark } == 1)
        check("prepare with a rebuild: Remark is back", rm.prepared(m, webviewPrepare(m, rebuild = true)) && m.count { it == remark } == 1)
        check("prepare with no rebuild: Remark once, and nothing changed", !rm.prepared(m, webviewPrepare(m, rebuild = false)) && m.count { it == remark } == 1)
        // Twenty selection moves, each a rebuild.
        repeat(20) { rm.prepared(m, webviewPrepare(m, rebuild = true)) }
        check("after 20 rebuilds: Remark once, beside the WebView's own items",
            m.count { it == remark } == 1 && m.containsAll(listOf("Copy", "Select all", "Translate")))
    }

    run {
        // A prepare that rebuilds without the item, then answers false: the
        // menu changed (Remark re-added), so the answer must be true or the
        // toolbar is not redrawn.
        val m = mutableListOf("Copy")
        val rm = menuFor(true)
        check("a re-add reports the menu changed though the WebView said it did not", rm.prepared(m, false))
    }

    run {
        val m = mutableListOf<String>()
        val rm = menuFor(false)
        rm.created(m, webviewCreate(m)); rm.prepared(m, webviewPrepare(m, rebuild = true))
        check("a page that takes no remarks: no Remark", remark !in m)
    }

    run {
        val m = mutableListOf<String>()
        val rm = menuFor(true)
        check("a mode the WebView declines: declined", !rm.created(m, false))
        check("a mode the WebView declines: nothing added", remark !in m)
    }

    // Control: the build run (d) tested. Remark was added once after the
    // WebView's create, from outside its callback, and a rebuilding prepare
    // dropped it. This is the defect, shown on the same fake.
    run {
        val m = mutableListOf<String>()
        webviewCreate(m); m += remark
        webviewPrepare(m, rebuild = true)
        check("control: an item added once, outside the callback, is lost at a rebuild", remark !in m)
    }

    if (failures > 0) {
        println("$failures failure(s)")
        kotlin.system.exitProcess(1)
    }
}
