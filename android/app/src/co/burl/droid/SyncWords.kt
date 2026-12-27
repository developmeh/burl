package co.burl.droid

// Plan 1507, SLICE DROID-SCREENS: what a sync says while it runs and when
// it is done, as REVIEW 1588 §6 rules it (B while it runs, C when home
// does not answer): a thin strip under the bar, a snackbar when done with
// "See what" for the notes that changed, and the unreachable banner at the
// foot. Pure, so the JVM test runs it without a phone.
//
// **The words name changes, never files.** Paul wants sync to be fork
// traffic both ways (his remark on 1588 §6: "I should be able to have a
// master copy on both and keep draining forks into my phone and pushing
// forks back"), a future slice. So nothing here says "upload the notebook"
// or "replace": the phone sends its answers and brings in what changed.
object SyncWords {
    // The strip while a sync runs. Engine.sync sends first, then pulls, and
    // only the pull reports bytes, so before the first report the strip
    // says what it is sending (`waiting`, Engine.pending's count read just
    // before), and after it what was sent and how far the pull is.
    // `remarks`: this phone's remarks waiting too (REVIEW 1908 item 8).
    fun strip(waiting: Int, got: Long?, total: Long, remarks: Int = 0): String {
        val what = changes(waiting, remarks)
        val any = waiting > 0 || remarks > 0
        if (got == null) return if (any) "Sending $what…" else "Asking home what changed…"
        val sent = if (any) "Sent $what · " else ""
        val so = if (total > 0) "${mb(got)} of ${mb(total)} MB" else "${mb(got)} MB"
        return "${sent}bringing in changes, $so…"
    }

    // The strip while the send reports (FIX F1, desk test 1639): before,
    // a sync with nothing waiting said "Asking home what changed…" for the
    // 27 s its 83 MB copy took to go out. Still names changes, not files:
    // what goes out is "to home", and the bar is `fraction(done, total)`.
    fun sending(waiting: Int, done: Long, total: Long, remarks: Int = 0): String {
        val what = if (waiting > 0 || remarks > 0) changes(waiting, remarks) else "to home"
        val so = if (total > 0) "${mb(done)} of ${mb(total)} MB" else "${mb(done)} MB"
        return "Sending $what, $so…"
    }

    // How far the strip's bar is: 0 before the pull reports, and the share
    // pulled after, with a total home did not say read as unknown (0).
    fun fraction(got: Long?, total: Long): Float =
        if (got == null || total <= 0) 0f else (got.toFloat() / total).coerceIn(0f, 1f)

    // Whole megabytes under ten are shown with one decimal ("3.4"), the rest
    // whole ("31"), as 6-sync.png draws "31 of 72 MB".
    fun mb(bytes: Long): String {
        val m = bytes / (1024.0 * 1024.0)
        return if (m < 10) String.format(java.util.Locale.ROOT, "%.1f", m) else m.toLong().toString()
    }

    fun answers(n: Int): String = if (n == 1) "1 answer" else "$n answers"

    fun remarks(n: Int): String = if (n == 1) "1 remark" else "$n remarks"

    // What waits to go home: answers, remarks, or both (REVIEW 1908 item 8).
    fun changes(answers: Int, remarks: Int): String = when {
        remarks <= 0 -> answers(answers)
        answers <= 0 -> remarks(remarks)
        else -> "${answers(answers)} and ${remarks(remarks)}"
    }

    // SLEEP-3: the strip, plus what it cannot promise while Android does not
    // let burl show a notification (frame z5's note). Its own line, so the
    // step's words keep their width.
    fun openOnly(): String = "Keeps running only while burl is open."

    fun stripWith(words: String, notificationsAllowed: Boolean): String =
        if (notificationsAllowed) words else "$words\n${openOnly()}"

    // The sheet before the first sync (frame z5, buttons as drawn: Paul on
    // 1691, "Not now" and "Continue"; his wording rules are judgment, not
    // letter).
    fun notifyTitle(): String = "Let burl show sync progress?"

    fun notifyBody(): String =
        "A sync can take a minute or more. To keep going when you leave burl or the screen turns off, " +
            "Android needs burl to show a notification while it runs. It goes away when the sync ends."

    fun notifySkip(): String = "Not now"

    fun notifyContinue(): String = "Continue"

    // The snackbar's two lines: "Synced with nixos at 14:31", then "2 answers
    // merged · 3 notes changed". A conflict home queued is named, since its
    // owner settles it there.
    fun snackTitle(home: String, clock: String): String = "Synced with $home at $clock"

