package co.burl.droid

// Plan 1507, SLICE DROID-SCREENS: the bell, as REVIEW 1588 rules it. It sits
// in the top bar with a count (Paul, 2026-11-19: "In the top bar, with a
// count"), and a tap opens its list as a sheet that opens half-way and
// pulls up for all (1588 §5, B). Pure, so the JVM test runs it without a
// phone; Engine.bell's JSON is read in EngineJson, which is Android's.
//
// The rows are Engine.bell's: each note holding open questions, the note
// changed most recently first, and its open questions in body order.
object BellModel {
    // One open question: its heading's line id (a tap lands on it as a
    // burl link does), its title, its kind and how many options it has.
    data class Asking(val line: String, val title: String, val kind: String, val options: Int)

    // A note holding open questions. `home` is its id at home, which the
    // path line starts with; null for a note the fork made itself.
    data class Asked(val sid: String, val home: Long?, val title: String, val path: List<String>,
                     val updated: String, val questions: List<Asking>)

    fun count(asked: List<Asked>): Int = asked.sumOf { it.questions.size }

    // The bell's pill: none at 0 (android-bell-bar: "no pill when there are
    // none"), and "99+" past two digits, so the bar keeps its width.
    fun badge(open: Int): String? = when {
        open <= 0 -> null
        open > 99 -> "99+"
        else -> open.toString()
    }

    // The sheet's heading and the line under it (5-bell.png, B): "8 open
    // questions", "In 4 notes. Pull up for all of them."
    fun heading(open: Int): String = when (open) {
        0 -> "No open questions"
        1 -> "1 open question"
        else -> "$open open questions"
    }

    fun subline(asked: List<Asked>): String = when (asked.size) {
        0 -> "Nothing in this copy is waiting on you."
        1 -> "In 1 note."
        else -> "In ${asked.size} notes. Pull up for all of them."
    }

    // A card's grey line: home's id, then where the note lives
    // ("1564 · Plans › Backlog › PLAN -- burl on…"). Either part may be
    // missing; with neither, the line is empty and the card leaves it out.
    fun pathLine(a: Asked): String =
        listOfNotNull(a.home?.toString(), a.path.joinToString(" › ").ifEmpty { null }).joinToString(" · ")
}
