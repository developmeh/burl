package co.burl.droid

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONObject

// Plan 1507, SLICE DROID-PULL: the three screens Paul approved as drawn
// (REVIEW 1578): first run, connect to home, and pick what to carry. Native
// views, as DROID-SCREENS has every screen but the page (note 1564). The
// colours and sizes are the frames' own (android-first-run.svg,
// android-connect.svg, android-pick.svg, 360x780 dp).
object Palette {
    val INK = Color.parseColor("#1d1f23")
    val MUTED = Color.parseColor("#5f6670")
    val RULE = Color.parseColor("#d9dce1")
    val BG = Color.parseColor("#ffffff")
    val PANEL = Color.parseColor("#f3f4f6")
    val ACCENT = Color.parseColor("#2f5fd0")
    val ACCENT_BG = Color.parseColor("#e8eefc")
    val ACCENT_OFF = Color.parseColor("#c9d3e6")
    val OK = Color.parseColor("#2e7d4f")
    val OK_BG = Color.parseColor("#e6f4ec")
    val WARN = Color.parseColor("#9a5b00")
    val WARN_BG = Color.parseColor("#fff3dd")
    val WARN_RULE = Color.parseColor("#e7c98f")
    val OFF = Color.parseColor("#6b7280")
    val OFF_BG = Color.parseColor("#eceef1")
    val NOTE = Color.parseColor("#b3261e")
}

// One note of home's list, as /titles sends it.
data class Title(val id: String, val parent: String?, val title: String, val count: Int)

// Home's answer to Engine.offer: who it is, and what it can fork. `name` is
// what home calls itself, for display only; null from a home that sends none.
// `words` is its host key's five words (libburl's Words.for), null when the
// fingerprint cannot be read as words or from an engine that sends none.
// `homeWords` is home's own five words, the ones it shows beside its code
// and the pick line shows (REVIEW 2558 item 5), null when the phone has
// not met home's key. `keyFingerprint` is the fingerprint of the new key home
// offered, null when it offered none (plan 2622, HK6c, F5d).
class Offer(val fingerprint: String, val titles: List<Title>, val name: String? = null,
            val words: String? = null, val homeWords: String? = null, val keyFingerprint: String? = null) {
    // The same offer, with home's own words where the engine sent none.
    fun withHomeWords(w: String?): Offer = Offer(fingerprint, titles, name, words, homeWords ?: w, keyFingerprint)

    val byId = titles.associateBy { it.id }
    val children: Map<String?, List<Title>> = titles.groupBy { it.parent }

    // "Plans › Active": the chosen note under its parent, as the frame's
    // button reads.
    fun label(id: String): String {
        val t = byId[id] ?: return id
        val parent = t.parent?.let { byId[it] }
        return if (parent != null) "${parent.title} › ${t.title}" else t.title
    }

    // Every note above `id`, so the picker opens with it showing.
    fun ancestors(id: String): List<String> {
        val out = mutableListOf<String>()
        var at = byId[id]?.parent
        while (at != null) { out += at; at = byId[at]?.parent }
        return out
    }

    companion object {
        fun parse(json: String): Offer {
            val o = JSONObject(json)
            val notes = o.getJSONArray("notes")
            val titles = (0 until notes.length()).map { i ->
                val n = notes.getJSONObject(i)
                Title(n.getString("id"), if (n.isNull("parent")) null else n.getString("parent"),
                    n.getString("title"), n.getInt("count"))
            }
            return Offer(o.getString("fingerprint"), titles,
                if (o.isNull("name")) null else o.optString("name").ifBlank { null },
                if (o.isNull("words")) null else o.optString("words").ifBlank { null },
                if (o.isNull("home_words")) null else o.optString("home_words").ifBlank { null },
                if (o.isNull("key_fingerprint")) null else o.optString("key_fingerprint").ifBlank { null })
        }
    }
}

// What the connect screen is for. Every one ends in a call to home with
// the code typed, because until DROID-KEY every call asks for one.
sealed class Purpose {
    // First contact: ask home for its titles, then pick.
    object Offer : Purpose()
    // Pull the note picked, when the code used to list them has changed.
    class Pull(val note: String, val label: String) : Purpose()
    // Send this copy's answers home and pull a fresh fork.
    class Sync(val note: String) : Purpose()
    // Ask home at `address` for its titles once its word has matched, when
    // the code typed at Connect has changed since (REVIEW 2611 N1b).
    class Titles(val address: String) : Purpose()
}

