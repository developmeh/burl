package co.burl.droid

import java.io.File

// The sync log (plan 1507, SYNCLOG; REVIEW 1671, ruled A/A/A): one entry
// for every sync, written when it ends and before anything is shown, so a
// sync that finished with nobody looking still leaves what it did.
//
// One line per entry in notebooks/<id>/sync.log, beside the copy and not in
// it (a pull replaces the copy); removing the notebook removes its folder
// and so its log. The newest `CAP` entries are kept (S3 A). Every sync gets
// an entry, including "already current", no answer, canceled and refused
// (S2 A): a missing row means the sync did not run.
//
// Pure Kotlin over java.io, so the build's JVM tests run it.
object SyncLog {
    const val FILE = "sync.log"
    const val CAP = 200

    enum class Kind { SYNCED, CURRENT, NO_ANSWER, CANCELED, REFUSED, STOPPED, FAILED }

    // A note that changed in the sync, by its title then.
    class Change(val sid: String, val title: String, val kind: String)

    // `at` (epoch milliseconds) is the entry's identity. `watched` is false
    // for a sync that ended with no Activity on screen (the screen off, or
    // the app left). `trust` is each trust change the sync brought, and
    // `trustUnread` that the levels could not be read (REVIEW 3088).
    class Entry(
        val at: Long, val kind: Kind, val title: String, val line: String,
        val home: String, val address: String, val seconds: Long,
        val sent: Int, val conflicts: Int, val changes: List<Change>, val watched: Boolean,
        val trust: List<TrustChange> = emptyList(), val trustUnread: Boolean = false,
    )

    private const val FIELD = '\t'
    private const val ITEM = '\u001e'
    private const val PART = '\u001f'

    // The trust field of an entry whose levels could not be read.
    private const val UNREAD = "?"

    private fun clean(s: String) = s.map { if (it == FIELD || it == ITEM || it == PART || it == '\n' || it == '\r') ' ' else it }.joinToString("")

    fun encode(e: Entry): String = listOf(
        e.at.toString(), e.kind.name, clean(e.title), clean(e.line), clean(e.home), clean(e.address), e.seconds.toString(),
        e.sent.toString(), e.conflicts.toString(), if (e.watched) "1" else "0",
        e.changes.joinToString(ITEM.toString()) { listOf(clean(it.sid), clean(it.title), it.kind).joinToString(PART.toString()) },
        if (e.trustUnread) UNREAD else e.trust.joinToString(ITEM.toString()) { listOf(clean(it.who), clean(it.what)).joinToString(PART.toString()) },
    ).joinToString(FIELD.toString())

    // A line that cannot be read is skipped, not fatal: the log is a
    // convenience and must never stop a sync.
    fun decode(line: String): Entry? {
        val f = line.split(FIELD)
        if (f.size < 11) return null
        val kind = Kind.values().firstOrNull { it.name == f[1] } ?: return null
        val changes = if (f[10].isEmpty()) emptyList() else f[10].split(ITEM).mapNotNull {
            val p = it.split(PART)
            if (p.size == 3) Change(p[0], p[1], p[2]) else null
        }
        // An entry written before trust was said has no twelfth field.
        val said = f.getOrNull(11) ?: ""
        val trust = if (said.isEmpty() || said == UNREAD) emptyList() else said.split(ITEM).mapNotNull {
            val p = it.split(PART)
            if (p.size == 2) TrustChange(p[0], p[1]) else null
        }
        return Entry(
            at = f[0].toLongOrNull() ?: return null, kind = kind, title = f[2], line = f[3], home = f[4], address = f[5],
            seconds = f[6].toLongOrNull() ?: 0, sent = f[7].toIntOrNull() ?: 0, conflicts = f[8].toIntOrNull() ?: 0,
            changes = changes, watched = f[9] == "1", trust = trust, trustUnread = said == UNREAD,
        )
    }

    // Adds `e`, keeps the newest CAP, and replaces the file whole so a crash
    // never leaves half a line. False when it could not be written.
    @Synchronized
    fun append(file: File, e: Entry, cap: Int = CAP): Boolean = try {
        val kept = (readLines(file) + encode(e)).takeLast(cap)
        file.parentFile?.mkdirs()
        val tmp = File(file.path + ".tmp")
        tmp.writeText(kept.joinToString("\n", postfix = "\n"))
        tmp.renameTo(file)
    } catch (t: Exception) { false }

