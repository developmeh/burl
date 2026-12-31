package co.burl.droid

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// Write conflicts carried to the phone (plan 2052 PHONEQUEUE), as
// Engine.conflicts and Engine.conflictCounts hand them over (P4), read by
// EngineJson, and the sheet that answers them (P5; REVIEW 2055 items 7b
// and 12, frames cl-7d-one-strip and cl-6b-phone-sheet). Pure, so the JVM
// test runs it without a phone.
object ConflictModel {
    // One version a line was sent. `number` is what Engine.answerConflict
    // takes; 0, keeping mine, is not one of these. `origin` is the
    // desktop card's word for it, "sent" or "saved".
    // A version of origin "kept" is an answer an older app kept in this copy,
    // and `about` is its question.
    data class Version(val number: Int, val text: String, val origin: String, val at: String, val about: String = "")

    // One line owed an answer, as the desktop card reads top to bottom:
    // what it said before both edits (null when new on both sides), mine,
    // then each version, oldest first. `row` is its place in the note,
    // 0-based, as Engine.lines counts.
    data class Line(val line: String, val row: Int, val before: String?, val mine: String, val versions: List<Version>) {
        val kept: Boolean get() = versions.firstOrNull()?.origin == KEPT
    }

    // Whether an owed line still reads as a person saw it, mine and every
    // version; `asKept` for a kept choice, which holds the chosen words only.
    fun asSeen(now: Line, saw: Line): Boolean =
        now.line == saw.line && now.mine == saw.mine && now.versions.map { it.number to it.text } == saw.versions.map { it.number to it.text }

    fun asKept(now: Line, version: Int, text: String): Boolean =
        (if (version == 0) now.mine else now.versions.firstOrNull { it.number == version }?.text) == text

    private const val KEPT = "kept"
    private const val KEPT_WORDS = "kept in this copy"

    // The sheet's words over a line and on its first card. A kept answer says
    // where it was, never whose it is: the copy cannot say who made it.
    fun question(c: Line): String = if (c.kept) "${KEPT_WORDS.replaceFirstChar { it.uppercase() }}: ${c.versions[0].about}" else QUESTION
    fun keep(c: Line): String = if (c.kept) "Leave the note as it is" else KEEP

    // Said once, when the app first opens a copy holding kept entries.
    fun notice(answers: Int, words: List<String>, titles: List<String> = emptyList()): String? {
        val where = if (titles.isEmpty()) "" else ", in ${named(titles)}"
        val parts = mutableListOf<String>()
        if (answers == 1) parts += "1 answer from before the update is $KEPT_WORDS$where. Open ${if (titles.isEmpty()) "its" else "that"} note to take it or leave it."
        val open = when (titles.size) { 0 -> "their notes"; 1 -> "that note"; else -> "those notes" }
        if (answers > 1) parts += "$answers answers from before the update are $KEPT_WORDS$where. Open $open to take or leave each one."
        if (words.isNotEmpty()) parts += "Also $KEPT_WORDS, and not added: ${words.joinToString("; ")}"
        return parts.takeIf { it.isNotEmpty() }?.joinToString("\n\n")
    }

    // Up to three notes by name, then how many more.
    private fun named(titles: List<String>): String {
        val said = titles.take(3).map { "\"$it\"" }
        return when {
            titles.size > 3 -> "${said.joinToString(", ")} and ${titles.size - 3} more"
            said.size == 1 -> said[0]
            else -> "${said.dropLast(1).joinToString(", ")} and ${said.last()}"
        }
    }

    // --- the words (cl-7d-one-strip, cl-6b-phone-sheet) ---

    const val QUESTION = "Which version of this line stays?"
    const val KEEP = "Keep mine"
    const val KEEP_NOTE = "in the note now"
    const val SAVED_WHERE = "Saved in this phone's copy; goes home on the next sync."