    fun snackLine(sent: Int, conflicts: Int, changed: Int): String {
        val parts = mutableListOf<String>()
        if (sent > 0) parts += "${answers(sent)} merged"
        if (conflicts > 0) parts += if (conflicts == 1) "1 conflict waits at home" else "$conflicts conflicts wait at home"
        parts += when (changed) { 0 -> "nothing else changed"; 1 -> "1 note changed"; else -> "$changed notes changed" }
        return parts.joinToString(" · ")
    }

    // REVIEW 3088: the snackbar's line for the trust levels a sync changed,
    // a count and no name: "1 trust change", "2 trust changes". Null at none.
    fun trustLine(n: Int): String? = when {
        n <= 0 -> null
        n == 1 -> "1 trust change"
        else -> "$n trust changes"
    }

    // The snackbar's lines under its title: `snackLine`, then the trust
    // line when there is one. A sync that brought a trust change and no
    // note does not say "nothing else changed" above it.
    fun snackLines(sent: Int, conflicts: Int, changed: Int, trust: Int): Pair<String, String?> {
        val said = trustLine(trust) ?: return Pair(snackLine(sent, conflicts, changed), null)
        if (changed > 0) return Pair(snackLine(sent, conflicts, changed), said)
        val rest = snackLine(sent, conflicts, 0).removeSuffix("nothing else changed").removeSuffix(" · ")
        return if (rest.isEmpty()) Pair(said, null) else Pair(rest, said)
    }

    // The same news where a locked phone can show it, and in the list of
    // syncs: no person, no key and no computer.
    const val TRUST_NOTICE = "trust changed, open burl to see"
    const val TRUST_ROW = "trust changed"

    // The entry's block: its heading, and where the people can be looked at.
    const val TRUST_HEADING = "TRUST CHANGED"
    const val TRUST_SEE = "See Identity on your computer."

    // The entry's line when the levels could not be read at that sync.
    const val TRUST_UNREAD = "Trust levels could not be read at this sync."

    // A note the sync brought in: new to the copy, changed in it, or gone
    // from it. `sid` opens it; a gone note has nothing to open.
    enum class Kind { NEW, CHANGED, GONE }
    data class Change(val sid: String, val title: String, val kind: Kind)

    // The notes that differ between the copy's rows before the sync and
    // after, by stable id: a row only after is new, one whose stamp moved
    // is changed, one only before is gone. New and changed come in the
    // order the tree draws them, then the gone ones in theirs.
    fun changed(before: List<TreeModel.Row>, after: List<TreeModel.Row>): List<Change> {
        val was = before.associateBy { it.sid }
        val now = after.map { it.sid }.toSet()
        val out = mutableListOf<Change>()
        for (r in after) {
            val old = was[r.sid]
            when {
                old == null -> out += Change(r.sid, r.title, Kind.NEW)
                old.updated != r.updated || old.title != r.title -> out += Change(r.sid, r.title, Kind.CHANGED)
            }
        }
        for (r in before) if (r.sid !in now) out += Change(r.sid, r.title, Kind.GONE)
        return out
    }

    // How long a banner at the foot stays before it slides away by itself
    // (FIX B2, REVIEW 1628, Paul: A). It also closes with its × or a swipe
    // down, and the chip keeps what it said until a sync gets through.
    const val BANNER_HIDE_MS = 10_000L

    // The unreachable banner, at the foot (6-sync.png, C), in
    // android-unreachable's approved words: "No answer from nixos", then
    // where it tried and for how long, that nothing was sent, and what
    // still waits on the phone (`pending` -1 when that could not be read).
    fun bannerTitle(home: String): String = "No answer from $home"

    // Whether a failed sync took anything home first (SyncOutcome.sent): the
    // answers go up before the pull. Null when nothing went.
    fun reached(home: String, sent: Int?): String? = when {
        sent == null -> null
        sent == 0 -> "Your remarks reached $home; $STAYS"
        else -> "Your answers reached $home; $STAYS"
    }
    private const val STAYS = "this copy stays as it was."

    fun bannerLine(address: String, seconds: Long, pending: Int, reached: String? = null): String =
        "$address, $seconds s. ${reached ?: "Nothing was sent."}${waits(pending)}"

    // " 2 answers wait on this phone.", or nothing when none wait.
    private fun waits(pending: Int): String = when {
        pending == 0 -> ""
        pending < 0 -> " Your answers wait on this phone."
        else -> " ${answers(pending)} wait${if (pending == 1) "s" else ""} on this phone."
    }

