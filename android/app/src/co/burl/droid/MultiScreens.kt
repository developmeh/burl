package co.burl.droid

import android.app.Activity
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.TextView

// Plan 1507, SLICE DROID-MULTI: the screens of REVIEW 1628's m2
// (notebooks), m3r-add-found (what this network serves) and m6 (remove),
// drawn as the frames draw them and worded by Notebooks and Found.
class MultiScreens(private val a: Activity, private val s: Screens) {
    // One m2 card, as MainActivity reads it off the notebook's own
    // preferences, its pairing and the answers waiting in its copy.
    class Card(val book: Notebooks.Notebook, val pairing: Notebooks.Pairing, val synced: String, val pending: Int,
               val open: Boolean, val remarks: Int = 0, val sync: SyncQueue.Card = SyncQueue.Card.Idle,
               val canceled: Boolean = false, val failed: Boolean = false, val questions: Int = 0, val conflicts: Int = 0)

    // DROID-BADGE: each card's two pills by notebook id, to paint a count
    // that arrives without drawing the list again.
    private val badges = HashMap<String, View>()
    private val owing = HashMap<String, View>()

    fun paintOpen(id: String, open: Int) = paintPill(badges[id], open, BellModel.heading(open))
    fun paintConflicts(id: String, owed: Int) = paintPill(owing[id], owed, ConflictModel.heading(owed))

    private fun paintPill(press: View?, n: Int, said: String) {
        if (press !is FrameLayout) return
        val words = BellModel.badge(n)
        press.visibility = if (words == null) View.GONE else View.VISIBLE
        ((press.getChildAt(0) as LinearLayout).getChildAt(1) as TextView).text = words ?: ""
        press.contentDescription = said
    }

