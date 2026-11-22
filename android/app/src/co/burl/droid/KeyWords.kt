package co.burl.droid

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// The words and decisions behind frames k1-k9 (plan 1507, SLICE DROID-KEY;
// REVIEW 1625, answered by Paul on 2026-11-21: all five as recommended).
// Plain Kotlin with no Android imports, so the build's JVM test
// (test/KeyWordsTest.kt) runs it; KeyScreens draws what this says.
object KeyWords {
    // A colour by meaning; KeyScreens maps it to Palette.
    enum class Tone { OK, OFF, WARN }

    // What a pair poll leads to (k4 to k5 or k6).
    enum class Next { WAIT, ACCEPTED, REFUSED, EXPIRED, PROBLEM }

    // Home forgets a pair request after 2 minutes (PairRequests::LIFETIME,
    // pair_requests.cr:23), so a poll still waiting by then will never be
    // answered.
    const val REQUEST_LIFETIME_MS = 2 * 60_000L
    // What k4 and k6 say of it. The app said 5 minutes until LINK-A (REVIEW
    // 1672), so a poll between 2 and 5 read home's 404 as a problem.
    const val LIFETIME_WORDS = "2 minutes"

    // LINK-A (REVIEW 1672, Paul: A on L1): an add sends its pair request at
    // Connect, and a strip waits for Accept above the picker (o2) and then
    // above the new notebook (o3), instead of k4's whole screen.
    fun waitingTitle(home: String): String = "Waiting for $home to accept"

    fun waitingLine(home: String, pulled: Boolean): String =
        if (pulled) "Syncs need no code once you accept on $home" else "Accept on $home · tap for both sets of words"

    fun acceptedLine(home: String): String = "$home accepted this phone"

    // How the strip ends without a pairing: refused on home, or the request
    // ran out. Either way Pair again needs a fresh code (k6).
    fun notAccepted(home: String, refused: Boolean): String =
        if (refused) "$home refused to pair · Pair again" else "$home did not accept · Pair again"

    // o7: what a kept pairing is for, by the notebooks on this phone that
    // use it. Only one nothing uses can be forgotten, so Forget never
    // breaks a notebook.
    fun pairingUse(usedBy: List<String>): Pair<String, Tone> = when (usedBy.size) {
        0 -> "○ kept · no notebook uses it now" to Tone.OFF
        1 -> "● used by ${usedBy[0]}" to Tone.OK
        else -> "● used by ${usedBy.size} notebooks on this phone" to Tone.OK
    }

    fun canForget(usedBy: List<String>): Boolean = usedBy.isEmpty()

    const val KEPT_NOTE = "A kept pairing lets this phone add that notebook again with no Accept on home. " +
        "Forget removes it from this phone; home still lists the phone until you remove it there."

    // k1's row under "This phone". Stopped is only said of a pairing.
    fun drawerState(home: String?, stopped: Boolean): Pair<String, Tone> = when {
        home == null -> "not paired" to Tone.OFF
        stopped -> "● stopped by $home" to Tone.WARN
        else -> "● paired with $home" to Tone.OK
    }

    // k2's box: where KeyMint holds the key, read off its attestation. Green
    // only for secure hardware; anything else is amber and says so.
    fun levelBox(level: Attestation.Level): Triple<String, String, Tone> = when (level) {
        Attestation.Level.TEE -> Triple("Kept in this phone’s secure hardware",
            "The key was made inside the phone (TEE) and cannot be copied off it. burl has no export.", Tone.OK)
        Attestation.Level.STRONGBOX -> Triple("Kept in this phone’s secure hardware",
            "The key was made inside the phone (StrongBox) and cannot be copied off it. burl has no export.", Tone.OK)
        Attestation.Level.SOFTWARE -> Triple("Kept in software on this phone",
            "This phone’s Keystore says the key is not in secure hardware. burl still has no export.", Tone.WARN)
        Attestation.Level.UNKNOWN -> Triple("Where the key is kept is unknown",
            "The Keystore did not say whether the key is in secure hardware. burl has no export.", Tone.WARN)
    }

    // k2's "since Nov 20, 23:58", in the phone's own zone.
    fun since(at: Instant, zone: ZoneId): String =
        "since " + DateTimeFormatter.ofPattern("MMM d, HH:mm", Locale.US).format(at.atZone(zone))

    // `answer` is Engine.pairPoll's, `elapsedMs` how long since Pair.
    fun afterPoll(answer: String, elapsedMs: Long): Next {
        val late = elapsedMs >= REQUEST_LIFETIME_MS
        return when (answer) {
            "ok:accepted" -> Next.ACCEPTED
            "ok:refused" -> Next.REFUSED
            "ok:waiting" -> if (late) Next.EXPIRED else Next.WAIT
            else -> if (late) Next.EXPIRED else Next.PROBLEM
        }
    }

    // Engine.syncSigned's answer when home has stopped this phone (k8).
    fun stopped(answer: String): Boolean = answer.startsWith("stopped:")

    fun stoppedTitle(home: String): String = "$home no longer accepts this phone"

    fun stoppedLine(home: String, pending: Int): String {
        val said = "This phone’s key was stopped in $home’s Serve panel. Nothing was sent."
        return when {
            pending == 1 -> "$said\n\n1 answer waits on this phone. It goes home with the first sync $home accepts."
            pending > 1 -> "$said\n\n$pending answers wait on this phone. They go home with the first sync $home accepts."
            else -> said
        }
    }
}
