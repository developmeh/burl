package co.burl.droid

// Plan 1507, LINKALL (Paul, 2026-11-26: "It should searh in every synced
// notebook", then "the open notebook should win"): which notebook on the
// phone a burl link opens in. Pure, so the JVM test runs it.
object LinkSearch {
    // The notebook that holds the linked note: the open one if it does,
    // otherwise the first, in the order they were added, that does; null when
    // none does. `holds` is asked once per notebook, the open one first, and
    // not at all after a holder is found.
    fun pick(ids: List<String>, open: String?, holds: (String) -> Boolean): String? {
        val order = listOfNotNull(open?.takeIf { it in ids }) + ids.filter { it != open }
        return order.firstOrNull(holds)
    }

    // The notebook on the phone that the eight characters of a link name, by
    // the id each copy states (`idOf`), or null.
    fun named(ids: List<String>, hint: String?, idOf: (String) -> String): String? =
        if (hint == null) null else ids.firstOrNull { idOf(it).startsWith(hint) }

    // Where a link opens when no notebook is loaded (a link tapped before a
    // copy is open): a holder, nowhere (notebooks, none holding it), or a
    // phone with no notebooks at all, the only case that says "no copy yet".
    sealed class Found {
        data class In(val id: String) : Found()
        data class Nowhere(val notebooks: Int) : Found()
        object NoNotebooks : Found()
    }

    fun find(ids: List<String>, open: String?, holds: (String) -> Boolean): Found {
        if (ids.isEmpty()) return Found.NoNotebooks
        return pick(ids, open, holds)?.let { Found.In(it) } ?: Found.Nowhere(ids.size)
    }
}

// Which part of a notebook to carry for a link's note (REVIEW 3020): home's
// list says each note's parent.
object LinkPart {
    // The note just above the linked one, or the linked note itself when
    // that one is a top-level note; null when home does not list the note.
    fun chosen(parents: Map<String, String?>, note: String): String? {
        if (note !in parents) return null
        val above = parents[note] ?: return note
        return if (parents[above] == null) note else above
    }

    // Whether carrying `part` carries `note`.
    fun holds(parents: Map<String, String?>, part: String, note: String): Boolean =
        generateSequence(note) { parents[it] }.take(parents.size + 1).any { it == part }
}

// The words of android-link-missing.svg once every notebook is searched
// (plan 1507, LINKALL; drawn in REVIEW under 1507). True for an id no note
// has, a note in no notebook here, and a note newer than the last sync, so
// it claims none of them: it says only where it looked and what a sync can do.
object LinkWords {
    const val MISSING_TITLE = "This note is not on this phone"
    // The look on the network (REVIEW 3020).
    const val LOOKING = "Looking on the network for its notebook..."
    const val TAP = "Tap it to add that notebook to this phone. Nothing is connected to until you do."
    const val PICK = "Pick one to get it from."
    const val NONE = "No computer found on this network serves its notebook."
    const val ELSEWHERE_NETWORK = "Look again does not list a computer on another part of your network. " +
        "Add a notebook still shows it."
    const val OUTSIDE = "Its notebook is not on this phone. burl can ask the computers on this network which one serves it."
    const val NOT_MET = "not met before"
    const val HOLDS = "holds the linked note"

    fun found(computers: Int): String = when (computers) {
        1 -> "A computer on this network says it serves its notebook:"
        2 -> "Two computers on this network say they serve its notebook:"
        else -> "$computers computers on this network say they serve its notebook:"
    }

    fun notMet(machine: String): String = "\"$machine\": not met before"
    fun onlyItsCode(machine: String): String = "Type only the code \"$machine\" itself is showing."
    fun notIn(part: String): String = "The linked note is not in $part."
    fun tookElsewhere(part: String, machine: String, holder: String): String =
        "It is not in $part, the part you took from $machine. It is in $holder."

    private fun looked(notebooks: Int) =
        if (notebooks == 1) "The notebook on this phone does not hold it."
        else "None of the $notebooks notebooks on this phone holds it."

    fun missingLine(notebooks: Int): String =
        "${looked(notebooks)} A sync may bring it, if it is newer than the last one."

    // The same screen after the sync asked for from it did not bring the note (REVIEW 3105).
    fun stillMissingLine(notebooks: Int, home: String): String =
        "${looked(notebooks)} The sync did not bring it. It may be in another notebook, or not on $home yet."
}

// A link the person asked to sync for, kept for that notebook's next sync to
// land on. Ten minutes covers pairing on the way; after that it is forgotten,
// so a later sync moves nobody off what they are reading.
class SyncLink {
    private var link: BurlLink? = null
    private var notebook = ""
    private var at = 0L

    fun keep(link: BurlLink, notebook: String, now: Long) {
        this.link = link
        this.notebook = notebook
        at = now
    }

    fun drop() { link = null }

    // The link, once, for the notebook it was kept for.
    fun take(notebook: String, now: Long): BurlLink? {
        if (notebook != this.notebook) return null
        val kept = link.takeIf { now - at <= KEPT_MILLIS }
        link = null
        return kept
    }

    private companion object { const val KEPT_MILLIS = 600_000L }
}
