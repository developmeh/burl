package co.burl.droid

// Write conflicts carried to the phone (plan 2052 PHONEQUEUE P4), as
// Engine.conflicts and Engine.conflictCounts hand them over, read by
// EngineJson. Plain data, so the JVM tests can build them.
object ConflictModel {
    // One version a line was sent. `number` is what Engine.answerConflict
    // takes; 0, keeping mine, is not one of these. `origin` is the
    // desktop card's word for it, "sent" or "saved".
    data class Version(val number: Int, val text: String, val origin: String, val at: String)

    // One line owed an answer, as the desktop card reads top to bottom:
    // what it said before both edits (null when new on both sides), mine,
    // then each version, oldest first. `row` is its place in the note,
    // 0-based, as Engine.lines counts.
    data class Line(val line: String, val row: Int, val before: String?, val mine: String, val versions: List<Version>)
}
