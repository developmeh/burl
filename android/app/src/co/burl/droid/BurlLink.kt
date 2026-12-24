package co.burl.droid

// Plan 1507, SLICE DROID-SCREENS: a burl link, `burl://note/<note sid>` or
// `burl://note/<note sid>#<line sid>`, as agents write them and the
// desktop opens them. Pure, so the JVM test runs it. The phone resolves the
// ids in its own copy (REVIEW 1512 item 7), so nothing here names a host.
data class BurlLink(val note: String, val line: String?, val notebook: String? = null) {
    // The address as the frame shows it in "Opened from a link".
    val address: String get() = "burl://note/$note" + (line?.let { "#$it" } ?: "")

    // The whole link as it was given, its notebook part included: what is
    // put back in a field to be opened again.
    val full: String get() = "burl://note/$note${notebook ?: ""}" + (line?.let { "#$it" } ?: "")

    companion object {
        // A stable id: lowercase hex, as burl writes them (32 characters
        // today; any length from 16 is accepted, so a longer id still opens).
        private val SID = Regex(Patterns.SID)

        // `text` as a burl link, or null when it is not one. Surrounding
        // whitespace, angle brackets and a trailing full stop or comma (as
        // a link pasted out of a sentence carries) are ignored; anything
        // else that does not fit is refused rather than guessed at.
        fun parse(text: String?): BurlLink? {
            var t = text?.trim() ?: return null
            t = t.trimEnd('.', ',', ';', ')').removePrefix("<").removeSuffix(">")
            if (!t.startsWith("burl://note/", ignoreCase = true)) return null
            val rest = t.substring("burl://note/".length)
            var note = rest.substringBefore('#').trimEnd('/').lowercase()
            val line = if (rest.contains('#')) rest.substringAfter('#').lowercase() else null
            if (!SID.matches(note)) return null
            if (line != null && !SID.matches(line)) return null
            // 40: the note's 32, then the first 8 of its notebook's id.
            var notebook: String? = null
            if (note.length == 40) {
                notebook = note.substring(32)
                note = note.substring(0, 32)
            }
            return BurlLink(note, line, notebook)
        }

        // The first burl link anywhere in `text` (a clipboard holding a
        // whole message), for the paste box's prefill.
        fun find(text: String?): BurlLink? {
            if (text == null) return null
            val m = Regex(Patterns.BURL_LINK).find(text) ?: return null
            return parse(m.value)
        }
    }
}

// What the page can search for to find a linked line that no question card
// holds: the line's words without its markdown markers (a heading's #s, a
// list's dash and checkbox, a quote's >, emphasis), at most 60 characters,
// so a long paragraph is found by its start. Empty when nothing is left
// (a blank line or a rule), and then the page lands at the note's top.
object Findable {
    fun of(line: String?): String {
        if (line == null) return ""
        var t = line.trim()
        t = t.replace(Regex(Patterns.HEADING), "")
        t = t.replace(Regex(Patterns.QUOTE), "")
        t = t.replace(Regex(Patterns.LIST_ITEM), "")
        t = t.replace(Regex(Patterns.QUESTION_MARKER), "")
        t = t.replace(Regex(Patterns.WIKILINK), "$2")   // [[target|label]] -> label
        t = t.replace(Regex(Patterns.MD_LINK), "$1")          // [text](url) -> text
        t = t.replace(Regex(Patterns.EMPHASIS), "")
        t = t.trim()
        if (t.matches(Regex(Patterns.RULE_OR_TABLE_DELIMITER))) return ""
        return t.take(60)
    }
}
