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
// - trust: each person or agent whose trust level the sync changed in this
//   copy, in the computer's words (REVIEW 3088). Empty when none did, and
//   for a notebook this phone is not paired for.
// - trustUnread: the levels could not be read at this sync.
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
    val trust: List<TrustChange> = emptyList(),
    val trustUnread: Boolean = false,
) {
    val ok: Boolean get() = problem == null

    companion object {
        // `raw` is Engine.sync's answer: "ok:" and tab-separated fields
        // (answers, import id, conflicts, retired, copy id, then how many
        // trust levels changed, or "?", and who and what for each), or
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
            val trust = trustIn(f)
            return SyncOutcome(
                sentAnswers = f.getOrNull(0)?.toIntOrNull() ?: 0,
                importId = f.getOrNull(1)?.ifEmpty { null },
                conflicts = f.getOrNull(2)?.toIntOrNull() ?: 0,
                pending = 0,
                problem = null,
                trust = trust ?: emptyList(),
                trustUnread = trust == null,
            )
        }

        // The trust changes in a sync's fields, null when they could not
        // be read: the engine said so, or the count and the rows disagree.
        // An engine that says nothing of trust reads as none.
        private fun trustIn(f: List<String>): List<TrustChange>? {
            val said = f.getOrNull(5) ?: return emptyList()
            val n = said.toIntOrNull() ?: return null
            if (n < 0 || f.size != 6 + 2 * n) return null
            return (0 until n).map { TrustChange(f[6 + 2 * it], f[7 + 2 * it]) }
        }

        // What a failed sync's answer ends in when its answers went up first
        // (libburl's BurlJni.answer).
        private const val SENT = "\tsent="

        // The clause an engine's sentence ends in for a sync that sent
        // nothing, false once the answers have gone up.
        private val NOT_SENT = Regex(Patterns.NOT_SENT)

        fun sentIn(answer: String): Int? =
            if (answer.startsWith("ok:") || SENT !in answer) null else answer.substringAfterLast(SENT).toIntOrNull()

        // Engine.pending's answer as a count. One that cannot be read is
        // -1, which the screens show as "some answers".
        fun count(raw: String): Int =
            if (raw.startsWith("ok:")) raw.removePrefix("ok:").toIntOrNull() ?: -1 else -1
    }
}

// One trust change a sync brought: who (`"Dana" wn3N...HHg`), and what
// changed (`trusted by studio-mac`), as the engine words them.
data class TrustChange(val who: String, val what: String)