// Builds each screen into `host`. Holds no state of its own; MainActivity
// says what to show and what each button does.
class Screens(private val a: Activity) {
    private val density = a.resources.displayMetrics.density
    fun dp(v: Float) = (v * density).toInt()
    fun dp(v: Int) = dp(v.toFloat())

    fun text(s: String, size: Float, color: Int = Palette.INK, bold: Boolean = false,
             gravity: Int = Gravity.START): TextView = TextView(a).apply {
        text = s
        textSize = size
        setTextColor(color)
        if (bold) typeface = Typeface.DEFAULT_BOLD
        this.gravity = gravity
        setLineSpacing(0f, 1.15f)
    }

    fun rounded(fill: Int, radius: Float, stroke: Int? = null, strokeDp: Float = 1f) = GradientDrawable().apply {
        setColor(fill)
        cornerRadius = dp(radius).toFloat()
        if (stroke != null) setStroke(dp(strokeDp), stroke)
    }

    fun lp(w: Int = ViewGroup.LayoutParams.MATCH_PARENT, h: Int = ViewGroup.LayoutParams.WRAP_CONTENT,
                   top: Int = 0, side: Int = 16) =
        LinearLayout.LayoutParams(w, h).apply { setMargins(dp(side), dp(top), dp(side), 0) }