    // The answers strip under its handle, for every note that has one: the
    // count on the left, what a drag does on the right. Conflicts alone:
    // "8 write conflicts", "drag up to answer". With questions too, one
    // strip names both (7b, B): "8 conflicts - 3 questions", "drag up".
    // Questions alone: "3 open questions", "drag up to answer". Null when
    // nothing is owed. While the sheet is up, the right side is empty:
    // there is nothing left to drag up (REVIEW 2055 item 13).
    // `kept` of the `conflicts` lines are kept answers, which are named as
    // that and never as conflicts.
    fun strip(conflicts: Int, open: Int, sheetUp: Boolean, kept: Int = 0): Pair<String, String>? {
        if (kept > 0) return keptStrip(conflicts - kept, kept, open, sheetUp)
        val (count, hint) = when {
            conflicts > 0 && open > 0 -> Pair("${plural(conflicts, "conflict")} - ${plural(open, "question")}", "drag up")
            conflicts > 0 -> Pair(if (conflicts == 1) "1 write conflict" else "$conflicts write conflicts", "drag up to answer")
            open > 0 -> Pair(if (open == 1) "1 open question" else "$open open questions", "drag up to answer")
            else -> return null
        }
        return Pair(count, if (sheetUp) "" else hint)
    }

    private fun plural(n: Int, word: String) = if (n == 1) "1 $word" else "$n ${word}s"

    private fun keptWords(n: Int) = "${plural(n, "answer")} $KEPT_WORDS"

    private fun keptStrip(real: Int, kept: Int, open: Int, sheetUp: Boolean): Pair<String, String> {
        val count = when {
            real > 0 && open > 0 -> "${plural(real, "conflict")} - $kept kept - ${plural(open, "question")}"
            real > 0 -> "${plural(real, "write conflict")} - ${keptWords(kept)}"
            open > 0 -> "${keptWords(kept)} - ${plural(open, "question")}"
            else -> keptWords(kept)
        }
        val hint = if (real > 0 || open > 0) "drag up" else "drag up to answer"
        return Pair(count, if (sheetUp) "" else hint)
    }

    // The sheet's two tabs when a note has both (cl-7d-one-strip).
    fun tabConflicts(n: Int, kept: Int = 0) = when {
        kept == 0 -> "Conflicts $n"
        kept == n -> "Kept $n"
        else -> "Conflicts ${n - kept} - Kept $kept"
    }
    fun tabQuestions(n: Int) = "Questions $n"

    // Over the question: "Conflict 3 of 8 - line 3 of this note" alone
    // (cl-6b), "Write conflict 3 of 8 - line 3" under the tabs (cl-7d),
    // where the tab already names the note's queue.
    fun counter(at: Int, of: Int, row: Int, tabbed: Boolean, kept: Boolean = false): String =
        if (kept) "Kept answer ${at + 1} of $of - line ${row + 1}${if (tabbed) "" else " of this note"}"
        else
        if (tabbed) "Write conflict ${at + 1} of $of - line ${row + 1}"
        else "Conflict ${at + 1} of $of - line ${row + 1} of this note"

    // A version's card title: "Take the sent version" when the line was
    // sent one, "Take version 2" among several.
    fun take(v: Version, of: Int): String = when {
        v.origin == KEPT -> if (of == 1) "Take the one $KEPT_WORDS" else "Take number ${v.number} $KEPT_WORDS"
        of == 1 -> "Take the ${v.origin} version"
        else -> "Take version ${v.number}"
    }

    // Under it: where it came from and when, "sent - 24 Nov 14:51", in
    // this phone's zone. A time that does not parse is shown as sent.
    fun from(v: Version, zone: ZoneId = ZoneId.systemDefault()): String {
        val at = try {
            DateTimeFormatter.ofPattern("d MMM HH:mm", Locale.ENGLISH).format(Instant.parse(v.at).atZone(zone))
        } catch (e: Exception) { v.at }
        return "${if (v.origin == KEPT) KEPT_WORDS else v.origin} - $at"
    }

    // What the foot does when a note's counts are painted again. `showing`
    // is the open answers sheet: true for the one with conflicts, false for
    // the questions one, null for none, or one for another note.
    enum class After { KEEP, DROP, LOAD_AT_REST, LOAD_UP }

