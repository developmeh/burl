import co.burl.droid.Attestation
import co.burl.droid.KeyWords
import co.burl.droid.KeyWords.Next
import co.burl.droid.KeyWords.Tone
import java.time.Instant
import java.time.ZoneId

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. The words and decisions behind frames k1-k9
// (plan 1507, DROID-KEY, REVIEW 1625, answered 2026-11-21).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    // k1: the drawer row's state.
    check("k1, not paired", KeyWords.drawerState(null, false), "not paired" to Tone.OFF)
    check("k1, paired", KeyWords.drawerState("nixos", false), "● paired with nixos" to Tone.OK)
    check("k1, stopped", KeyWords.drawerState("nixos", true), "● stopped by nixos" to Tone.WARN)
    check("k1, stopped needs a pairing to be stopped from", KeyWords.drawerState(null, true), "not paired" to Tone.OFF)

    // k2: where the key lives, from its attestation.
    check("k2, TEE is the green box", KeyWords.levelBox(Attestation.Level.TEE).third, Tone.OK)
    check("k2, TEE's words", KeyWords.levelBox(Attestation.Level.TEE).first, "Kept in this phone’s secure hardware")
    check("k2, StrongBox is green too", KeyWords.levelBox(Attestation.Level.STRONGBOX).third, Tone.OK)
    check("k2, software is amber and says so", KeyWords.levelBox(Attestation.Level.SOFTWARE).let { it.first to it.third },
        "Kept in software on this phone" to Tone.WARN)
    check("k2, unknown is amber", KeyWords.levelBox(Attestation.Level.UNKNOWN).third, Tone.WARN)
    check("k2, since, in the phone's zone",
        KeyWords.since(Instant.parse("2026-11-21T04:58:00Z"), ZoneId.of("America/New_York")), "since Nov 20, 23:58")

    // k4 to k5/k6: what a poll's answer leads to. Home forgets a request
    // after 5 minutes (PairRequests), so a poll past that reads as expired.
    val inTime = 60_000L
    val late = 5 * 60_000L
    check("waiting", KeyWords.afterPoll("ok:waiting", inTime), Next.WAIT)
    check("accepted", KeyWords.afterPoll("ok:accepted", inTime), Next.ACCEPTED)
    check("refused", KeyWords.afterPoll("ok:refused", inTime), Next.REFUSED)
    check("still waiting at 5 minutes is expired", KeyWords.afterPoll("ok:waiting", late), Next.EXPIRED)
    check("accepted at the last moment is still accepted", KeyWords.afterPoll("ok:accepted", late), Next.ACCEPTED)
    check("an error past 5 minutes is the expiry", KeyWords.afterPoll("error:the host answered 404: no such request", late), Next.EXPIRED)
    check("an error in time is a problem to show", KeyWords.afterPoll("error:No answer from …", inTime), Next.PROBLEM)

    // k8: a stopped sync.
    check("a stopped answer is told apart", KeyWords.stopped("stopped:this machine was stopped"), true)
    check("an error is not a stop", KeyWords.stopped("error:stopped by the network"), false)
    check("k8's title", KeyWords.stoppedTitle("nixos"), "nixos no longer accepts this phone")
    check("k8's line, no answers waiting", KeyWords.stoppedLine("nixos", 0),
        "This phone’s key was stopped in nixos’s Serve panel. Nothing was sent.")
    check("k8's line, one answer", KeyWords.stoppedLine("nixos", 1),
        "This phone’s key was stopped in nixos’s Serve panel. Nothing was sent.\n\n" +
            "1 answer waits on this phone. It goes home with the first sync nixos accepts.")
    check("k8's line, three answers", KeyWords.stoppedLine("nixos", 3).substringAfter("\n\n"),
        "3 answers wait on this phone. They go home with the first sync nixos accepts.")

    if (failures > 0) { println("$failures failure(s)"); System.exit(1) }
    println("key words: all passed")
}
