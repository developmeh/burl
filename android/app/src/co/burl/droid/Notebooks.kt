package co.burl.droid

// Plan 1507, SLICE DROID-MULTI (note 1627; REVIEW 1628, Paul: M1-M6 "as
// drawn"): the phone holds several notebooks, each with its own copy and
// its own pairing under files/notebooks/<id>/, and its own preferences
// ("nb-<id>": home's address and name, the note it carries, and whether
// home stopped this phone). This file keeps the index of them and says the
// words m1, m2, m5 and m6 draw. Plain Kotlin, so the build's JVM test
// (test/NotebooksTest.kt) runs it without a phone.
//
// The phone's machine key stays one key for every notebook (PhoneKey):
// each notebook carries only its own home's link to it.
object Notebooks {
    // The index file, in the app's files directory.
    const val INDEX = "notebooks.tsv"
    // Each notebook's own directory, under the files directory: its copy
    // (COPY) and its pairing (paired.json, which the engine reads there).
    const val DIR = "notebooks"
    const val COPY = "phone.burl"
    // The preferences a notebook keeps, named for its id.
    fun prefsName(id: String) = "nb-$id"

    // One notebook, as the screens show it, read from its preferences.
    // `label` is the note it carries as the drawer shows it ("Plans ›
    // Active"), `home` home's name, `address` the base URL it pulled from,
    // a router's /n/<name>/ included, and `note` the stable id of the note
    // it carries.
    data class Notebook(val id: String, val label: String, val home: String, val address: String, val note: String?)

    // Every notebook's id, in the order they were added, and the one open.
    data class Index(val ids: List<String>, val current: String?) {
        val open: String? get() = current?.takeIf { it in ids } ?: ids.firstOrNull()
    }

    val EMPTY = Index(emptyList(), null)

    // "current\t<id>", then one id per line.
    fun format(index: Index): String = buildString {
        append("current\t").append(index.current ?: "").append('\n')
        for (id in index.ids) append(id).append('\n')
    }

    fun parse(text: String): Index {
        var current: String? = null
        val ids = mutableListOf<String>()
        for (line in text.split('\n')) {
            if (line.isEmpty()) continue
            if (line.startsWith("current\t")) { current = line.removePrefix("current\t").ifEmpty { null }; continue }
            if (ID.matches(line) && line !in ids) ids.add(line)
        }
        return Index(ids, current?.takeIf { it in ids })
    }

    // An id is a directory name, so only what nextId makes is read back.
    private val ID = Regex(Patterns.NOTEBOOK_ID)

    // A new notebook's id: "nb" and the lowest number not taken, so ids
    // stay short, ASCII and safe as a directory name whatever the label.
    fun nextId(index: Index): String =
        generateSequence(1) { it + 1 }.map { "nb$it" }.first { it !in index.ids }

    // Adding opens the new notebook (m4 then m5).
    fun add(index: Index, id: String): Index = Index(index.ids + id, id)

    fun switch(index: Index, id: String): Index = if (id in index.ids) index.copy(current = id) else index

    // m6: removing the open notebook opens the next one, or the one before
    // when it was last; removing the last returns to the first-run screen
    // (current null, no notebooks).
    fun remove(index: Index, id: String): Index {
        val at = index.ids.indexOf(id)
        if (at < 0) return index
        val left = index.ids.filterIndexed { i, _ -> i != at }
        val current = if (index.open != id && index.open in left) index.open
            else left.getOrNull(at) ?: left.lastOrNull()
        return Index(left, current)
    }

    // Today's single copy becomes the first notebook, untouched, with its
    // pairing and preferences moved beside it (m2's note). `held` says
    // files/phone.burl exists and `indexed` that an index already does:
    // the first is moved only once, before any index is written.
    const val LEGACY_ID = "nb1"
    fun migrate(held: Boolean, indexed: Boolean): Boolean = held && !indexed

    // The preference keys that move from the app's to the notebook's.
    val PER_NOTEBOOK = listOf("address", "home", "label", "note", "stopped")

    fun same(a: String, b: String) = norm(a) == norm(b)
    private fun norm(a: String) = (if (a.contains("://")) a else "http://$a").trimEnd('/')

    // --- The words ---

