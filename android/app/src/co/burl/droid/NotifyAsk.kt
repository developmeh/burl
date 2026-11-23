package co.burl.droid

// The first sync asks about notifications, once (plan 1507, SLEEP-3;
// REVIEW 1691 S5 A, frame z5).
//
// Android 13 and later asks each app before it may post a notification,
// and the sync job's ongoing notification is what lets a sync keep going
// when the person leaves burl or the screen turns off. So before the first
// sync a sheet says why, and its Continue shows Android's own prompt. Not now
// syncs anyway, with the screen on, as before; the strip then says the sync
// keeps running only while burl is open (`SyncWords.stripWith`).
//
// **Asked once.** Either button, and closing the sheet, count as the
// answer: `remember` is called, and the sheet is not shown again. A person
// who said no can still allow it in Settings; Android itself stops showing
// its prompt after two refusals, and then its answer comes back at once.
//
// No Android types, so test/NotifyAskTest.kt runs it on the JVM; the
// activity gives it what Android holds and the screen's sheet.
class NotifyAsk(
    private val sdk: () -> Int,
    private val granted: () -> Boolean,
    private val asked: () -> Boolean,
    private val remember: () -> Unit,
    // Puts the sheet on screen: false when there is no screen to put it on.
    // `onDismissed` is the sheet closing for any reason, a button included.
    private val sheet: (onSkip: () -> Unit, onContinue: () -> Unit, onDismissed: () -> Unit) -> Boolean,
    private val prompt: () -> Unit,
) {
    private var waiting: (() -> Unit)? = null
    // Continue was pressed: the sheet closing next is not a Not now.
    private var continued = false

    // Whether the sync can say it keeps running with the screen off: this
    // Android asks for nothing, or the permission is held.
    fun allowed(): Boolean = sdk() < 33 || granted()

    // Runs `call` now when there is nothing to ask (an old Android, the
    // permission held, the person asked before, or no screen for the
    // sheet); otherwise shows the sheet and runs it once the person has
    // answered, whichever way.
    fun beforeSync(call: () -> Unit) {
        if (allowed() || asked()) {
            call()
            return
        }
        waiting = call
        continued = false
        val shown = sheet({ skip() }, { proceed() }, { dismissed() })
        if (!shown) {
            waiting = null
            call()
        }
    }

    // Android's answer to the prompt Continue showed: the sync goes on.
    fun answered() = release()

    private fun skip() {
        remember()
        release()
    }

    private fun proceed() {
        continued = true
        remember()
        prompt()
    }

    // The sheet closed: a Not now when no button was pressed (a tap outside,
    // a swipe down), nothing more after Continue, whose prompt is pending.
    private fun dismissed() {
        if (continued || waiting == null) return
        skip()
    }

    private fun release() {
        val call = waiting
        waiting = null
        call?.invoke()
    }
}
