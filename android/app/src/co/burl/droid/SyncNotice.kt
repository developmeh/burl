package co.burl.droid

// The words of the sync's notifications (plan 1507, SLEEP-2; REVIEW 1691
// frames z1-z3), kept free of Android types so the build's JVM tests read
// them. SyncJob turns a Card into a Notification.
object SyncNotice {
    // `progress` is 0-100, or null when the bar has nothing to say yet.
    class Card(val title: String, val text: String, val progress: Int?)

    // z1: while a sync you started runs. The line is the in-app strip's,
    // so the two never disagree.
    fun ongoing(note: String, waiting: Int, got: Long?, total: Long, sent: Long?, sendTotal: Long): Card {
        if (got == null && sent != null) {
            return Card("Syncing $note", SyncWords.sending(waiting, sent, sendTotal), pct(SyncWords.fraction(sent, sendTotal)))
        }
        return Card("Syncing $note", SyncWords.strip(waiting, got, total), pct(SyncWords.fraction(got, total)))
    }

    // z2: when it ends with nobody looking. The snackbar's words, minus the
    // count of notes changed, which only the Activity (holding the tree from
    // before) can say; tapping opens the app, where the snackbar's detail is.
    fun result(note: String, o: SyncOutcome, home: String): Card {
        if (o.ok) {
            val parts = mutableListOf<String>()
            if (o.sentAnswers > 0) parts += "${SyncWords.answers(o.sentAnswers)} merged"
            if (o.conflicts > 0) parts += if (o.conflicts == 1) "1 conflict waits at home" else "${o.conflicts} conflicts wait at home"
            // REVIEW 3088: a trust change is said with no name in it, and
            // never beside "Up to date".
            if (o.trust.isNotEmpty()) parts += SyncWords.TRUST_NOTICE
            val line = parts.joinToString(" · ").replaceFirstChar { it.uppercase() }
            return Card("Synced $note", if (parts.isEmpty()) "Up to date" else line, null)
        }
        if (SyncWords.cancelled(o.problem)) return Card("Sync canceled", "$note: ${SyncWords.reached(home, o.sent) ?: "nothing was merged; your answers are still waiting."}", null)
        val waits = when (o.pending) {
            0 -> ""
            1 -> " 1 answer waits on this phone."
            -1 -> " Your answers wait on this phone."
            else -> " ${o.pending} answers wait on this phone."
        }
        return Card(if (SyncWords.stoppedHere(o.problem)) SyncWords.STOPPED_TITLE else "Sync did not finish", "$note: ${SyncWords.problemLine(o.problem, home).trimEnd('.')}.$waits", null)
    }

    // z3: when Android ends the job. Said in plain words; nothing retries.
    fun stopped(note: String, seconds: Long, got: Long?, total: Long, sent: Long?, sendTotal: Long): Card {
        val after = if (seconds >= 60) "${seconds / 60} min" else "$seconds s"
        val done = got ?: sent
        val of = if (got != null) total else sendTotal
        val bytes = when {
            done == null -> ""
            of > 0 -> ", ${SyncWords.mb(done)} of ${SyncWords.mb(of)} MB"
            else -> ", ${SyncWords.mb(done)} MB"
        }
        return Card("Sync stopped by Android", "$note: stopped after $after$bytes. Nothing was merged; your answers are still waiting.", null)
    }

    private fun pct(f: Float): Int? = if (f <= 0f) null else (f * 100).toInt().coerceIn(0, 100)
}
