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
//
// onSend is the same for the send that comes first in a sync (FIX F1, desk
// test 1639): `got` of `total` bytes of the copy sent so far. Returning
// false stops the send: home merges nothing, the answers still wait, and
// nothing is pulled. A plain pull never calls it.
interface PullProgress {
    fun onProgress(got: Long, total: Long): Boolean
    fun onSend(got: Long, total: Long): Boolean
}
