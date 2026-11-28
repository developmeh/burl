package co.burl.droid

// The page's text menu keeps a Remark item (Paul, REVIEW 1908 item 6: "Keep
// word selection, and add 'Remark' to the system text menu"). Pure, so the
// JVM test checks it; PageWebView calls it from the WebView's own
// action-mode callback, with M as android.view.Menu.
//
// The item is added after the WebView's own callback runs, at create and
// again at every prepare. The WebView may rebuild its menu when it prepares
// it (when the selection moves, or the toolbar is redrawn). An item added
// once, from outside the callback, is gone after that rebuild: run (d) on
// the S24 showed no Remark at all, in the toolbar or its overflow.
class RemarkMenu<M>(
    private val has: (M) -> Boolean,
    private val add: (M) -> Unit,
    private val wanted: () -> Boolean,
) {
    // After the WebView's onCreateActionMode: `shown` is what it returned
    // (false means no menu is shown, and nothing is added).
    fun created(menu: M, shown: Boolean): Boolean {
        if (shown) ensure(menu)
        return shown
    }

    // After the WebView's onPrepareActionMode: `changed` is what it
    // returned. The answer is true when either side changed the menu, so the
    // toolbar is redrawn.
    fun prepared(menu: M, changed: Boolean): Boolean = ensure(menu) || changed

    private fun ensure(menu: M): Boolean {
        if (!wanted() || has(menu)) return false
        add(menu)
        return true
    }
}
