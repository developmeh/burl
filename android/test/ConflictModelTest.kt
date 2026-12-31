import co.burl.droid.ConflictModel
import co.burl.droid.ConflictModel.After
import co.burl.droid.ConflictModel.Line
import co.burl.droid.ConflictModel.Steps
import co.burl.droid.ConflictModel.Version
import java.time.ZoneId
import kotlin.system.exitProcess

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Plan 2052 PHONEQUEUE P5 (REVIEW 2055 items 7b, 12).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    val sent = Version(1, "x 2026-11-24 specs read", "sent", "2026-11-24T14:51:00.000Z")
    val lines = listOf(
        Line("a", 2, "(B) read", "(B) read the specs", listOf(sent)),
        Line("b", 6, null, "mine", listOf(Version(1, "one", "saved", "2026-11-25T08:00:00.000Z"), Version(2, "two", "sent", "x"))))

    // At rest as a strip, each form says what a drag does.
    check("strip, conflicts alone", ConflictModel.strip(8, 0, sheetUp = false), Pair("8 write conflicts", "drag up to answer"))
    check("strip, one conflict alone", ConflictModel.strip(1, 0, sheetUp = false), Pair("1 write conflict", "drag up to answer"))
    check("strip, both (cl-7d)", ConflictModel.strip(8, 3, sheetUp = false), Pair("8 conflicts - 3 questions", "drag up"))
    check("strip, one of each", ConflictModel.strip(1, 1, sheetUp = false), Pair("1 conflict - 1 question", "drag up"))
    check("strip, questions alone", ConflictModel.strip(0, 3, sheetUp = false), Pair("3 open questions", "drag up to answer"))
    check("strip, one question alone", ConflictModel.strip(0, 1, sheetUp = false), Pair("1 open question", "drag up to answer"))
    check("strip, nothing owed is no strip", ConflictModel.strip(0, 0, sheetUp = false), null)
    // With the sheet up, the count alone (REVIEW 2055 item 13): the strip
    // says only what is true.
    check("sheet up, conflicts alone", ConflictModel.strip(2, 0, sheetUp = true), Pair("2 write conflicts", ""))
    check("sheet up, both", ConflictModel.strip(1, 1, sheetUp = true), Pair("1 conflict - 1 question", ""))
    check("sheet up, questions alone", ConflictModel.strip(0, 2, sheetUp = true), Pair("2 open questions", ""))
    check("sheet up, nothing owed is no strip", ConflictModel.strip(0, 0, sheetUp = true), null)
    check("tabs", listOf(ConflictModel.tabConflicts(8), ConflictModel.tabQuestions(3)), listOf("Conflicts 8", "Questions 3"))
    check("counter alone (cl-6b)", ConflictModel.counter(2, 8, 2, tabbed = false), "Conflict 3 of 8 - line 3 of this note")
    check("counter under tabs (cl-7d)", ConflictModel.counter(2, 8, 2, tabbed = true), "Write conflict 3 of 8 - line 3")
    check("one version: take the sent version", ConflictModel.take(sent, 1), "Take the sent version")
    check("several: take version N", ConflictModel.take(lines[1].versions[1], 2), "Take version 2")
    check("from, in the phone's zone", ConflictModel.from(sent, ZoneId.of("UTC")), "sent - 24 Nov 14:51")
    check("from, a time that does not parse", ConflictModel.from(lines[1].versions[1]), "sent - x")

    val steps = Steps(lines)
    check("A: nothing picked when a line shows", steps.pickedNow(), null)
    check("A: nothing picked writes nothing", steps.writeNow(), null)
    check("A: the button only moves on", steps.right(), "Next ›")
    steps.pick(0)
    check("A: keeping mine is an answer", steps.writeNow(), 0)
    check("A: and the button resolves it (item 12)", steps.right(), "Resolve ›")
    steps.saved(0)
    check("an answered line is not written again", steps.writeNow(), null)
    check("it still shows its answer", steps.pickedNow(), 0)
    check("one is owed after it", steps.owed, 1)
    steps.next()
    steps.pick(2)
    check("the last line resolves with Resolve", steps.right(), "Resolve")
    steps.back()
    check("Back shows the answered line", Pair(steps.at, steps.pickedNow()), Pair(0, 0))
    steps.pick(1)
    check("an answered line takes no new pick", steps.pickedNow(), 0)
    steps.next(); steps.next()
    check("past the last line the sheet is done", steps.done, true)

    // PHONE-KEPT-ANSWER: an answer an older app kept in the copy.
    val kept = Line("k", 2, null, "- [ ] Yes", listOf(Version(1, "- [x] Yes", "kept", "2026-12-20T10:00:00.000Z", "Ship it?")))
    check("kept: the question it was asked on", ConflictModel.question(kept), "Kept in this copy: Ship it?")
    check("kept: never \"mine\"", ConflictModel.keep(kept), "Leave the note as it is")
    check("kept: take", ConflictModel.take(kept.versions[0], 1), "Take the one kept in this copy")
    check("kept: from", ConflictModel.from(kept.versions[0], ZoneId.of("UTC")), "kept in this copy - 20 Dec 10:00")
    check("a sent line keeps its words", ConflictModel.question(lines[0]), ConflictModel.QUESTION)
    check("strip: kept alone is no conflict", ConflictModel.strip(1, 0, false, kept = 1), Pair("1 answer kept in this copy", "drag up to answer"))
    check("strip: two kept", ConflictModel.strip(2, 0, true, kept = 2), Pair("2 answers kept in this copy", ""))
    check("strip: both counts", ConflictModel.strip(3, 0, false, kept = 1), Pair("2 write conflicts - 1 answer kept in this copy", "drag up"))
    check("strip: kept and a question", ConflictModel.strip(1, 1, false, kept = 1), Pair("1 answer kept in this copy - 1 question", "drag up"))
    check("strip: all three", ConflictModel.strip(3, 2, false, kept = 1), Pair("2 conflicts - 1 kept - 2 questions", "drag up"))
    check("counter: kept", ConflictModel.counter(0, 1, 2, tabbed = false, kept = true), "Kept answer 1 of 1 - line 3 of this note")
    check("counter: kept under tabs", ConflictModel.counter(0, 1, 2, tabbed = true, kept = true), "Kept answer 1 of 1 - line 3")
    check("tabs: kept", listOf(ConflictModel.tabConflicts(1, 1), ConflictModel.tabConflicts(3, 1)), listOf("Kept 1", "Conflicts 2 - Kept 1"))
    val mixed = Steps(listOf(lines[0], kept))
    check("a conflict is placed among conflicts", mixed.place(), Pair(0, 1))
    mixed.next()
    check("a kept answer among kept answers", mixed.place(), Pair(0, 1))
    check("one kept still owed", mixed.owedKept, 1)
    check("notice: none", ConflictModel.notice(0, emptyList()), null)
    check("notice: one", ConflictModel.notice(1, emptyList()), "1 answer from before the update is kept in this copy. Open its note to take it or leave it.")
    check("notice: words", ConflictModel.notice(0, listOf("a new line")), "Also kept in this copy, and not added: a new line")
    check("notice: one, named", ConflictModel.notice(1, emptyList(), listOf("Weekly review")), "1 answer from before the update is kept in this copy, in \"Weekly review\". Open that note to take it or leave it.")
    check("notice: two in one note", ConflictModel.notice(2, emptyList(), listOf("A")), "2 answers from before the update are kept in this copy, in \"A\". Open that note to take or leave each one.")
    check("notice: two notes", ConflictModel.notice(2, emptyList(), listOf("A", "B")), "2 answers from before the update are kept in this copy, in \"A\" and \"B\". Open those notes to take or leave each one.")
    check("notice: five notes", ConflictModel.notice(5, emptyList(), listOf("A", "B", "C", "D", "E")), "5 answers from before the update are kept in this copy, in \"A\", \"B\", \"C\" and 2 more. Open those notes to take or leave each one.")

    // What a repaint does to the foot (CONFLICT-HANDOVER).
    check("after: nothing owed", ConflictModel.after(true, true, 0, 0), After.DROP)
    check("after: same kind stays", ConflictModel.after(true, true, 1, 1), After.KEEP)
    check("after: questions stay", ConflictModel.after(false, false, 0, 2), After.KEEP)
    check("after: no sheet yet", ConflictModel.after(null, false, 1, 0), After.LOAD_AT_REST)
    check("after: no sheet, questions", ConflictModel.after(null, false, 0, 1), After.LOAD_AT_REST)
    check("after: a conflict arrives on a note with a question sheet", ConflictModel.after(false, true, 1, 1), After.LOAD_AT_REST)
    check("after: conflicts gone under a resting strip", ConflictModel.after(true, false, 0, 1), After.LOAD_AT_REST)
    check("after: the last conflict answered, the sheet stays up on the question", ConflictModel.after(true, true, 0, 1), After.LOAD_UP)
    // The list of conflicts (DROID-CONFLICT-BADGE).
    val noted = listOf(ConflictModel.Noted("a", 41, "Garden", listOf("Home"), "", listOf(ConflictModel.Owed("l3", 2, "x"), ConflictModel.Owed("l4", 3, "y"))),
        ConflictModel.Noted("b", null, "Shop", emptyList(), "", listOf(ConflictModel.Owed("l9", 8, "z"))))
    check("list: lines, not notes", ConflictModel.count(noted), 3)
    check("list: heading", listOf(0, 1, 3).map { ConflictModel.heading(it) }, listOf("No write conflicts", "1 write conflict", "3 write conflicts"))
    check("list: subline", listOf(emptyList(), noted.take(1), noted).map { ConflictModel.subline(it) },
        listOf("Nothing in this copy is waiting on you.", "In 1 note.", "In 2 notes. Pull up for all of them."))
    check("list: a row's line", ConflictModel.where(noted[0].lines[0]), "line 3")
    val aimed = Steps(lines)
    check("a row's line starts the sheet", aimed.startAtLine(lines.last().line) to aimed.at, true to lines.size - 1)
    check("a line not owed moves nothing", aimed.startAtLine("none") to aimed.at, false to lines.size - 1)


    // The line a sheet showed, against what is owed on it now.
    val saw = ConflictModel.Line("l1", 0, "before", "mine", listOf(ConflictModel.Version(1, "theirs", "stored", "2026-12-31T00:00:00Z")))
    check("the same line reads as seen", ConflictModel.asSeen(saw.copy(row = 4), saw), true)
    check("mine reworded", ConflictModel.asSeen(saw.copy(mine = "other"), saw), false)
    check("a version reworded", ConflictModel.asSeen(saw.copy(versions = listOf(saw.versions[0].copy(text = "else"))), saw), false)
    check("a version added", ConflictModel.asSeen(saw.copy(versions = saw.versions + saw.versions[0].copy(number = 2)), saw), false)
    check("a kept choice of a version that still reads the same", ConflictModel.asKept(saw, 1, "theirs"), true)
    check("a kept Keep mine over a reworded mine", ConflictModel.asKept(saw.copy(mine = "other"), 0, "mine"), false)

    if (failures > 0) { println("$failures failure(s)"); exitProcess(1) }
}
