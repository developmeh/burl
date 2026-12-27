package co.burl.droid

import android.app.Activity
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.ScrollView

// SYNCLOG's screens (plan 1507; REVIEW 1671 y2 and y3, ruled A/A/A): the
// log for one notebook, newest first by day, and one entry opened as the
// sheet the snackbar's "See what" opens.
class SyncLogScreens(private val a: Activity, private val s: Screens) {
    // y2. `onOpen` is a tap on an entry.
    fun history(entries: List<SyncLog.Entry>, notebook: String, from: String, now: Long,
                back: () -> Unit, onOpen: (SyncLog.Entry) -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        body.addView(s.text("$notebook · from $from", 12f, Palette.MUTED).apply { setPadding(s.dp(16), s.dp(12), s.dp(16), s.dp(8)) })
        if (entries.isEmpty()) {
            body.addView(s.text("No syncs yet. Each one is kept here when it ends.", 14f, Palette.MUTED).apply { setPadding(s.dp(16), s.dp(12), s.dp(16), 0) })
        }
        var day = ""
        for (e in entries) {
            val d = SyncLog.day(e.at, now)
            if (d != day) {
                day = d
                body.addView(s.text(d, 12f, Palette.MUTED, bold = true).apply {
                    setBackgroundColor(Palette.PANEL); setPadding(s.dp(16), s.dp(6), s.dp(16), s.dp(6))
                })
            }
            body.addView(row(e, onOpen))
        }
        return s.screen(s.bar("Sync history", back, null), ScrollView(a).apply { addView(body) }, null)
    }

    private fun tone(k: SyncLog.Kind) = when (k) {
        SyncLog.Kind.SYNCED -> Palette.OK
        SyncLog.Kind.CURRENT -> Palette.MUTED
        SyncLog.Kind.CANCELED -> Palette.OFF
        else -> Palette.WARN
    }

    private fun row(e: SyncLog.Entry, onOpen: (SyncLog.Entry) -> Unit): View {
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s.dp(16), s.dp(10), s.dp(12), s.dp(10))
            setOnClickListener { onOpen(e) }
        }
        box.addView(s.text(SyncLog.clock(e.at), 14f, bold = true), LinearLayout.LayoutParams(s.dp(52), ViewGroup.LayoutParams.WRAP_CONTENT))
        box.addView(s.text("●", 12f, tone(e.kind)), LinearLayout.LayoutParams(s.dp(18), ViewGroup.LayoutParams.WRAP_CONTENT))
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        words.addView(s.text(e.title, 14f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
        val tag = if (e.watched) "" else " · screen off"
        words.addView(s.text(e.line + tag, 13f, Palette.MUTED).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
        box.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        box.addView(s.text("›", 18f, Palette.MUTED))
        val wrap = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        wrap.addView(box)
        wrap.addView(View(a).apply { setBackgroundColor(Palette.RULE) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)))
        return wrap
    }

    // y3: one entry as a sheet. A note that changed opens (a gone one is
    // gray and opens nothing).
    fun entry(e: SyncLog.Entry, now: Long, onOpen: (String) -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(16), 0, s.dp(16), s.dp(24)) }
        val when_ = SyncLog.day(e.at, now).lowercase().replaceFirstChar { it.uppercase() }
        body.addView(s.text("${e.title} at ${SyncLog.clock(e.at)} ${if (when_ == "Today") "today" else when_}", 18f, bold = true), s.lp(top = 4, side = 0))
        body.addView(s.text("${e.home} · ${e.address} · ${e.seconds} s${if (e.watched) "" else " · screen off"}", 13f, Palette.MUTED), s.lp(top = 4, side = 0))
        body.addView(s.text(e.line, 13f, Palette.MUTED), s.lp(top = 2, side = 0))
        // REVIEW 3088: the trust changes the sync brought, who then what,
        // in the computer's words. Nothing here opens: the phone has no
        // page for people.
        if (e.trust.isNotEmpty()) {
            body.addView(s.text(SyncWords.TRUST_HEADING, 12f, Palette.MUTED, bold = true), s.lp(top = 16, side = 0))
            for (t in e.trust) {
                body.addView(s.text(t.who, 15f, Palette.INK), s.lp(top = 8, side = 0))
                body.addView(s.text(t.what, 13f, Palette.MUTED), s.lp(top = 2, side = 0))
            }
            body.addView(s.text(SyncWords.TRUST_SEE, 13f, Palette.MUTED), s.lp(top = 8, side = 0))
        } else if (e.trustUnread) {
            body.addView(s.text("${SyncWords.TRUST_UNREAD} ${SyncWords.TRUST_SEE}", 13f, Palette.MUTED), s.lp(top = 16, side = 0))
        }
        if (e.changes.isNotEmpty()) {
            body.addView(s.text("${e.changes.size} NOTES CHANGED", 12f, Palette.MUTED, bold = true), s.lp(top = 16, side = 0))
            for (c in e.changes) {
                val gone = c.kind == "gone"
                val row = LinearLayout(a).apply {
                    orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
                    if (!gone) setOnClickListener { onOpen(c.sid) }
                }
                row.addView(s.text(c.title, 15f, if (gone) Palette.MUTED else Palette.INK).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END },
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                row.addView(s.text(c.kind, 12f, Palette.MUTED), LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = s.dp(8) })
                body.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(48)))
            }
        }
        return body
    }
}
