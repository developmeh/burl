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

    // Home forgets a pair request after 5 minutes (PairRequests on home), so
    // a poll still waiting by then will never be answered.
    const val REQUEST_LIFETIME_MS = 5 * 60_000L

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
