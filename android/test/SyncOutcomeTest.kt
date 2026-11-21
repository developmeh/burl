import co.burl.droid.SyncOutcome

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. SyncOutcome reads Engine.sync's answer, which
// libburl.cr writes as five tab-separated fields.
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
    check("an error has no kind", SyncOutcome.parse("error:home did not answer").refusal == null)
    check("a pending count reads off Engine.pending", SyncOutcome.count("ok:3") == 3)
    check("an unreadable count is -1", SyncOutcome.count("error:no copy") == -1)

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all sync outcome checks passed")
}