    // Whether a failed sync is the banner's (home did not answer), not a
    // refusal the connect screen explains (a wrong code, a different home).
    // The engine says "No answer from <url>: nothing was sent." for every
    // connection that could not be made (Serve::Client.unreachable_sentence).
    fun unreachable(problem: String?): Boolean = problem?.startsWith("No answer from") == true

    // A sync the person cancelled (FIX F1), by the engine's own sentences:
    // PhoneEngine::SEND_CANCELLED during the send, and Client::Cancelled's
    // "the pull was cancelled" during the pull. Neither is home refusing.
    const val SEND_CANCELLED = "the sync was cancelled while it was sending"
    const val PULL_CANCELLED = "the pull was cancelled"
    fun cancelled(problem: String?): Boolean =
        problem != null && (problem.startsWith(SEND_CANCELLED) || problem.startsWith(PULL_CANCELLED))

    // FIX B3 (REVIEW 1628, b3-refused-after, Paul: "Yes, as drawn"): a
    // paired phone's sync that failed gets a banner that says why, by the
    // kind home named (SyncOutcome.refusal). Only "not paired" leads to
    // pairing: at the desk (note 1625) receiving off and a copy from
    // another notebook both reached the pair screen, and Paul paired four
    // times. Stopped (k8) has its own banner, KeyWords'.
    enum class Act { TRY_AGAIN, ADD_FRESH_COPY, PAIR_AGAIN }
    enum class Why { UNREACHABLE, RECEIVE_OFF, REMOVE, NONE }
    data class Banner(val title: String, val line: String, val act: Act, val why: Why)

    fun refusalBanner(kind: String?, problem: String?, home: String, address: String, seconds: Long, pending: Int,
                      v1: Boolean = false, label: String? = null, sent: Int? = null): Banner =
        when {
            unreachable(problem) -> Banner(bannerTitle(home), bannerLine(address, seconds, pending, reached(home, sent)), Act.TRY_AGAIN, Why.UNREACHABLE)
            problem?.startsWith(SEND_CANCELLED) == true -> Banner("Sync canceled",
                "$home merged nothing.${waits(pending)}", Act.TRY_AGAIN, Why.NONE)
            problem?.startsWith(PULL_CANCELLED) == true -> Banner("Sync canceled",
                reached(home, sent) ?: "This copy stays as it was.", Act.TRY_AGAIN, Why.NONE)
            // Phone outcomes review item 5 (plan 1507, Paul 2026-11-28): the
            // open notebook's own sync cut off is not a refusal, so it does not
            // reach the fallback below; item 3's line, Sync history's title.
            cutOff(problem) -> Banner("Sync did not finish", stoppedAnswering(home) + waits(pending), Act.TRY_AGAIN, Why.NONE)
            // REVIEW 2133 Q3: this phone refused its own write, so the
            // fallback's "<home> did not take this sync" would blame home.
            phoneTooOld(problem) -> Banner(PHONE_TOO_OLD_TITLE, PHONE_TOO_OLD_LINE, Act.TRY_AGAIN, Why.NONE)
            // REVIEW 2851, 2: home's key is not signed, or home has not
            // updated, so this phone stopped before it sent anything; home
            // rejected nothing.
            stoppedHere(problem) -> Banner(STOPPED_TITLE,
                problem.orEmpty() + (reached(home, sent)?.let { " $it" } ?: "") + waits(pending), Act.TRY_AGAIN, Why.NONE)
            kind == "receive-off" -> Banner("$home is not taking changes",
                (if (servedByRouter(address)) "Tick Receiving on its Pairings page in the router window."
                 else "Its Serve panel lets no device send changes back.") + waits(pending), Act.TRY_AGAIN, Why.RECEIVE_OFF)
            kind == "no-common-root" -> Banner("$home holds another copy",
                "They share no history, so nothing can merge.${cannotReach(pending)}", Act.ADD_FRESH_COPY, Why.NONE)
            // LINK-A (REVIEW 1672, o6): a pairing made before links named a
            // notebook (ADR-0059 §4), which home now refuses. Told apart from
            // B3's by the phone's own record, which names no notebook.
            kind == "unlinked" && v1 -> Banner("$home was updated",
                "It now pairs each notebook on its own, and asks this phone to pair once more.", Act.PAIR_AGAIN, Why.NONE)
            // c7 (REVIEW 1685, C3 = A): home answered but does not take this
            // phone for this notebook. At the 2026-11-22 run that was home
            // serving another notebook at the same address, and "Not paired"
            // read as a fault here. The phone cannot tell that from a pairing
            // removed on home, so it says both, and the copy stays.
            kind == "unlinked" -> Banner("Not paired for ${label ?: "this notebook"} on $home",
                "$home answered: it serves another notebook there now, or this pairing was removed there. Your copy stays.",
                Act.PAIR_AGAIN, Why.REMOVE)
            // o5: home answered, but its router serves no notebook at this
            // path now. The pairing is kept, for when it is attached again.
            kind == "not-served" -> Banner("$home no longer serves this notebook",
                "It answered, but this notebook is not attached there now. Your copy stays.", Act.ADD_FRESH_COPY, Why.REMOVE)
            // A refusal b3 did not draw: home's own words, and Try again.
            else -> Banner("$home did not take this sync",
                "${(problem ?: "$home rejected it").trimEnd('.')}. ${reached(home, sent) ?: "Nothing was sent."}${waits(pending)}", Act.TRY_AGAIN, Why.NONE)
        }

