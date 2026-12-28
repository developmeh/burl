package co.burl.droid

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.text.Editable
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

// Plan 1507, SLICE DROID-SCREENS: what a burl link draws.
// android-open-link.svg: "Opened from a link" and the address above the
// page, the note's title under it, and the linked line highlighted in the
// page (HIGHLIGHT_JS). android-link-missing.svg: the same strip, then
// "This note is not on this phone" with Sync and Back to the tree. And the
// paste box behind the drawer's "Open a burl link…" (Paul, 2026-11-19, on
// note 1564: "Paste box, prefilled"), which no frame draws: a small box
// with a paste field, filled when the clipboard holds a link, and Open.
class LinkScreens(private val a: Activity, private val s: Screens) {
    // The strip at the page's top: 380 x 52 dp, the panel grey, 8 dp
    // corners, the address in monospace with its middle elided as the
    // frame does ("burl://note/01a1e5a0…#01a1e5a0476…").
    fun strip(link: BurlLink, title: String?): View {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Palette.BG) }
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(Palette.PANEL, 8f)
            setPadding(s.dp(12), s.dp(8), s.dp(12), s.dp(8))
        }
        box.addView(s.text("Opened from a link", 12f, Palette.MUTED))
        box.addView(s.text(link.address, 13f).apply {
            typeface = Typeface.MONOSPACE
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.MIDDLE
        })
        col.addView(box, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { setMargins(s.dp(16), s.dp(12), s.dp(16), 0) })
        if (title != null) col.addView(s.text(title, 13f, Palette.MUTED).apply {
            isSingleLine = true; ellipsize = TextUtils.TruncateAt.END
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { setMargins(s.dp(16), s.dp(14), s.dp(16), s.dp(4)) })
        return col
    }

    // android-link-missing.svg, under `bar`.
    fun missing(bar: View, link: BurlLink, notebooks: Int, home: String,
                onSync: (() -> Unit)?, onTree: () -> Unit, synced: Boolean = false): View {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Palette.BG) }
        col.addView(bar)
        col.addView(strip(link, null))
        val body = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(s.dp(40), s.dp(132), s.dp(40), 0)
        }
        body.addView(s.text(LinkWords.MISSING_TITLE, 18f, bold = true, gravity = Gravity.CENTER))
        body.addView(s.text(if (synced) LinkWords.stillMissingLine(notebooks, home) else LinkWords.missingLine(notebooks),
            14f, Palette.MUTED), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(18) })
        if (onSync != null) body.addView(pill("Sync with $home now", primary = true, onSync), pillLp(top = 42))
        body.addView(pill("Back to the tree", primary = false, onTree), pillLp(top = if (onSync != null) 12 else 42))
        col.addView(body, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        return col
    }

    // One computer a look found: its notebook, where it is, and the mark for
    // one this phone never met.
    class LookRow(val title: String, val where: String, val mark: String?, val onPick: () -> Unit)

    class Pill(val label: String, val primary: Boolean, val onClick: () -> Unit)

    // The frames of REVIEW 3020 that stand where android-link-missing.svg
    // stands: under `bar` and the strip, the headline, `above`, the rows,
    // `below` and the pills. Every word of a row is in a native view.
    fun look(bar: View, link: BurlLink, above: List<String>, rows: List<LookRow>, below: List<String>,
             pills: List<Pill>, under: String? = null): View {
        val col = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Palette.BG) }
        col.addView(bar)
        col.addView(strip(link, null))
        val body = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(s.dp(24), s.dp(48), s.dp(24), s.dp(16))
        }
        fun add(v: View, top: Int) = body.addView(v, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(top) })
        add(s.text(LinkWords.MISSING_TITLE, 18f, bold = true, gravity = Gravity.CENTER), 0)
        for (words in above) add(s.text(words, 14f, Palette.MUTED), 18)
        for (row in rows) add(lookRow(row), 14)
        for (words in below) add(s.text(words, 14f, Palette.MUTED), 18)
        pills.forEachIndexed { i, p -> body.addView(pill(p.label, p.primary, p.onClick), pillLp(top = if (i == 0) 32 else 12)) }
        if (under != null) add(s.text(under, 14f, Palette.MUTED), 18)
        col.addView(ScrollView(a).apply { addView(body) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        return col
    }

    private fun lookRow(row: LookRow): View {
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(Palette.PANEL, 8f, Palette.RULE)
            setPadding(s.dp(14), s.dp(12), s.dp(14), s.dp(12))
            setOnClickListener { row.onPick() }
        }
        box.addView(s.text(row.title, 15f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
        box.addView(s.text(row.where, 12f, Palette.MUTED).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.MIDDLE })
        if (row.mark != null) box.addView(s.text(row.mark, 12f, Palette.WARN, bold = true))
        return box
    }

    // The paste box, over `under` (whatever screen is showing), on a scrim.
    // Open is enabled only for text that is a burl link; anything else says
    // why under the field.
    fun pasteBox(prefill: BurlLink?, onOpen: (BurlLink) -> Unit, onCancel: () -> Unit): View {
        val over = FrameLayout(a).apply {
            setBackgroundColor(Color.argb((0.32 * 255).toInt(), 0, 0, 0))
            setOnClickListener { onCancel() }
        }
        val card = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(Palette.BG, 12f)
            setPadding(s.dp(20), s.dp(20), s.dp(20), s.dp(16))
            isClickable = true
        }
        card.addView(s.text("Open a burl link", 17f, bold = true))
        card.addView(s.text(if (prefill != null) "From your clipboard. Open it, or paste another."
                            else "Paste a burl://note/… link.", 13f, Palette.MUTED),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { topMargin = s.dp(6) })
        val field = EditText(a).apply {
            setText(prefill?.full ?: "")
            hint = "burl://note/…"
            textSize = 13f
            typeface = Typeface.MONOSPACE
            setTextColor(Palette.INK)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            background = s.rounded(Palette.BG, 6f, Palette.ACCENT, 2f)
            setPadding(s.dp(12), 0, s.dp(12), 0)
        }
        card.addView(field, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(44))
            .apply { topMargin = s.dp(14) })
        val problem = s.text("", 12f, Palette.NOTE)
        card.addView(problem, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(6) })
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.END }
        val cancel = s.text("Cancel", 15f, Palette.INK, bold = true, gravity = Gravity.CENTER).apply {
            setPadding(s.dp(16), 0, s.dp(16), 0)
            setOnClickListener { onCancel() }
        }
        val open = s.text("Open", 15f, Color.WHITE, bold = true, gravity = Gravity.CENTER).apply {
            setPadding(s.dp(22), 0, s.dp(22), 0)
        }
        fun refresh() {
            val text = field.text.toString()
            val link = BurlLink.parse(text)
            s.setEnabled(open, link != null)
            problem.text = if (link == null && text.isNotBlank()) "That is not a burl link: it starts burl://note/ and an id." else ""
        }
        open.setOnClickListener { BurlLink.parse(field.text.toString())?.let(onOpen) }
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(t: CharSequence?, st: Int, c: Int, after: Int) {}
            override fun onTextChanged(t: CharSequence?, st: Int, before: Int, c: Int) {}
            override fun afterTextChanged(e: Editable?) = refresh()
        })
        row.addView(cancel, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(44)))
        row.addView(open, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(44))
            .apply { marginStart = s.dp(8) })
        card.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(10) })
        refresh()
        over.addView(card, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER).apply { setMargins(s.dp(24), 0, s.dp(24), 0) })
        if (prefill == null) field.requestFocus()
        return over
    }

    private fun pill(label: String, primary: Boolean, onClick: () -> Unit): TextView =
        s.text(label, 15f, if (primary) Color.WHITE else Palette.INK, bold = true, gravity = Gravity.CENTER).apply {
            background = if (primary) s.rounded(Palette.ACCENT, 22f) else s.rounded(Palette.BG, 22f, Palette.RULE)
            setOnClickListener { onClick() }
        }

    private fun pillLp(top: Int) = LinearLayout.LayoutParams(s.dp(292), s.dp(44)).apply { topMargin = s.dp(top) }

    companion object {
        // Run on the landed page once it has loaded. __Q__ is the question's
        // ordinal (or -1) and __TEXT__ a JSON string to search for (Findable).
        // A question lands on its card, exactly, by the ordinal the card
        // carries; any other line, on the first block whose text holds
        // TEXT. The found block gets the frame's highlight (a pale yellow
        // band, 8 dp wider than it each side, with a 4 dp amber bar), and
        // the page scrolls so the heading above it is at the top, as the
        // frame shows the section's heading over the linked card. Answers
        // whether it found anything, for the log.
        const val HIGHLIGHT_JS = """
            (function (q, text) {
              var el = null;
              if (q >= 0) el = document.querySelector('section.burl-question[data-burl-question="' + q + '"]');
              if (!el && text) {
                var blocks = document.querySelectorAll('h1,h2,h3,h4,h5,h6,p,li,td,th,pre,blockquote,dt,dd');
                for (var i = 0; i < blocks.length && !el; i++)
                  if ((blocks[i].textContent || '').replace(/\s+/g, ' ').indexOf(text) >= 0) el = blocks[i];
              }
              if (!el) return false;
              el.style.background = '#fff6c9';
              el.style.boxShadow = '-8px 0 0 #fff6c9, 8px 0 0 #fff6c9, -12px 0 0 #e0b400';
              el.style.borderRadius = '8px';
              var head = null, all = document.querySelectorAll('h1,h2,h3,h4,h5,h6');
              for (var j = 0; j < all.length; j++) {
                if (el.contains(all[j])) break;
                if (all[j].compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING) head = all[j]; else break;
              }
              var target = el;
              if (head && el.getBoundingClientRect().top - head.getBoundingClientRect().top < window.innerHeight * 0.5) target = head;
              window.scrollTo(0, Math.max(0, target.getBoundingClientRect().top + window.scrollY - 8));
              return true;
            })(__Q__, __TEXT__)
        """
    }
}
