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

// The words of android-link-missing.svg once every notebook is searched
// (plan 1507, LINKALL; drawn in REVIEW under 1507). True for an id no note
// has, a note in no notebook here, and a note newer than the last sync, so
// it claims none of them: it says only where it looked and what a sync can do.
object LinkWords {
    const val MISSING_TITLE = "This note is not on this phone"

    fun missingLine(notebooks: Int): String {
        val looked = if (notebooks == 1) "The notebook on this phone does not hold it."
                     else "None of the $notebooks notebooks on this phone holds it."
        return "$looked A sync may bring it, if it is newer than the last one."
    }
}
