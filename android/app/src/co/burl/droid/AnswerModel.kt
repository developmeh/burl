package co.burl.droid

// Plan 1507, SLICE DROID-SCREENS: answering with one hand, as REVIEW 1588
// §4 rules it (B): a sheet over the note, the options in its lower half
// with the radios on the thumb side, stepping through the note's open
// questions with Back and Next or "Save, next" (REVIEW 2043). Pure, so the JVM test runs it
// without a phone; Engine.questions' JSON is read in EngineJson.
object AnswerModel {
    // One option, as Engine.questions sends it. `field` is a short-answer
    // field ("Other: ___"), which takes text; `label` is its text before
    // the blank. `filled` is the words a field was saved with from this
    // sheet (REVIEW 2043 item 3): the sheet keeps such a field a field,
    // its words in it, so Back can show and change them.
    data class Choice(val text: String, val checked: Boolean, val field: Boolean, val label: String?, val filled: String? = null)

    // One open question: `index` is what Engine.answer takes as its
    // question, `line` its heading's line id.
    // `words` is the digest of the question's note and words, from the engine.
    data class Open(val index: Int, val line: String, val title: String, val kind: String, val choices: List<Choice>,
                    val words: String = "") {
        val multi: Boolean get() = kind == "multi"
    }

    // What an option's card shows (4-answer.png, B): the words before its
    // cost, buys and fails, a "Recommended" line when the option was
    // written with "(Recommended)" first or "(recommended)" last, in either
    // case (burl's notes use both; S24 run 1, D6), and the cost, buys and
    // fails folded under "Cost, buys, fails" (null when the option has
    // none). The marker leaves the words. A field shows its label without
    // the blank ("Other…").
    data class Parts(val head: String, val recommended: Boolean, val detail: String?)

    // How many lines an option's words take on its card: all of them
    // (REVIEW 2043 item 4, A). The card used to stop at three with "…",
    // which cut a long option mid-word; the sheet scrolls instead.
    const val HEAD_LINES = Int.MAX_VALUE

    private const val RECOMMENDED = "(recommended)"
    private val DETAIL = Regex(Patterns.DETAIL)
    private val MARKER = Regex(Patterns.QUESTION_MARKER)

    fun parts(c: Choice): Parts {
        if (c.field) {
            val label = (c.label ?: "").trimEnd().removeSuffix(":").ifEmpty { "Your answer" }
            return Parts("$label…", false, null)
        }
        var body = c.text.trim()
        val first = body.startsWith(RECOMMENDED, ignoreCase = true)
        val last = !first && body.endsWith(RECOMMENDED, ignoreCase = true)
        if (first) body = body.substring(RECOMMENDED.length).trim()
        if (last) body = body.substring(0, body.length - RECOMMENDED.length).trim()
        val recommended = first || last
        val at = DETAIL.find(body)?.range?.first
        return if (at == null) Parts(body, recommended, null)
               else Parts(body.substring(0, at).trim(), recommended, body.substring(at).trim())
    }

    // What the page says when the engine does not take a tap. A tap on
    // Other opens the sheet (REVIEW 2043 item 1, A), so the engine sees one
    // only on a question the sheet does not hold, an answered one; its
    // words ("item 2 is a short-answer field: answer it with text") are
    // the engine's grammar, so the page says it plainly. Others pass as sent.
    fun pageRefusal(engine: String): String =
        if (engine.contains("is a short-answer field")) "This question is answered. Other can be typed only while a question is open."
        else engine

    // A question's title as the sheet and the bell show it: without its
    // `{single}` or `{multi}` marker (S24 run 1, D5), which is the note's
    // grammar and not the question's words.
    fun title(t: String): String = t.replace(MARKER, "").trim()

    // The words of a question, by option: ticks and a field's filled words
    // are answers, not words.
    fun words(q: Open): Map<Int, String> =
        q.choices.indices.associateWith { i -> q.choices[i].let { if (it.field) it.label.orEmpty() else it.text } }

    // Whether question `question` still reads as a person saw it: its title
    // and the options in `saw`, and with `count`, no option more or less.
    fun asSeen(now: List<Open>, question: Int, title: String, saw: Map<Int, String>, count: Int? = null): Boolean {
        val q = now.firstOrNull { it.index == question } ?: return false
        val words = words(q)
        return title(q.title) == title(title) && (count == null || words.size == count) && saw.all { (i, t) -> words[i] == t }
    }

    // "Question 1 of 2 · single", over the question's title.
    fun counter(at: Int, of: Int, kind: String): String = "Question ${at + 1} of $of · $kind"

    // One write the sheet makes on "Save, next": a tap on an option (the
    // state it asks for) or text into a field.
    sealed class Write {
        data class Tap(val option: Int, val want: Boolean) : Write()
        data class Fill(val option: Int, val text: String) : Write()
    }

