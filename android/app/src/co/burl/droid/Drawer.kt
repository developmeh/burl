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
import org.json.JSONArray

// Plan 1507, SLICE DROID-SCREENS: the tree in a drawer, android-tree.svg.
// A 330 dp panel over the page with the page dimmed beside it; a header
// naming the copy and its age; a title search; the tree, 48 dp a row and
// 18 dp a level, the note showing in an accent pill; open-question badges
// (TreeModel says which); and "Open a burl link…" at the foot. The sizes
// and colours are the frame's own.
// k1's row: the pair state's words ("● paired with nixos") in its colour.
class PhoneRow(val state: String, val color: Int, val onOpen: () -> Unit)

// SYNCLOG y1: the "Sync history" row above "This phone".
class HistoryRow(val line: String, val onOpen: () -> Unit)

class Drawer(private val a: Activity, private val s: Screens) {
    // What expanded rows the reader opened, kept while the app runs.
    val expanded = mutableSetOf<Long>()
    private var query = ""

    // The drawer over `page`: the panel and the scrim, as one view to add
    // on top. `showing` is the note on the page, or null.
    // `onOpenLink` opens what a search by id names, as a burl link lands.
    // `focusSearch` (the pill's Search, REVIEW 1588 §2 C) opens it with the
    // search box focused and the keyboard up. `count` is DROID-MULTI m1's
    // "4 ▾" at the head, the notebooks on the phone; a tap on the head
    // calls `onNotebooks`, the list (m2).
    fun build(model: TreeModel, title: String, subline: String, showing: Long?,
              onOpen: (TreeModel.Row) -> Unit, onOpenLink: (BurlLink) -> Unit,
              onLink: () -> Unit, onClose: () -> Unit, focusSearch: Boolean = false, bottomRoom: Int = 0,
              phone: PhoneRow? = null, history: HistoryRow? = null, count: String? = null, onNotebooks: (() -> Unit)? = null): View {
        showing?.let { expanded += model.ancestors(it) }
        val over = FrameLayout(a)
        over.addView(View(a).apply {
            setBackgroundColor(Color.argb((0.32 * 255).toInt(), 0, 0, 0))
            setOnClickListener { onClose() }
        }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        val panel = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Palette.BG)
            isClickable = true // a tap on the panel never reaches the scrim
            // The pill floats over the drawer, as the way to close it (S24 run
            // 1, D1 and D9), so the panel keeps room for it at its foot.
            setPadding(0, 0, 0, bottomRoom)
        }
        // The head: on a panel-coloured card with the count at its end when
        // the phone holds notebooks (m1), as the bare title before.
        val head = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            if (count != null) {
                background = s.rounded(Palette.PANEL, 10f)
                setPadding(s.dp(12), s.dp(8), s.dp(12), s.dp(8))
                contentDescription = "Notebooks on this phone"
                onNotebooks?.let { go -> setOnClickListener { go() } }
            }
        }
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        words.addView(s.text(title, 18f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
        words.addView(s.text(subline, 12f, Palette.MUTED), LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(4) })
        head.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (count != null) head.addView(s.text(count, 14f, Palette.MUTED, bold = true))
        if (count != null) panel.addView(head, margins(12, 12, 12, 0)) else panel.addView(head, margins(20, 22, 16, 0))

        val search = EditText(a).apply {
            hint = "Search titles, or an id"
            setText(query)
            textSize = 14f
            setTextColor(Palette.INK)
            setHintTextColor(Palette.MUTED)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT
            background = s.rounded(Palette.PANEL, 20f)
            setPadding(s.dp(20), 0, s.dp(16), 0)
        }
        panel.addView(search, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(40))
            .apply { setMargins(s.dp(16), s.dp(14), s.dp(16), s.dp(10)) })

        // DROID-TREENAV (REVIEW 1677 item 2, as tree-p1-drawer-proposed draws
        // it): two buttons under the search box, and a strip naming where the
        // open note is. The list opens scrolled to the open note.
        val list = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val scroll = ScrollView(a).apply { addView(list) }
        fun scrollToShowing() = scroll.post {
            scroll.scrollTo(0, TreeModel.scrollTarget(model.indexOf(model.lines(expanded), showing), s.dp(48), scroll.height))
        }
        fun treeButton(label: String, go: () -> Unit) = s.text(label, 14f, Palette.ACCENT, bold = true).apply {
            gravity = Gravity.CENTER
            background = s.rounded(Palette.PANEL, 20f)
            setOnClickListener { go() }
        }
        var render: () -> Unit = {}
        val controls = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        controls.addView(treeButton("Collapse all") { expanded.clear(); render() },
            LinearLayout.LayoutParams(0, s.dp(40), 1f).apply { rightMargin = s.dp(8) })
        controls.addView(treeButton("Show current") {
            expanded.clear()
            showing?.let { expanded += model.ancestorSet(it) }
            render(); scrollToShowing()
        }, LinearLayout.LayoutParams(0, s.dp(40), 1f))
        panel.addView(controls, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { setMargins(s.dp(16), 0, s.dp(16), s.dp(8)) })
        val hereWords = showing?.let { model.here(it) }.orEmpty()
        if (hereWords.isNotEmpty()) {
            val strip = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = s.rounded(Palette.ACCENT_BG, 12f)
                setPadding(s.dp(12), s.dp(8), s.dp(12), s.dp(8))
                contentDescription = "You are here: $hereWords"
            }
            strip.addView(s.text("You are here", 11f, Palette.MUTED, bold = true))
            strip.addView(s.text(hereWords, 12f, Palette.ACCENT))
            panel.addView(strip, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { setMargins(s.dp(16), 0, s.dp(16), s.dp(8)) })
        }
        panel.addView(scroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))

        render = {
            list.removeAllViews()
            // An id first, as android-tree-id draws it: the note it names as
            // one row, then the titles holding the same text.
            val hit = if (query.isBlank()) null else model.idHit(query)
            if (hit != null) {
                list.addView(s.text(hit.label, 12f, Palette.MUTED, bold = true), margins(20, 4, 16, 6))
                list.addView(idRow(model, hit, onOpenLink), LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, s.dp(56)).apply { setMargins(s.dp(8), 0, s.dp(8), s.dp(10)) })
            }
            val lines = if (query.isBlank()) model.lines(expanded) else model.matching(query)
            if (hit != null && lines.isNotEmpty())
                list.addView(s.text("TITLES HOLDING “${query.trim()}”", 12f, Palette.MUTED, bold = true),
                    margins(20, 8, 16, 2))
            if (lines.isEmpty() && query.isNotBlank() && hit == null)
                list.addView(s.text("No title holds “${query.trim()}”.", 14f, Palette.MUTED), margins(20, 12, 16, 0))
            for (line in lines) list.addView(row(line, line.row.id == showing, onOpen) {
                if (!expanded.add(line.row.id)) expanded.remove(line.row.id)
                render()
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(48))
                .apply { setMargins(s.dp(8), 0, s.dp(8), 0) })
        }
        search.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(t: CharSequence?, st: Int, c: Int, after: Int) {}
            override fun onTextChanged(t: CharSequence?, st: Int, before: Int, c: Int) {}
            override fun afterTextChanged(e: Editable?) {
                val before = query
                query = e?.toString() ?: ""
                render()
                // Clearing the search brings the tree back at the open note.
                if (TreeModel.returnsToCurrent(before, query)) scrollToShowing()
            }
        })
        render()
        if (query.isBlank() && !focusSearch) scrollToShowing()

        panel.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)))
        // k1 (REVIEW 1625 Q1: "a row at the drawer's foot, as k1 draws it,
        // opening k2"): "This phone" and its pair state in a few words.
        if (history != null) {
            val row = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(s.dp(20), 0, s.dp(16), 0)
                setOnClickListener { history.onOpen() }
            }
            val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            words.addView(s.text("Sync history", 15f, bold = true))
            words.addView(s.text(history.line, 12f, Palette.MUTED))
            row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            row.addView(s.text("\u203a", 18f, Palette.MUTED))
            panel.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(63)))
            panel.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)))
        }
        if (phone != null) {
            val row = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setBackgroundColor(Palette.ACCENT_BG)
                setPadding(s.dp(20), 0, s.dp(16), 0)
                setOnClickListener { phone.onOpen() }
            }
            val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            words.addView(s.text("This phone", 15f, bold = true))
            words.addView(s.text(phone.state, 12f, phone.color))
            row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            row.addView(s.text("›", 18f, Palette.MUTED))
            panel.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(63)))
            panel.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)))
        }
        panel.addView(s.text("Open a burl link…", 15f, Palette.ACCENT, bold = true).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s.dp(20), 0, s.dp(16), 0)
            setOnClickListener { onLink() }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(63)))

        over.addView(panel, FrameLayout.LayoutParams(s.dp(330), ViewGroup.LayoutParams.MATCH_PARENT, Gravity.START))
        if (focusSearch) search.post {
            search.requestFocus()
            (a.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                .showSoftInput(search, android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT)
        }
        return over
    }

    // The row a search by id puts first: the note's title in accent with
    // its path under it and its badge, or, for a note the copy lacks, a
    // line saying so. A tap opens it as a burl link lands, which for a
    // stable id or a link the copy lacks is android-link-missing; a number
    // the copy has no note for names nothing to open.
    private fun idRow(model: TreeModel, hit: TreeModel.IdHit, onOpenLink: (BurlLink) -> Unit): View {
        val r = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s.dp(16), 0, s.dp(12), 0)
            background = s.rounded(if (hit.row != null) Palette.ACCENT_BG else Palette.PANEL, 12f)
            hit.link?.let { link -> setOnClickListener { onOpenLink(link) } }
        }
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val row = hit.row
        if (row != null) {
            words.addView(s.text(row.title, 15f, Palette.ACCENT, bold = true).apply {
                isSingleLine = true; ellipsize = TextUtils.TruncateAt.END
            })
            val path = model.path(row.id)
            if (path.isNotEmpty()) words.addView(s.text(path, 12f, Palette.MUTED).apply {
                isSingleLine = true; ellipsize = TextUtils.TruncateAt.START
            })
        } else {
            words.addView(s.text("Not in your copy", 15f, Palette.INK, bold = true))
            words.addView(s.text(if (hit.link != null) "A tap says what you can do." else "Nothing in this copy has that id.",
                12f, Palette.MUTED))
        }
        r.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        val badge = row?.let { model.badge(it.id, expanded = true) } ?: 0
        if (badge > 0) r.addView(s.text("$badge ?", 12f, Palette.WARN, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.WARN_BG, 11f)
            setPadding(s.dp(8), 0, s.dp(8), 0)
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(22)).apply { marginStart = s.dp(8) })
        return r
    }

    // One tree row: the arrow (a tap toggles it), the title (a tap opens
    // the note), and the badge.
    private fun row(line: TreeModel.Line, isShowing: Boolean, onOpen: (TreeModel.Row) -> Unit,
                    onToggle: () -> Unit): View {
        val r = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            // The frame's arrow sits at 20 + 18 per level from the panel's
            // edge; the row itself starts 8 in, for the pill.
            setPadding(s.dp(12 + line.depth * 18), 0, s.dp(12), 0)
            if (isShowing) background = s.rounded(Palette.ACCENT_BG, 24f)
            setOnClickListener { onOpen(line.row) }
        }
        r.addView(s.text(if (!line.hasKids) " " else if (line.expanded) "▾" else "▸", 14f, Palette.MUTED).apply {
            gravity = Gravity.CENTER_VERTICAL
            if (line.hasKids) setOnClickListener { onToggle() }
        }, LinearLayout.LayoutParams(s.dp(18), ViewGroup.LayoutParams.MATCH_PARENT))
        r.addView(s.text(line.row.title, 15f, if (isShowing) Palette.ACCENT else Palette.INK, bold = isShowing).apply {
            isSingleLine = true; ellipsize = TextUtils.TruncateAt.END
        }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (line.badge > 0) r.addView(s.text("${line.badge} ?", 12f, Palette.WARN, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.WARN_BG, 11f)
            typeface = Typeface.DEFAULT_BOLD
            setPadding(s.dp(8), 0, s.dp(8), 0)
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(22)).apply { marginStart = s.dp(8) })
        return r
    }

    private fun margins(l: Int, t: Int, r: Int, b: Int) =
        LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { setMargins(s.dp(l), s.dp(t), s.dp(r), s.dp(b)) }

    companion object {
        // Engine.tree's JSON (org.json is Android's, so this stays out of
        // the JVM-tested TreeModel).
        fun parse(json: String): TreeModel {
            val arr = JSONArray(json)
            return TreeModel((0 until arr.length()).map { i ->
                val o = arr.getJSONObject(i)
                TreeModel.Row(o.getLong("id"), o.getString("sid"), if (o.isNull("parent")) null else o.getLong("parent"),
                    o.getString("title"), o.getInt("open"), o.optString("page", ""),
                    if (o.isNull("home")) null else o.optLong("home"), o.optString("updated", ""))
            })
        }
    }
}
