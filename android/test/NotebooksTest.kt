import co.burl.droid.Found
import co.burl.droid.Notebooks
import co.burl.droid.Notebooks.Notebook
import co.burl.droid.Notebooks.Pairing

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. The notebook index and the words of m1, m2, m3r,
// m5 and m6 (plan 1507, SLICE DROID-MULTI; REVIEW 1628).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    val plans = Notebook("nb1", "Plans › Active", "Nixos Dev Box", "http://192.168.1.42:7373", "01a1note")
    val recipes = Notebook("nb2", "Recipes", "Desk", "http://192.168.1.44:7374/n/recipes/", "01a1rec")

    // The index.
    var index = Notebooks.add(Notebooks.add(Notebooks.EMPTY, "nb1"), "nb2")
    check("adding opens the new notebook", index.current, "nb2")
    check("the index survives its file", Notebooks.parse(Notebooks.format(index)), index)
    check("a current id the file does not hold reads as none, and the first is open",
        Notebooks.parse("current\tnb9\nnb1\nnb2\n").let { it.current to it.open }, null to "nb1")
    check("a line that is not an id is not read back as a directory",
        Notebooks.parse("current\tnb1\nnb1\n../x\nnb1\n").ids, listOf("nb1"))
    check("a new id is the lowest free", Notebooks.nextId(Notebooks.Index(listOf("nb1", "nb3"), "nb1")), "nb2")
    check("a switch opens that notebook", Notebooks.switch(index, "nb1").open, "nb1")
    check("a switch to an id not held changes nothing", Notebooks.switch(index, "nb7"), index)

    // m6: what removing opens next.
    index = Notebooks.switch(Notebooks.add(index, "nb3"), "nb2")
    check("removing the open one opens the next", Notebooks.remove(index, "nb2").current, "nb3")
    check("removing the open last one opens the one before",
        Notebooks.remove(Notebooks.switch(index, "nb3"), "nb3").current, "nb2")
    check("removing another keeps the open one", Notebooks.remove(index, "nb1").current, "nb2")
    check("removing it takes only that one", Notebooks.remove(index, "nb1").ids, listOf("nb2", "nb3"))
    val none = Notebooks.remove(Notebooks.remove(Notebooks.remove(index, "nb1"), "nb2"), "nb3")
    check("removing the last returns to first run", none.ids.isEmpty() && none.current == null && none.open == null, true)

    // Today's single copy (m2's note) moves once, before any index exists.
    check("today's copy moves when there is no index", Notebooks.migrate(held = true, indexed = false), true)
    check("never twice", Notebooks.migrate(held = true, indexed = true), false)
    check("no copy, nothing to move", Notebooks.migrate(held = false, indexed = false), false)
    check("what moves with it", Notebooks.PER_NOTEBOOK, listOf("address", "home", "label", "note", "stopped"))

    // M2: a home already paired is skipped.
    check("a new notebook from an address already paired takes that pairing",
        Notebooks.pairedAt("192.168.1.42:7373", listOf(recipes, plans)) { it == "nb1" }, plans)
    check("not when that notebook never paired",
        Notebooks.pairedAt("http://192.168.1.42:7373/", listOf(recipes, plans)) { false }, null)
    check("a router's other notebook is another address",
        Notebooks.pairedAt("http://192.168.1.44:7374/n/garden/", listOf(recipes)) { true }, null)

    // m1, m2, m5, m6's words.
    check("m1's count", Notebooks.headCount(index), "3 ▾")
    check("m1's line", Notebooks.headLine("Nixos Dev Box", "14:22"), "from Nixos Dev Box · synced 14:22")
    check("m1's foot counts homes", Notebooks.phoneState(setOf("Desk", "Nixos Dev Box")), "● paired with 2 homes")
    check("one home is KeyWords' to say", Notebooks.phoneState(setOf("Desk")), null)
    check("m2's where, without the scheme", Notebooks.cardWhere(plans), "Nixos Dev Box · 192.168.1.42:7373")
    check("m2's where keeps a router's path", Notebooks.cardWhere(recipes), "Desk · 192.168.1.44:7374/n/recipes")
    check("m2: paired", Notebooks.cardState("Desk", Pairing.PAIRED), "paired")
    check("m2: not paired", Notebooks.cardState("Desk", Pairing.NOT_PAIRED), "not paired")
    check("m2: stopped names its home", Notebooks.cardState("Desk", Pairing.STOPPED), "stopped by Desk")
    check("m2: synced", Notebooks.cardNote(Pairing.PAIRED, "14:22", 0), "synced 14:22")
    check("m2: never paired syncs with a code", Notebooks.cardNote(Pairing.NOT_PAIRED, "14:22", 0), "code each sync")
    check("m2: what waits", Notebooks.cardNote(Pairing.STOPPED, "14:22", 2), "2 answers wait")
    check("m5's title", Notebooks.openedTitle(recipes), "Opened Recipes")
    check("m5's line", Notebooks.openedLine("Desk", "yesterday 18:05"), "from Desk · synced yesterday 18:05")
    val reading = Notebook("nb4", "Reading list", "Desk", "http://192.168.1.44:7373", null)
    check("m6's title", Notebooks.removeTitle(reading), "Remove Reading list from this phone?")
    check("m6's line", Notebooks.removeLine(reading), "Its copy is deleted from this phone. Desk keeps its own notebook, untouched.")
    check("m6 counts what is lost", Notebooks.removeLoss(reading, 2),
        "2 answers here never reached Desk." to "Removing loses them.")
    check("m6 draws no box when nothing waits", Notebooks.removeLoss(reading, 0), null)
    check("m6: what removing does not do", Notebooks.removeKey(reading, "Galaxy S24"),
        "Desk still knows this phone’s key. To end that, press Stop beside Galaxy S24 on Desk.")

    // m3r: adverts to rows.
    val routed = Found.row("recipes on desk", "192.168.1.44", 7374, mapOf("v" to "1", "name" to "recipes on desk", "path" to "/n/recipes/"))
    check("a router's advert: its notebook and machine, and the path in the address", routed,
        Found.Row("recipes", "desk", "192.168.1.44:7374/n/recipes/", "http://192.168.1.44:7374/n/recipes/"))
    check("the main app's advert has no path",
        Found.row("burl on nixos", "192.168.1.42", 7373, mapOf("v" to "1"))?.baseUrl, "http://192.168.1.42:7373")
    check("a path that is not /n/<name>/ is not listed",
        Found.row("x on y", "10.0.0.1", 7374, mapOf("path" to "/../etc/")), null)
    check("another version is not listed", Found.row("x on y", "10.0.0.1", 7374, mapOf("v" to "2")), null)
    check("an IPv6 address is bracketed",
        Found.row("x on y", "fe80::1", 7373, emptyMap())?.baseUrl, "http://[fe80::1]:7373")
    check("a link-local scope is escaped in the URL",
        Found.row("x on y", "fe80::1%wlan0", 7373, emptyMap())?.baseUrl, "http://[fe80::1%25wlan0]:7373")
    check("a row not on the phone says so", Found.line(routed!!, null), "on desk · not on this phone yet")
    check("a row on the phone names it", Found.line(routed, Found.onPhone(routed, listOf(plans, recipes))?.label),
        "on desk · Recipes is on this phone · tap to add another part")
    check("a row matches its notebook by address, a trailing slash aside",
        Found.onPhone(Found.row("burl on nixos", "192.168.1.42", 7373, emptyMap())!!, listOf(recipes, plans)), plans)

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all notebooks checks passed")
}
