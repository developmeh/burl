package co.burl.droid

import android.app.Activity
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.LinearLayout

// Remarks on the phone (slice REMARKS; Paul, REVIEW 1908 items 6-8), drawn
// as frames r2 and r3 draw them: the sheet a remark is written in, with
// the line quoted above it, and a line's remarks, oldest first, this
// phone's unsent one in amber with the words that say it waits. Worded by
// RemarkModel.
class RemarkScreens(private val a: Activity, private val s: Screens) {
    private fun wrap(top: Int, bottom: Int) = LinearLayout.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
        topMargin = s.dp(top); bottomMargin = s.dp(bottom)
    }

    private fun quote(text: String): View = s.text(text, 13f, Palette.MUTED).apply {
        background = s.rounded(Palette.PANEL, 10f)
        setPadding(s.dp(12), s.dp(10), s.dp(12), s.dp(10))
        maxLines = 3
        ellipsize = android.text.TextUtils.TruncateAt.END
    }

    // r2: "Remark on this line", the line, a box, and Save. Save is offered
    // only with text in the box; it is handed the line picked and the text
    // as typed. r5 (item 9): when the block has two or more lines, the sheet
    // asks "Remark on which line?" and lists them, the picked one in blue;
    // a tap picks another.
    fun write(choice: RemarkModel.Choice, onSave: (RemarkModel.Line, String) -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(20), 0, s.dp(20), s.dp(24)) }
        var picked = choice.picked
        if (choice.lines.size < 2) {
            body.addView(s.text("Remark on this line", 18f, bold = true), wrap(4, 10))
            body.addView(quote(choice.lines[0].text), wrap(0, 12))
        } else {
            body.addView(s.text("Remark on which line?", 18f, bold = true), wrap(4, 4))
            body.addView(s.text(RemarkModel.whichLine(choice.lines.size), 13f, Palette.MUTED), wrap(0, 10))
            val rows = choice.lines.map { line ->
                s.text(line.text, 14f).apply { setPadding(s.dp(12), s.dp(10), s.dp(12), s.dp(10)) }
            }
            fun paint() = rows.forEachIndexed { i, row ->
                row.background = if (i == picked) s.rounded(Palette.ACCENT_BG, 10f, Palette.ACCENT, 2f) else s.rounded(Palette.BG, 10f, Palette.RULE)
                row.setTextColor(if (i == picked) Palette.ACCENT else Palette.INK)
                row.isSelected = i == picked
            }
            rows.forEachIndexed { i, row ->
                row.setOnClickListener { picked = i; paint() }
                body.addView(row, wrap(0, 6))
            }
            paint()
            body.addView(View(a), wrap(0, 6))
        }
        val box = EditText(a).apply {
            hint = "Write a remark"
            textSize = 15f
            minLines = 3
            gravity = Gravity.TOP or Gravity.START
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            setTextColor(Palette.INK)
            setHintTextColor(Palette.MUTED)
            background = s.rounded(Palette.BG, 10f, Palette.ACCENT, 2f)
            setPadding(s.dp(12), s.dp(10), s.dp(12), s.dp(10))
        }
        body.addView(box, wrap(0, 12))
        val save = s.text("Save remark", 15f, android.graphics.Color.WHITE, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.ACCENT, 22f)
            setOnClickListener { box.text.toString().takeIf { it.isNotBlank() }?.let { onSave(choice.lines[picked], it) } }
        }
        body.addView(save, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(44)))
        val saved = s.text(RemarkModel.SAVED_LINE, 12f, Palette.MUTED, gravity = Gravity.CENTER)
        body.addView(saved, wrap(10, 0))
        // When the keyboard opens, the sheet scrolls so Save shows above it.
        // With item 9's rows the sheet is taller, and on the S24 the keyboard
        // covered Save until the sheet was scrolled by hand. Only a change in
        // the window's visible height moves it, so a scroll by hand stays.
        var shown = -1
        val frame = android.graphics.Rect()
        body.viewTreeObserver.addOnGlobalLayoutListener(object : android.view.ViewTreeObserver.OnGlobalLayoutListener {
            override fun onGlobalLayout() {
                if (!body.isAttachedToWindow) { body.viewTreeObserver.removeOnGlobalLayoutListener(this); return }
                body.getWindowVisibleDisplayFrame(frame)
                if (frame.height() == shown) return
                shown = frame.height()
                if (box.hasFocus()) save.requestRectangleOnScreen(android.graphics.Rect(0, 0, save.width, saved.bottom - save.top), true)
            }
        })
        box.requestFocus()
        return body
    }

    // r3/r4: the line's remarks, oldest first; this phone's unsent one is
    // amber and says it waits; "Add a remark…" at the foot opens r2.
    fun list(lineText: String, remarks: List<RemarkModel.Remark>, zone: java.time.ZoneId, onAdd: () -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(20), 0, s.dp(20), s.dp(24)) }
        body.addView(s.text(RemarkModel.heading(remarks.size), 18f, bold = true), wrap(4, 10))
        body.addView(quote(lineText), wrap(0, 12))
        for (r in remarks) {
            val waits = r.mine && r.waiting
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = if (waits) s.rounded(Palette.WARN_BG, 10f, Palette.WARN_RULE) else s.rounded(Palette.BG, 10f, Palette.RULE)
                setPadding(s.dp(12), s.dp(10), s.dp(12), s.dp(10))
            }
            val who = RemarkModel.author(r) + " · " + RemarkModel.stamp(r.at, zone)
            card.addView(s.text(who, 12f, if (waits) Palette.WARN else Palette.MUTED, bold = true).apply {
                isSingleLine = true; ellipsize = android.text.TextUtils.TruncateAt.MIDDLE
            })
            card.addView(s.text(r.text, 15f), wrap(4, 0))
            if (waits) card.addView(s.text(RemarkModel.WAITS, 11f, Palette.WARN), wrap(4, 0))
            body.addView(card, wrap(0, 8))
        }
        body.addView(s.text("Add a remark…", 15f, Palette.MUTED).apply {
            background = s.rounded(Palette.BG, 10f, Palette.RULE)
            setPadding(s.dp(12), s.dp(12), s.dp(12), s.dp(12))
            setOnClickListener { onAdd() }
        }, wrap(4, 0))
        return body
    }
}
