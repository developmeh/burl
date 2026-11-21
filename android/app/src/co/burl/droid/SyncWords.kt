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
    fun strip(waiting: Int, got: Long?, total: Long): String {
        val answers = answers(waiting)
        if (got == null) return if (waiting > 0) "Sending $answers…" else "Asking home what changed…"
        val sent = if (waiting > 0) "Sent $answers · " else ""
        val so = if (total > 0) "${mb(got)} of ${mb(total)} MB" else "${mb(got)} MB"
        return "${sent}bringing in changes, $so…"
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

    // The unreachable banner, at the foot (6-sync.png, C), in
    // android-unreachable's approved words: "No answer from nixos", then
    // where it tried and for how long, that nothing was sent, and what
    // still waits on the phone (`pending` -1 when that could not be read).
    fun bannerTitle(home: String): String = "No answer from $home"

    fun bannerLine(address: String, seconds: Long, pending: Int): String {
        val waits = when {
            pending == 0 -> ""
            pending < 0 -> " Your answers wait on this phone."
            else -> " ${answers(pending)} wait${if (pending == 1) "s" else ""} on this phone."
        }
        return "$address, $seconds s. Nothing was sent.$waits"
    }

    // Whether a failed sync is the banner's (home did not answer), not a
    // refusal the connect screen explains (a wrong code, a different home).
    // The engine says "No answer from <url>: nothing was sent." for every
    // connection that could not be made (Serve::Client.unreachable_sentence).
    fun unreachable(problem: String?): Boolean = problem?.startsWith("No answer from") == true
}