    // A pill that takes its own press: the glyph and the number as drawn
    // (conflict-cards-a.svg), in a press area larger than the pill.
    private fun pill(kind: Icon.Kind, ink: Int, fill: Int, onPress: () -> Unit): FrameLayout {
        val look = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = s.rounded(fill, 9f)
            setPadding(s.dp(5), 0, s.dp(6), 0)
        }
        look.addView(Icon(a, kind, ink), LinearLayout.LayoutParams(s.dp(13), s.dp(13)).apply { marginEnd = s.dp(3) })
        look.addView(s.text("", 11f, ink, bold = true))
        return FrameLayout(a).apply {
            minimumWidth = s.dp(44)
            addView(look, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(18), Gravity.CENTER))
            setOnClickListener { onPress() }
        }
    }

    // M8 (frame p8): Sync all above the cards, and each card's Sync, Stop or
    // Cancel. `running` is handed the running card's words, so the sync's
    // progress repaints them without drawing the list again.
    class Syncs(val onSync: (String) -> Unit, val onStop: () -> Unit, val onCancel: (String) -> Unit,
                val onSyncAll: () -> Unit, val running: (TextView) -> Unit)

    // m2: every notebook on this phone, the open one outlined. A tap opens
    // one (m5); ⋮ offers "Pair with this home" while it is not paired, "Change
    // home's address" (REVIEW 1744, c1) above
    // "Remove from this phone" (m6). The frame is returned so m6's sheet
    // can rise over it.
    fun notebooks(cards: List<Card>, back: () -> Unit, onOpen: (String) -> Unit, onPair: (String) -> Unit, onCode: (String) -> Unit, onChange: (String) -> Unit,
                  onRemove: (String) -> Unit, onAdd: () -> Unit, phone: PhoneRow? = null, syncs: Syncs? = null,
                  onQuestions: (String) -> Unit = {}, onConflicts: (String) -> Unit = {}): FrameLayout {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, s.dp(12), 0, s.dp(16)) }
        // p8: Sync all, full width, above the cards.
        syncs?.let { sy ->
            body.addView(s.text("Sync all", 15f, android.graphics.Color.WHITE, bold = true, gravity = Gravity.CENTER).apply {
                background = s.rounded(Palette.ACCENT, 10f)
                setOnClickListener { sy.onSyncAll() }
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(40)).apply {
                marginStart = s.dp(16); marginEnd = s.dp(16)
            })
        }
        badges.clear()
        for (c in cards) body.addView(card(c, onOpen, onQuestions, onConflicts, onPair, onCode, onChange, onRemove, syncs), s.lp(top = 12))
        // M5 (Paul, REVIEW 1908 item 3): This phone, moved here from the
        // drawer's foot, under the notebooks.
        if (phone != null) {
            body.addView(s.text("THIS PHONE", 12f, Palette.MUTED, bold = true), s.lp(top = 20))
            val row = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                background = s.rounded(Palette.PANEL, 10f)
                setPadding(s.dp(14), s.dp(12), s.dp(14), s.dp(12))
                setOnClickListener { phone.onOpen() }
            }
            val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            words.addView(s.text("This phone", 16f, bold = true))
            words.addView(s.text(phone.state, 12f, phone.color), s.lp(top = 2, side = 0))
            row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            row.addView(s.text("›", 18f, Palette.MUTED))
            body.addView(row, s.lp(top = 8))
        }
        val (foot, _) = s.bottom("Add a notebook", true, null, onAdd)
        val frame = FrameLayout(a)
        frame.addView(s.screen(s.bar("Notebooks", back, null), body, foot), FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        return frame
    }

    private fun card(c: Card, onOpen: (String) -> Unit, onQuestions: (String) -> Unit, onConflicts: (String) -> Unit, onPair: (String) -> Unit, onCode: (String) -> Unit, onChange: (String) -> Unit,
                     onRemove: (String) -> Unit, syncs: Syncs? = null): View {
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = s.rounded(Palette.BG, 10f, if (c.open) Palette.ACCENT else Palette.RULE, if (c.open) 2f else 1f)
            setPadding(s.dp(14), s.dp(12), s.dp(4), s.dp(12))
            setOnClickListener { onOpen(c.book.id) }
        }
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        // The pills sit after the name (REVIEW 3116). Each takes its own
        // press; the name is the one that shrinks. Their press areas are
        // taller than the name, taken back by the margins, so the card
        // keeps its height.
        val name = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        name.addView(s.text(c.book.label, 16f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        val asked = pill(Icon.Kind.QUESTION, Palette.WARN, Palette.WARN_BG) { onQuestions(c.book.id) }
        val owed = pill(Icon.Kind.CONFLICT, Palette.ACCENT, Palette.ACCENT_BG) { onConflicts(c.book.id) }
        for (press in listOf(asked, owed)) name.addView(press,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(32))
                .apply { marginStart = s.dp(4); topMargin = -s.dp(6); bottomMargin = -s.dp(6) })
        badges[c.book.id] = asked
        owing[c.book.id] = owed
        paintOpen(c.book.id, c.questions)
        paintConflicts(c.book.id, c.conflicts)
        // The row wraps its content, so the name's weight only takes from it
        // when the two do not fit, and never pushes the badge to the far side.
        words.addView(name, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        words.addView(s.text(Notebooks.cardWhere(c.book), 12f, Palette.MUTED).apply {
            isSingleLine = true; ellipsize = TextUtils.TruncateAt.MIDDLE
        }, s.lp(top = 2, side = 0))
        // One that is not paired asks for a code first, on a screen that says it.
        if (c.pairing != Notebooks.Pairing.NOT_PAIRED) Notebooks.webServerWarning(c.book.address, code = false)?.let {
            words.addView(s.text(it, 12f, Palette.NOTE), s.lp(top = 2, side = 0))
        }
        val state = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val tone = when (c.pairing) {
            Notebooks.Pairing.PAIRED -> Palette.OK
            Notebooks.Pairing.NOT_PAIRED -> Palette.OFF
            Notebooks.Pairing.STOPPED -> Palette.WARN
        }
        state.addView(s.text("● ${Notebooks.cardState(c.book.home, c.pairing)}", 12f, tone))
        state.addView(s.text(Notebooks.cardNote(c.pairing, c.synced, c.pending, c.remarks, c.canceled, c.failed), 12f, Palette.MUTED),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { marginStart = s.dp(12) })
        words.addView(state, s.lp(top = 6, side = 0))
        // M8 (p8): the sync's line under the card's state, and its button.
        val action: Pair<String, () -> Unit>? = when (val sy = c.sync) {
            is SyncQueue.Card.Running -> {
                val line = s.text(sy.words, 12f, Palette.ACCENT, bold = true)
                words.addView(line, s.lp(top = 4, side = 0))
                syncs?.running?.invoke(line)
                syncs?.let { "Stop" to { it.onStop() } }
            }
            is SyncQueue.Card.Waits -> {
                words.addView(s.text(SyncQueue.waitsFor(sy.forLabel), 12f, Palette.WARN), s.lp(top = 4, side = 0))
                syncs?.let { "Cancel" to { it.onCancel(c.book.id) } }
            }
            SyncQueue.Card.Idle -> syncs?.let { "Sync" to { it.onSync(c.book.id) } }
        }
        box.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        action?.let { (label, run) ->
            box.addView(s.text(label, 13f, Palette.ACCENT, bold = true, gravity = Gravity.CENTER).apply {
                background = s.rounded(Palette.ACCENT_BG, 16f)
                setPadding(s.dp(12), s.dp(6), s.dp(12), s.dp(6))
                setOnClickListener { run() }
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        val more = s.text("⋮", 22f, Palette.MUTED, gravity = Gravity.CENTER).apply { contentDescription = "More" }
        more.setOnClickListener {
            val menu = PopupMenu(a, more)
            if (c.pairing == Notebooks.Pairing.NOT_PAIRED) menu.menu.add(0, 1, 0, "Pair with this home")
            if (c.pairing != Notebooks.Pairing.NOT_PAIRED) menu.menu.add(0, 4, 1, CodeSheet.ROW)
            menu.menu.add(0, 3, 2, Notebooks.CHANGE_ROW)
            menu.menu.add(0, 2, 3, "Remove from this phone")
            menu.setOnMenuItemClickListener { item ->
                when (item.itemId) { 1 -> onPair(c.book.id); 2 -> onRemove(c.book.id); 3 -> onChange(c.book.id); 4 -> onCode(c.book.id) }
                true
            }
            menu.show()
        }
        box.addView(more, LinearLayout.LayoutParams(s.dp(40), s.dp(48)))
        return box
    }

    // m6's sheet: what removing deletes, what it loses (only when answers
    // wait), and what it does not do.
    fun remove(book: Notebooks.Notebook, pending: Int, kept: Int, device: String, onKeep: () -> Unit, onRemove: () -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(16), 0, s.dp(16), s.dp(20)) }
        body.addView(s.text(Notebooks.removeTitle(book), 17f, bold = true), s.lp(top = 4, side = 0))
        body.addView(s.text(Notebooks.removeLine(book), 13f), s.lp(top = 10, side = 0))
        // A box each: answers that never reached home, and kept ones never taken.
        for ((lost, so) in listOfNotNull(Notebooks.removeLoss(book, pending), Notebooks.removeKeptLoss(kept))) {
            val warn = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = s.rounded(Palette.WARN_BG, 8f, Palette.WARN_RULE)
                setPadding(s.dp(14), s.dp(10), s.dp(14), s.dp(10))
            }
            warn.addView(s.text(lost, 13f, Palette.WARN, bold = true))
            warn.addView(s.text(so, 13f), s.lp(top = 4, side = 0))
            body.addView(warn, s.lp(top = 12, side = 0))
        }
        body.addView(s.text(Notebooks.removeKey(book, device), 13f), s.lp(top = 14, side = 0))
        val buttons = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        buttons.addView(s.text("Keep", 15f, Palette.INK, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.BG, 8f, Palette.RULE)
            setOnClickListener { onKeep() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f))
        buttons.addView(s.text("Remove", 15f, android.graphics.Color.WHITE, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.NOTE, 8f)
            setOnClickListener { onRemove() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f).apply { marginStart = s.dp(16) })
        body.addView(buttons, s.lp(top = 20, side = 0))
        return body
    }

    // m3r-add-found: the rows found so far, refreshed as adverts arrive,
    // and the way to type an address instead.
    class FoundList(val view: View, val rows: LinearLayout, val status: TextView)

    fun found(back: () -> Unit, onType: () -> Unit): FoundList {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, s.dp(14), 0, s.dp(16)) }
        val status = s.text("On this network · looking…", 12f, Palette.MUTED, bold = true)
        body.addView(status, s.lp())
        val rows = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        body.addView(rows, s.lp(top = 4, side = 0))
        val away = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(Palette.PANEL, 8f, Palette.RULE)
            setPadding(s.dp(14), s.dp(12), s.dp(14), s.dp(12))
        }
        away.addView(s.text("Not listed, or away from home?", 14f, bold = true))
        away.addView(s.text("Only the network you are on is searched; a VPN is not. Type the address instead.", 13f),
            s.lp(top = 6, side = 0))
        away.addView(s.text("Type an address ›", 13f, Palette.ACCENT, bold = true).apply { setOnClickListener { onType() } },
            s.lp(top = 8, side = 0))
        body.addView(away, s.lp(top = 18))
        return FoundList(s.screen(s.bar("Add a notebook", back, null), body, null), rows, status)
    }

    // `paired`: o4's row (REVIEW 1672), on the accent, its line in green.
    fun foundRow(row: Found.Row, line: String, onPick: () -> Unit, paired: Boolean = false): View {
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = if (paired) s.rounded(Palette.ACCENT_BG, 10f, Palette.ACCENT) else s.rounded(Palette.BG, 10f, Palette.RULE)
            setPadding(s.dp(14), s.dp(10), s.dp(10), s.dp(10))
            setOnClickListener { onPick() }
        }
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        words.addView(s.text(row.title, 16f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
        words.addView(s.text(line, 12f, if (paired) Palette.OK else Palette.MUTED, bold = paired), s.lp(top = 2, side = 0))
        words.addView(s.text(row.address, 11f, Palette.MUTED).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.MIDDLE },
            s.lp(top = 2, side = 0))
        box.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        box.addView(s.text("›", 20f, Palette.MUTED))
        return box
    }
}
