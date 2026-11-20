package co.burl.droid

// How far a pull has got, and whether to go on (plan 1507, PROGRESS:
// android-sync-running.svg's "received 31.1 of 72.4 MB" and "Cancel the
// pull").
//
// libburl calls onProgress itself, by name, on the engine thread that made
// the Engine.pull or Engine.sync call, so nothing enters the engine from
// another thread (libburl is built without_mt, and JNI must return on the
// thread that called it). It comes every 256 KB and once at the end.
// `total` is the size home announced, or 0 when it announced none.
// Returning false stops the pull: the copy on the phone stays as it was,
// and the call answers "error:the pull was cancelled; nothing was kept".
// In a sync the answers have already gone home by then (send comes first).
//
// An implementation runs on the engine thread, so it posts any drawing to
// the UI thread and answers from a flag the UI sets.
fun interface PullProgress {
    fun onProgress(got: Long, total: Long): Boolean
}
