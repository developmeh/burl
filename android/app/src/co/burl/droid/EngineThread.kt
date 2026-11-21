package co.burl.droid

import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

// The thread every call into libburl.so runs on. libburl answers only the
// thread that loaded it, the one Boehm GC knows, and refuses the rest with
// "called off the engine thread; nothing was done".
//
// So there is one for the process, not one per activity. When Back
// finished the activity and the process lived on, the next activity made a
// thread of its own and every engine call was refused: the S24 showed an
// error and no tree until the app was killed (S24 run 1, defect D8, on
// note 1564). An activity takes this thread in onCreate (`acquire`) and
// gives it back in onDestroy (`release`), which closes nothing: the next
// activity in the process needs the same thread.
object EngineThread {
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "burl-engine").apply { isDaemon = true }
    }

    fun acquire(): ExecutorService = executor

    @Suppress("UNUSED_PARAMETER")
    fun release(executor: ExecutorService) {
    }
}