    // c6 (REVIEW 1685): what the connect screen says when the add or a code
    // sync could not start, in words that name the fix and the machine, in
    // place of the engine's own sentence (at the 2026-11-22 run it showed
    // "unexpected end of http"). Anything not listed is shown as it was.
    // `name` is home's name, which a first connect does not know yet: then
    // the machine is "the machine at <address>", never the bare address.
    fun connectProblem(problem: String, name: String?, address: String): String {
        val known = name?.trim()?.takeIf { it.isNotEmpty() }
        val home = known ?: "the machine at ${address.substringAfter("://").substringBefore('/')}"
        val atStart = home.replaceFirstChar { it.uppercase() }
        val p = problem.lowercase()
        return when {
            "unexpected end of" in p || "connection reset" in p ->
                "$atStart answered, but not as burl: something at that address closed the connection without answering. " +
                    if (servedByRouter(address)) "On $home, open the router window, tick “Allow connections from other devices on this network (LAN)”, then Restart the service."
                    else "On $home, open burl’s Serve, tick “Allow connections from other devices”, then Start."
            // The phone's answer to a wrong or stale code is Host#admit's "a current
            // code is required"; "wrong code" is the browser session's.
            "a current code is required" in p || "wrong code" in p -> "The code changed: type the one $home shows now."
            "forking is disabled" in p -> "On $home, Serve does not share notebooks: run it from burl, not burl-backend serve."
            "no window to accept a pair" in p ->
                "$atStart serves from the command line, which cannot accept a pair: serve from burl to pair."
            // 1723 follow-up 3: the engine's "The host may not be serving." leaves out
            // the firewall, which is what a closed router port looks like from here.
            "no answer from" in p && NOT_SERVING in problem ->
                problem.replace(NOT_SERVING, "The host may not be serving, or its firewall may not let port ${portOf(address)} in.")
            else -> problem
        }
    }

    // Phone outcomes review item 3 (plan 1507, Paul 2026-11-28): a sync home
    // stopped answering partway is said in these words, not the engine's.
    // The list holds only the sentences device runs recorded: run (f) the first
    // two, run (g) the third (a home killed outright, G4 and G5). A break it
    // does not name is shown as it is. It never says "partway": a cut can
    // come at the very start of a sync (Recipes's did, in run (f)).
    val CUT_OFF = listOf("invalid http chunked content", "unexpected end of http response", "end of file reached")

    fun cutOff(problem: String?): Boolean = problem != null && problem.lowercase().let { p -> CUT_OFF.any { it in p } }

    fun stoppedAnswering(home: String): String = "$home stopped answering. This copy stays as it was."

    // REVIEW 2133 Q3 (Paul, 2026-12-05): this phone's own engine would not
    // write the copy, because a newer burl made it. These are the engine's
    // sentences for that, from backend/src/burl/write_transaction.cr:
    // UnknownSchemaRefused, NewerFileRefused, NewerFormatRefused and
    // NewerTagRefused. They are matched at the start only: when home refuses
    // for the same reason, its sentence reaches the phone as "the host
    // answered 409: ...", and that refusal is home's to explain.
    val PHONE_TOO_OLD = listOf(
        "this file's schema includes ",
        "this file was written by a NEWER burl",
        "this file is now format v",
        "a newer burl rewrote this file's notes",
    )
    const val PHONE_TOO_OLD_TITLE = "Sync not sent -- update burl on this phone"
    const val PHONE_TOO_OLD_LINE =
        "This notebook came from a newer burl. You can read it here; your changes send once this phone is updated."

