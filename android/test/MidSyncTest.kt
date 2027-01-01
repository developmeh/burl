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
    check("no sync, pages kept: show them now, open behind them", MidSync.switch(null, "nb1", hasPages = true), Switch.BEHIND)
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

    // While a notebook opens behind its pages, only the one showing is held
    // back; an older press holds nothing.
    check("the one showing is opening: held", MidSync.behind("nb3", "nb3"), true)
    check("an older press, another showing: not held", MidSync.behind("nb3", "nb1"), false)
    check("nothing opening: not held", MidSync.behind(null, "nb1"), false)
    // The page published again is drawn when nothing is being typed.
    check("nothing open: draw again", MidSync.reloadWaits(sheet = false, raised = false, field = false), false)
    check("a sheet open: wait", MidSync.reloadWaits(sheet = true, raised = false, field = false), true)
    check("the answers raised: wait", MidSync.reloadWaits(sheet = false, raised = true, field = false), true)
    check("typing in a field: wait", MidSync.reloadWaits(sheet = false, raised = false, field = true), true)
    // What was given while it opened is written into its own copy before the
    // task gives the notebook up to a newer press, and a start after a kill
    // writes it too.
    val main = java.io.File("app/src/co/burl/droid/MainActivity.kt").readText()
    fun body(name: String) = main.substringAfter("private fun $name(").substringBefore("\n    }\n")
    val behind = body("openBehind")
    check("behind: what was given is written before the notebook is given up",
        behind.indexOf("writeGiven(id)") in 1 until behind.indexOf("if (nb != id) return@execute"), true)
    check("behind: the older open stops before its publish",
        behind.indexOf("if (nb != id) return@execute") in 1 until behind.indexOf("publishChanged(id)"), true)
    check("a start writes what was kept", "writeGiven(" in body("openNotebook"), true)
    check("behind: the tree is read in a turn after the pages, so what was asked runs first",
        behind.indexOf("publishChanged(id)") in 1 until behind.lastIndexOf("engine.execute") &&
            behind.lastIndexOf("engine.execute") < behind.indexOf("readBehind(id"), true)
    check("behind: the tree is read only from the copy that is open",
        "openId != id" in body("readBehind"), true)
    val bridge = main.substringAfter("fun answer(generation: Int, note: String").substringBefore("\n        }\n")
    check("behind: a tap waiting its turn is written into the copy it was tapped on, whatever shows by then",
        "holds(at)" in bridge && "nb == at" !in bridge && "openId == of" in body("holds").ifEmpty { main }, true)
    check("behind: a tap waiting its turn publishes its copy before it writes",
        bridge.indexOf("publishChanged(at)") in 0 until bridge.indexOf("answer(generation, id"), true)
    val open = body("openBehind")
    check("behind: the copy's pairing is read before anything is written into it",
        open.indexOf("readPaired(id)") in 0 until open.indexOf("writeGiven(id)"), true)
    check("a written answer does not draw its page over another notebook",
        "nb != of" in body("answer"), true)
    check("what was kept is written without publishing an unchanged copy again",
        "Engine.publishIfChanged(" in body("writeGiven") && "Engine.publish(" !in body("writeGiven"), true)
    // Which notebook shows is set at each press, and a write made for the screen
    // goes into that notebook's copy or is kept beside it.
    val switching = body("switchTo")
    check("a press sets the notebook before the engine's turn",
        switching.indexOf("nb = id\n") in 0 until switching.indexOf("if (nb != id) return@execute\n            if (opened)"), true)
    val opening = body("openNotebook")
    check("an open takes its notebook once",
        "val id = nb ?: \"none\"" in opening && "writeGiven(id)" in opening && "nowOpen(id)" in opening && "copyFile(id)" in opening, true)
    check("an open a newer press has passed draws nothing",
        opening.indexOf("if (nb != id) return") in 0 until opening.indexOf("publishAndShow("), true)
    check("a publish is of the copy that is open", "val id = openId" in body("publishAndShow"), true)
    for (write in listOf("saveAnswers", "saveConflict", "saveRemark"))
        check("$write writes only into the copy it was made in",
            body(write).indexOf("holds(of)") in 0 until body(write).indexOf("Engine."), true)
    check("a tap in the page writes only into the copy it was made in",
        bridge.indexOf("holds(at)") >= 0 && bridge.split("holds(at)").size == 3, true)
    check("a tap kept for later is filed under the notebook tapped in", "giveTap(at," in bridge, true)
    val late = body("writeLateGiven")
    check("what was tapped late is written only into its own open copy",
        late.indexOf("!holds(id)") in 0 until late.indexOf("writeGiven(id)"), true)
    check("an open that another notebook has passed leaves nothing opening",
        behind.substringAfter("writeGiven(id)").substringBefore("publishChanged(id)").contains("doneOpening(id)"), true)

    // A sheet belongs to the notebook on screen when it opens, and keeps it
    // to Save: two copies of one notebook have the same note numbers and line ids.
    check("the screen's notebook is kept when it is drawn", "screenNb = nb" in body("showNotebook"), true)
    for (load in listOf("loadAnswerStrip", "loadConflictStrip", "paintRemarks")) {
        check("$load takes the screen's notebook", "val of = screenNb" in body(load), true)
        check("$load reads only that notebook's copy",
            body(load).indexOf("!holds(of)") in 0 until body(load).indexOf("Engine."), true)
    }
    for (load in listOf("loadAnswerStrip", "loadConflictStrip"))
        check("$load saves answers into the sheet's notebook", "saveAnswers(of, " in body(load), true)
    check("a conflict sheet saves into its own notebook", "saveConflict(of, " in body("loadConflictStrip"), true)
    check("a remark sheet saves into its own notebook", "saveRemark(of, " in body("openRemarkWrite"), true)
    for (write in listOf("saveAnswers", "saveConflict", "saveRemark")) {
        check("$write is told its notebook", "private fun $write(of: String, " in main, true)
        check("$write does not read the notebook at Save", "val of = nb" !in body(write), true)
    }
    for (write in listOf("saveAnswers", "saveConflict"))
        check("$write keeps it for the sheet's notebook when another shows",
            "of != nb || readOnlyFor != null || behind()" in body(write), true)
    check("a remark is not stored when another notebook shows",
        body("saveRemark").indexOf("if (of != nb)") in 0 until body("saveRemark").indexOf("engine.execute"), true)
    val saving = body("saveRemark")
    check("a remark that is not stored says so",
        saving.split("\"Remark not saved.\"").size - 1 == 2 && "cannot take a remark" !in saving, true)
    check("a remark on a line that has changed says that",
        saving.indexOf("\"Remark not saved: this line has changed.\"") > saving.indexOf("RemarkModel.asSeen("), true)
    val strip = body("paintAnswerStrip")
    check("the strip reads the saved questions of the screen's notebook",
        "val of = screenNb" in strip && "askedFor(it.id, of!!)" in strip && "askedFor(it.id)" !in strip, true)
    check("a kept tap lets the page be tapped again",
        bridge.split("keepTap(at,").drop(1).let { after -> after.size == 2 && after.all { "taps.release(generation)" in it.substringBefore("}") } }, true)
    for (reopen in listOf("reopenShowing", "switchTo"))
        check("$reopen reads the pairing of the notebook it opened", "readPaired()" !in body(reopen), true)
    check("a tap's notebook is read once, for the page guard too",
        "val at = nb ?: return" in bridge && Regex("""\bnb\b""").findAll(bridge).count() == 1 && "pagesDir" !in bridge, true)
    val linked = body("openLinkIn")
    check("a link sets the notebook before the engine's turn",
        linked.indexOf("nb = id\n") in 0 until linked.indexOf("engine.execute"), true)
    // A redraw of the notebook on screen leaves an open sheet standing, and
    // what a sheet writes is compared with the note in the same engine turn.
    val shown = body("showNotebook")
    check("a redraw of the same notebook moves an open sheet to the new frame",
        "screenNb == nb" in shown.substringBefore("screenNb = nb") && "moveTo(frame)" in shown, true)
    check("a sheet that is up is not dropped or read again for its note",
        body("paintAnswerStrip").indexOf("sheetUp(") in 0 until body("paintAnswerStrip").indexOf("dropAnswerStrip()"), true)
    fun turn(name: String) = body(name).substringAfter("engine.execute {")
    fun before(name: String, check: String, write: String) =
        turn(name).indexOf(check).let { it >= 0 && it < turn(name).indexOf(write) }
    // Pages saved by an earlier app can be on the screen: a switch shows them
    // before the publish behind them. Their taps carry no digest.
    val pageTap = main.substringAfter("inner class Bridge {").substringAfter("fun answer(").substringBefore("\n        }\n")
    val noDigest = pageTap.substringAfter("if (words.isEmpty()) {", "").substringBefore("\n            }")
    check("a tap with no digest is listed as not saved, with no reason, and goes no further",
        "notWritten(at, listOf(tapEntry(" in noDigest && "\"\")" in noDigest && "return" in noDigest, true)
    check("and that is decided before anything can write it",
        pageTap.indexOf("if (words.isEmpty())") < pageTap.indexOf("if (behind())"), true)
    // A tap that waits behind a sync: its words are taken when the tap is
    // made, and a refusal is shown, not toasted.
    val queued = pageTap.substringAfterLast("runOnUiThread {")
    check("a queued tap takes its question's words before it waits",
        queued.indexOf("val seen = tapEntry(") in 0 until queued.indexOf("engine.execute {"), true)
    check("and is written with the digest its page sent", "answer(generation, id, question, option, want, words, seen)" in queued, true)
    val written = main.substringAfter("private fun answer(generation: Int").substringBefore("\n    }\n")
    check("refused for the digest, it goes to the not-saved screen",
        "if (said == CHANGED" in written && "notWritten(of!!, listOf(lost))" in written, true)
    // Questions saved by an earlier app carry no digest, and a sheet can open
    // from them before a publish has rewritten the file.
    val sheet = body("saveAnswers")
    val bare = sheet.substringAfter("if (q.words.isEmpty()) {", "").substringBefore("\n        }")
    check("a sheet with no digest is listed as not saved, with no reason, and goes no further",
        "notWritten(of, kept, \"\")" in bare && "return" in bare, true)
    check("and that is decided before the answer is kept or written",
        sheet.indexOf("if (q.words.isEmpty())").let { it >= 0 && it < sheet.indexOf("if (of != nb") }, true)
    check("an answer is compared before it is written",
        before("saveAnswers", "AnswerModel.asSeen(", "Engine.answer(") && "Engine.everyQuestion(note)" in turn("saveAnswers"), true)
    check("a conflict is compared before it is written",
        before("saveConflict", "ConflictModel.asSeen(", "Engine.answerConflict("), true)
    check("a remark's line is compared before it is written",
        before("saveRemark", "RemarkModel.asSeen(", "Engine.remark("), true)
    check("a kept answer is compared before it is written",
        body("writeGiven").indexOf("keptAsSeen(e)") in 0 until body("writeGiven").indexOf("Engine.answer(") &&
            "ConflictModel.asKept(" in body("keptAsSeen") && "AnswerModel.asSeen(" in body("keptAsSeen"), true)
    if (failures > 0) { println("$failures failures"); kotlin.system.exitProcess(1) }
    println("all ok")
}
