import co.burl.droid.SyncOutcome

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. SyncOutcome reads Engine.sync's answer, which
// libburl.cr writes as tab-separated fields.
fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    val done = SyncOutcome.parse("ok:2\timp-1\t0\tabc forgotten\tdef")
    check("a sync that worked reads its answers, import and conflicts",
        done == SyncOutcome(2, "imp-1", 0, 0, null))
    check("home with nothing to do has no import id",
        SyncOutcome.parse("ok:0\t\t0\t\tdef").importId == null)
    val failed = SyncOutcome.parse("error:home did not answer", pending = 2)
    check("a sync that failed carries its reason and what still waits",
        failed == SyncOutcome(0, null, 0, 2, "home did not answer") && !failed.ok)
    // FIX B3 (REVIEW 1628): a signed sync home refused with a named kind.
    val refused = SyncOutcome.parse("refused:receive-off\tthe host answered 403: receiving is disabled on this host", pending = 1)
    check("a refusal with a kind carries the kind, home's words and what still waits",
        refused == SyncOutcome(0, null, 0, 1, "the host answered 403: receiving is disabled on this host", "receive-off") && !refused.ok)
    // A failure after the send says how many answers had gone up: 0 is
    // remarks alone, null is nothing (plan 1507, BUG FORKREASON).
    val late = SyncOutcome.parse("error:home did not answer\tsent=2", pending = 0)
    check("a failure after the send keeps the problem and the count",
        late.problem == "home did not answer" && late.sent == 2 && !late.ok)
    val lateKind = SyncOutcome.parse("refused:unlinked\tthe host answered 401: not linked\tsent=0")
    check("so does a refusal with a kind",
        lateKind.problem == "the host answered 401: not linked" && lateKind.refusal == "unlinked" && lateKind.sent == 0)
    // The engine's sentence is written for a sync that sent nothing.
    check("its own nothing-was-sent goes when the answers went up",
        SyncOutcome.parse("error:No answer from http://h:1: nothing was sent. The host may not be serving.\tsent=1").problem ==
            "No answer from http://h:1. The host may not be serving.")
    check("and so does nothing was sent or fetched",
        SyncOutcome.parse("error:nixos did not answer as itself. Nothing was sent or fetched.\tsent=1").problem == "nixos did not answer as itself.")
    check("control: it stays when nothing went",
        SyncOutcome.parse("error:No answer from http://h:1: nothing was sent.").problem == "No answer from http://h:1: nothing was sent.")
    check("a failure before the send has no count", failed.sent == null && refused.sent == null)
    check("a stop is read the same way", SyncOutcome.sentIn("stopped:x\tsent=1") == 1 && SyncOutcome.sentIn("stopped:x") == null)
    check("an error has no kind", SyncOutcome.parse("error:home did not answer").refusal == null)
    // REVIEW 3088: the trust changes a sync brought follow the five fields.
    check("an engine that says nothing of trust reads as no change", done.trust.isEmpty() && !done.trustUnread)
    val none = SyncOutcome.parse("ok:0\t\t0\t\tdef\t0")
    check("a count of none is no change", none.trust.isEmpty() && !none.trustUnread)
    val two = SyncOutcome.parse("ok:0\t\t0\t\tdef\t2\t\"Dana\" wn3N...HHg\ttrusted by studio-mac\tlane-a (agent)\tits guidance counts, by studio-mac")
    check("each change is who, then what", two.trust == listOf(
        co.burl.droid.TrustChange("\"Dana\" wn3N...HHg", "trusted by studio-mac"),
        co.burl.droid.TrustChange("lane-a (agent)", "its guidance counts, by studio-mac")) && !two.trustUnread)
    check("the rest of the answer reads as before", two.sentAnswers == 0 && two.ok)
    val unread = SyncOutcome.parse("ok:1\t\t0\t\tdef\t?")
    check("levels that could not be read are said so, and the sync worked", unread.trustUnread && unread.trust.isEmpty() && unread.ok && unread.sentAnswers == 1)
    check("a count that its rows do not match is not read",
        SyncOutcome.parse("ok:0\t\t0\t\tdef\t2\tDana abc\ttrusted").let { it.trustUnread && it.trust.isEmpty() })
    check("a failed sync says nothing of trust", failed.trust.isEmpty() && !failed.trustUnread)
    check("a pending count reads off Engine.pending", SyncOutcome.count("ok:3") == 3)
    check("an unreadable count is -1", SyncOutcome.count("error:no copy") == -1)

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all sync outcome checks passed")
}