    // m1's drawer head: the open notebook, where it came from, and how many
    // there are ("4 ▾"), which opens m2.
    fun headCount(index: Index): String = "${index.ids.size} ▾"

    fun headLine(home: String, synced: String): String = "from $home · synced $synced"

    // m1's foot row, "This phone": paired with several homes is counted;
    // with one or none, KeyWords.drawerState says it, as before.
    fun phoneState(homes: Set<String>): String? = if (homes.size > 1) "● paired with ${homes.size} homes" else null

    // m2's card: home and the address it pulled from, without the scheme.
    fun cardWhere(n: Notebook): String = "${n.home} · ${n.address.removePrefix("http://").removePrefix("https://").trimEnd('/')}"

    enum class Pairing { PAIRED, NOT_PAIRED, STOPPED }

    // m2's pairing word and the note on the right: when it last synced, or
    // that it syncs with a code, or what waits.
    fun cardState(home: String, pairing: Pairing): String = when (pairing) {
        Pairing.PAIRED -> "paired"
        Pairing.NOT_PAIRED -> "not paired"
        Pairing.STOPPED -> "stopped by $home"
    }

    // How a sync that ended marks its card (plan 1507, phone outcomes review
    // items 2 and 7): one you stopped reads "canceled"; any other that did not
    // finish, a stop by Android included, reads "did not sync"; one that
    // finished clears the mark.
    enum class Mark { NONE, CANCELED, FAILED }

    fun mark(ok: Boolean, cancelled: Boolean, stoppedBySystem: Boolean): Mark = when {
        ok -> Mark.NONE
        cancelled && !stoppedBySystem -> Mark.CANCELED
        else -> Mark.FAILED
    }

    // `remarks`: this phone's remarks waiting too (REVIEW 1908 item 8).
    // `canceled` and `failed`: its last sync's Mark (items 2 and 7); what
    // waits still comes first, as it does after any sync.
    fun cardNote(pairing: Pairing, synced: String, pending: Int, remarks: Int = 0, canceled: Boolean = false,
                 failed: Boolean = false): String = when {
        pending > 0 && remarks > 0 -> "${if (pending == 1) "1 answer" else "$pending answers"} and " +
            "${if (remarks == 1) "1 remark" else "$remarks remarks"} wait"
        pending == 1 -> "1 answer waits"
        pending > 1 -> "$pending answers wait"
        remarks == 1 -> "1 remark waits"
        remarks > 1 -> "$remarks remarks wait"
        pairing == Pairing.NOT_PAIRED -> "code each sync"
        canceled -> "canceled · synced $synced"
        failed -> "did not sync · synced $synced"
        else -> "synced $synced"
    }

    // m5's snackbar after a switch.
    fun openedTitle(n: Notebook): String = "Opened ${n.label}"

    fun openedLine(home: String, synced: String): String = "from $home · synced $synced"

    // m6's sheet. `pending` is the answers that never reached home; with
    // none, the warning box is not drawn (null).
    fun removeTitle(n: Notebook): String = "Remove ${n.label} from this phone?"

    fun removeLine(n: Notebook): String = "Its copy is deleted from this phone. ${n.home} keeps its own notebook, untouched."

    fun removeLoss(n: Notebook, pending: Int): Pair<String, String>? = when {
        pending == 0 -> null
        pending < 0 -> "Answers here may never have reached ${n.home}." to "Removing loses them."
        pending == 1 -> "1 answer here never reached ${n.home}." to "Removing loses it."
        else -> "$pending answers here never reached ${n.home}." to "Removing loses them."
    }

    // Beside it: answers kept in the copy that were never taken or left.
    fun removeKeptLoss(kept: Int): Pair<String, String>? = when {
        // Not read, which must not read as none.
        kept < 0 -> "burl could not read whether answers are kept in this copy." to "Removing the notebook would lose them."
        kept == 0 -> null
        kept == 1 -> "1 answer kept in this copy was never taken." to "Removing the notebook loses it."
        else -> "$kept answers kept in this copy were never taken." to "Removing the notebook loses them."
    }

    fun removeKey(n: Notebook, device: String): String =
        "${n.home} still knows this phone’s key. To end that, press Stop beside $device on ${n.home}."

