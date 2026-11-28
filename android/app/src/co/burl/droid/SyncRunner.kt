package co.burl.droid

import java.util.concurrent.Executor

// A sync that does not belong to the Activity that started it (plan 1507,
// SLEEP-1; REVIEW 1691).
//
// A sync used to keep its counters in the Activity's fields and finish by
// calling that Activity's methods. Rotate the phone mid-sync and the new
// Activity had none of it: it queued the notebook's load behind the sync
// on the engine thread and drew nothing until the sync ended, and the old
// Activity, destroyed by then, was the one told how it went (Paul, 1.76.0:
// "the screen was stuck white after an accidental rotation").
//
// So the state lives here, one per process like `EngineThread`: whether a
// sync runs, how far its send and pull are, and whether Cancel was pressed.
// An Activity reads it to draw the strip, and attaches as the viewer the
// outcome is delivered to. An outcome that arrives with nobody attached is
// held until somebody does (`takePending`), so a sync that ends with the
// app closed is not lost.
//
// No Android types here, so the build's JVM tests run it.
object SyncRunner {
    // How a sync ended: libburl's answer, how long it took, and whatever
    // the starter wanted handed back (the tree from before, for "See what").
    class Outcome(val answer: String, val seconds: Long, val context: Any?) {
        // SYNCLOG: set by whoever wrote this sync's entry, so it is written once.
        @Volatile var logged = false
    }

    // Called on the thread the sync ran on, which is the engine thread, so
    // the viewer may call libburl in it.
    interface Viewer {
        fun syncDone(outcome: Outcome)
    }

    @Volatile var running = false
    @Volatile var waiting = 0
    // This phone's remarks waiting when the sync began (REVIEW 1908 item 8).
    @Volatile var remarks = 0
    @Volatile var got: Long? = null
    @Volatile var total = 0L
    // How far the send has got, before the pull reports (FIX F1).
    @Volatile var sent: Long? = null
    @Volatile var sendTotal = 0L
    // Set from the UI thread or the notification; read where the engine
    // reports progress, which answers false to stop.
    @Volatile var cancelRequested = false
    // What the starter handed in; the Activity keeps its own `treeBefore`
    // here so a sync's "See what" survives a new Activity.
    @Volatile var context: Any? = null
    // SLEEP-2: whether an Activity is on screen (started, not stopped), so
    // a sync that ends with nobody looking becomes a notification.
    @Volatile var visible = false
    // The notebook the running sync belongs to, for the notification.
    @Volatile var label = ""
    // SYNCLOG: where this sync's entry goes, and the words the job needs to
    // write one when no Activity is attached. lastEntryAt is the newest
    // entry's identity, which the result notification opens.
    @Volatile var logFile: java.io.File? = null
    @Volatile var home = ""
    @Volatile var address = ""
    @Volatile var lastEntryAt = 0L
    // Set by the job when Android ends it, so the outcome says it was the
    // system, not the person.
    @Volatile var stoppedBySystem = false

    // Told of every outcome, whether or not a viewer is attached: the job,
    // which finishes with the sync.
    interface Listener { fun finished(outcome: Outcome) }
    @Volatile var listener: Listener? = null

    private val lock = Any()
    private var viewer: Viewer? = null
    private var pending: Outcome? = null

    fun attach(v: Viewer) = synchronized(lock) { viewer = v }

    // Only the viewer that is attached can detach itself: a new Activity
    // attaches before the old one's onDestroy runs.
    fun detach(v: Viewer) = synchronized(lock) { if (viewer === v) viewer = null }

    // The outcome that came while no viewer was attached, once.
    fun takePending(): Outcome? = synchronized(lock) { pending.also { pending = null } }

    // Marks a sync as running and clears the counters, or refuses when one
    // already is. Split from `run` so the Activity can draw the strip
    // between the two.
    fun begin(context: Any?): Boolean = synchronized(lock) {
        if (running) return false
        running = true
        waiting = 0; remarks = 0; got = null; total = 0L; sent = null; sendTotal = 0L
        cancelRequested = false
        stoppedBySystem = false
        this.context = context
        true
    }

    // Runs `work` on `executor`, delivers its answer, and ends the run.
    // Nothing but a delivered outcome leaves it: an exception becomes an
    // "error:" answer, the shape libburl's own failures have.
    fun run(executor: Executor, work: () -> String) {
        val started = System.nanoTime()
        executor.execute {
            val answer = try { work() } catch (t: Throwable) { "error: ${t.message ?: t.javaClass.simpleName}" }
            val outcome = Outcome(answer, (System.nanoTime() - started) / 1_000_000_000L, context)
            val target = synchronized(lock) {
                running = false
                viewer.also { if (it == null) pending = outcome }
            }
            target?.syncDone(outcome)
            listener?.finished(outcome)
        }
    }

    fun start(executor: Executor, context: Any?, work: () -> String): Boolean {
        if (!begin(context)) return false
        run(executor, work)
        return true
    }
}