    // The chip at the bar's right: a dot and a word, in one of the frames'
    // states.
    fun chip(label: String, ok: Boolean): LinearLayout {
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), 0, dp(12), 0)
        }
        row.addView(View(a), LinearLayout.LayoutParams(dp(8), dp(8)).apply { marginEnd = dp(6) })
        row.addView(text(label, 12f, bold = true))
        paintChip(row, label, ok)
        return row
    }

    // Repaints a chip `chip` built, in place, so its age can tick over
    // ("just now" becomes "14:22") without rebuilding the bar.
    fun paintChip(row: LinearLayout, label: String, ok: Boolean) {
        val fg = if (ok) Palette.OK else Palette.OFF
        row.background = rounded(if (ok) Palette.OK_BG else Palette.OFF_BG, 14f)
        row.getChildAt(0).background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(fg) }
        (row.getChildAt(1) as TextView).apply { text = label; setTextColor(fg) }
    }

    // The app bar: menu or back, the title, and an optional chip. `onMenu`
    // makes the menu open the tree drawer (android-tree.svg).
    fun bar(title: String, back: (() -> Unit)?, chip: View?, onMenu: (() -> Unit)? = null): View {
        val bar = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Palette.BG)
            setPadding(dp(16), 0, dp(12), 0)
        }
        val lead: View = if (back != null) text("‹", 26f).apply { setOnClickListener { back() } }
                         else menuIcon().apply { onMenu?.let { m -> setOnClickListener { m() } } }
        bar.addView(lead, LinearLayout.LayoutParams(dp(36), dp(56)))
        bar.addView(text(title, 17f, bold = true), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (chip != null) bar.addView(chip, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(28)))
        val column = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        column.addView(bar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(56)))
        column.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1)))
        return column
    }

    // The frame's menu: three 20 x 2.5 dp bars, 7 dp apart, left-aligned
    // in a touch target the bar's height.
    private fun menuIcon(): View {
        val bars = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            contentDescription = "Menu"
        }
        for (i in 0 until 3) bars.addView(View(a).apply { background = rounded(Palette.INK, 1f) },
            LinearLayout.LayoutParams(dp(20), dp(2.5f)).apply { if (i > 0) topMargin = dp(4.5f) })
        return bars
    }

    // The full-width button at the foot, with an optional line above it.
    fun bottom(label: String, enabled: Boolean, above: String?, onClick: () -> Unit): Pair<View, TextView> {
        val foot = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Palette.BG)
        }
        foot.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1)))
        if (above != null) foot.addView(text(above, 12f, Palette.MUTED), lp(top = 6))
        val button = text(label, 15f, Color.WHITE, bold = true, gravity = Gravity.CENTER)
        setEnabled(button, enabled)
        button.setOnClickListener { if (button.isEnabled) onClick() }
        foot.addView(button, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(44))
            .apply { setMargins(dp(16), dp(14), dp(16), dp(14)) })
        return foot to button
    }

    fun setEnabled(button: TextView, enabled: Boolean) {
        button.isEnabled = enabled
        button.background = rounded(if (enabled) Palette.ACCENT else Palette.ACCENT_OFF, 22f)
    }

    // A screen: bar on top, body scrolling, foot pinned to the bottom, and
    // `top` (LINK-A's pairing strip, o2) between the bar and the body.
    fun screen(bar: View, body: View, foot: View?, top: View? = null): View {
        val column = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Palette.BG)
        }
        column.addView(bar)
        if (top != null) column.addView(top)
        column.addView(ScrollView(a).apply { addView(body) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        if (foot != null) column.addView(foot)
        return column
    }

    // android-first-run.svg: no copy on the phone yet.
    fun firstRun(onConnect: () -> Unit, onLink: () -> Unit): View {
        val body = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(16), dp(70), dp(16), dp(16))
        }
        val page = FrameLayout(a).apply { background = rounded(Palette.PANEL, 8f, Palette.RULE) }
        val lines = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(14), dp(20), 0, 0) }
        for (i in 0 until 4) lines.addView(View(a).apply { background = rounded(Palette.ACCENT_OFF, 2f) },
            LinearLayout.LayoutParams(dp(if (i % 2 == 0) 44 else 30), dp(5)).apply { bottomMargin = dp(9) })
        page.addView(lines)
        body.addView(page, LinearLayout.LayoutParams(dp(72), dp(88)))
        body.addView(text("Nothing on this phone yet", 19f, bold = true, gravity = Gravity.CENTER),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { topMargin = dp(36) })
        body.addView(text("burl here reads a copy of one part of your notebook, pulled from home. You " +
            "connect once and pick the part; after that, Sync brings it up to date and takes your answers home.",
            14f, Palette.MUTED, gravity = Gravity.CENTER), lp(top = 14, side = 12))
        body.addView(text("Open a burl link…", 15f, Palette.ACCENT, bold = true, gravity = Gravity.CENTER)
            .apply { setOnClickListener { onLink() } }, lp(top = 26))
        body.addView(text("(for a link someone sent you)", 12f, Palette.MUTED, gravity = Gravity.CENTER), lp(top = 4))
        val (foot, _) = bottom("Connect to home", true, null, onConnect)
        return screen(bar("burl", null, chip("no copy", false)), body, foot)
    }

    // android-connect.svg: home's address and the code at home. `problem`
    // is what went wrong last time, shown above the code so the person
    // sees why they are here again. `from` is a notebook picked from what
    // the phone found on this network (DROID-MULTI, m3r-add-code): its
    // address is the advert's, path included, shown rather than typed.
    // The line under an address field, there while an https:// address is
    // in it (Notebooks.webServerWarning).
    fun webServerLine(field: EditText, code: Boolean): TextView {
        val line = text("", 13f, Palette.NOTE)
        fun show() {
            val warning = Notebooks.webServerWarning(field.text.toString(), code)
            line.text = warning ?: ""
            line.visibility = if (warning == null) View.GONE else View.VISIBLE
        }
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, before: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) = show()
        })
        show()
        return line
    }

    fun connect(address: String, purpose: Purpose, problem: String?, back: () -> Unit,
                onConnect: (address: String, code: String) -> Unit, from: Found.Row? = null,
                warning: Pair<String, String>? = null, asked: String? = null): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, dp(18), 0, dp(16)) }
        // A computer a link's look found and this phone never met: said above
        // everything else on the screen the code is typed on.
        if (warning != null) body.addView(LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = rounded(Palette.WARN_BG, 8f, Palette.WARN_RULE)
            setPadding(dp(14), dp(12), dp(14), dp(12))
            addView(text(warning.first, 16f, Palette.WARN, bold = true))
            addView(text(warning.second, 14f), lp(top = 6, side = 0))
        }, lp())
        if (from != null) {
            body.addView(text("From", 12f, Palette.MUTED, bold = true), lp())
            body.addView(text(if (from.machine.isEmpty()) from.title else "${from.title} on ${from.machine}", 16f, bold = true),
                lp(top = 8))
            body.addView(text(from.address, 13f, Palette.MUTED), lp(top = 4))
        }
        val addressLabel = text("Home's address", 12f, Palette.MUTED, bold = true)
        body.addView(addressLabel, lp())
        val field = EditText(a).apply {
            setText(address)
            // Neutral, and prefilled from the remembered address once there
            // is one (Paul, 2026-11-19, on note 1564: "Neutral address:port").
            hint = "address:port"
            textSize = 16f
            setTextColor(Palette.INK)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            background = rounded(Palette.BG, 6f, Palette.ACCENT, 2f)
            setPadding(dp(14), 0, dp(14), 0)
        }
        body.addView(field, lp(h = dp(48), top = 8))
        body.addView(webServerLine(field, code = true), lp(top = 8))
        val addressNote = text("The address burl serve listens on, over your VPN. Asked once; Sync remembers it.",
            12f, Palette.MUTED)
        body.addView(addressNote, lp(top = 8))
        if (from != null) {
            field.setText(from.baseUrl)
            for (v in listOf(addressLabel, field, addressNote)) v.visibility = View.GONE
        }
        if (problem != null) {
            body.addView(text(problem, 13f, Palette.NOTE), lp(top = 14))
        }
        body.addView(text("Code at home", 12f, Palette.MUTED, bold = true), lp(top = 22))

        lateinit var button: TextView
        val codes = codeRow { codes -> setEnabled(button, field.text.isNotBlank() && codes.code().length == 6) }
        body.addView(codes.view, lp(top = 10))
        body.addView(text(KeyWords.CODE_HINT, 12f, Palette.MUTED), lp(top = 24))
        if (from != null) {
            val then = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = rounded(Palette.PANEL, 8f, Palette.RULE)
                setPadding(dp(14), dp(12), dp(14), dp(12))
            }
            then.addView(text("Then, with this one code", 14f, bold = true))
            if (asked != null) then.addView(text(asked, 13f, Palette.MUTED), lp(top = 8, side = 0))
            for ((i, step) in KeyWords.addSteps().withIndex()) {
                then.addView(text("${i + 1}  $step", 13f), lp(top = 8, side = 0))
            }
            body.addView(then, lp(top = 20))
        }

        val label = when (purpose) {
            is Purpose.Offer -> "Connect"
            is Purpose.Pull -> "Pull ${purpose.label}"
            is Purpose.Sync -> "Sync"
            is Purpose.Titles -> "Continue"
        }
        val (foot, b) = bottom(label, false, null) { onConnect(field.text.toString().trim(), codes.code()) }
        button = b
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, st: Int, before: Int, c: Int) {}
            override fun afterTextChanged(s: Editable?) = codes.refresh()
        })
        codes.refresh()
        val title = when {
            from != null -> "Add ${from.title}"
            purpose is Purpose.Sync -> "Sync with home"
            else -> "Connect to home"
        }
        val view = screen(bar(title, back, null), body, foot)
        (if (address.isBlank() && from == null) field else codes.boxes[0]).requestFocus()
        return view
    }

    // The six boxes for today's code, as the connect screen and the pair
    // screen (k3) both take it: a digit moves on, backspace in an empty box
    // goes back one, and the focused box is drawn in the accent.
    // `onChange` runs after every repaint, to enable the screen's button.
    class CodeRow(val view: LinearLayout, val boxes: List<EditText>, private val paint: () -> Unit) {
        fun code() = boxes.joinToString("") { it.text.toString() }
        fun refresh() = paint()
    }

    fun codeRow(onChange: (CodeRow) -> Unit): CodeRow {
        val boxes = mutableListOf<EditText>()
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_HORIZONTAL }
        lateinit var codes: CodeRow
        codes = CodeRow(row, boxes) {
            boxes.forEach { b -> b.background = rounded(Palette.BG, 6f, if (b.isFocused) Palette.ACCENT else Palette.RULE,
                if (b.isFocused) 2f else 1f) }
            onChange(codes)
        }
        for (i in 0 until 6) {
            val box = EditText(a).apply {
                textSize = 22f
                typeface = Typeface.DEFAULT_BOLD
                setTextColor(Palette.INK)
                gravity = Gravity.CENTER
                inputType = InputType.TYPE_CLASS_NUMBER
                filters = arrayOf(InputFilter.LengthFilter(1))
                isSingleLine = true
                imeOptions = if (i == 5) EditorInfo.IME_ACTION_DONE else EditorInfo.IME_ACTION_NEXT
                setPadding(0, 0, 0, 0)
            }
            box.addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, st: Int, c: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, st: Int, before: Int, c: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    if (s?.length == 1 && i < 5) boxes[i + 1].requestFocus()
                    codes.refresh()
                }
            })
            // Backspace in an empty box goes back one and clears it.
            box.setOnKeyListener { _, key, ev ->
                if (key == KeyEvent.KEYCODE_DEL && ev.action == KeyEvent.ACTION_DOWN && box.text.isEmpty() && i > 0) {
                    boxes[i - 1].setText(""); boxes[i - 1].requestFocus(); true
                } else false
            }
            box.setOnFocusChangeListener { _, _ -> codes.refresh() }
            boxes += box
            row.addView(box, LinearLayout.LayoutParams(dp(44), dp(54)).apply {
                marginStart = dp(if (i == 3) 20 else if (i == 0) 0 else 8)
            })
        }
        return codes
    }

    // android-pick.svg: home's tree, one note chosen. `chosen` opens with
    // its ancestors expanded; nothing is chosen until a tap.
    // `linked`: the note a link names, and `holds` the part chosen for it
    // (REVIEW 3020).
    fun pick(home: String, offer: Offer, chosen: String?, back: () -> Unit, onPull: (String) -> Unit, top: View? = null,
             linked: String? = null, holds: String? = null): View {
        val parents = offer.titles.associate { it.id to it.parent }
        val expanded = mutableSetOf<String>()
        chosen?.let { expanded += offer.ancestors(it) }
        var choice = chosen?.takeIf { offer.byId.containsKey(it) }
        val list = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(0, dp(12), 0, dp(12)) }
        // The second line, when there is one, is home's own words, the ones
        // it shows beside its code, so it reads in ink and bold, as drawn.
        KeyWords.pinnedLines(home, offer.homeWords, offer.fingerprint, offer.keyFingerprint).forEachIndexed { i, line ->
            body.addView(if (i == 0) text(line, 12f, Palette.MUTED) else text(line, 13f, bold = true),
                lp(top = if (i == 0) 0 else 2))
        }
        body.addView(text("Pick one note. The phone carries it and every note under it, and nothing else.", 14f),
            lp(top = 10))
        body.addView(list, lp(top = 12, side = 8))

        lateinit var button: TextView
        lateinit var above: TextView
        fun render() {
            list.removeAllViews()
            fun walk(parent: String?, depth: Int) {
                for (t in offer.children[parent].orEmpty()) {
                    val hasKids = offer.children[t.id].orEmpty().isNotEmpty()
                    val open = t.id in expanded
                    val isChosen = t.id == choice
                    val row = LinearLayout(a).apply {
                        orientation = LinearLayout.HORIZONTAL
                        gravity = Gravity.CENTER_VERTICAL
                        setPadding(dp(12 + depth * 18), 0, dp(12), 0)
                        if (isChosen) background = rounded(Palette.ACCENT_BG, 24f)
                    }
                    row.addView(text(if (!hasKids) " " else if (open) "▾" else "▸", 14f, Palette.MUTED,
                        gravity = Gravity.CENTER).apply {
                        if (hasKids) setOnClickListener { if (!expanded.add(t.id)) expanded.remove(t.id); render() }
                    }, LinearLayout.LayoutParams(dp(24), ViewGroup.LayoutParams.MATCH_PARENT).apply { })
                    row.addView(text(t.title, 15f, if (isChosen) Palette.ACCENT else Palette.INK, bold = isChosen).apply {
                        isSingleLine = true
                        ellipsize = android.text.TextUtils.TruncateAt.END
                    }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                    if (hasKids) row.addView(text("${t.count} notes", 12f, Palette.MUTED),
                        LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                            .apply { marginEnd = dp(8) })
                    val radio = View(a).apply {
                        background = GradientDrawable().apply {
                            shape = GradientDrawable.OVAL
                            setColor(Palette.BG)
                            setStroke(dp(if (isChosen) 5.5f else 1.5f), if (isChosen) Palette.ACCENT else Palette.OFF)
                        }
                    }
                    row.addView(radio, LinearLayout.LayoutParams(dp(18), dp(18)))
                    row.setOnClickListener { choice = t.id; render() }
                    list.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48)))
                    if (t.id == holds) list.addView(text(LinkWords.HOLDS, 12f, Palette.WARN, bold = true).apply {
                        setPadding(dp(36 + depth * 18), 0, 0, dp(6))
                    })
                    if (open) walk(t.id, depth + 1)
                }
            }
            walk(null, 0)
            val c = choice
            setEnabled(button, c != null)
            button.text = if (c != null) "Pull ${offer.label(c)}" else "Pick a note to pull"
            above.text = if (c != null && linked != null && linked in parents && !LinkPart.holds(parents, c, linked))
                             LinkWords.notIn(offer.byId[c]!!.title)
                         else if (c != null) "${offer.byId[c]!!.count} notes. Sync keeps this choice; change it here."
                         else "Nothing chosen yet."
        }
        val (foot, b) = bottom("Pull", false, " ") { choice?.let(onPull) }
        button = b
        above = (foot as LinearLayout).getChildAt(1) as TextView
        render()
        return screen(bar("Pick what to carry", back, chip(home, true)), body, foot, top)
    }
}
