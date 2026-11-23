import co.burl.droid.SyncRunner
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. SLEEP-1 (plan 1507, REVIEW 1691): a sync belongs to
// the process, not to the Activity that started it.
class Seen : SyncRunner.Viewer {
    val outcomes = java.util.Collections.synchronizedList(mutableListOf<SyncRunner.Outcome>())
    val got = CountDownLatch(1)
    override fun syncDone(outcome: SyncRunner.Outcome) { outcomes.add(outcome); got.countDown() }
}

fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    val engine = Executors.newSingleThreadExecutor { r -> Thread(r, "engine").apply { isDaemon = true } }

    // The rotation: the sync is running, the old viewer goes, a new one
    // attaches, and sees the sync's state at once and hears how it ended.
    run {
        val first = Seen(); val second = Seen()
        val release = CountDownLatch(1); val inside = CountDownLatch(1)
        SyncRunner.attach(first)
        check("a sync begins", SyncRunner.begin("before"), true)
        SyncRunner.run(engine) { inside.countDown(); release.await(5, TimeUnit.SECONDS); "ok:fork:1:abc" }
        inside.await(5, TimeUnit.SECONDS)
        SyncRunner.got = 10L; SyncRunner.total = 40L; SyncRunner.waiting = 3
        SyncRunner.attach(second)        // the new Activity, before the old one's onDestroy
        SyncRunner.detach(first)         // which must not remove the new one
        check("the new viewer finds the sync running", SyncRunner.running, true)
        check("and its counters, with no queue behind the sync", Triple(SyncRunner.got, SyncRunner.total, SyncRunner.waiting), Triple(10L, 40L, 3))
        release.countDown()
        second.got.await(5, TimeUnit.SECONDS)
        check("the outcome went to the new viewer, once", second.outcomes.map { it.answer }, listOf("ok:fork:1:abc"))
        check("and what the starter handed in came back", second.outcomes.firstOrNull()?.context, "before")
        check("not to the old one", first.outcomes.size, 0)
        check("the run is over", SyncRunner.running, false)
        SyncRunner.detach(second)
    }

    // A sync that ends with nobody attached is not lost.
    run {
        val late = Seen()
        SyncRunner.begin(null)
        val done = CountDownLatch(1)
        SyncRunner.run(engine) { done.countDown(); "error: no answer" }
        done.await(5, TimeUnit.SECONDS)
        Thread.sleep(100)
        check("the run ended with nobody looking", SyncRunner.running, false)
        val held = SyncRunner.takePending()
        check("its outcome was held", held?.answer, "error: no answer")
        check("and is handed over once", SyncRunner.takePending(), null)
        SyncRunner.attach(late); check("a viewer attaching later has nothing delivered twice", late.outcomes.size, 0); SyncRunner.detach(late)
    }

    // One at a time, and Cancel reaches the work.
    run {
        val release = CountDownLatch(1); val inside = CountDownLatch(1)
        check("begins", SyncRunner.begin(null), true)
        check("a second begin is refused while it runs", SyncRunner.begin(null), false)
        var sawCancel = false
        SyncRunner.run(engine) { inside.countDown(); release.await(5, TimeUnit.SECONDS); sawCancel = SyncRunner.cancelRequested; "error: cancelled" }
        inside.await(5, TimeUnit.SECONDS)
        SyncRunner.cancelRequested = true
        release.countDown()
        Thread.sleep(200)
        check("the work saw Cancel", sawCancel, true)
        SyncRunner.takePending()
        check("after it ends another may begin", SyncRunner.begin(null), true)
        check("and its counters and Cancel are clear", Triple(SyncRunner.got, SyncRunner.waiting, SyncRunner.cancelRequested), Triple(null, 0, false))
        SyncRunner.run(engine) { "ok:" }
        Thread.sleep(200); SyncRunner.takePending()
    }

    // A work that throws still ends the run, in the shape libburl's errors have.
    run {
        val v = Seen(); SyncRunner.attach(v)
        SyncRunner.begin(null)
        SyncRunner.run(engine) { throw IllegalStateException("boom") }
        v.got.await(5, TimeUnit.SECONDS)
        check("an exception becomes an error answer", v.outcomes.firstOrNull()?.answer, "error: boom")
        check("and the run is over", SyncRunner.running, false)
        SyncRunner.detach(v)
    }

    // SLEEP-2: the job hears every outcome, with or without a viewer, and a
    // system stop does not leak into the next sync.
    run {
        val heard = java.util.Collections.synchronizedList(mutableListOf<String>())
        val l = object : SyncRunner.Listener { override fun finished(outcome: SyncRunner.Outcome) { heard.add(outcome.answer) } }
        SyncRunner.listener = l
        SyncRunner.begin(null)
        SyncRunner.run(engine) { "ok:1" }
        Thread.sleep(200)
        check("the listener heard a sync no viewer saw", heard.toList(), listOf("ok:1"))
        SyncRunner.takePending()
        val v = Seen(); SyncRunner.attach(v)
        SyncRunner.begin(null)
        SyncRunner.run(engine) { "ok:2" }
        v.got.await(5, TimeUnit.SECONDS)
        Thread.sleep(100)
        check("and one a viewer saw too", heard.toList(), listOf("ok:1", "ok:2"))
        SyncRunner.detach(v)
        SyncRunner.stoppedBySystem = true
        SyncRunner.begin(null)
        check("a new sync starts not stopped by the system", SyncRunner.stoppedBySystem, false)
        SyncRunner.run(engine) { "ok:3" }
        Thread.sleep(200)
        SyncRunner.listener = null
        SyncRunner.takePending()
    }

    if (failures > 0) { println("$failures failures"); System.exit(1) }
    println("all ok")
}
