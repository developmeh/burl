import co.burl.droid.ConflictModel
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

    check("strip, conflicts alone", ConflictModel.strip(8, 0), Pair("8 write conflicts", "drag up to answer"))
    check("strip, one conflict alone", ConflictModel.strip(1, 0), Pair("1 write conflict", "drag up to answer"))
    check("strip, both (cl-7d)", ConflictModel.strip(8, 3), Pair("8 conflicts - 3 questions", "drag up"))
    check("strip, one of each", ConflictModel.strip(1, 1), Pair("1 conflict - 1 question", "drag up"))
    check("strip, no conflicts is the questions' own", ConflictModel.strip(0, 3), null)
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

    if (failures > 0) { println("$failures failure(s)"); exitProcess(1) }
}
