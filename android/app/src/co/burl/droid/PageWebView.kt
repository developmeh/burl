package co.burl.droid

import android.content.Context
import android.graphics.Rect
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import android.webkit.WebView

// The note page's WebView. Its text-selection menu carries Remark (REVIEW
// 1908 item 6), added inside the WebView's own action-mode callback, where
// a rebuild of the menu cannot drop it (RemarkMenu says why). Only this
// WebView's menus are touched; a sheet's text box keeps the system menu.
class PageWebView(
    context: Context,
    private val remarkable: () -> Boolean,
    private val onRemark: (ActionMode) -> Unit,
) : WebView(context) {

    // View.startActionMode(callback) calls this two-argument form, so
    // wrapping here wraps both, once.
    override fun startActionMode(callback: ActionMode.Callback, type: Int): ActionMode? =
        super.startActionMode(Wrapped(callback), type)

    private inner class Wrapped(private val inner: ActionMode.Callback) : ActionMode.Callback2() {
        private val menu = RemarkMenu<Menu>(
            has = { it.findItem(MainActivity.REMARK_ITEM) != null },
            add = { it.add(Menu.NONE, MainActivity.REMARK_ITEM, 0, "Remark") },
            wanted = remarkable,
        )

        override fun onCreateActionMode(mode: ActionMode, m: Menu): Boolean =
            menu.created(m, inner.onCreateActionMode(mode, m))

        override fun onPrepareActionMode(mode: ActionMode, m: Menu): Boolean =
            menu.prepared(m, inner.onPrepareActionMode(mode, m))

        override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            if (item.itemId == MainActivity.REMARK_ITEM) { onRemark(mode); return true }
            return inner.onActionItemClicked(mode, item)
        }

        override fun onDestroyActionMode(mode: ActionMode) = inner.onDestroyActionMode(mode)

        // A floating toolbar sits by the selection only if the WebView's own
        // Callback2 still says where the selection is.
        override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
            if (inner is ActionMode.Callback2) inner.onGetContentRect(mode, view, outRect)
            else super.onGetContentRect(mode, view, outRect)
        }
    }
}