    fun after(showing: Boolean?, up: Boolean, conflicts: Int, open: Int): After = when {
        open == 0 && conflicts == 0 -> After.DROP
        showing == (conflicts > 0) -> After.KEEP
        // The sheet was up and its conflicts ran out: its questions, read
        // again, since a version taken may have changed them.
        showing == true && up -> After.LOAD_UP
        else -> After.LOAD_AT_REST
    }

    // --- the list of conflicts (DROID-CONFLICT-BADGE) ---

    // One line owed an answer, as a row of the list: its line id, its
    // place in the note, 0-based, and what it says now.
    data class Owed(val line: String, val row: Int, val mine: String)

    // A note owing answers, as Engine.conflictList hands it over, live
    // notes first. `home`, `path` and `updated` as the bell's rows have them.
    data class Noted(val sid: String, val home: Long?, val title: String, val path: List<String>,
                     val updated: String, val lines: List<Owed>)

    fun count(list: List<Noted>): Int = list.sumOf { it.lines.size }
    fun heading(owed: Int): String = when (owed) {
        0 -> "No write conflicts"
        1 -> "1 write conflict"
        else -> "$owed write conflicts"
    }
    fun subline(list: List<Noted>): String = when (list.size) {
        0 -> "Nothing in this copy is waiting on you."
        1 -> "In 1 note."
        else -> "In ${list.size} notes. Pull up for all of them."
    }
    fun where(o: Owed): String = "line ${o.row + 1}"

    // --- the sheet's state ---

    // Which line shows, what was picked on each (0 is mine, N version N),
    // and which were answered from here. Back steps to the line before;
    // the right button saves the pick and moves on, or moves on with
    // nothing written; past the last line the sheet is done.
    class Steps(val lines: List<Line>) {
        var at = 0
            private set
        private val picked = mutableMapOf<Int, Int>()
        private val answered = mutableMapOf<Int, Int>()
        val current: Line? get() = lines.getOrNull(at)
        val done: Boolean get() = at >= lines.size
        val canBack: Boolean get() = at > 0
        val isAnswered: Boolean get() = at in answered

        // What shows as picked: the answer given here, else this visit's
        // pick. Nothing is picked when a line first shows (REVIEW 2055
        // item 12, A).
        fun pickedNow(): Int? = answered[at] ?: picked[at]

        fun pick(version: Int) { if (at !in answered) picked[at] = version }

        // THE ONE RULE (REVIEW 2055 item 12, A, built while Paul decides;
        // any other answer is a change to this function alone): the version
        // the right button writes, or null when it only moves on. Under A
        // any pick is an answer, keeping mine included, and nothing picked
        // writes nothing. A line answered from here is not written again.
        fun writeNow(): Int? = if (at in answered) null else picked[at]

        // "Resolve ›" while there is a pick to write, "Next ›" while not; on
        // the last line "Resolve" or "Done" (Paul, REVIEW 2055 item 12: A,
        // with "resolve and an arrow" once something is picked).
        fun right(): String {
            val last = at >= lines.size - 1
            return if (writeNow() != null) (if (last) "Resolve" else "Resolve ›") else (if (last) "Done" else "Next ›")
        }

        fun back() { if (at > 0) at-- }
        fun next() { if (at < lines.size) at++ }

        // A row of the list was pressed: the sheet starts on its line.
        // A line already answered before this visit.
        fun given(line: String, version: Int) {
            val step = lines.indexOfFirst { it.line == line }
            if (step >= 0) answered[step] = version
        }

        fun startAtLine(line: String): Boolean {
            val step = lines.indexOfFirst { it.line == line }
            if (step >= 0) at = step
            return step >= 0
        }

        // The line showing was answered with `version`: held so Back shows it.
        fun saved(version: Int) {
            answered[at] = version
            picked.remove(at)
        }

        // How many lines here are still owed, for the tab's count.
        val owed: Int get() = lines.size - answered.size
        val owedKept: Int get() = lines.indices.count { lines[it].kept && it !in answered }

        // The showing line's place among the lines of its own sort, and how many
        // there are: kept answers and conflicts are counted apart.
        fun place(): Pair<Int, Int> {
            val kept = current?.kept ?: false
            return lines.take(at).count { it.kept == kept } to lines.count { it.kept == kept }
        }
    }
}
