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
    // after 2 minutes (PairRequests::LIFETIME), so a poll past that reads
    // as expired. LINK-A (REVIEW 1672): the app said 5 minutes until then,
    // so a poll between 2 and 5 read home's 404 as a problem to show.
    val inTime = 60_000L
    val late = 2 * 60_000L
    check("waiting", KeyWords.afterPoll("ok:waiting", inTime), Next.WAIT)
    check("accepted", KeyWords.afterPoll("ok:accepted", inTime), Next.ACCEPTED)
    check("refused", KeyWords.afterPoll("ok:refused", inTime), Next.REFUSED)
    check("still waiting at 2 minutes is expired", KeyWords.afterPoll("ok:waiting", late), Next.EXPIRED)
    check("accepted at the last moment is still accepted", KeyWords.afterPoll("ok:accepted", late), Next.ACCEPTED)
    check("an error past 2 minutes is the expiry", KeyWords.afterPoll("error:the host answered 404: no such request", late), Next.EXPIRED)
    check("an error in time is a problem to show", KeyWords.afterPoll("error:No answer from …", inTime), Next.PROBLEM)
    check("k4 says home's lifetime", KeyWords.LIFETIME_WORDS, "2 minutes")
    // Plan 2622, HK6c (F5c): home accepted, but its statement does not name
    // the machine that answered. The engine says so at once, and it is
    // never read as a problem to poll through or as an expiry.
    check("not signed, in time", KeyWords.afterPoll("ok:not-signed", inTime), Next.NOT_SIGNED)
    check("not signed, past 2 minutes is still not signed", KeyWords.afterPoll("ok:not-signed", late), Next.NOT_SIGNED)
    check("F5c, the strip's title", KeyWords.NOT_SIGNED_TITLE, "Pairing stopped · Pair again")
    check("F5c, the strip's line", KeyWords.notSignedLine("nixos"), "Not the machine nixos signed for. Nothing was kept.")
    check("F5c, This phone > Pair says F4's two sentences",
        KeyWords.pollRefused("nixos"),
        "Pairing stopped. Nothing was kept here. nixos approved it, but the machine at this address is not one nixos signed for.")

    // LINK-A's strip (o2, o3) and kept pairings (o7), REVIEW 1672.
    // PAIRCHECK (REVIEW 1685, C1 = A): the strip carries this phone's own
    // words, before and after the pull (c1), and a tap shows the same two
    // rows home's box shows, in the same order (c2, c3).
    val me = "copper · meadow · tiger · lantern · oak"
    check("c1's title", KeyWords.waitingTitle("Desk"), "Allow on Desk if it shows")
    check("c1's line is this phone's words, before and after the pull", KeyWords.waitingLine(me), me)
    check("c2's title", KeyWords.checkTitle("Desk"), "Check on Desk")
    check("c2's lead", KeyWords.checkLead("Desk"), "Desk’s request box shows these two rows.")
    check("c2's rows, the phone first", KeyWords.checkRows("Desk"), listOf("THIS PHONE", "DESK"))
    check("c2's rule", KeyWords.checkRule("Desk"), "Allow on Desk only if both rows match.")
    check("an accepted strip's line", KeyWords.ACCEPTED_SUB, "Syncs need no code now")
    check("approved (1685 C5)", KeyWords.APPROVED, "Pairing approved")
    check("expired", KeyWords.notAccepted(refused = false), "Pairing expired · Pair again")
    // Paul on 1685 C4/C5: buttons are present-tense actions, outcomes read "<thing> <outcome>".
    check("rejected", KeyWords.notAccepted(refused = true), "Pairing rejected · Pair again")
    // c8 (REVIEW 1685, C3 = A): a pairing whose add never pulled says what it is.
    check("c8's line", KeyWords.neverAddedLine("Desk"), "Pull did not finish · Add it again from Desk")
    check("o7, kept by nothing", KeyWords.pairingUse(emptyList()), "○ kept · no notebook uses it now" to Tone.OFF)
    check("o7, one notebook", KeyWords.pairingUse(listOf("Recipes")), "● used by Recipes" to Tone.OK)
    check("o7, two", KeyWords.pairingUse(listOf("Plans", "Plans › Active")), "● used by 2 notebooks on this phone" to Tone.OK)
    check("o7, Forget only when nothing uses it", KeyWords.canForget(emptyList()) to KeyWords.canForget(listOf("Recipes")), true to false)

    // k8: a stopped sync.
    check("a stopped answer is told apart", KeyWords.stopped("stopped:this machine was stopped"), true)
    check("an error is not a stop", KeyWords.stopped("error:stopped by the network"), false)
    check("k8's title", KeyWords.stoppedTitle("nixos"), "nixos no longer accepts this phone")
    check("k8's line, no answers waiting", KeyWords.stoppedLine("nixos", 0),
        "This phone’s key was stopped in nixos’s Serve panel. Nothing was sent.")
    check("k8's line when the answers went up first", KeyWords.stoppedLine("nixos", 0, sent = "Your answers reached nixos; this copy stays as it was."),
        "This phone’s key was stopped in nixos’s Serve panel. Your answers reached nixos; this copy stays as it was.")
    check("k8's line, one answer", KeyWords.stoppedLine("nixos", 1),
        "This phone’s key was stopped in nixos’s Serve panel. Nothing was sent.\n\n" +
            "1 answer waits on this phone. It goes home with the first sync nixos accepts.")
    // The same stop on a router-served notebook (its address has /n/ in it): Stop is beside the key on the
    // notebook's Pairings page in the router window, not in a Serve panel.
    val routerAddress = "http://127.0.0.1:7374/n/garden/"
    check("k8's line on a router", KeyWords.stoppedLine("nixos", 0, routerAddress),
        "This phone’s key was stopped in nixos’s router window. Nothing was sent.")
    check("k8's line on a Serve panel is as it was", KeyWords.stoppedLine("nixos", 0, "http://h:7373"),
        KeyWords.stoppedLine("nixos", 0))
    check("k8's sheet on a router names the Pairings page and no Serve",
        KeyWords.stoppedHelpLines("nixos", "Galaxy S24", routerAddress).let { lines ->
            lines.any { it.contains("Pairings page in nixos’s router window") } && lines.none { it.contains("Serve") } }, true)
    check("k8's sheet on a Serve panel is as it was", KeyWords.stoppedHelpLines("nixos", "Galaxy S24", "http://h:7373"),
        listOf(
            "Someone pressed Stop beside Galaxy S24 in nixos’s Serve panel.",
            "Until Start is pressed there, nixos does not allow this phone’s syncs. Nothing is lost: answers wait here.",
            "Only nixos can start it again: open burl there, then Serve, and press Start beside Galaxy S24.",
        ))
    check("the pair screen's code hint, router", KeyWords.codeHint(routerAddress),
        "Six digits that change every 30 s, shown on the notebook’s Pairings page in the router window.")
    check("the pair screen's code hint, Serve", KeyWords.codeHint("http://h:7373"),
        "Six digits that change every 30 s, shown in home’s Serve panel after Show a code.")
    check("the pair screen's code hint with no address yet names both places", KeyWords.codeHint(""),
        "Six digits that change every 30 s, shown in home’s Serve panel after Show a code, or on the notebook’s Pairings page in the router window.")
    check("a blank-looking address names both places too", KeyWords.codeHint("  "), KeyWords.codeHint(""))
    check("typing a router path after a host changes the hint from the Serve one to the router's",
        listOf(KeyWords.codeHint("h:7374"), KeyWords.codeHint("http://h:7374/n/work/")),
        listOf("Six digits that change every 30 s, shown in home’s Serve panel after Show a code.",
            "Six digits that change every 30 s, shown on the notebook’s Pairings page in the router window."))
    check("k8's line, three answers", KeyWords.stoppedLine("nixos", 3).substringAfter("\n\n"),
        "3 answers wait on this phone. They go home with the first sync nixos accepts.")

    // The pick screen's pin lines: home's own five words, the ones it shows
    // beside its code (REVIEW 2558 item 5), on a line of their own. With no
    // words, the shortened fingerprint the screen showed before.
    val hostFp = "SHA256:wYod2nshfFPrQm1RfatsNJz4Yh03zk81lmPCFT1y6Ak"
    check("pick, home's words under the pin line",
        KeyWords.pinnedLines("nixos", "maple . river . quartz . lantern . fig", hostFp, null),
        listOf("Home is nixos, pinned. Its words:", "maple . river . quartz . lantern . fig"))
    check("pick, no words falls back to the shortened fingerprint",
        KeyWords.pinnedLines("nixos", null, hostFp, null), listOf("Home is nixos · SHA256:wYod…y6Ak, pinned"))
    // Plan 2622, HK6c (F5d): the fallback names the new key when the
    // computer offered one, cut the same way, and the old key otherwise.
    // The choice is made here, so the pick screen only passes both.
    val newFp = "v2:Q8rT1mZkPq3sWx7Yb2Nc5Dv9Fg4Hj6Kl8Mn0pnB2E"
    check("pick, the fallback with the new key",
        KeyWords.pinnedLines("nixos", null, hostFp, newFp), listOf("Home is nixos · v2:Q8rT1mZk…nB2E, pinned"))
    check("pick, home's words still win over the new key",
        KeyWords.pinnedLines("nixos", "maple . river . quartz . lantern . fig", hostFp, newFp).first(),
        "Home is nixos, pinned. Its words:")
    // Q4: Pair's check lead and the pick line cut a fingerprint alike.
    check("one shortening for both", KeyWords.shortFingerprint(hostFp), "SHA256:wYod…y6Ak")

    // PF10 (plan 2583; REVIEW 2558 item 4, B): Pair asks for one of home's
    // words before anything is sent. Frame f3-phone-today-and-check.
    val homeFp = "SHA256:ZW56kQh0bE3pY2c1Xn9rL8sT4uVwAaB7dC6eF5gVgE"
    val routerAt = "http://192.168.1.95:7374/n/recipes/"
    check("check, title", KeyWords.checkTitleFor("media-nuc"), "Check media-nuc’s words")
    check("check, Pair's lead names home's key and the router window",
        KeyWords.checkLead("media-nuc", routerAt, homeFp),
        "media-nuc (SHA256:ZW56…gVgE) answered at this address. Its router window shows its words beside the code.")
    check("check, a Serve home's lead names the Serve panel",
        KeyWords.checkLead("nixos", "http://192.168.1.42:7373", homeFp),
        "nixos (SHA256:ZW56…gVgE) answered at this address. Its Serve panel shows its words beside the code.")
    check("check, the add's lead names no key",
        KeyWords.checkLead("media-nuc", routerAt),
        "media-nuc answered at this address. Its router window shows its words beside the code.")
    check("check, the word asked for", KeyWords.checkLabel(3), "Type its third word")
    check("check, first and fifth", listOf(KeyWords.checkLabel(1), KeyWords.checkLabel(5)),
        listOf("Type its first word", "Type its fifth word"))
    check("check, Pair's note", KeyWords.PAIR_CHECK_NOTE, "Nothing is sent until the word matches.")
    check("check, a wrong word stops Pair",
        KeyWords.checkStopped("media-nuc", add = false),
        "Pairing stopped. Nothing was sent. The words at this address are not media-nuc’s. " +
            "Check the address on media-nuc’s screen, then type its code again.")
    check("pairAsk's answer, all four fields",
        KeyWords.asked("media-nuc\texpose . machine . warrior . list . water\t3\t$homeFp"),
        KeyWords.Asked("media-nuc", "expose . machine . warrior . list . water", 3, homeFp))
    check("pairAsk's answer, a position out of range asks for nothing",
        KeyWords.asked("media-nuc\tw\t9\t$homeFp").check, null)
    // PF11 (REVIEW 2558 item 9): the add's Connect, then the check. Each
    // way through is pinned apart: kept, no key and a home that cannot pair
    // pull as before; a word to check is asked for; a home that pairs but
    // sends no check stops with nothing pulled.
    val headless = "this serve has no window to accept a pair on: pair with burl open on that machine"
    check("add, a kept pairing pulls with no check",
        KeyWords.addNext(kept = true, hasKey = true, check = null, problem = null, stop = null), KeyWords.AddNext.PULL)
    check("add, no key pulls with no check",
        KeyWords.addNext(kept = false, hasKey = false, check = null, problem = null, stop = null), KeyWords.AddNext.PULL)
    check("add, a home that cannot pair (409) pulls unpaired",
        KeyWords.addNext(kept = false, hasKey = true, check = null, problem = "pairing is off on that home", stop = null),
        KeyWords.AddNext.PULL)
    check("add, a word to check is asked for",
        KeyWords.addNext(kept = false, hasKey = true, check = 3, problem = null, stop = null), KeyWords.AddNext.CHECK)
    check("add, a home with no check stops",
        KeyWords.addNext(kept = false, hasKey = true, check = null, problem = null, stop = headless), KeyWords.AddNext.STOP)
    check("add, no check and no stop from the engine stops too",
        KeyWords.addNext(kept = false, hasKey = true, check = null, problem = null, stop = null), KeyWords.AddNext.STOP)
    check("add, a position out of range stops",
        KeyWords.addNext(kept = false, hasKey = true, check = 0, problem = null, stop = null), KeyWords.AddNext.STOP)
    // Plan 2622, HK6c (F5a): a computer met for the first time that has not
    // updated stops the add whatever else the answer says, with no key too.
    val older = "Update burl on nixos, then add it again."
    check("add, an older computer stops a phone with no key",
        KeyWords.addNext(kept = false, hasKey = false, check = null, problem = null, stop = older), KeyWords.AddNext.STOP)
    check("add, an older computer stops a phone with a key",
        KeyWords.addNext(kept = false, hasKey = true, check = null, problem = null, stop = older), KeyWords.AddNext.STOP)
    check("add, an older second computer stops a kept pairing's add",
        KeyWords.addNext(kept = true, hasKey = true, check = null, problem = null,
            stop = "Update burl on laptop, then connect again."), KeyWords.AddNext.STOP)
    // REVIEW 2611 N1b: titles wait for the word when there is one to check.
    check("add, titles are read at Connect when no word is asked for", KeyWords.titlesAtConnect(KeyWords.AddNext.PULL), true)
    check("add, titles wait for the word", KeyWords.titlesAtConnect(KeyWords.AddNext.CHECK), false)
    check("add, a stopped add reads no titles", KeyWords.titlesAtConnect(KeyWords.AddNext.STOP), false)
    check("add, the check's note", KeyWords.ADD_CHECK_NOTE,
        "Nothing is pulled and no pairing is asked for until the word matches.")
    check("add, a wrong word stops the add",
        KeyWords.checkStopped("media-nuc", add = true),
        "Add stopped. Nothing was pulled. The words at this address are not media-nuc’s. " +
            "Check the address on media-nuc’s screen, then type its code again.")
    check("add, the steps under a found notebook's code", KeyWords.addSteps("media-nuc", "Recipes"),
        listOf("Check media-nuc’s words.", "Pick the note to carry.", "The phone pulls it as a new notebook.",
            "It asks Recipes to pair."))
    check("add, the steps for an advert with no machine name", KeyWords.addSteps("", "Recipes").first(),
        "Check home’s words.")
    // PF11b: what Engine.pairSend's answer means, for Pair and the add alike.
    check("send, the word matched and the request went", KeyWords.afterSend("ok:sent"), KeyWords.Sent.SENT)
    check("send, a wrong word is not sent", KeyWords.afterSend("ok:"), KeyWords.Sent.WRONG_WORD)
    check("send, a request that failed after the word matched",
        KeyWords.afterSend("error:That code is used up. Type the one this machine shows now."), KeyWords.Sent.FAILED)
    // REVIEW 2611 N1: Pair keeps the address it was given only once the word matched and the request went.
    check("pair keeps its address once the word matched", KeyWords.keepsAddress(KeyWords.Sent.SENT), true)
    check("pair keeps no address after a wrong word", KeyWords.keepsAddress(KeyWords.Sent.WRONG_WORD), false)
    check("pair keeps no address when the request failed", KeyWords.keepsAddress(KeyWords.Sent.FAILED), false)
    // Plan 2622, HK6c (Q2): the add goes on to the pick only once the word
    // matched and the request went. A request that failed stops the add, so
    // nothing is pinned or pulled from that machine.
    check("add goes on once the request went", KeyWords.addGoesOn(KeyWords.Sent.SENT), true)
    check("add stops after a wrong word", KeyWords.addGoesOn(KeyWords.Sent.WRONG_WORD), false)
    check("add stops when the request failed", KeyWords.addGoesOn(KeyWords.Sent.FAILED), false)
    check("pairAsk's answer from an engine with no position",
        KeyWords.asked("media-nuc\tw"), KeyWords.Asked("media-nuc", "w", null, null))

    if (failures > 0) { println("$failures failure(s)"); System.exit(1) }
    println("key words: all passed")
}
