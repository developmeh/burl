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
class Drawer(private val a: Activity, private val s: Screens) {
    // What expanded rows the reader opened, kept while the app runs.
    val expanded = mutableSetOf<Long>()
    private var query = ""

    // The drawer over `page`: the panel and the scrim, as one view to add
    // on top. `showing` is the note on the page, or null.
    fun build(model: TreeModel, title: String, subline: String, showing: Long?,
              onOpen: (TreeModel.Row) -> Unit, onLink: () -> Unit, onClose: () -> Unit): View {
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
        }
        panel.addView(s.text(title, 18f, bold = true).apply {
            isSingleLine = true; ellipsize = TextUtils.TruncateAt.END
        }, margins(20, 22, 16, 0))
        panel.addView(s.text(subline, 12f, Palette.MUTED), margins(20, 4, 16, 0))

        val search = EditText(a).apply {
            hint = "Search titles"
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

        val list = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        panel.addView(ScrollView(a).apply { addView(list) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))

        fun render() {
            list.removeAllViews()
            val lines = if (query.isBlank()) model.lines(expanded) else model.matching(query)
            if (lines.isEmpty() && query.isNotBlank())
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
            override fun afterTextChanged(e: Editable?) { query = e?.toString() ?: ""; render() }
        })
        render()

        panel.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)))
        panel.addView(s.text("Open a burl link…", 15f, Palette.ACCENT, bold = true).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s.dp(20), 0, s.dp(16), 0)
            setOnClickListener { onLink() }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(63)))

        over.addView(panel, FrameLayout.LayoutParams(s.dp(330), ViewGroup.LayoutParams.MATCH_PARENT, Gravity.START))
        return over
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
                    o.getString("title"), o.getInt("open"), o.optString("page", ""))
            })
        }
    }
}