    fun phoneTooOld(problem: String?): Boolean = problem != null && PHONE_TOO_OLD.any { problem.startsWith(it) }

    // REVIEW 2851, 2 (Paul, 2026-12-21): the engine's stop at a computer whose
    // key its owner has not signed (Serve::Client::SYNC_NOT_SIGNED), or that
    // has not updated (SYNC_NEEDS_UPDATE), shown as it is under its own title.
    const val STOPPED_TITLE = "Sync stopped"
    fun stoppedHere(problem: String?): Boolean = problem != null &&
        (" has not signed its key. Sign its key on " in problem ||
            (problem.startsWith("Update burl on ") && ", then sync again." in problem))

    // The line a sync outcome shows for `problem`: item 3's words for a
    // cut-off, Q3's for a copy too new for this phone, the engine's
    // sentence for anything else, "" for none.
    fun problemLine(problem: String?, home: String): String = when {
        cutOff(problem) -> stoppedAnswering(home)
        phoneTooOld(problem) -> PHONE_TOO_OLD_LINE
        else -> problem ?: ""
    }

    // Serve::Client.unreachable_sentence's last words; connectProblem widens them.
    private const val NOT_SERVING = "The host may not be serving."

    // The port an address names: a router's own default when it names none.
    private fun portOf(address: String): String =
        address.substringAfter("://").substringBefore('/').substringAfterLast(':', "")
            .takeIf { it.isNotEmpty() && it.all(Char::isDigit) } ?: if (servedByRouter(address)) "7374" else "7373"

    // "Why it might not answer": the likely causes, the last one by what serves that address.
    fun unreachableCauses(address: String): List<String> = listOf(
        "The VPN on this phone is off, or not connected.",
        "The laptop is asleep, or not on the network.",
        "Its firewall may not let port ${portOf(address)} in.",
        if (servedByRouter(address)) "The router is not running on the laptop: open the router window there and press Start the service now."
        else "burl is not serving on the laptop: open burl there and turn on Serve.",
    )

    // The banner's button and link, in b3-refused-after's words.
    fun actLabel(act: Act): String = when (act) {
        Act.TRY_AGAIN -> "Try again"
        Act.PAIR_AGAIN -> "Pair again"
        Act.ADD_FRESH_COPY -> "Add a fresh copy"
    }

    fun whyLabel(why: Why): String = when (why) {
        Why.UNREACHABLE, Why.NONE -> "Why it might not answer ›"
        Why.RECEIVE_OFF -> "What to change there ›"
        Why.REMOVE -> "Remove ›"
    }

    // c7 (REVIEW 1744): the No answer banner, and only it, offers Change
    // address beside Try again: the other banners' problems are not a wrong
    // address, so each keeps its one action.
    const val CHANGE_LABEL = "Change address"

    fun offersChange(b: Banner): Boolean = b.why == Why.UNREACHABLE

    // " 1 answer waits; it cannot reach this home.", for a copy home
    // cannot merge: the answers wait, but not for this home.
    private fun cannotReach(pending: Int): String = when {
        pending == 0 -> ""
        pending == 1 -> " 1 answer waits; it cannot reach this home."
        pending < 0 -> " Your answers wait; they cannot reach this home."
        else -> " $pending answers wait; they cannot reach this home."
    }

    // A router-served notebook (its address has /n/ in it, as Pull.kt reads it) has no Serve panel to stop: the
    // router window's Receiving tick takes effect at once.
    fun servedByRouter(address: String): Boolean = address.contains("/n/")

    // "What to change there ›" on the receiving-off banner: the steps on
    // home, in burl-ui's words for the box (FIX B4, REVIEW 1628, Paul: B).
    // Serve's box can only change while Serve is stopped.
    fun receiveHelp(home: String, address: String = ""): List<String> =
        if (servedByRouter(address)) listOf(
            "On $home, open the router window.",
            "Select the notebook and press Pairings...",
            "Tick “Let other devices send changes back” under Receiving. It takes effect at once.",
            "Then Try again here. Your answers wait on this phone until $home takes them.",
        ) else listOf(
            "On $home, open burl, then Serve.",
            "Press Stop: the boxes under it only change while Serve is stopped.",
            "Tick “Let other devices send changes back”, then press Start.",
            "Then Try again here. Your answers wait on this phone until $home takes them.",
        )
}
