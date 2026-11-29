import co.burl.droid.CompactionDue

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Plan 247 slice B2: which notebooks the phone
// compacts, and when (design note 1930, ruled by burl-coordinator on
// 2026-11-28).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    run {
        val c = CompactionDue()
        c.synced("trips", ok = true)
        check("a sync still running compacts nothing", c.lineEnded(syncing = true, inFront = null), emptyList<String>())
        check("and keeps what is due for when the line ends", c.lineEnded(syncing = false, inFront = null), listOf("trips"))
        check("what was compacted is no longer due", c.lineEnded(syncing = false, inFront = null), emptyList<String>())
    }

    run {
        val c = CompactionDue()
        c.synced("garden", ok = true)
        c.synced("recipes", ok = false)
        c.synced("trips", ok = true)
        check("a Sync all line compacts each notebook that synced, in the order they ended",
            c.lineEnded(syncing = false, inFront = null), listOf("garden", "trips"))
    }

    run {
        val c = CompactionDue()
        c.synced("trips", ok = true)
        c.synced("garden", ok = true)
        check("the notebook whose pages are in front is left for later",
            c.lineEnded(syncing = false, inFront = "trips"), listOf("garden"))
        check("leaving the screen with a sync running compacts nothing", c.leaving(syncing = true, open = "trips"), emptyList<String>())
        check("leaving the screen compacts it", c.leaving(syncing = false, open = "trips"), listOf("trips"))
        check("and then nothing is due", c.lineEnded(syncing = false, inFront = null), emptyList<String>())
    }

    run {
        val c = CompactionDue()
        check("leaving the screen compacts the open notebook even with nothing due",
            c.leaving(syncing = false, open = "garden"), listOf("garden"))
        check("with no notebook open and nothing due, nothing", c.leaving(syncing = false, open = null), emptyList<String>())
        c.synced("trips", ok = true)
        check("what is due comes first, then the open one", c.leaving(syncing = false, open = "garden"), listOf("trips", "garden"))
        c.synced("garden", ok = true)
        check("a notebook due and open is compacted once", c.leaving(syncing = false, open = "garden"), listOf("garden"))
    }

    run {
        val c = CompactionDue()
        c.synced("trips", ok = true)
        c.lineEnded(syncing = false, inFront = null)
        c.again("trips")
        check("a compaction that was refused is due again", c.lineEnded(syncing = false, inFront = null), listOf("trips"))
    }

    if (failures > 0) { println("$failures failed"); kotlin.system.exitProcess(1) }
    println("all passed")
}
