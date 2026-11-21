import co.burl.droid.EngineThread

// S24 run 1, defect D8 (note 1564): Back finished the activity, the process
// lived on, and the activity Android made next called libburl from a new
// thread, which libburl refuses. This plays both activities' lives in one
// process, the way MainActivity takes and gives back the engine thread,
// against a stand-in for libburl's rule: the first thread to call owns it.
fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    var owner: Thread? = null
    // libburl's rule (android/src/libburl.cr, BurlJni.owner?): the thread
    // that ran JNI_OnLoad, the first to call, is the only one answered.
    fun call(): String {
        val here = Thread.currentThread()
        if (owner == null) owner = here
        return if (owner === here) "ok" else "error:called off the engine thread; nothing was done"
    }

    val first = EngineThread.acquire()
    check("the first activity's call is answered", first.submit<String> { call() }.get() == "ok")
    EngineThread.release(first)

    val second = EngineThread.acquire()
    val answer = second.submit<String> { call() }.get()
    check("the next activity in the same process is answered too (got $answer)", answer == "ok")
    EngineThread.release(second)

    if (failures > 0) {
        println("$failures failure(s)")
        kotlin.system.exitProcess(1)
    }
}