    // --- REVIEW 1744: the phone changes a notebook's home address ---
    // Paul, 2026-11-24, every question the recommended option: a row above
    // Remove in the card's menu (c1) opens a sheet (c2) whose Save asks the
    // new address one signed request (c3). The same home answering keeps
    // the pairing and says so (c4); another home, or nobody, saves nothing
    // (c5, c6); a notebook that is not paired saves without a check (c8).
    // The No answer banner opens the same sheet (c7, SyncWords).
    // REVIEW 2567 (Paul, 2026-12-13: "Yes, as drawn"): a new address that
    // answers that this phone is stopped saves nothing either, and the
    // sheet names the step that lets the change work.

    const val CHANGE_ROW = "Change home's address"
    const val CHECKING = "Checking…"
    const val CHANGED = "Home's address changed"
    const val ADDRESS_OTHER_WHY = "It serves another notebook there now, or this pairing was removed there."

    // An address as a card shows it: no scheme, no trailing slash.
    fun shown(address: String): String = address.removePrefix("http://").removePrefix("https://").trimEnd('/')

    private fun https(address: String) = address.trim().startsWith("https://", ignoreCase = true)

    // An address as its field shows it: an https:// one keeps its scheme,
    // since without it the phone would ask at http://.
    fun inField(address: String): String = if (https(address)) address.trimEnd('/') else shown(address)

    // What the desk says of an https:// address before anything is sent
    // (REVIEW 2916, plan 2622), or null at any other. `code` is whether a
    // code goes with it, not this phone's signature.
    fun webServerWarning(address: String, code: Boolean): String? {
        if (!https(address)) return null
        val at = address.trim().substring("https://".length).takeWhile { it !in "/?#" }.substringAfterLast('@')
        val host = if (at.startsWith("[")) at.substringBefore(']') + "]" else at.substringBefore(':')
        if (host.isEmpty() || host == "[]") return null
        val passes = "The web server at $host can read and change what passes"
        return if (code) "$passes, the code included. burl cannot check the computer behind it." else "$passes."
    }

    fun addressChecks(n: Notebook): String =
        "Checked with one signed request to the new address before it is saved. Until then the address stays ${shown(n.address)}."

    fun addressAsking(n: Notebook, typed: String): String = "Asking ${shown(typed)} for ${n.label}…"

    fun addressWaits(n: Notebook): String = "The address stays ${shown(n.address)} until it answers."

    fun addressChangedLine(n: Notebook, typed: String): String = "${n.label} syncs with ${n.home} at ${shown(typed)}. Still paired."

    fun addressOtherTitle(typed: String): String = "${shown(typed)} does not know this phone"

    fun addressStays(n: Notebook): String = "The address stays ${shown(n.address)}."

    fun addressStoppedTitle(typed: String): String = "${shown(typed)} says this phone is stopped"

    fun addressStoppedNext(n: Notebook): String = "Start this phone on ${n.home}, then change the address again."

    fun addressNoAnswerTitle(typed: String): String = "No answer from ${shown(typed)}"

    fun addressNoAnswerLine(n: Notebook): String = "Nothing changed. ${addressStays(n)}"

    // c8: nothing to sign with, so Save saves at once.
    fun addressUnpaired(n: Notebook): String =
        "${n.label} asks for a code each sync, so there is nothing to sign with. " +
            "The new address is saved without a check; the next sync tells you if it answers."

    fun addressSavedLine(n: Notebook, typed: String): String = "${n.label} syncs with ${n.home} at ${shown(typed)}."

    // Save is on for an address that is not blank and not the one it has.
    fun canChange(typed: String, n: Notebook): Boolean = typed.isNotBlank() && !same(typed.trim(), n.address)

    // What Engine.changeAddress answered: "ok:same" (the same home, the
    // record's address replaced), "ok:other" or "ok:stopped" (nothing
    // saved), or an error: the engine's "No answer from <url>: ..."
    // sentence for nobody, or its own words for anything else.
    enum class Move { SAME, OTHER, STOPPED, NO_ANSWER, FAILED }

    fun moveOutcome(answer: String): Move = when {
        answer == "ok:same" -> Move.SAME
        answer == "ok:other" -> Move.OTHER
        answer == "ok:stopped" -> Move.STOPPED
        answer.startsWith("error:No answer from") -> Move.NO_ANSWER
        else -> Move.FAILED
    }

    fun moveProblem(answer: String): String = answer.removePrefix("error:")
}
