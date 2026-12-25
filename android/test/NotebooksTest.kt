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
    // Phone outcomes review item 2 (plan 1507): after Stop, the card says so.
    check("item 2: a canceled sync", Notebooks.cardNote(Pairing.PAIRED, "10:27", 0, canceled = true), "canceled · synced 10:27")
    check("item 2: not canceled reads as before", Notebooks.cardNote(Pairing.PAIRED, "10:27", 0, canceled = false), "synced 10:27")
    // Item 7: after a failed sync, the card says so (Paul, 2026-11-28).
    check("item 7: a failed sync", Notebooks.cardNote(Pairing.PAIRED, "14:10", 0, failed = true), "did not sync · synced 14:10")
    check("item 7: what waits still comes first", Notebooks.cardNote(Pairing.PAIRED, "14:10", 1, failed = true), "1 answer waits")
    check("item 7: a sync that finished clears it", Notebooks.mark(true, false, false), Notebooks.Mark.NONE)
    check("item 7: one you stopped is canceled", Notebooks.mark(false, true, false), Notebooks.Mark.CANCELED)
    check("item 7: a stop by Android did not sync", Notebooks.mark(false, true, true), Notebooks.Mark.FAILED)
    check("item 7: a cut-off did not sync", Notebooks.mark(false, false, false), Notebooks.Mark.FAILED)
    check("item 7: finished wins over a stale cancel flag", Notebooks.mark(true, true, false), Notebooks.Mark.NONE)
    check("m5's title", Notebooks.openedTitle(recipes), "Opened Recipes")
    check("m5's line", Notebooks.openedLine("Desk", "yesterday 18:05"), "from Desk · synced yesterday 18:05")
    val reading = Notebook("nb4", "Reading list", "Desk", "http://192.168.1.44:7373", null)
    check("m6's title", Notebooks.removeTitle(reading), "Remove Reading list from this phone?")
    check("m6's line", Notebooks.removeLine(reading), "Its copy is deleted from this phone. Desk keeps its own notebook, untouched.")
    check("m6 counts what is lost", Notebooks.removeLoss(reading, 2),
        "2 answers here never reached Desk." to "Removing loses them.")
    check("m6 draws no box when nothing waits", Notebooks.removeLoss(reading, 0), null)
    check("m6 kept: none", Notebooks.removeKeptLoss(0), null)
    check("m6 kept: one", Notebooks.removeKeptLoss(1), "1 answer kept in this copy was never taken." to "Removing the notebook loses it.")
    check("m6 kept: two", Notebooks.removeKeptLoss(2), "2 answers kept in this copy were never taken." to "Removing the notebook loses them.")
    check("m6 kept: not read", Notebooks.removeKeptLoss(-1), "burl could not read whether answers are kept in this copy." to "Removing the notebook would lose them.")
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
    check("the eight of a link are the subtype asked for", Found.subtype("6a1b2c3d"), "_6a1b2c3d")
    for (bad in listOf(null, "", "6a1b2c3", "6A1B2C3D", "6a1b2c3d4", "6a1b2c3g", "6a1b._su"))
        check("nothing is asked for <$bad>", Found.subtype(bad), null)
    val tapped = 1_000_000L
    check("a pending link is kept for fifteen minutes", Found.pendingLives(tapped, tapped + 15 * 60_000L), true)
    check("and is dropped after them", Found.pendingLives(tapped, tapped + 15 * 60_000L + 1), false)
    check("and when the clock has gone back past the tap", Found.pendingLives(tapped, tapped - 1), false)
    // LINKHOME part 6: what a link's look lists.
    val stated = "v2:" + "ab".repeat(16)
    fun advert(host: String, key: String?) = Found.row("notes on desk", host, 7373,
        if (key == null) mapOf("v" to "1") else mapOf("v" to "1", "fp2" to key))!!
    check("a row keeps the key its answer states", advert("192.168.1.5", stated).key, stated)
    check("an old key is not one to dial by", advert("192.168.1.5", "ab:cd").key, null)
    check("a key with a space is not one", advert("192.168.1.5", "$stated x").key, null)

    fun at(text: String) = java.net.InetAddress.getByName(text).address
    val subnets = listOf(at("192.168.1.20") to 24, at("fe80::1") to 64, at("203.0.113.9") to 24)
    for (near in listOf("192.168.1.5", "fe80::2%wlan0"))
        check("$near is on the phone's network", Found.near(near, subnets), true)
    for (far in listOf("192.168.2.5", "10.0.0.1", "127.0.0.1", "203.0.113.5", "8.8.8.8", "::1", "desk.local", ""))
        check("<$far> is not dialed", Found.near(far, subnets), false)

    fun numbered(n: Int) = advert("192.168.1.$n", stated)
    check("a link's look lists no answer that states no key",
        Found.linkRows(listOf(advert("192.168.1.5", null))) { false }, emptyList<Found.Row>())
    check("one row for an address and key",
        Found.linkRows(listOf(numbered(5), numbered(5).copy(title = "other"))) { false }.size, 1)
    check("eight rows at most, those met before first",
        Found.linkRows((1..12).map(::numbered)) { it.address.startsWith("192.168.1.11:") }.map { it.address }.let { it.size to it.first() },
        8 to "192.168.1.11:7373")
    // The name a row shows. The same cases are in
    // backend/spec/discovery_shown_name_spec.cr: the phone lists what the desk lists.
    val flag = "\uD83C\uDFF4"
    fun tags(word: String) = word.map { "\uDB40" + (0xDC00 + it.code).toChar() }.joinToString("") + "\uDB40\uDC7F"
    val scotland = flag + tags("gbsct")
    val family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67 on mac"
    val persian = "\u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645 on mac"
    for ((stated, want) in listOf(
        family to family,
        persian to persian,
        "$scotland on mac" to "$scotland on mac",
        "$flag${tags("hi")} on mac" to "$flag on mac",
        "a${tags("hi")}b on mac" to "ab on mac",
        "no\u202Etes on mac" to "notes on mac",
        "\u2067notes\u2069 on mac" to "notes on mac",
        "notes\u200F on mac" to "notes on mac",
        "no\u200Btes on mac" to "notes on mac",
        "field\u2028notes on mac" to "field notes on mac",
        "\u200B notes on mac " to "notes on mac",
        "\uF8FF notes on mac" to "\uF8FF notes on mac",
        "" to "notes on mac (ab12)",
        "\u200B\u2029 " to "notes on mac (ab12)",
    )) check("<$stated> is shown as <$want>", Found.shownName(stated, "notes on mac (ab12)"), want)
    check("neither name with anything to show", Found.shownName("\u200B", "\u200E"), "(no name)")
    check("a row's name is the shown one",
        Found.row("x on y", "10.0.0.1", 7374, mapOf("name" to "no\u202Etes on ma\u200Bc"))?.let { it.title to it.machine },
        "notes" to "mac")
    check("a name with a line break is not listed",
        Found.row("x on y", "10.0.0.1", 7374, mapOf("name" to "notes\non nixos")), null)
    check("a name with a byte that was not text is not listed",
        Found.row("x on y", "10.0.0.1", 7374, mapOf("name" to "notes\uFFFD on nixos")), null)
    check("a name past 63 bytes is not listed",
        Found.row("x on y", "10.0.0.1", 7374, mapOf("name" to "\u00E9".repeat(32))), null)
    check("a service name with a control character is not listed", Found.row("x\u0007 on y", "10.0.0.1", 7374, emptyMap()), null)
    check("a 63-byte name with an apostrophe is listed",
        Found.row("x on y", "10.0.0.1", 7374, mapOf("name" to "Dana's " + "n".repeat(51) + " on y"))?.machine, "y")
    check("an IPv6 address is bracketed",
        Found.row("x on y", "fe80::1", 7373, emptyMap())?.baseUrl, "http://[fe80::1]:7373")
    check("a link-local scope is escaped in the URL",
        Found.row("x on y", "fe80::1%wlan0", 7373, emptyMap())?.baseUrl, "http://[fe80::1%25wlan0]:7373")
    check("a row not on the phone says so", Found.line(routed!!, null), "on desk · not on this phone yet")
    check("a row on the phone names it", Found.line(routed, Found.onPhone(routed, listOf(plans, recipes))?.label),
        "on desk · Recipes is on this phone · tap to add another part")
    // o4 (REVIEW 1672): a notebook this phone keeps a pairing for is added
    // with no code, and its row says so before the tap.
    check("a row the phone keeps a pairing for needs no code", Found.line(routed, null, paired = true),
        "on desk · paired · no code needed")
    check("a paired row on the phone still says paired", Found.line(routed, "Recipes", paired = true),
        "on desk · paired · no code needed")
    check("a row matches its notebook by address, a trailing slash aside",
        Found.onPhone(Found.row("burl on nixos", "192.168.1.42", 7373, emptyMap())!!, listOf(recipes, plans)), plans)

    // REVIEW 1744 (Paul, 2026-11-24, every question: the recommended
    // option): the phone changes a notebook's home address, from a row
    // above Remove in the card's menu (c1), one signed request deciding it.
    val moving = Notebook("nb3", "Recipes", "Desk", "http://192.168.1.44:7373", "01a1rec")
    val newer = "192.168.1.50:7373"
    check("an address is shown without its scheme or a trailing slash", Notebooks.shown("http://192.168.1.50:7373/"), newer)
    check("a typed address with no scheme is shown as typed", Notebooks.shown(newer), newer)
    check("c1: the row's words", Notebooks.CHANGE_ROW, "Change home's address")
    check("c2: the sheet says what Save does before it does it", Notebooks.addressChecks(moving),
        "Checked with one signed request to the new address before it is saved. Until then the address stays 192.168.1.44:7373.")
    check("c3: the line says who is asked", Notebooks.addressAsking(moving, newer), "Asking 192.168.1.50:7373 for Recipes…")
    check("c3: the address stays until it answers", Notebooks.addressWaits(moving), "The address stays 192.168.1.44:7373 until it answers.")
    check("c3: Save reads Checking…", Notebooks.CHECKING, "Checking…")
    check("c4: the snackbar's title", Notebooks.CHANGED, "Home's address changed")
    check("c4: the snackbar's line says the pairing is kept", Notebooks.addressChangedLine(moving, newer),
        "Recipes syncs with Desk at 192.168.1.50:7373. Still paired.")
    check("c5: a different home does not know this phone", Notebooks.addressOtherTitle(newer), "192.168.1.50:7373 does not know this phone")
    check("c5: both possible reasons, as banner c7 says them", Notebooks.ADDRESS_OTHER_WHY,
        "It serves another notebook there now, or this pairing was removed there.")
    check("c5: nothing was saved", Notebooks.addressStays(moving), "The address stays 192.168.1.44:7373.")
    check("REVIEW 2567: the new address says this phone is stopped", Notebooks.addressStoppedTitle(newer),
        "192.168.1.50:7373 says this phone is stopped")
    check("REVIEW 2567: the next step names home", Notebooks.addressStoppedNext(moving),
        "Start this phone on Desk, then change the address again.")
    check("the engine's stopped answer is its own state", Notebooks.moveOutcome("ok:stopped"), Notebooks.Move.STOPPED)
    check("c6: no answer", Notebooks.addressNoAnswerTitle(newer), "No answer from 192.168.1.50:7373")
    check("c6: nothing changed", Notebooks.addressNoAnswerLine(moving), "Nothing changed. The address stays 192.168.1.44:7373.")
    check("c8: a notebook that is not paired saves without a check", Notebooks.addressUnpaired(moving),
        "Recipes asks for a code each sync, so there is nothing to sign with. The new address is saved without a check; the next sync tells you if it answers.")
    check("c8: its snackbar does not claim a pairing", Notebooks.addressSavedLine(moving, newer), "Recipes syncs with Desk at 192.168.1.50:7373.")
    check("none of the words says refused", listOf(Notebooks.addressChecks(moving), Notebooks.ADDRESS_OTHER_WHY,
        Notebooks.addressOtherTitle(newer), Notebooks.addressNoAnswerLine(moving), Notebooks.addressUnpaired(moving))
        .none { it.contains("refus", ignoreCase = true) }, true)
    check("the engine's same answer is the pairing kept", Notebooks.moveOutcome("ok:same"), Notebooks.Move.SAME)
    check("the engine's other answer is a different home", Notebooks.moveOutcome("ok:other"), Notebooks.Move.OTHER)
    check("nobody answering is told apart from a failure",
        Notebooks.moveOutcome("error:No answer from http://192.168.1.50:7373: nothing was sent. The host may not be serving."), Notebooks.Move.NO_ANSWER)
    check("any other error is a failure", Notebooks.moveOutcome("error:http://x answered /host with no key"), Notebooks.Move.FAILED)
    check("a failure keeps its words", Notebooks.moveProblem("error:http://x answered /host with no key"), "http://x answered /host with no key")
    check("Save needs an address", Notebooks.canChange("  ", moving), false)
    check("Save needs another address than the one it has", Notebooks.canChange("192.168.1.44:7373/", moving), false)
    check("Save is on for a new address", Notebooks.canChange(newer, moving), true)

    // REVIEW 1908 item 8: a card counts remarks waiting beside answers.
    check("a card: one remark waits", Notebooks.cardNote(Notebooks.Pairing.PAIRED, "15:51", 0, 1), "1 remark waits")
    check("a card: remarks wait", Notebooks.cardNote(Notebooks.Pairing.PAIRED, "15:51", 0, 2), "2 remarks wait")
    check("a card: both", Notebooks.cardNote(Notebooks.Pairing.PAIRED, "15:51", 1, 2), "1 answer and 2 remarks wait")
    check("a card with none waiting is unchanged", Notebooks.cardNote(Notebooks.Pairing.PAIRED, "15:51", 0), "synced 15:51")

    // Plan 2622, CH8 (REVIEW 2916): an https:// address, in the desk's words.
    val withCode = "The web server at burl.example.com can read and change what passes, the code included. " +
        "burl cannot check the computer behind it."
    for (typed in listOf("https://burl.example.com", "HTTPS://burl.example.com:8443/n/burl/", " https://burl.example.com/ "))
        check("a code to <$typed> is warned of", Notebooks.webServerWarning(typed, true), withCode)
    check("a signature leaves out the code", Notebooks.webServerWarning("https://burl.example.com", false),
        "The web server at burl.example.com can read and change what passes.")
    check("an IPv6 host keeps its brackets", Notebooks.webServerWarning("https://[fd00::1]:8443", false),
        "The web server at [fd00::1] can read and change what passes.")
    for (typed in listOf("", "https:/", "https://", "http://burl.example.com", "burl.example.com", "192.168.1.44:7373"))
        check("no warning at <$typed>", Notebooks.webServerWarning(typed, true), null)
    check("an https address keeps its scheme in the field", Notebooks.inField("https://burl.example.com/"), "https://burl.example.com")
    check("any other is shown as on its card", Notebooks.inField("http://192.168.1.44:7373/"), "192.168.1.44:7373")

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all notebooks checks passed")
}
