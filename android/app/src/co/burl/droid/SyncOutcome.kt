package co.burl.droid

// What one sync did, in one value the screens draw from (plan 1507,
// DROID-QUEUE; android-sync-done.svg and android-unreachable.svg are
// DROID-SCREENS' frames over it).
//
// - sentAnswers: answers this sync took home. 0 when none were waiting.
// - importId: home's import id for the send, null when home had nothing
//   to do or nothing was sent.
// - conflicts: conflicts home queued for its owner to settle there.
// - pending: answers still waiting on this phone after the sync. 0 after
//   a sync that worked; after one that failed, every answer that waited.
// - problem: why the sync failed, in the engine's words, or null.
// - sent: on a sync that failed, how many answers had gone up before it did
//   (0 when only remarks had), or null when nothing had.
// - refusal: the kind home named when it refused a signed sync
//   ("unlinked", "receive-off", "no-common-root"; FIX B3, REVIEW 1628), or
//   null when it named none or the sync never reached home.
//
// A sync that failed pulled nothing, so the copy stays as it was. Its answers
// still wait unless `sent` says they went up first.
data class SyncOutcome(
    val sentAnswers: Int,
    val importId: String?,
    val conflicts: Int,
    val pending: Int,
    val problem: String?,
    val refusal: String? = null,
    val sent: Int? = null,
) {
    val ok: Boolean get() = problem == null

    companion object {
        // `raw` is Engine.sync's answer: "ok:" and five tab-separated
        // fields (answers, import id, conflicts, retired, copy id), or
        // "error:" and a sentence, or "refused:", a kind, a tab and home's
        // sentence. `pending` is Engine.pending's count, read after a
        // failure.
        fun parse(answer: String, pending: Int = 0): SyncOutcome {
            val sent = sentIn(answer)
            val raw = if (sent == null) answer else NOT_SENT.replace(answer.substringBeforeLast(SENT), "")
            if (raw.startsWith("refused:")) {
                val parts = raw.removePrefix("refused:").split('\t', limit = 2)
                return SyncOutcome(0, null, 0, pending, parts.getOrElse(1) { "" }, parts[0], sent)
            }
            if (!raw.startsWith("ok:")) {
                return SyncOutcome(0, null, 0, pending, raw.removePrefix("error:"), sent = sent)
            }
            val f = raw.removePrefix("ok:").split('\t')
            return SyncOutcome(
                sentAnswers = f.getOrNull(0)?.toIntOrNull() ?: 0,
                importId = f.getOrNull(1)?.ifEmpty { null },
                conflicts = f.getOrNull(2)?.toIntOrNull() ?: 0,
                pending = 0,
                problem = null,
            )
        }

        // What a failed sync's answer ends in when its answers went up first
        // (libburl's BurlJni.answer).
        private const val SENT = "\tsent="

        // The clause an engine's sentence ends in for a sync that sent
        // nothing, false once the answers have gone up.
        private val NOT_SENT = Regex(":? nothing was sent( or fetched)?(?=\\.)|(?<=\\.) Nothing was sent( or fetched)?\\.")

        fun sentIn(answer: String): Int? =
            if (answer.startsWith("ok:") || SENT !in answer) null else answer.substringAfterLast(SENT).toIntOrNull()

        // Engine.pending's answer as a count. One that cannot be read is
        // -1, which the screens show as "some answers".
        fun count(raw: String): Int =
            if (raw.startsWith("ok:")) raw.removePrefix("ok:").toIntOrNull() ?: -1 else -1
    }
}
