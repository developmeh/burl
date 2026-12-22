import co.burl.droid.SyncNotice
import co.burl.droid.SyncOutcome
import co.burl.droid.SyncWords

// The words of the sync's notifications (SLEEP-2; REVIEW 1691 z1-z3).
private fun check(name: String, ok: Boolean) { if (!ok) { System.err.println("FAIL: $name"); System.exit(1) } }

fun main() {
    val a = SyncNotice.ongoing("Plans", 22, 34L * 1024 * 1024, 81L * 1024 * 1024, null, 0)
    check("title names the notebook", a.title == "Syncing Plans")
    check("line is the strip's", a.text == SyncWords.strip(22, 34L * 1024 * 1024, 81L * 1024 * 1024))
    check("bar is the pull's share", a.progress == 41)
    val s = SyncNotice.ongoing("Plans", 0, null, 0, 5L * 1024 * 1024, 20L * 1024 * 1024)
    check("send is shown before the pull", s.text == SyncWords.sending(0, 5L * 1024 * 1024, 20L * 1024 * 1024) && s.progress == 25)
    check("no report, no bar", SyncNotice.ongoing("Plans", 0, null, 0, null, 0).progress == null)

    val ok = SyncNotice.result("Plans", SyncOutcome.parse("ok:2\t\t1\t\t"), "nixos")
    check("result title", ok.title == "Synced Plans")
    check("result line", ok.text == "2 answers merged · 1 conflict waits at home")
    check("nothing to say is up to date", SyncNotice.result("Plans", SyncOutcome.parse("ok:0\t\t0\t\t"), "nixos").text == "Up to date")
    val bad = SyncNotice.result("Plans", SyncOutcome.parse("error:No answer from nixos.", 3), "nixos")
    check("failure title", bad.title == "Sync did not finish")
    check("failure says answers wait", bad.text == "Plans: No answer from nixos. 3 answers wait on this phone.")
    // Phone outcomes review item 3: a cut-off in plain words, naming home.
    val cut = SyncNotice.result("Plans", SyncOutcome.parse("error:Unexpected end of http response", 1), "nixos")
    check("a cut-off is a failure", cut.title == "Sync did not finish")
    check("in plain words, then what waits",
        cut.text == "Plans: nixos stopped answering. This copy stays as it was. 1 answer waits on this phone.")
    val unsigned = "nixos has not signed its key. Sign its key on nixos, then sync again. Nothing was sent or fetched."
    val held = SyncNotice.result("Plans", SyncOutcome.parse("error:$unsigned", 1), "nixos")
    check("a key not signed has its own title", held.title == "Sync stopped")
    check("a computer to update has it too", SyncNotice.result("Plans",
        SyncOutcome.parse("error:Update burl on nixos, then sync again. Nothing was sent or fetched.", 1), "nixos").title == "Sync stopped")
    check("and its sentence", held.text == "Plans: $unsigned 1 answer waits on this phone.")
    val c = SyncNotice.result("Plans", SyncOutcome.parse("error:" + SyncWords.PULL_CANCELLED, 0), "nixos")
    check("a cancel is said so", c.title == "Sync canceled")
    check("a cancel with nothing sent", c.text == "Plans: nothing was merged; your answers are still waiting.")
    check("a cancel after the send says the answers went home",
        SyncNotice.result("Plans", SyncOutcome.parse("error:" + SyncWords.PULL_CANCELLED + "\tsent=1"), "nixos").text ==
            "Plans: Your answers reached nixos; this copy stays as it was.")

    val st = SyncNotice.stopped("Plans", 180, 26L * 1024 * 1024, 81L * 1024 * 1024, null, 0)
    check("stopped title", st.title == "Sync stopped by Android")
    check("stopped line", st.text == "Plans: stopped after 3 min, 26 of 81 MB. Nothing was merged; your answers are still waiting.")
    check("short stop in seconds", SyncNotice.stopped("Plans", 42, null, 0, null, 0).text.startsWith("Plans: stopped after 42 s. "))
    println("SyncNoticeTest: ok")
}
