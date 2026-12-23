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
    enum class Next { WAIT, ACCEPTED, REFUSED, EXPIRED, PROBLEM, NOT_SIGNED }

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
    // PAIRCHECK (REVIEW 1685, C1 = A). The strip says what to find on home
    // and carries this phone's own words, the ones home's box shows, so
    // nothing has to be tapped or read off a Toast (c1). A tap shows the two
    // rows home's box shows, in the same order: this phone, then home (c2,
    // c3), so the check is "the same on both screens".
    fun waitingTitle(home: String): String = "Allow on $home if it shows"

    fun waitingLine(myWords: String): String = myWords

    fun checkTitle(home: String): String = "Check on $home"

    fun checkLead(home: String): String = "$home’s request box shows these two rows."

    fun checkRows(home: String): List<String> = listOf("THIS PHONE", home.uppercase())

    fun checkRule(home: String): String = "Allow on $home only if both rows match."

    // The strip's second line for the 3 s it stays green.
    const val ACCEPTED_SUB = "Syncs need no code now"

    // Outcomes read "<thing> <outcome>" (Paul, 1685 C4 and C5).
    const val APPROVED = "Pairing approved"

    // How the strip ends without a pairing: refused on home, or the request
    // ran out. Either way Pair again needs a fresh code (k6).
    fun notAccepted(refused: Boolean): String =
        if (refused) "Pairing rejected · Pair again" else "Pairing expired · Pair again"

    // c8 (REVIEW 1685, C3 and C5): a pairing home approved whose add never
    // pulled (the phone locked mid-add at the 2026-11-22 run). Titled by its
    // home, since it has no notebook; this line says what happened and how
    // to finish.
    fun neverAddedLine(home: String): String = "Pull did not finish · Add it again from $home"

    // F5c (plan 2622, HK6c; Paul, question 4): home accepted, but its
    // statement does not name the machine that answered. The strip is one
    // line, so its words are F4's, shortened; This phone > Pair says F4's two
    // sentences, the desk's POLL_REFUSED_HEADING and POLL_REFUSED
    // (client_pair.cr), one after the other.
    const val NOT_SIGNED_TITLE = "Pairing stopped · Pair again"

    fun notSignedLine(home: String): String = "Not the machine $home signed for. Nothing was kept."

    fun pollRefused(home: String): String =
        "Pairing stopped. Nothing was kept here. $home approved it, but the machine at this address is not one $home signed for."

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
            // Home accepted, but its statement does not name the machine that
            // answered (plan 2622, HK6c, F5c): said at once, never as an expiry.
            "ok:not-signed" -> Next.NOT_SIGNED
            "ok:waiting" -> if (late) Next.EXPIRED else Next.WAIT
            else -> if (late) Next.EXPIRED else Next.PROBLEM
        }
    }

    // Engine.syncSigned's answer when home has stopped this phone (k8).
    fun stopped(answer: String): Boolean = answer.startsWith("stopped:")

    fun stoppedTitle(home: String): String = "$home no longer accepts this phone"

    // The same test as SyncWords.servedByRouter, a second copy because the key words are compiled and tested
    // without SyncWords (android/flake-module.nix, "key words"); KeyWordsTest holds both ends of it.
    private fun viaRouter(address: String): Boolean = address.contains("/n/")

    // `address` is the one the phone syncs with: a router's has /n/ in it, and its Stop is on the notebook's
    // Pairings page in the router window, not in a Serve panel.
    // `sent` is SyncWords.reached's sentence when the answers went up first.
    fun stoppedLine(home: String, pending: Int, address: String = "", sent: String? = null): String {
        val where = if (viaRouter(address)) "router window" else "Serve panel"
        val said = "This phone’s key was stopped in $home’s $where. ${sent ?: "Nothing was sent."}"
        return when {
            pending == 1 -> "$said\n\n1 answer waits on this phone. It goes home with the first sync $home accepts."
            pending > 1 -> "$said\n\n$pending answers wait on this phone. They go home with the first sync $home accepts."
            else -> said
        }
    }

    // "What stopped means": the three lines of k8's help sheet.
    fun stoppedHelpLines(home: String, name: String, address: String = ""): List<String> =
        if (viaRouter(address)) listOf(
            "Someone pressed Stop beside $name on the notebook’s Pairings page in $home’s router window.",
            "Until Start is pressed there, $home does not allow this phone’s syncs. Nothing is lost: answers wait here.",
            "Only $home can start it again: open the router window there, press Pairings..., and press Start beside $name.",
        ) else listOf(
            "Someone pressed Stop beside $name in $home’s Serve panel.",
            "Until Start is pressed there, $home does not allow this phone’s syncs. Nothing is lost: answers wait here.",
            "Only $home can start it again: open burl there, then Serve, and press Start beside $name.",
        )

    // The word check (plan 2583, PF10; REVIEW 2558 item 4, Paul: B). Before
    // anything is sent, the person types one of home's five words, read off
    // home's own screen. The engine picks which, and compares it.

    private val ORDINALS = listOf("first", "second", "third", "fourth", "fifth")

    fun checkTitleFor(home: String): String = "Check $home’s words"

    // Where home shows its words: the router window, or burl's Serve panel.
    // Pair names home's key (f3); the add does not (f2r).
    fun checkLead(home: String, address: String, fingerprint: String? = null): String {
        val who = if (fingerprint != null) "$home (${shortFingerprint(fingerprint)})" else home
        val where = if (viaRouter(address)) "router window" else "Serve panel"
        return "$who answered at this address. Its $where shows its words beside the code."
    }

    // `position` is 1 to 5, as the engine sends it.
    fun checkLabel(position: Int): String = "Type its ${ORDINALS.getOrElse(position - 1) { "number $position" }} word"

    const val PAIR_CHECK_NOTE = "Nothing is sent until the word matches."
    const val ADD_CHECK_NOTE = "Nothing is pulled and no pairing is asked for until the word matches."

    // What Engine.pairSend's answer means. "ok:sent": the word matched and
    // the request went. Any other "ok:": the word was not home's, and nothing
    // was sent; Pair and the add both stop there. Anything else: the word
    // matched and the request failed, and the answer says why.
    enum class Sent { SENT, WRONG_WORD, FAILED }

    fun afterSend(answer: String): Sent = when {
        answer == "ok:sent" -> Sent.SENT
        answer.startsWith("ok:") -> Sent.WRONG_WORD
        else -> Sent.FAILED
    }

    // Whether Pair keeps the address it was given as the notebook's: only
    // once home's word matched and the request went (REVIEW 2611 N1), as
    // home's host key is kept then and not before.
    fun keepsAddress(sent: Sent): Boolean = sent == Sent.SENT

    // Whether an add goes on to the pick once the word was typed: only when
    // it matched and the request went. A request that failed stops the add
    // with its own sentence, so nothing is pinned or pulled from that
    // machine (plan 2622, HK6c, Q2).
    fun addGoesOn(sent: Sent): Boolean = sent == Sent.SENT

    // What an add does once Connect has answered (PF11; REVIEW 2558 item 9,
    // and security-coordinator's ruling on a home that sends no check).
    enum class AddNext { PULL, CHECK, STOP }

    // From Engine.connect's answer. `kept`: this phone keeps a pairing for
    // the notebook home serves, and nothing is asked. `hasKey` false: the
    // phone cannot sign, and nothing is asked. `problem`: home cannot pair
    // at all (identity off), and the add pulls unpaired, as before. `stop`:
    // home pairs but shows no words to check, or a computer met for the
    // first time has not updated (plan 2622, HK6c, F5a): nothing is pulled,
    // whatever else the answer says, with no key too.
    // Otherwise the word in `check` is asked for, and with none the add
    // stops too, so no home is pulled from by leaving the check out.
    fun addNext(kept: Boolean, hasKey: Boolean, check: Int?, problem: String?, stop: String?): AddNext = when {
        stop != null -> AddNext.STOP
        kept || !hasKey || problem != null -> AddNext.PULL
        check != null && check in 1..5 -> AddNext.CHECK
        else -> AddNext.STOP
    }

    // Whether the add reads home's titles straight after Connect: only when
    // there is no word to check. With one, titles wait until it matches
    // (REVIEW 2611 N1b, Paul: "Read titles after the word matches"), so
    // until then home has seen the code on /host and /pair alone.
    fun titlesAtConnect(next: AddNext): Boolean = next == AddNext.PULL

    // The steps under a found notebook's code boxes (f2r, step 2): the
    // check first, then today's three.
    fun addSteps(machine: String, title: String): List<String> = listOf(
        "Check ${machine.ifEmpty { "home" }}’s words.",
        "Pick the note to carry.",
        "The phone pulls it as a new notebook.",
        "It asks $title to pair.")

    // A word that did not match: the code screen again, with this above
    // the code boxes. `add` is an add's check, where nothing was pulled.
    fun checkStopped(home: String, add: Boolean): String =
        (if (add) "Add stopped. Nothing was pulled." else "Pairing stopped. Nothing was sent.") +
            " The words at this address are not $home’s. Check the address on $home’s screen, then type its code again."

    // "SHA256:ZW56…gVgE" or "v2:Q8rT1mZk…nB2E", as the frames shorten a
    // fingerprint, the same in Pair's check lead and the pick line (plan
    // 2622, HK6c, Q4).
    fun shortFingerprint(fingerprint: String): String =
        if (fingerprint.length > 20) fingerprint.take(11) + "…" + fingerprint.takeLast(4) else fingerprint

    // Engine.pairAsk's answer, "<name>\t<words>\t<n>\t<fingerprint>":
    // home's name, its words, which word to ask for, and its key.
    data class Asked(val home: String, val words: String, val check: Int?, val fingerprint: String?)

    fun asked(answer: String): Asked {
        val f = answer.split('\t')
        return Asked(f[0], f.getOrElse(1) { "" }, f.getOrNull(2)?.toIntOrNull()?.takeIf { it in 1..5 },
            f.getOrNull(3)?.ifEmpty { null })
    }

    // The pick screen's lines above the tree: home's name and home's own
    // five words, the ones it shows beside its code (REVIEW 2558 item 5,
    // Paul: "Home's own words, in place of host words"). `words` is null
    // when the phone never met home's key (a home that cannot pair), and
    // then the line is a fingerprint, shortened: `keyFingerprint`, the new
    // key's, when the computer offered one, and otherwise `fingerprint`, the
    // old key's, which the pull pinned (plan 2622, HK6c, F5d).
    fun pinnedLines(home: String, words: String?, fingerprint: String, keyFingerprint: String?): List<String> {
        return if (words != null) listOf("Home is $home, pinned. Its words:", words)
        else listOf("Home is $home · ${shortFingerprint(keyFingerprint ?: fingerprint)}, pinned")
    }

    // Under the pair screen's code boxes: where home shows the code, by the address typed so far. With nothing typed
    // yet it cannot know, so it names both places.
    fun codeHint(address: String): String =
        "Six digits that change every 30 s, shown " + when {
            address.isBlank() -> "in home’s Serve panel after Show a code, or on the notebook’s Pairings page in the router window."
            viaRouter(address) -> "on the notebook’s Pairings page in the router window."
            else -> "in home’s Serve panel after Show a code."
        }
}
