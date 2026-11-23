package co.burl.droid

import android.app.Activity
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout

// The sheet before the first sync (plan 1507, SLEEP-3; frame z5 on REVIEW
// 1691): why burl wants to show a notification, and two buttons. Its words
// are SyncWords'; what the buttons do is NotifyAsk's.
class NotifyScreens(private val a: Activity, private val s: Screens) {
    fun body(onSkip: () -> Unit, onContinue: () -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(20), 0, s.dp(20), s.dp(24)) }
        body.addView(s.text(SyncWords.notifyTitle(), 18f, bold = true), wrap(4, 12))
        body.addView(s.text(SyncWords.notifyBody(), 14f, Palette.MUTED), wrap(0, 20))
        val foot = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        foot.addView(s.text(SyncWords.notifySkip(), 15f, Palette.INK, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.PANEL, 22f)
            setOnClickListener { onSkip() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f))
        foot.addView(s.text(SyncWords.notifyContinue(), 15f, Color.WHITE, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.ACCENT, 22f)
            setOnClickListener { onContinue() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f).apply { marginStart = s.dp(12) })
        body.addView(foot)
        return body
    }

    private fun wrap(top: Int, bottom: Int) =
        LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { setMargins(0, s.dp(top), 0, s.dp(bottom)) }
}