    // The writes that turn question `q` as it stands into what the reader
    // picked: `picked` the options ticked on the sheet, `text` what was
    // typed into a field (by option). Nothing for a pick that changes
    // nothing. A field is written only with text: ticking "Other" with
    // nothing typed is not an answer, and a field left ticked with the
    // words it was saved with is not a change. Under {single} only the one
    // picked option is written: the engine unticks the others, as a tap does.
    fun writes(q: Open, picked: Set<Int>, text: Map<Int, String>): List<Write> {
        val out = mutableListOf<Write>()
        for ((i, c) in q.choices.withIndex()) {
            val want = i in picked
            if (c.field) {
                val typed = (text[i] ?: c.filled)?.trim().orEmpty()
                val same = c.checked && typed == c.filled?.trim()
                if (want && typed.isNotEmpty() && !same) out += Write.Fill(i, typed)
                continue
            }
            if (q.multi) {
                if (want != c.checked) out += Write.Tap(i, want)
            } else if (want && !c.checked) {
                out += Write.Tap(i, true)
            }
        }
        return out
    }

    // Whether "Save, next" has anything to save: a single question needs a
    // pick (with text, for a field); a multi saves whatever changed.
    fun canSave(q: Open, picked: Set<Int>, text: Map<Int, String>): Boolean = writes(q, picked, text).isNotEmpty()

    // What a question reads as once `made` is written: what the engine's
    // Answer.choose and Answer.fill do to its lines, so the sheet can show
    // a question saved from it without reading the note again (the engine
    // lists only open questions, and a saved one is no longer open). Under
    // {single} a tick or a fill unticks the rest; a fill keeps its words.
    fun settle(q: Open, made: List<Write>): Open {
        val cs = q.choices.toMutableList()
        fun only(i: Int) { if (!q.multi) for (j in cs.indices) if (j != i && cs[j].checked) cs[j] = cs[j].copy(checked = false) }
        for (w in made) when (w) {
            is Write.Tap -> { cs[w.option] = cs[w.option].copy(checked = w.want); if (w.want) only(w.option) }
            is Write.Fill -> { cs[w.option] = cs[w.option].copy(checked = true, filled = w.text); only(w.option) }
        }
        return q.copy(choices = cs)
    }

    // The sheet's state: which question shows, and what the reader picked
    // on each. Back steps to the question before; the right button saves
    // what changed and moves on, or moves on with nothing written (REVIEW
    // 2043 item 2, B); past the last question the sheet is done.
    class Steps(questions: List<Open>) {
        private val held = questions.toMutableList()
        val questions: List<Open> get() = held
        var at = 0
            private set
        val picked = mutableMapOf<Int, MutableSet<Int>>()
        val text = mutableMapOf<Int, MutableMap<Int, String>>()

        val current: Open? get() = questions.getOrNull(at)
        val done: Boolean get() = at >= questions.size
        val canBack: Boolean get() = at > 0

        // A row of the bell was pressed: the sheet starts on its question,
        // named by its heading's line id.
        fun startAtLine(line: String): Boolean {
            val step = questions.indexOfFirst { it.line == line }
            if (step >= 0) at = step
            return step >= 0
        }

        // The right button's words: "Save, next ›" while the picks differ
        // from what is saved, "Next ›" while they match, so moving on never
        // rewrites an answer (burl-coordinator, 2026-12-01, on 2043 item 3).
        // On the last question, "Save" or "Done".
        fun right(): String {
            val last = at >= questions.size - 1
            return if (writesNow().isNotEmpty()) (if (last) "Save" else "Save, next ›") else (if (last) "Done" else "Next ›")
        }

        fun back() { if (at > 0) at-- }

        // The question showing, after `made` was written: held as the copy
        // now reads, its picks and typing taken from that (2043 item 3, A).
        fun saved(made: List<Write>) {
            val q = current ?: return
            held[at] = settle(q, made)
            picked.remove(at)
            text.remove(at)
        }

        // What a field shows: what was typed into it here, else the words
        // it was saved with.
        fun typedNow(option: Int): String = text[at]?.get(option) ?: current?.choices?.getOrNull(option)?.filled ?: ""

        // A tap on Other in the page (2043 item 1, A): the sheet starts on
        // that question, named by its place among the note's questions,
        // with the field picked. False, and nothing moves, when the
        // question is not open here or the option is not a field.
        fun startAt(question: Int, option: Int): Boolean {
            val step = questions.indexOfFirst { it.index == question }
            if (step < 0 || questions[step].choices.getOrNull(option)?.field != true) return false
            at = step
            if (option !in pickedNow()) pick(option)
            return true
        }

        fun pick(option: Int) {
            val q = current ?: return
            val set = picked.getOrPut(at) { q.choices.withIndex().filter { it.value.checked }.map { it.index }.toMutableSet() }
            if (q.multi) { if (!set.add(option)) set.remove(option) } else { set.clear(); set.add(option) }
        }

        fun type(option: Int, words: String) { text.getOrPut(at) { mutableMapOf() }[option] = words }

        fun pickedNow(): Set<Int> = picked[at] ?: current?.choices?.withIndex()?.filter { it.value.checked }?.map { it.index }?.toSet() ?: emptySet()

        fun writesNow(): List<Write> = current?.let { writes(it, pickedNow(), text[at] ?: emptyMap()) } ?: emptyList()

        fun next() { if (at < questions.size) at++ }
    }
}
