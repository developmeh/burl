package co.burl.droid

import java.io.File

// Answering while another notebook syncs (plan 1507, DROID-ANSWER-MIDSYNC;
// Paul, REVIEW 3133). The engine is one thread and the sync holds it, so what
// is given in another notebook is kept in a file beside that notebook's copy,
// shown as given, and written into the copy when the engine is free: in the
// order given, and before that notebook's own next sync.
//
// No Android types here, so the build's JVM tests run it.
object Given {
    enum class Kind { TAP, FILL, CONFLICT }

    // `asked` and `answer` are the words shown if it cannot be written.
    // `words` is the digest of the question's note and words as they were
    // given under.
    // `text` is a filled field's text, or, for a conflict, the line as the
    // chosen version has it. `refused` is why the engine would not write it.
    data class Entry(val kind: Kind, val note: Long, val title: String, val asked: String, val answer: String,
                     val question: Int = 0, val option: Int = 0, val want: Boolean = true, val text: String = "",
                     val line: String = "", val version: Int = 0, val refused: String? = null, val words: String = "")

    private fun sameTarget(a: Entry, b: Entry): Boolean =
        a.note == b.note && (a.kind == Kind.CONFLICT) == (b.kind == Kind.CONFLICT) &&
            if (a.kind == Kind.CONFLICT) a.line == b.line else a.question == b.question && a.option == b.option

    // One notebook's list. Every change is written to the file before it
    // returns: Android can end the app at any moment. With `old`, taps and
    // filled fields are kept in `file` and conflict answers in `old`, whose
    // entries come first: an earlier app reads and writes only that one, and
    // would write a tap by its numbers alone.
    class Store(private val file: File, private val old: File? = null) {
        @Synchronized fun all(): List<Entry> = (old?.let(::read) ?: emptyList()) + read(file)

        fun waiting(): List<Entry> = all().filter { it.refused == null }

        @Synchronized fun add(e: Entry) {
            val home = home(e)
            listOfNotNull(old, file).forEach { f ->
                val rest = read(f).filterNot { sameTarget(it, e) }
                put(f, if (f == home) rest + e else rest)
            }
        }

        @Synchronized fun remove(e: Entry) = each { list -> list.filterNot { it == e } }

        @Synchronized fun refuse(e: Entry, said: String) = each { list -> list.map { if (it == e) it.copy(refused = said) else it } }

        private fun home(e: Entry): File = if (e.kind == Kind.CONFLICT) old ?: file else file

        private fun each(change: (List<Entry>) -> List<Entry>) = listOfNotNull(old, file).forEach { put(it, change(read(it))) }

        private fun read(f: File): List<Entry> = if (f.exists()) f.readLines().mapNotNull(::parse) else emptyList()

        private fun put(f: File, list: List<Entry>) {
            if (list == read(f)) return
            if (list.isEmpty()) { f.delete(); return }
            f.parentFile?.mkdirs()
            val tmp = File(f.path + ".tmp")
            tmp.writeText(list.joinToString("") { line(it) + "\n" })
            if (!tmp.renameTo(f)) throw java.io.IOException("could not write ${f.path}")
        }
    }

    // Whether the copy's line already reads as this conflict answer.
    fun shows(e: Entry, lineNow: String?): Boolean = e.kind == Kind.CONFLICT && lineNow == e.text

    // The engine's words for an answer to a line with nothing owed, which
    // is what a conflict answer written twice is told (`phone_conflicts.cr`).
    private const val NOTHING_OWED = "error:that line has no write conflict waiting"

    // Writes what waits. `apply` is the engine's write and its answer; an
    // entry leaves the file only after it, so a kill between the two writes
    // it again. A tap or a filled field written twice changes nothing. A
    // conflict answer written twice is told nothing is owed, and is dropped
    // when the copy shows that same answer. Anything else said leaves it in
    // the list as not saved: Keep mine's line reads as the answer whether or
    // not it was written.
    fun replay(store: Store, apply: (Entry) -> String, shows: (Entry) -> Boolean) {
        while (true) {
            val e = store.waiting().firstOrNull() ?: return
            val said = apply(e)
            if (said.startsWith("ok:") || (e.kind == Kind.CONFLICT && said == NOTHING_OWED && shows(e))) store.remove(e)
            else store.refuse(e, said.removePrefix("error:"))
        }
    }

    // What a note asked at its notebook's last publish, as the engine said it.
    data class Asked(val note: Long, val questions: String, val conflicts: String)

    fun writeAsked(list: List<Asked>): String =
        list.joinToString("") { "${it.note}\t${escape(it.questions)}\t${escape(it.conflicts)}\n" }

    fun readAsked(text: String?): List<Asked> = text.orEmpty().lines().mapNotNull {
        val f = it.split('\t')
        val note = f[0].toLongOrNull()
        if (f.size != 3 || note == null) null else Asked(note, unescape(f[1]), unescape(f[2]))
    }

    fun under(label: String) = "Given. Saves after the $label sync."

    fun after(label: String) = "saves after $label"

    fun foot(left: Int, given: Int, conflicts: Boolean): String {
        val what = if (!conflicts) "open" else if (left == 1) "conflict" else "conflicts"
        return "$left $what · $given given"
    }

    const val NOT_SAVED = "One answer was not saved"
    const val YOU_ANSWERED = "You answered:"
    const val OPEN_NOTE = "Open the note"
    const val COPY = "Copy my answer"
    const val DISCARD = "Discard"

    private fun line(e: Entry): String = listOf(e.kind.name, e.note.toString(), e.title, e.asked, e.answer,
        e.question.toString(), e.option.toString(), e.want.toString(), e.text, e.line, e.version.toString(),
        if (e.refused == null) "" else "!" + e.refused, e.words).joinToString("\t", transform = ::escape)

    private fun parse(line: String): Entry? = runCatching {
        val f = line.split('\t').map(::unescape)
        Entry(Kind.valueOf(f[0]), f[1].toLong(), f[2], f[3], f[4], f[5].toInt(), f[6].toInt(), f[7].toBoolean(),
            f[8], f[9], f[10].toInt(), if (f[11].isEmpty()) null else f[11].substring(1), f.getOrElse(12) { "" })
    }.getOrNull()

    private fun escape(s: String): String = s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r")

    private fun unescape(s: String): String {
        val out = StringBuilder()
        var i = 0
        while (i < s.length) {
            val c = s[i++]
            if (c != '\\' || i >= s.length) { out.append(c); continue }
            out.append(when (val n = s[i++]) { 't' -> '\t'; 'n' -> '\n'; 'r' -> '\r'; else -> n })
        }
        return out.toString()
    }
}
