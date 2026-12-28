import co.burl.droid.BurlLink
import co.burl.droid.LinkPart
import co.burl.droid.LinkSearch
import co.burl.droid.LinkWords
import co.burl.droid.SyncLink

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Which notebook a burl link opens in (plan 1507,
// LINKALL; Paul, 2026-11-26: "the open notebook should win").
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    val ids = listOf("nb1", "nb2", "nb3")

    // The open notebook wins, even when another holds the note too.
    check("the open notebook wins when it holds the note",
        LinkSearch.pick(ids, "nb2") { it == "nb2" || it == "nb1" }, "nb2")
    // Otherwise the first, in the order they were added, that does.
    check("another notebook opens it when the open one does not",
        LinkSearch.pick(ids, "nb1") { it == "nb3" }, "nb3")
    check("the first holder in the index order, when two others hold it",
        LinkSearch.pick(ids, "nb1") { it != "nb1" }, "nb2")
    check("none holds it", LinkSearch.pick(ids, "nb1") { false }, null)
    check("no notebooks", LinkSearch.pick(emptyList(), null) { true }, null)
    // The open one is asked first, and nobody is asked after a holder is found.
    val asked = mutableListOf<String>()
    LinkSearch.pick(ids, "nb2") { asked.add(it); it == "nb3" }
    check("asked the open notebook first, then the rest in order, and stopped at the holder", asked, listOf("nb2", "nb1", "nb3"))
    // An open id the index does not hold is ignored, not asked.
    val asked2 = mutableListOf<String>()
    LinkSearch.pick(ids, "nb9") { asked2.add(it); false }
    check("an open id outside the index is not asked", asked2, ids)

    // A link with no notebook open (a cold start, or a copy that has not loaded):
    // still searched, and the toast "no copy yet" is only for a phone with none.
    check("no notebooks at all", LinkSearch.find(emptyList(), null) { true }, LinkSearch.Found.NoNotebooks)
    check("none open, the second holds it", LinkSearch.find(ids, null) { it == "nb2" }, LinkSearch.Found.In("nb2"))
    check("none open, the first holder in order opens", LinkSearch.find(ids, null) { it != "nb1" }, LinkSearch.Found.In("nb2"))
    check("the open one wins when it holds the note", LinkSearch.find(ids, "nb3") { true }, LinkSearch.Found.In("nb3"))
    check("notebooks on the phone, none holds it", LinkSearch.find(ids, null) { false }, LinkSearch.Found.Nowhere(3))

    // The not-found screen claims nothing the app has not checked.
    check("the not-found title", LinkWords.MISSING_TITLE, "This note is not on this phone")
    check("one notebook", LinkWords.missingLine(1), "The notebook on this phone does not hold it. A sync may bring it, if it is newer than the last one.")
    check("several notebooks", LinkWords.missingLine(3), "None of the 3 notebooks on this phone holds it. A sync may bring it, if it is newer than the last one.")

    // After a sync that did not bring it, the screen does not offer that a sync may (REVIEW 3105).
    check("one notebook, after a sync", LinkWords.stillMissingLine(1, "studio-mac"),
        "The notebook on this phone does not hold it. The sync did not bring it. It may be in another notebook, or not on studio-mac yet.")
    check("several notebooks, after a sync", LinkWords.stillMissingLine(3, "studio-mac"),
        "None of the 3 notebooks on this phone holds it. The sync did not bring it. It may be in another notebook, or not on studio-mac yet.")

    // LINKHOME part 6 (REVIEW 3020). Which notebook a link's eight name: a
    // copy says its own id, since its folder is named "nb1".
    val idOf = mapOf("nb1" to "6a1b2c3d99", "nb2" to "77778888aa", "nb3" to "")
    // A 40 link, as a person is given it: the note, then the eight of its notebook.
    val link = BurlLink.parse("burl://note/01a2a9adbb807f6286371a0bdbf0bee277778888")!!
    check("the copy whose id begins with the link's eight", LinkSearch.named(ids, link.notebook) { idOf.getValue(it) }, "nb2")
    check("no copy does", LinkSearch.named(ids, "01234567") { idOf.getValue(it) }, null)
    check("a link that names no notebook asks no copy", LinkSearch.named(ids, null) { error("asked") }, null)

    // The part chosen for the person: the note just above the linked one, or
    // the linked note itself when that is a top-level note.
    val parents = mapOf("work" to null, "plans" to "work", "active" to "plans", "note" to "active", "other" to null)
    check("the note just above", LinkPart.chosen(parents, "note"), "active")
    check("itself under a top-level note", LinkPart.chosen(parents, "plans"), "plans")
    check("itself when it is top-level", LinkPart.chosen(parents, "work"), "work")
    check("nothing for a note home does not list", LinkPart.chosen(parents, "gone"), null)
    check("a part holds what is under it", LinkPart.holds(parents, "plans", "note"), true)
    check("and itself", LinkPart.holds(parents, "note", "note"), true)
    check("and no more", LinkPart.holds(parents, "other", "note"), false)

    check("one computer", LinkWords.found(1), "A computer on this network says it serves its notebook:")
    check("two", LinkWords.found(2), "Two computers on this network say they serve its notebook:")
    check("more", LinkWords.found(5), "5 computers on this network say they serve its notebook:")
    // The name is whatever an answer stated, so it is set apart from burl's words.
    check("a computer not met", LinkWords.notMet("studio-mac"), "\"studio-mac\": not met before")
    check("and whose code to type", LinkWords.onlyItsCode("studio-mac"), "Type only the code \"studio-mac\" itself is showing.")
    check("the part taken lacks the note", LinkWords.tookElsewhere("Product", "studio-mac", "Plans › Active"),
        "It is not in Product, the part you took from studio-mac. It is in Plans › Active.")

    // The link a person asked to sync for is kept for that notebook's sync.
    val asked4 = SyncLink()
    asked4.keep(link, "nb1", 1_000)
    check("another notebook's sync leaves it", asked4.take("nb2", 2_000), null)
    check("its own notebook's sync takes it", asked4.take("nb1", 2_000), link)
    check("once", asked4.take("nb1", 2_000), null)
    asked4.keep(link, "nb1", 1_000)
    asked4.drop()
    check("not after it was dropped", asked4.take("nb1", 2_000), null)
    asked4.keep(link, "nb1", 1_000)
    check("not after ten minutes, when nobody is waiting for it", asked4.take("nb1", 1_000 + 600_001), null)

    // A Sync button calls startSync, which signs when the phone is paired and
    // asks for a code only when it is not. The code screen is reached from a
    // Sync only by these three: startSync's own answer for a phone that can
    // make no key, Back from that notice, and asking again after home did not
    // take a typed code. Read off the source, since nothing here runs the screens.
    var within = ""
    val asking = mutableListOf<String>()
    for (line in java.io.File("app/src/co/burl/droid/MainActivity.kt").readLines()) {
        Regex("^    (?:private |internal |override )*fun (\\w+)").find(line)?.let { within = it.groupValues[1] }
        if ("connect(Purpose.Sync" in line && !line.trimStart().startsWith("//")) asking += within
    }
    check("who opens the code screen for a Sync", asking.sorted(), listOf("noKey", "onSyncOutcome", "startSync"))

    if (failures > 0) { println("$failures failed"); System.exit(1) }
    println("all passed")
}
