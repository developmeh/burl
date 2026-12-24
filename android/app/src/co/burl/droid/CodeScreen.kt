package co.burl.droid

import android.app.Activity
import android.graphics.Typeface
import android.view.Gravity
import android.view.View
import android.widget.LinearLayout

// The Show a code sheet (PHONECODE), drawn from what `CodeSheet` says.
// MainActivity fills it again as answers come and the seconds pass.
class CodeScreen(private val a: Activity, private val s: Screens, private val onPress: (CodeSheet.Button) -> Unit) {
    private val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(16), 0, s.dp(16), s.dp(20)) }

    val view: View = body

    fun show(sheet: CodeSheet.Sheet) {
        body.removeAllViews()
        body.addView(s.text(sheet.title, 17f, bold = true), s.lp(top = 4, side = 0))
        body.addView(s.text(sheet.sub, 13f, Palette.MUTED), s.lp(top = 4, side = 0))
        sheet.digits?.let { digits ->
            body.addView(s.text(digits, 40f, bold = true, gravity = Gravity.CENTER).apply {
                typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            }, s.lp(top = 16, side = 0))
        }
        sheet.timing?.let { body.addView(s.text(it, 13f, Palette.MUTED, gravity = Gravity.CENTER), s.lp(top = 4, side = 0)) }
        sheet.address?.let { body.addView(s.text(it, 14f, gravity = Gravity.CENTER), s.lp(top = 8, side = 0)) }
        for (box in sheet.boxes) body.addView(box(box), s.lp(top = 14, side = 0))
        body.addView(buttons(sheet.buttons), s.lp(top = 20, side = 0))
    }

    private fun box(box: CodeSheet.Box) = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        background = if (box.warn) s.rounded(Palette.WARN_BG, 8f, Palette.WARN_RULE) else s.rounded(Palette.PANEL, 8f, Palette.RULE)
        setPadding(s.dp(14), s.dp(10), s.dp(14), s.dp(10))
        addView(s.text(box.title, 13f, if (box.warn) Palette.WARN else Palette.INK, bold = true))
        for (line in box.lines) addView(s.text(line, 13f), s.lp(top = 4, side = 0))
    }

    private fun buttons(buttons: List<CodeSheet.Button>) = LinearLayout(a).apply {
        orientation = LinearLayout.HORIZONTAL
        buttons.forEachIndexed { i, button ->
            val main = i == buttons.lastIndex && buttons.size > 1
            addView(s.text(button.label, 15f, if (main) android.graphics.Color.WHITE else Palette.INK, bold = true,
                gravity = Gravity.CENTER).apply {
                background = if (main) s.rounded(Palette.NOTE, 8f) else s.rounded(Palette.BG, 8f, Palette.RULE)
                setOnClickListener { onPress(button) }
            }, LinearLayout.LayoutParams(0, s.dp(44), 1f).apply { if (i > 0) marginStart = s.dp(16) })
        }
    }
}