    // Newest first.
    @Synchronized
    fun read(file: File): List<Entry> = readLines(file).mapNotNull { decode(it) }.sortedByDescending { it.at }

    private fun readLines(file: File): List<String> = try {
        if (file.exists()) file.readLines().filter { it.isNotBlank() } else emptyList()
    } catch (t: Exception) { emptyList() }

    fun find(file: File, at: Long): Entry? = read(file).firstOrNull { it.at == at }

    // --- the words ---

    // The entry for a sync that ended as `o`. `changes` is empty when the
    // tree before and after were not to hand (a sync that ended with no
    // Activity), which the line then does not claim.
    fun entryFor(at: Long, o: SyncOutcome, changes: List<Change>?, home: String, address: String, seconds: Long, watched: Boolean,
                 banner: SyncWords.Banner? = null, stopped: Boolean = false): Entry {
        val kind = when {
            stopped -> Kind.STOPPED
            o.ok && changes != null && changes.isEmpty() && o.trust.isEmpty() -> Kind.CURRENT
            o.ok -> Kind.SYNCED
            SyncWords.cancelled(o.problem) -> Kind.CANCELED
            SyncWords.unreachable(o.problem) -> Kind.NO_ANSWER
            o.refusal != null -> Kind.REFUSED
            else -> Kind.FAILED
        }
        val title: String
        val line: String
        if (o.ok) {
            val parts = mutableListOf<String>()
            if (o.sentAnswers > 0) parts += "${SyncWords.answers(o.sentAnswers)} merged"
            if (o.conflicts > 0) parts += if (o.conflicts == 1) "1 conflict waits at home" else "${o.conflicts} conflicts wait at home"
            // A sync that brought a trust change and no note brought something in.
            if (changes != null && (changes.isNotEmpty() || o.trust.isEmpty())) parts += when (changes.size) { 0 -> "nothing to bring in"; 1 -> "1 note changed"; else -> "${changes.size} notes changed" }
            if (o.trust.isNotEmpty()) parts += SyncWords.TRUST_ROW
            title = if (kind == Kind.CURRENT) "Already current" else "Synced"
            line = parts.joinToString(" · ")
        } else if (stopped) {
            title = "Stopped by Android"
            line = SyncWords.reached(home, o.sent)?.trimEnd('.')
                ?: if (o.pending == 0) "nothing was merged" else "nothing was merged · ${SyncWords.answers(o.pending)} wait on this phone"
        } else if (banner != null) {
            title = banner.title; line = banner.line
        } else {
            title = when {
                kind == Kind.CANCELED -> "Canceled"
                SyncWords.phoneTooOld(o.problem) -> SyncWords.PHONE_TOO_OLD_TITLE // REVIEW 2133 Q3
                SyncWords.stoppedHere(o.problem) -> SyncWords.STOPPED_TITLE
                else -> "Sync did not finish"
            }
            line = SyncWords.problemLine(o.problem, home).trimEnd('.')
        }
        return Entry(at, kind, title, line, home, address, seconds, o.sentAnswers, o.conflicts, changes ?: emptyList(), watched,
            o.trust, o.trustUnread)
    }

    fun clock(at: Long, zone: java.time.ZoneId = java.time.ZoneId.systemDefault()): String =
        java.time.format.DateTimeFormatter.ofPattern("HH:mm").format(java.time.Instant.ofEpochMilli(at).atZone(zone))

    // "TODAY", "YESTERDAY", then "NOV 20".
    fun day(at: Long, now: Long, zone: java.time.ZoneId = java.time.ZoneId.systemDefault()): String {
        val d = java.time.Instant.ofEpochMilli(at).atZone(zone).toLocalDate()
        val t = java.time.Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        return when (d) {
            t -> "TODAY"
            t.minusDays(1) -> "YESTERDAY"
            else -> java.time.format.DateTimeFormatter.ofPattern("MMM d", java.util.Locale.ENGLISH).format(d).uppercase(java.util.Locale.ENGLISH)
        }
    }

    // The drawer row's second line: "Last: 14:31 · 3 notes changed".
    fun last(entries: List<Entry>, zone: java.time.ZoneId = java.time.ZoneId.systemDefault()): String {
        val e = entries.firstOrNull() ?: return "No syncs yet"
        val what = when (e.changes.size) { 0 -> e.title; 1 -> "1 note changed"; else -> "${e.changes.size} notes changed" }
        return "Last: ${clock(e.at, zone)} · ${if (e.kind == Kind.SYNCED) what else e.title}"
    }
}
