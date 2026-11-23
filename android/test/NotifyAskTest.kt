import co.burl.droid.NotifyAsk
import co.burl.droid.SyncWords

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. The first sync asks about notifications once, with
// a sheet that says why, then Android's own prompt (plan 1507, SLEEP-3;
// REVIEW 1691 S5 A, frame z5).
fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    // One fake phone: what Android holds, what the person has been asked, and what the sheet and the prompt did.
    class Phone(var sdk: Int = 34, var granted: Boolean = false, var asked: Boolean = false, var canShow: Boolean = true) {
        var sheets = 0
        var prompts = 0
        var calls = 0
        var notNow: (() -> Unit)? = null
        var proceed: (() -> Unit)? = null
        var dismissed: (() -> Unit)? = null
        val ask = NotifyAsk(
            sdk = { sdk }, granted = { granted }, asked = { asked }, remember = { asked = true },
            sheet = { onNotNow, onContinue, onDismissed ->
                if (!canShow) false else { sheets++; notNow = onNotNow; proceed = onContinue; dismissed = onDismissed; true }
            },
            prompt = { prompts++ })
        fun sync() = ask.beforeSync { calls++ }
    }

    // A fresh install: the sheet first, and the sync waits for the person.
    val fresh = Phone()
    fresh.sync()
    check("a fresh install shows the sheet at the first sync", fresh.sheets == 1)
    check("and the sync waits for it", fresh.calls == 0)
    check("and Android's prompt has not been shown yet", fresh.prompts == 0)

    // Continue: Android's own prompt, and the sync goes on once it answers.
    fresh.proceed!!.invoke()
    check("Continue shows Android's prompt", fresh.prompts == 1)
    check("and remembers that the person was asked", fresh.asked)
    check("the sync still waits for Android's answer", fresh.calls == 0)
    fresh.ask.answered()
    check("Android's answer lets the sync go, once", fresh.calls == 1)
    fresh.ask.answered()
    check("a second answer starts nothing more", fresh.calls == 1)

    // Asked once: the next sync goes straight, with no sheet and no prompt.
    fresh.sync()
    check("a later sync does not ask again", fresh.sheets == 1 && fresh.prompts == 1)
    check("and goes at once", fresh.calls == 2)

    // Not now: the sync goes on with the screen on, Android is not asked, and it is remembered.
    val skip = Phone()
    skip.sync()
    skip.notNow!!.invoke()
    check("Not now syncs at once", skip.calls == 1)
    check("Not now does not show Android's prompt", skip.prompts == 0)
    check("Not now is remembered: asked once", skip.asked)
    skip.sync()
    check("after Not now a later sync asks nothing", skip.sheets == 1 && skip.prompts == 0 && skip.calls == 2)

    // Dismissed without a button (a tap outside, a swipe down): the same as Skip.
    val away = Phone()
    away.sync()
    away.dismissed!!.invoke()
    check("closing the sheet syncs at once, as Not now does", away.calls == 1 && away.prompts == 0)
    check("and is remembered", away.asked)
    away.dismissed!!.invoke()
    check("closing it twice syncs only once", away.calls == 1)

    // A button pressed after the sheet closed itself changes nothing.
    val late = Phone()
    late.sync()
    late.proceed!!.invoke()
    late.dismissed!!.invoke()
    check("the sheet closing after Continue does not skip Android's prompt", late.prompts == 1 && late.calls == 0)

    // Already allowed, an old Android, or already asked: nothing to ask.
    val granted = Phone(granted = true)
    granted.sync()
    check("with the permission held the sync goes at once, asking nothing", granted.calls == 1 && granted.sheets == 0 && granted.prompts == 0)
    check("and nothing is remembered", !granted.asked)
    val old = Phone(sdk = 32)
    old.sync()
    check("before Android 13 there is nothing to ask", old.calls == 1 && old.sheets == 0 && old.prompts == 0)
    val before = Phone(asked = true)
    before.sync()
    check("a person asked before is not asked again", before.calls == 1 && before.sheets == 0)

    // No screen to put the sheet on: the sync goes, and the person is asked next time.
    val none = Phone(canShow = false)
    none.sync()
    check("with no screen for the sheet the sync goes at once", none.calls == 1)
    check("and the person is not counted as asked", !none.asked)

    // What the strip says while notifications are off.
    check("allowed on an old Android", Phone(sdk = 30).ask.allowed())
    check("allowed with the permission", Phone(granted = true).ask.allowed())
    check("not allowed without it", !Phone().ask.allowed())
    check("the strip names what it cannot promise", SyncWords.openOnly() == "Keeps running only while burl is open.")
    check("and says nothing when notifications are allowed", SyncWords.stripWith("Sending 2 answers…", true) == "Sending 2 answers…")
    check("or adds it on its own line when they are not", SyncWords.stripWith("Sending 2 answers…", false) == "Sending 2 answers…\nKeeps running only while burl is open.")

    // The sheet's words (frame z5 and the 1692 table).
    check("the sheet's title", SyncWords.notifyTitle() == "Let burl show sync progress?")
    check("the sheet's body says why", SyncWords.notifyBody().startsWith("A sync can take a minute or more."))
    check("the buttons read as frame z5 draws them", SyncWords.notifySkip() == "Not now" && SyncWords.notifyContinue() == "Continue")

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all notification ask checks passed")
}
