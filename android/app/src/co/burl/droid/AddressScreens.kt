package co.burl.droid

import android.app.Activity
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView

// REVIEW 1744 (Paul, 2026-11-24, every question: the recommended option):
// the sheet of c2 "Change home's address", with c3 (checking), c5 (a
// different home answers), c6 (no answer) and c8 (not paired) as states of
// the same sheet, worded by Notebooks; REVIEW 2567 (Paul, 2026-12-13) adds
// the state for an address that answers stopped. The sheet never closes
// itself on a failure: the likeliest one is a VPN that is off, and the
// person tries again or cancels. MainActivity drives it and closes it on
// success.
class AddressSheet(private val a: Activity, private val s: Screens, private val book: Notebooks.Notebook,
                   private val paired: Boolean, private val onCancel: () -> Unit, private val onSave: (String) -> Unit) {
    private enum class State { IDLE, CHECKING, RETRY }

    private var state = State.IDLE
    private val headline = s.text("", 15f, Palette.WARN, bold = true)
    private val note = s.text("", 13f)
    private val stays = s.text("", 13f, Palette.MUTED)
    private val field = EditText(a)
    private val save = s.text("Save", 15f, android.graphics.Color.WHITE, bold = true, gravity = Gravity.CENTER)

    val view: View = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(16), 0, s.dp(16), s.dp(20)) }

    init {
        val body = view as LinearLayout
        body.addView(s.text(Notebooks.CHANGE_ROW, 17f, bold = true), s.lp(top = 4, side = 0))
        body.addView(s.text("${book.label} · ${book.home}", 13f, Palette.MUTED), s.lp(top = 4, side = 0))
        body.addView(s.text("Home's address", 12f, Palette.MUTED, bold = true), s.lp(top = 16, side = 0))
        field.apply {
            setText(Notebooks.inField(book.address))
            hint = "address:port"
            textSize = 16f
            setTextColor(Palette.INK)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            background = s.rounded(Palette.BG, 6f, Palette.ACCENT, 2f)
            setPadding(s.dp(14), 0, s.dp(14), 0)
            setSelection(text.length)
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(t: CharSequence?, st: Int, c: Int, after: Int) {}
                override fun onTextChanged(t: CharSequence?, st: Int, before: Int, c: Int) {}
                override fun afterTextChanged(e: Editable?) { if (state != State.CHECKING) idle(keepWords = false) }
            })
        }
        body.addView(field, s.lp(h = s.dp(48), top = 8, side = 0))
        body.addView(s.webServerLine(field, code = !paired), s.lp(top = 8, side = 0))
        body.addView(headline, s.lp(top = 14, side = 0))
        body.addView(note, s.lp(top = 8, side = 0))
        body.addView(stays, s.lp(top = 6, side = 0))
        val buttons = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        buttons.addView(s.text("Cancel", 15f, Palette.INK, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.BG, 8f, Palette.RULE)
            setOnClickListener { onCancel() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f))
        save.setOnClickListener { if (save.isEnabled) onSave(typed()) }
        buttons.addView(save, LinearLayout.LayoutParams(0, s.dp(44), 1f).apply { marginStart = s.dp(16) })
        body.addView(buttons, s.lp(top = 20, side = 0))
        idle(keepWords = false)
    }

    fun typed(): String = field.text.toString().trim()

    // c2, and c8 for a notebook that is not paired.
    private fun idle(keepWords: Boolean) {
        state = State.IDLE
        field.isEnabled = true
        if (!keepWords) {
            headline.visibility = View.GONE
            stays.visibility = View.GONE
            note.text = if (paired) Notebooks.addressChecks(book) else Notebooks.addressUnpaired(book)
        }
        label("Save", Notebooks.canChange(typed(), book))
    }

    private fun label(text: String, enabled: Boolean) {
        save.text = text
        s.setEnabled(save, enabled)
    }

    // c3: the field is read-only and Save reads Checking….
    fun checking() {
        state = State.CHECKING
        field.isEnabled = false
        headline.visibility = View.GONE
        note.text = Notebooks.addressAsking(book, typed())
        stays.text = Notebooks.addressWaits(book)
        stays.visibility = View.VISIBLE
        label(Notebooks.CHECKING, false)
    }

    // c5: a different home answered; nothing was saved.
    fun other() {
        idle(keepWords = true)
        headline.text = Notebooks.addressOtherTitle(typed())
        headline.visibility = View.VISIBLE
        note.text = Notebooks.ADDRESS_OTHER_WHY
        stays.text = Notebooks.addressStays(book)
        stays.visibility = View.VISIBLE
    }

    // REVIEW 2567: the new address answered that this phone is stopped;
    // nothing was saved, and the note names the next step.
    fun stopped() {
        idle(keepWords = true)
        headline.text = Notebooks.addressStoppedTitle(typed())
        headline.visibility = View.VISIBLE
        note.text = Notebooks.addressStoppedNext(book)
        stays.text = Notebooks.addressStays(book)
        stays.visibility = View.VISIBLE
    }

    // c6: nobody answered (or it failed in the engine's own words); Save
    // reads Try again.
    fun noAnswer(problem: String?) {
        idle(keepWords = true)
        state = State.RETRY
        headline.text = problem ?: Notebooks.addressNoAnswerTitle(typed())
        headline.visibility = View.VISIBLE
        note.text = Notebooks.addressNoAnswerLine(book)
        stays.visibility = View.GONE
        label("Try again", true)
    }
}
