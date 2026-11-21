package co.burl.droid

// Plan 1507, SLICE DROID-SCREENS: answering with one hand, as REVIEW 1588
// §4 rules it (B): a sheet over the note, the options in its lower half
// with the radios on the thumb side, stepping through the note's open
// questions with Skip or "Save, next". Pure, so the JVM test runs it
// without a phone; Engine.questions' JSON is read in EngineJson.
object AnswerModel {
    // One option, as Engine.questions sends it. `field` is a short-answer
    // field ("Other: ___"), which takes text; `label` is its text before
    // the blank.
    data class Choice(val text: String, val checked: Boolean, val field: Boolean, val label: String?)

    // One open question: `index` is what Engine.answer takes as its
    // question, `line` its heading's line id.
    data class Open(val index: Int, val line: String, val title: String, val kind: String, val choices: List<Choice>) {
        val multi: Boolean get() = kind == "multi"
    }

    // What an option's card shows (4-answer.png, B): the words before its
    // cost, buys and fails, a "Recommended" line when the option was
    // written with "(Recommended)" first or "(recommended)" last, in either
    // case (burl's notes use both; S24 run 1, D6), and the cost, buys and
    // fails folded under "Cost, buys, fails" (null when the option has
    // none). The marker leaves the words, so a long option's three-line cut
    // cannot hide it. A field shows its label without the blank ("Other…").
    data class Parts(val head: String, val recommended: Boolean, val detail: String?)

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

    // A question's title as the sheet and the bell show it: without its
    // `{single}` or `{multi}` marker (S24 run 1, D5), which is the note's
    // grammar and not the question's words.
    fun title(t: String): String = t.replace(MARKER, "").trim()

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
    // nothing typed is not an answer. Under {single} only the one picked
    // option is written: the engine unticks the others, as a tap does.
    fun writes(q: Open, picked: Set<Int>, text: Map<Int, String>): List<Write> {
        val out = mutableListOf<Write>()
        for ((i, c) in q.choices.withIndex()) {
            val want = i in picked
            if (c.field) {
                val typed = text[i]?.trim().orEmpty()
                if (want && typed.isNotEmpty()) out += Write.Fill(i, typed)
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

    // The sheet's state: which question shows, and what the reader picked
    // on each. Skip and Save both move on; past the last question the sheet
    // is done.
    class Steps(val questions: List<Open>) {
        var at = 0
            private set
        val picked = mutableMapOf<Int, MutableSet<Int>>()
        val text = mutableMapOf<Int, MutableMap<Int, String>>()

        val current: Open? get() = questions.getOrNull(at)
        val done: Boolean get() = at >= questions.size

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
