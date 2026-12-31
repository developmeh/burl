package co.burl.droid

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.text.Editable
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

// Plan 1507, SLICE DROID-SCREENS: the views REVIEW 1588 ruled, built in the
// eight frames' sizes and colours. 2-nav.png C: the top bar (title, bell,
// chip) and a floating pill at the foot (Tree, Search, Answer N). 5-bell.png
// B: the bell's list as a sheet. 4-answer.png B: the answer sheet. 6-sync.png
// B and C: the strip, the snackbar and the banner at the foot. The words
// come from the pure models (BellModel, AnswerModel, SyncWords); this file
// only lays them out.
class MobileViews(private val a: Activity, private val s: Screens) {
    private val pillInk = Color.parseColor("#1f2125")
    private val snackLink = Color.parseColor("#9cbcff")

    // --- The top bar (2-nav.png C, as REVIEW 1908 item 1 changed it) ---

    // The bar: a button that opens the tree (M2, Paul, REVIEW 1908 item 1;
    // it came back from the pill, which is gone), the notebook's name (M1),
    // the question mark (M6), the chip. `bell` and `chip` are built by the
    // callers so they can repaint them in place.
    fun topBar(title: String, bell: View, chip: View, onMenu: (() -> Unit)? = null, conflicts: View? = null): View {
        val bar = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Palette.BG)
            setPadding(s.dp(16), 0, s.dp(12), 0)
        }
        onMenu?.let { go ->
            bar.addView(Icon(a, Icon.Kind.MENU, Palette.INK).apply {
                contentDescription = "Tree"
                setOnClickListener { go() }
            }, LinearLayout.LayoutParams(s.dp(40), s.dp(48)).apply { marginEnd = s.dp(8) })
        }
        bar.addView(s.text(title, 17f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END },
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        conflicts?.let { bar.addView(it, LinearLayout.LayoutParams(s.dp(44), s.dp(48))) }
        bar.addView(bell, LinearLayout.LayoutParams(s.dp(44), s.dp(48)).apply { marginEnd = s.dp(4) })
        bar.addView(chip, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(28)))
        val column = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        column.addView(bar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(56)))
        column.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)))
        return column
    }

    // The bell with its count in an amber pill, and no pill at 0.
    fun bell(open: Int, onTap: () -> Unit): FrameLayout {
        val box = FrameLayout(a).apply {
            contentDescription = "Open questions"
            setOnClickListener { onTap() }
        }
        box.addView(Icon(a, Icon.Kind.QUESTION, Palette.INK), FrameLayout.LayoutParams(s.dp(24), s.dp(24), Gravity.CENTER))
        box.addView(s.text("", 10f, Palette.WARN, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.WARN_BG, 8f)
            setPadding(s.dp(4), 0, s.dp(4), 0)
            minWidth = s.dp(16)
        }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(16), Gravity.TOP or Gravity.END)
            .apply { topMargin = s.dp(6); marginEnd = s.dp(2) })
        paintBell(box, open)
        return box
    }

    fun paintBell(box: FrameLayout, open: Int) {
        val pill = box.getChildAt(1) as TextView
        val words = BellModel.badge(open)
        pill.visibility = if (words == null) View.GONE else View.VISIBLE
        pill.text = words ?: ""
    }

    // The answers strip's words under its handle (Paul, REVIEW 1908 item 1,
    // read back: "a strip only on notes with open questions"): the count
    // on the left, what a drag does on the right (ConflictModel.strip,
    // which leaves the right empty while the sheet is up).
    fun answerPeek(open: Int): LinearLayout {
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s.dp(20), 0, s.dp(20), 0)
            contentDescription = "Answers"
        }
        row.addView(s.text("", 15f, bold = true), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        row.addView(s.text("", 13f, Palette.MUTED))
        paintPeek(row, open, sheetUp = false)
        return row
    }

    fun paintPeek(row: LinearLayout, open: Int, sheetUp: Boolean) {
        val (left, right) = ConflictModel.strip(0, open, sheetUp) ?: return
        (row.getChildAt(0) as TextView).text = left
        (row.getChildAt(1) as TextView).text = right
    }

    // --- LINK-A's pairing strip under the bar (o2, o3 on REVIEW 1672) ---

    // The add's pair request, while home has not answered (blue), once it
    // has accepted (green), or once it ended unpaired (amber). A tap opens
    // both sets of words, or Pair again.
    enum class PairTone { WAITING, ACCEPTED, ENDED }

    fun pairStrip(title: String, line: String, tone: PairTone, onTap: () -> Unit): View {
        val (ink, fill) = when (tone) {
            PairTone.WAITING -> Palette.INK to Palette.ACCENT_BG
            PairTone.ACCEPTED -> Palette.OK to Palette.OK_BG
            PairTone.ENDED -> Palette.WARN to Palette.WARN_BG
        }
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(fill)
            setPadding(s.dp(16), s.dp(8), s.dp(16), s.dp(8))
            setOnClickListener { onTap() }
        }
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        words.addView(s.text(title, 14f, ink, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
        // While it waits the line is this phone's words (PAIRCHECK c1), the
        // ones to find on home, so they stand out.
        val waiting = tone == PairTone.WAITING
        words.addView(s.text(line, if (waiting) 14f else 12f, if (waiting) Palette.ACCENT else Palette.MUTED, bold = waiting)
            .apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
        row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        row.addView(s.text("›", 16f, Palette.MUTED).apply { setPadding(s.dp(8), 0, 0, 0) })
        return row
    }

    // --- The sync strip under the bar (6-sync.png B) ---

    class Strip(val view: View, val words: TextView, val fill: View, val track: FrameLayout)

    // `action` is the word at the right: Cancel on the notebook syncing, or
    // "Notebooks" on another one (p9), where the sync is stopped from its card.
    fun strip(action: String = "Cancel", onCancel: () -> Unit): Strip {
        val column = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Palette.ACCENT_BG) }
        val track = FrameLayout(a).apply { setBackgroundColor(Palette.ACCENT_BG) }
        val fill = View(a).apply { setBackgroundColor(Palette.ACCENT) }
        track.addView(fill, FrameLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT))
        column.addView(track, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(3)))
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s.dp(16), 0, s.dp(16), 0)
            minimumHeight = s.dp(34)
        }
        // Two lines at most: the second is "Keeps running only while burl is open." while notifications are not allowed (SLEEP-3).
        val words = s.text("", 12f, Palette.ACCENT, bold = true).apply { maxLines = 2; ellipsize = TextUtils.TruncateAt.END }
        row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        row.addView(s.text(action, 12f, Palette.ACCENT).apply {
            setPadding(s.dp(12), s.dp(8), 0, s.dp(8))
            setOnClickListener { onCancel() }
        })
        column.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        return Strip(column, words, fill, track)
    }

    fun paintStrip(st: Strip, words: String, fraction: Float) {
        st.words.text = words
        val w = (st.track.width * fraction).toInt()
        st.fill.layoutParams = st.fill.layoutParams.apply { width = w }
        st.fill.requestLayout()
    }

    // --- The snackbar when a sync is done (6-sync.png B) ---

    // `more` is a third line, under `line` (REVIEW 3088: the trust changes).
    fun snackbar(title: String, line: String, onSeeWhat: (() -> Unit)?, more: String? = null): View {
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = s.rounded(pillInk, 10f)
            setPadding(s.dp(16), s.dp(10), s.dp(16), s.dp(10))
            elevation = s.dp(6).toFloat()
        }
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        words.addView(s.text(title, 14f, Color.WHITE, bold = true))
        words.addView(s.text(line, 12f, Color.parseColor("#c9ccd2")))
        if (more != null) words.addView(s.text(more, 12f, Color.parseColor("#c9ccd2")))
        row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (onSeeWhat != null) row.addView(s.text("See what", 14f, snackLink, bold = true).apply {
            setPadding(s.dp(12), s.dp(8), 0, s.dp(8))
            setOnClickListener { onSeeWhat() }
        })
        return row
    }

    // --- The banners at the foot: unreachable (6-sync.png C), stopped (k8)
    // and the refusals (FIX B3, b3-refused-after) ---

    // FIX B2 (REVIEW 1628, b2-banner-after, Paul: A): the × at the end of
    // the title and a swipe down both call onClose. A swipe that starts on
    // Try again or on the why link belongs to that control, so the × is the
    // way that always works. A null onAction or onWhy leaves that control
    // out (b3: "Not paired" has no why link).
    @SuppressLint("ClickableViewAccessibility")
    fun banner(title: String, line: String, onAction: (() -> Unit)?, onWhy: (() -> Unit)?, onClose: () -> Unit,
               onChange: (() -> Unit)? = null,
               whyLabel: String = "Why it might not answer ›", actionLabel: String = "Try again"): View {
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(Palette.WARN_BG, 12f, Palette.WARN_RULE)
            setPadding(s.dp(16), s.dp(12), s.dp(8), s.dp(12))
            isClickable = true
        }
        val head = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        head.addView(s.text(title, 15f, Palette.WARN, bold = true),
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        head.addView(s.text("×", 22f, Palette.WARN, bold = true, gravity = Gravity.CENTER).apply {
            contentDescription = "Close"
            setOnClickListener { onClose() }
        }, LinearLayout.LayoutParams(s.dp(40), s.dp(40)))
        box.addView(head)
        var downX = 0f
        var downY = 0f
        box.setOnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downX = e.rawX; downY = e.rawY }
                MotionEvent.ACTION_UP ->
                    if (Gestures.swipeAwayBanner(e.rawX - downX, e.rawY - downY, s.dp(48).toFloat())) onClose()
            }
            true
        }
        box.addView(s.text(line, 13f), LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(2) })
        val actions = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        if (onAction != null) actions.addView(s.text(actionLabel, 14f, Palette.WARN, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.BG, 18f, Palette.WARN)
            setPadding(s.dp(20), 0, s.dp(20), 0)
            setOnClickListener { onAction() }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(36)).apply { marginEnd = s.dp(16) })
        if (onChange != null) actions.addView(s.text(SyncWords.CHANGE_LABEL, 14f, Palette.WARN, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.BG, 18f, Palette.WARN)
            setPadding(s.dp(20), 0, s.dp(20), 0)
            setOnClickListener { onChange() }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(36)).apply { marginEnd = s.dp(16) })
        // With three controls the row would run past a 360 dp screen, so the why link moves to its own line
        // below the two buttons (REVIEW 1744, c7).
        val why = if (onWhy == null) null else s.text(whyLabel, 13f, Palette.WARN).apply {
            setPadding(0, s.dp(8), 0, s.dp(8))
            setOnClickListener { onWhy() }
        }
        if (why != null && onChange == null) actions.addView(why)
        if (actions.childCount > 0) box.addView(actions, LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(10) })
        if (why != null && onChange != null) box.addView(why)
        return box
    }

    // Phone outcomes review (plan 1507, items 1 and 4): syncs that ended
    // back to back, as one notice (outcomes-b-combine.svg,
    // outcomes-b-rows.svg): the title and ×, a bold line per notebook, a
    // gray line under each that did not finish, then the link to Sync
    // history. `rows` arrive in OutcomeSummary.ordered's order.
    fun summary(title: String, rows: List<OutcomeSummary.Row>, onHistory: () -> Unit, onClose: () -> Unit): View {
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(Palette.BG, 12f, Palette.RULE)
            setPadding(s.dp(16), s.dp(12), s.dp(8), s.dp(12))
            isClickable = true
            elevation = s.dp(6).toFloat()
        }
        val head = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        head.addView(s.text(title, 15f, Palette.INK, bold = true),
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        head.addView(s.text("×", 22f, Palette.MUTED, bold = true, gravity = Gravity.CENTER).apply {
            contentDescription = "Close"
            setOnClickListener { onClose() }
        }, LinearLayout.LayoutParams(s.dp(40), s.dp(40)))
        box.addView(head)
        for (row in rows) {
            box.addView(s.text(OutcomeSummary.head(row), 13f, Palette.INK, bold = true), wrap(6, 0, 0))
            row.detail?.let { box.addView(s.text(it, 11f, Palette.MUTED), wrap(1, 0, 0)) }
        }
        box.addView(s.text(OutcomeSummary.historyLink(), 14f, Palette.ACCENT, bold = true).apply {
            setPadding(0, s.dp(10), 0, s.dp(4))
            setOnClickListener { onHistory() }
        })
        return box
    }

    // --- The sheets ---

    // The bell's list (5-bell.png B): a heading, the line under it, and a
    // card per note with a row per open question. A row lands on its
    // question as a burl link does.
    fun bellBody(asked: List<BellModel.Asked>, onLand: (String, String) -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(16), 0, s.dp(16), s.dp(24)) }
        val open = BellModel.count(asked)
        body.addView(s.text(BellModel.heading(open), 18f, bold = true), wrap(4, 0))
        body.addView(s.text(BellModel.subline(asked), 13f, Palette.MUTED), wrap(2, 12))
        for (note in asked) {
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = s.rounded(Palette.BG, 10f, Palette.RULE)
                setPadding(s.dp(14), s.dp(12), s.dp(14), s.dp(4))
            }
            card.addView(s.text(note.title, 15f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
            val path = BellModel.pathLine(note)
            if (path.isNotEmpty()) card.addView(s.text(path, 12f, Palette.MUTED).apply {
                isSingleLine = true; ellipsize = TextUtils.TruncateAt.END
            }, wrap(2, 4))
            for (q in note.questions) {
                val row = LinearLayout(a).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    setOnClickListener { onLand(note.sid, q.line) }
                }
                row.addView(s.text("?", 12f, Palette.WARN, bold = true, gravity = Gravity.CENTER).apply {
                    background = s.rounded(Palette.WARN_BG, 9f)
                }, LinearLayout.LayoutParams(s.dp(28), s.dp(18)))
                row.addView(s.text(AnswerModel.title(q.title), 14f).apply { maxLines = 2; ellipsize = TextUtils.TruncateAt.END },
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = s.dp(12) })
                row.addView(s.text("›", 18f, Palette.ACCENT), LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = s.dp(8) })
                card.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(48)))
            }
            body.addView(card, wrap(0, 12))
        }
        return body
    }

    // The conflicts button left of the bell (REVIEW 3116): the conflict
    // glyph with its count in a blue pill, and no button at 0.
    fun conflictButton(owed: Int, onTap: () -> Unit): FrameLayout {
        val box = FrameLayout(a).apply { setOnClickListener { onTap() } }
        box.addView(Icon(a, Icon.Kind.CONFLICT, Palette.INK), FrameLayout.LayoutParams(s.dp(24), s.dp(24), Gravity.CENTER))
        box.addView(s.text("", 10f, Palette.ACCENT, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.ACCENT_BG, 8f)
            setPadding(s.dp(4), 0, s.dp(4), 0)
            minWidth = s.dp(16)
        }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, s.dp(16), Gravity.TOP or Gravity.END)
            .apply { topMargin = s.dp(6); marginEnd = s.dp(2) })
        paintConflictButton(box, owed)
        return box
    }

    fun paintConflictButton(box: FrameLayout, owed: Int) {
        val words = BellModel.badge(owed)
        box.visibility = if (words == null) View.GONE else View.VISIBLE
        (box.getChildAt(1) as TextView).text = words ?: ""
        box.contentDescription = ConflictModel.heading(owed)
    }

    // The list of conflicts (conflict-list-a.svg), as the bell's list draws
    // a note and its rows. A row hands back its note and line.
    fun conflictListBody(noted: List<ConflictModel.Noted>, onLand: (String, String) -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(16), 0, s.dp(16), s.dp(24)) }
        body.addView(s.text(ConflictModel.heading(ConflictModel.count(noted)), 18f, bold = true), wrap(4, 0))
        body.addView(s.text(ConflictModel.subline(noted), 13f, Palette.MUTED), wrap(2, 12))
        for (note in noted) {
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                background = s.rounded(Palette.BG, 10f, Palette.RULE)
                setPadding(s.dp(14), s.dp(12), s.dp(14), s.dp(4))
            }
            card.addView(s.text(note.title, 15f, bold = true).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
            val path = BellModel.pathLine(BellModel.Asked(note.sid, note.home, note.title, note.path, note.updated, emptyList()))
            if (path.isNotEmpty()) card.addView(s.text(path, 12f, Palette.MUTED).apply {
                isSingleLine = true; ellipsize = TextUtils.TruncateAt.END
            }, wrap(2, 4))
            for (l in note.lines) {
                val row = LinearLayout(a).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    setOnClickListener { onLand(note.sid, l.line) }
                }
                row.addView(FrameLayout(a).apply {
                    background = s.rounded(Palette.ACCENT_BG, 9f)
                    addView(Icon(a, Icon.Kind.CONFLICT, Palette.ACCENT), FrameLayout.LayoutParams(s.dp(14), s.dp(14), Gravity.CENTER))
                }, LinearLayout.LayoutParams(s.dp(28), s.dp(18)))
                val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
                words.addView(s.text(l.mine, 14f).apply { isSingleLine = true; ellipsize = TextUtils.TruncateAt.END })
                words.addView(s.text(ConflictModel.where(l), 12f, Palette.MUTED))
                row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = s.dp(12) })
                row.addView(s.text("›", 18f, Palette.ACCENT), LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = s.dp(8) })
                card.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(48)))
            }
            body.addView(card, wrap(0, 12))
        }
        return body
    }

    // The answer sheet (4-answer.png B): which question of how many, its
    // title, a card per option with the radio on the thumb side (the
    // right), cost, buys and fails folded under the option, an Other field,
    // and ‹ Back with one right button at the foot (REVIEW 2043 item 2, B):
    // "Save, next ›" while the picks differ from what is saved, "Next ›"
    // while they match. `onNext` gets the writes the picks make, none for
    // Next; the caller runs them on the engine thread and steps on.
    // `focus` is a field to start in, the keyboard up (2043 item 1, A).
    // The foot comes back apart from the rest, for the sheet to pin below
    // its scroll (SheetGeometry.slots: OTHERSAVE).
    fun answerBody(steps: AnswerModel.Steps, onBack: () -> Unit, onNext: (List<AnswerModel.Write>) -> Unit, focus: Int? = null,
                   given: String? = null): Sheet.Body {
        val q = steps.current ?: return Sheet.Body(View(a), null)
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(12), 0, s.dp(12), s.dp(16)) }
        body.addView(s.text(AnswerModel.counter(steps.at, steps.questions.size, q.kind), 12f, Palette.MUTED), wrap(4, 2, side = 8))
        body.addView(s.text(AnswerModel.title(q.title), 17f, bold = true), wrap(0, 12, side = 8))
        val right = s.text("", 15f, Color.WHITE, bold = true, gravity = Gravity.CENTER)
        val radios = mutableListOf<Icon>()
        fun refresh() {
            val picked = steps.pickedNow()
            radios.forEachIndexed { i, r -> r.on = i in picked; r.invalidate() }
            // A save is the filled button, a move the outlined one, so the
            // two read apart at a glance and not by their words alone.
            val saving = steps.writesNow().isNotEmpty()
            right.text = steps.right()
            right.setTextColor(if (saving) Color.WHITE else Palette.INK)
            right.background = if (saving) s.rounded(Palette.ACCENT, 22f) else s.rounded(Palette.BG, 22f, Palette.RULE)
        }
        for ((i, c) in q.choices.withIndex()) {
            val parts = AnswerModel.parts(c)
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                background = s.rounded(Palette.BG, 10f, Palette.RULE)
                setPadding(s.dp(16), s.dp(12), s.dp(12), s.dp(12))
                setOnClickListener { steps.pick(i); refresh() }
            }
            val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            words.addView(s.text(parts.head, 15f, bold = true).apply { maxLines = AnswerModel.HEAD_LINES })
            if (parts.recommended) words.addView(s.text("Recommended", 12f, Palette.OK, bold = true))
            parts.detail?.let { detail ->
                val folded = s.text(detail, 13f, Palette.MUTED).apply { visibility = View.GONE }
                val toggle = s.text("Cost, buys, fails ▸", 12f, Palette.ACCENT)
                toggle.setOnClickListener {
                    val open = folded.visibility != View.VISIBLE
                    folded.visibility = if (open) View.VISIBLE else View.GONE
                    toggle.text = if (open) "Cost, buys, fails ▾" else "Cost, buys, fails ▸"
                }
                words.addView(toggle, wrap(2, 0, side = 0))
                words.addView(folded, wrap(4, 0, side = 0))
            }
            if (c.field) {
                val field = EditText(a).apply {
                    hint = "type an answer"
                    textSize = 14f
                    isSingleLine = true
                    inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                    setTextColor(Palette.INK)
                    setHintTextColor(Palette.MUTED)
                    background = null
                    setPadding(0, s.dp(2), 0, 0)
                    setOnFocusChangeListener { _, has -> if (has && i !in steps.pickedNow()) { steps.pick(i); refresh() } }
                    // The words it holds: typed here, or saved (2043 item 3).
                    setText(steps.typedNow(i))
                }
                field.addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(t: CharSequence?, st: Int, c: Int, after: Int) {}
                    override fun onTextChanged(t: CharSequence?, st: Int, before: Int, c: Int) {}
                    override fun afterTextChanged(e: Editable?) { steps.type(i, e?.toString() ?: ""); refresh() }
                })
                words.addView(field)
                if (focus == i) field.post {
                    field.requestFocus()
                    field.setSelection(field.text.length)
                    (a.getSystemService(Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                        .showSoftInput(field, android.view.inputmethod.InputMethodManager.SHOW_IMPLICIT)
                }
            }
            card.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            val radio = Icon(a, if (q.multi) Icon.Kind.CHECK else Icon.Kind.RADIO, Palette.ACCENT)
            radios += radio
            card.addView(radio, LinearLayout.LayoutParams(s.dp(24), s.dp(24)).apply { marginStart = s.dp(12) })
            body.addView(card, wrap(0, 8, side = 0))
        }
        body.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)).apply { topMargin = s.dp(16) })
        body.addView(if (given == null) s.text("Saved in this phone's copy; goes home on the next sync.", 12f, Palette.MUTED)
            else s.text(given, 12f, Palette.WARN, bold = true), wrap(10, 12, side = 4))
        // The buttons as drawn, padded as the body is at its sides and foot.
        val foot = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(Palette.BG)
            setPadding(s.dp(12), s.dp(8), s.dp(12), s.dp(16))
        }
        // Gray on the first question, where there is nothing to go back to.
        foot.addView(s.text("‹ Back", 15f, if (steps.canBack) Palette.INK else Palette.MUTED, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.BG, 22f, Palette.RULE)
            isEnabled = steps.canBack
            if (!steps.canBack) alpha = 0.5f
            setOnClickListener { if (steps.canBack) onBack() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f))
        right.setOnClickListener { onNext(steps.writesNow()) }
        foot.addView(right, LinearLayout.LayoutParams(0, s.dp(44), 1f).apply { marginStart = s.dp(12) })
        refresh()
        return Sheet.Body(body, foot)
    }

    // --- PHONEQUEUE P5: write conflicts in the answers strip (REVIEW 2055
    // items 7b and 12; frames cl-7d-one-strip and cl-6b-phone-sheet) ---

    // The strip's words when the note owes write-conflict answers: the
    // count on the left, what a drag does on the right (ConflictModel.strip).
    fun conflictPeek(conflicts: Int, open: Int, kept: Int = 0): LinearLayout {
        val row = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s.dp(20), 0, s.dp(20), 0)
            contentDescription = "Answers"
        }
        row.addView(glyphed(Icon.Kind.CONFLICT, s.text("", 15f, bold = true)), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        row.addView(s.text("", 13f, Palette.MUTED))
        paintConflictPeek(row, conflicts, open, sheetUp = false, kept = kept)
        return row
    }

    fun paintConflictPeek(row: LinearLayout, conflicts: Int, open: Int, sheetUp: Boolean, kept: Int = 0) {
        val (left, right) = ConflictModel.strip(conflicts, open, sheetUp, kept) ?: return
        ((row.getChildAt(0) as LinearLayout).getChildAt(1) as TextView).text = left
        (row.getChildAt(1) as TextView).text = right
    }

    // A glyph in the conflict blue (or the link blue for a question) before
    // `words`, as cl-7d draws the strip, the tabs and the counter.
    fun glyphed(kind: Icon.Kind, words: TextView, color: Int = Palette.ACCENT, gravity: Int = Gravity.CENTER_VERTICAL): LinearLayout {
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; this.gravity = gravity }
        row.addView(Icon(a, kind, color), LinearLayout.LayoutParams(s.dp(18), s.dp(18)).apply { marginEnd = s.dp(8) })
        row.addView(words)
        return row
    }

    // The two tabs at the top of a sheet that holds both (cl-7d): the one
    // showing in ink over the accent rule, the other muted. A tap on the
    // other switches the sheet to it.
    fun tabs(conflicts: Int, questions: Int, onConflicts: Boolean, kept: Int = 0, pick: (Boolean) -> Unit): LinearLayout {
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        for ((words, isConflicts) in listOf(ConflictModel.tabConflicts(conflicts, kept) to true, ConflictModel.tabQuestions(questions) to false)) {
            val on = isConflicts == onConflicts
            val tab = LinearLayout(a).apply {
                orientation = LinearLayout.VERTICAL
                contentDescription = words
                setOnClickListener { if (!on) pick(isConflicts) }
            }
            tab.addView(glyphed(if (isConflicts) Icon.Kind.CONFLICT else Icon.Kind.QUESTION,
                s.text(words, 15f, if (on) Palette.INK else Palette.MUTED, bold = on), if (on) Palette.INK else Palette.MUTED, Gravity.CENTER),
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(37)))
            tab.addView(View(a).apply { setBackgroundColor(if (on) Palette.ACCENT else Palette.RULE) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(if (on) 3 else 1)))
            row.addView(tab, LinearLayout.LayoutParams(0, s.dp(40), 1f))
        }
        return row
    }

    // A sheet body with the tabs over it (cl-7d): the sheet pins them above
    // its scrolling column (SheetGeometry.Slot.HEAD), as it pins the foot.
    fun withTabs(tabs: View, b: Sheet.Body): Sheet.Body {
        val head = FrameLayout(a).apply { setBackgroundColor(Palette.BG); setPadding(0, 0, 0, s.dp(8)) }
        head.addView(tabs, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(40)))
        return Sheet.Body(b.content, b.foot, head)
    }

    // One conflict at a time, every version whole (cl-6b): the counter, the
    // question, mine's card, then each version's, each with its radio on the
    // thumb side; the words under them; Back and the right button pinned.
    // `tabbed` when the sheet has tabs over it (cl-7d; `withTabs`). The right
    // button writes `ConflictModel.Steps.writeNow()` (REVIEW 2055 item 12).
    fun conflictBody(steps: ConflictModel.Steps, tabbed: Boolean, onBack: () -> Unit, given: String? = null, onNext: (Int?) -> Unit): Sheet.Body {
        val c = steps.current ?: return Sheet.Body(View(a), null)
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(12), 0, s.dp(12), s.dp(16)) }
        body.addView(glyphed(Icon.Kind.CONFLICT, s.text(steps.place().let { (at, of) -> ConflictModel.counter(at, of, c.row, tabbed, c.kept) }, 12f, Palette.MUTED)),
            wrap(4, 2, side = 8))
        body.addView(s.text(ConflictModel.question(c), 17f, bold = true), wrap(0, 12, side = 8))
        val right = s.text("", 15f, Color.WHITE, bold = true, gravity = Gravity.CENTER)
        val radios = mutableListOf<Pair<Int, Icon>>()
        val cards = mutableListOf<Pair<Int, LinearLayout>>()
        fun refresh() {
            val picked = steps.pickedNow()
            radios.forEach { (v, r) -> r.on = v == picked; r.invalidate() }
            cards.forEach { (v, card) -> card.background = s.rounded(Palette.BG, 10f, if (v == picked) Palette.ACCENT else Palette.RULE) }
            val saving = steps.writeNow() != null
            right.text = steps.right()
            right.setTextColor(if (saving) Color.WHITE else Palette.INK)
            right.background = if (saving) s.rounded(Palette.ACCENT, 22f) else s.rounded(Palette.BG, 22f, Palette.RULE)
        }
        val choices = listOf(Triple(0, ConflictModel.keep(c), ConflictModel.KEEP_NOTE) to c.mine) +
            c.versions.map { v -> Triple(v.number, ConflictModel.take(v, c.versions.size), ConflictModel.from(v)) to v.text }
        for ((head, text) in choices) {
            val (version, title, note) = head
            val card = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.TOP
                setPadding(s.dp(16), s.dp(12), s.dp(12), s.dp(12))
                contentDescription = title
                setOnClickListener { steps.pick(version); refresh() }
            }
            val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
            words.addView(s.text(title, 15f, bold = true))
            words.addView(s.text(note, 12f, Palette.MUTED))
            words.addView(s.text(text, 15f).apply { maxLines = Int.MAX_VALUE }, wrap(6, 0, side = 0))
            card.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            val radio = Icon(a, Icon.Kind.RADIO, Palette.ACCENT)
            radios += version to radio
            cards += version to card
            card.addView(radio, LinearLayout.LayoutParams(s.dp(24), s.dp(24)).apply { marginStart = s.dp(12) })
            body.addView(card, wrap(0, 8, side = 0))
        }
        body.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)).apply { topMargin = s.dp(16) })
        body.addView(if (given == null) s.text(ConflictModel.SAVED_WHERE, 12f, Palette.MUTED)
            else s.text(given, 12f, Palette.WARN, bold = true), wrap(10, 12, side = 4))
        val foot = LinearLayout(a).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(Palette.BG)
            setPadding(s.dp(12), s.dp(8), s.dp(12), s.dp(16))
        }
        foot.addView(s.text("‹ Back", 15f, if (steps.canBack) Palette.INK else Palette.MUTED, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.BG, 22f, Palette.RULE)
            isEnabled = steps.canBack
            if (!steps.canBack) alpha = 0.5f
            setOnClickListener { if (steps.canBack) onBack() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f))
        right.setOnClickListener { onNext(steps.writeNow()) }
        foot.addView(right, LinearLayout.LayoutParams(0, s.dp(44), 1f).apply { marginStart = s.dp(12) })
        refresh()
        return Sheet.Body(body, foot)
    }

    // "Why it might not answer" (Paul, 2026-11-19, on note 1564: "A short
    // help sheet"): the likely causes in plain words, and the address tried.
    fun helpBody(home: String, address: String): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(20), 0, s.dp(20), s.dp(24)) }
        body.addView(s.text("Why $home might not answer", 18f, bold = true), wrap(4, 12, side = 0))
        for (cause in SyncWords.unreachableCauses(address)) body.addView(s.text("•  $cause", 14f), wrap(0, 10, side = 0))
        body.addView(s.text("This phone tried $address.", 13f, Palette.MUTED), wrap(8, 0, side = 0))
        return body
    }

    // "What to change there ›" on the receiving-off banner (FIX B3): the
    // steps on home, numbered, as SyncWords.receiveHelp says them.
    fun receiveHelpBody(home: String, address: String = ""): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(20), 0, s.dp(20), s.dp(24)) }
        body.addView(s.text("What to change on $home", 18f, bold = true), wrap(4, 12, side = 0))
        SyncWords.receiveHelp(home, address).forEachIndexed { i, step ->
            body.addView(s.text("${i + 1}  $step", 14f), wrap(0, 10, side = 0))
        }
        return body
    }

    // "See what" (the snackbar's): the notes a sync brought in, a tap on a
    // new or changed one opening it.
    fun changedBody(changes: List<SyncWords.Change>, onOpen: (String) -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(16), 0, s.dp(16), s.dp(24)) }
        body.addView(s.text("Changed since your last sync", 18f, bold = true), wrap(4, 12, side = 4))
        if (changes.isEmpty()) body.addView(s.text("Nothing else changed.", 14f, Palette.MUTED), wrap(0, 0, side = 4))
        for (c in changes) {
            val row = LinearLayout(a).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(s.dp(4), 0, s.dp(4), 0)
                if (c.kind != SyncWords.Kind.GONE) setOnClickListener { onOpen(c.sid) }
            }
            row.addView(s.text(c.title, 15f, if (c.kind == SyncWords.Kind.GONE) Palette.MUTED else Palette.INK).apply {
                isSingleLine = true; ellipsize = TextUtils.TruncateAt.END
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            row.addView(s.text(when (c.kind) {
                SyncWords.Kind.NEW -> "new"; SyncWords.Kind.CHANGED -> "changed"; SyncWords.Kind.GONE -> "gone"
            }, 12f, Palette.MUTED), LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = s.dp(8) })
            body.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(48)))
        }
        return body
    }

    // The long-press on a burl link (1588 §3): the link, then Copy and Share.
    fun linkBody(link: String, onCopy: () -> Unit, onShare: () -> Unit): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(20), 0, s.dp(20), s.dp(24)) }
        body.addView(s.text("burl link", 18f, bold = true), wrap(4, 4, side = 0))
        body.addView(s.text(link, 13f, Palette.MUTED).apply { setTextIsSelectable(true) }, wrap(0, 16, side = 0))
        val foot = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
        foot.addView(s.text("Copy link", 15f, Palette.INK, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.BG, 22f, Palette.RULE)
            setOnClickListener { onCopy() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f))
        foot.addView(s.text("Share…", 15f, Color.WHITE, bold = true, gravity = Gravity.CENTER).apply {
            background = s.rounded(Palette.ACCENT, 22f)
            setOnClickListener { onShare() }
        }, LinearLayout.LayoutParams(0, s.dp(44), 1f).apply { marginStart = s.dp(12) })
        body.addView(foot)
        return body
    }

    private fun wrap(top: Int, bottom: Int, side: Int = 4) =
        LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { setMargins(s.dp(side), s.dp(top), s.dp(side), s.dp(bottom)) }
}

// A sheet over the page (1588 §4 B and §5 B): it opens half-way, pulls up
// for all, and swipes down to close; a tap on the dimmed page closes it
// too. Dragged by its handle and heading, so the list inside still
// scrolls under the finger. `host` is the notebook's frame.
//
// The answers sheet is the other kind (Paul, REVIEW 1908 items 1 and 2):
// `halfStop` false, so it opens at full height and one drag down past a
// third of the screen ends it; with a `peek` view it ends at a strip at the
// screen's foot instead of closing, shows the page undimmed above it, and
// opens full again on a tap or a drag up (SheetGeometry.release).
@SuppressLint("ClickableViewAccessibility")
class Sheet(private val a: Activity, private val s: Screens, private var host: FrameLayout,
            content: View, private val halfStop: Boolean = true, private val startFull: Boolean = false,
            private val peek: View? = null, foot: View? = null, head: View? = null, private val onClosed: () -> Unit) {
    // What a sheet shows: its content and, for some, a foot pinned below it
    // and a head pinned above it (the tabs, cl-7d-one-strip).
    class Body(val content: View, val foot: View?, val head: View? = null)

    // The answer sheet's: its content scrolls and its foot stays put.
    constructor(a: Activity, s: Screens, host: FrameLayout, body: Body, halfStop: Boolean = true, startFull: Boolean = false,
                peek: View? = null, onClosed: () -> Unit) : this(a, s, host, body.content, halfStop, startFull, peek, body.foot, body.head, onClosed)

    private val scrim = View(a).apply {
        setBackgroundColor(Color.argb((0.32 * 255).toInt(), 0, 0, 0))
        setOnClickListener { if (peek != null) settle(SheetGeometry.Stop.PEEK) else close() }
    }
    private val panel = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        val round = s.dp(18).toFloat()
        background = android.graphics.drawable.GradientDrawable().apply {
            setColor(Palette.BG)
            cornerRadii = floatArrayOf(round, round, round, round, 0f, 0f, 0f, 0f)
        }
        isClickable = true
        elevation = s.dp(8).toFloat()
    }
    private val handle = FrameLayout(a)
    // The scroll holds `column`: the content, and the foot too when the
    // panel's slots give it no place of its own. `footBox` holds a pinned foot.
    private val column = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
    private val scroll = ScrollView(a).apply { addView(column) }
    private val footBox = FrameLayout(a)
    private val headBox = FrameLayout(a)
    private val slots = SheetGeometry.slots(peek != null, foot != null, head != null)
    private val pinned = SheetGeometry.Slot.FOOT in slots
    private val pinnedHead = SheetGeometry.Slot.HEAD in slots
    var stop = SheetGeometry.Stop.CLOSED
        private set
    var closed = false
        private set

    // The strip's height: the handle and the peek view.
    val peekHeight: Int get() = s.dp(28) + (peek?.let { s.dp(PEEK_DP) } ?: 0)

    // Told each stop the sheet settles at, so the owner can repaint the
    // strip's words: a sheet that is up has nothing to drag up.
    var onStop: ((SheetGeometry.Stop) -> Unit)? = null

    init {
        handle.addView(View(a).apply { background = s.rounded(Palette.RULE, 2f) },
            FrameLayout.LayoutParams(s.dp(36), s.dp(4), Gravity.CENTER))
        fill(content, foot, head)
        for (slot in slots) when (slot) {
            SheetGeometry.Slot.HANDLE -> panel.addView(handle, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(28)))
            SheetGeometry.Slot.PEEK -> peek?.let { panel.addView(it, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(PEEK_DP))) }
            SheetGeometry.Slot.HEAD -> panel.addView(headBox, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            SheetGeometry.Slot.SCROLL -> panel.addView(scroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
            SheetGeometry.Slot.FOOT -> panel.addView(footBox, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        var downY = 0f
        var base = 0f
        val drag = View.OnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downY = e.rawY; base = panel.translationY }
                MotionEvent.ACTION_MOVE -> panel.translationY = (base + e.rawY - downY).coerceAtLeast(0f)
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    val dy = e.rawY - downY
                    // A tap on the strip opens it, as a drag up does.
                    val next = if (stop == SheetGeometry.Stop.PEEK && kotlin.math.abs(dy) < s.dp(8))
                        SheetGeometry.Stop.FULL
                    else SheetGeometry.release(stop, dy, host.height, s.dp(80).toFloat(), s.dp(60).toFloat(),
                        halfStop, peek != null)
                    if (next == SheetGeometry.Stop.CLOSED) close() else settle(next)
                }
            }
            true
        }
        handle.setOnTouchListener(drag)
        peek?.setOnTouchListener(drag)
    }

    // The top the sheet stops at when pulled up: under the top bar.
    private fun top() = s.dp(64)

    fun open() {
        host.addView(scrim, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        host.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            .apply { topMargin = top() })
        panel.translationY = host.height.toFloat()
        val first = when {
            startFull -> SheetGeometry.Stop.FULL
            peek != null -> SheetGeometry.Stop.PEEK
            halfStop -> SheetGeometry.Stop.HALF
            else -> SheetGeometry.Stop.FULL
        }
        if (first == SheetGeometry.Stop.PEEK) scrim.visibility = View.GONE
        host.post { settle(first) }
        host.addOnLayoutChangeListener(resize)
    }

    // A stop's offset is a share of the host's height, so when the host
    // changes height (the phone turned, ROTATEROOT) the sheet settles again
    // at the stop it was at. Before the manifest kept the Activity through
    // a rotation, the sheet was thrown away with it and this never came up.
    private val resize = View.OnLayoutChangeListener { _, _, top, _, bottom, _, oldTop, _, oldBottom ->
        if (!closed && stop != SheetGeometry.Stop.CLOSED && bottom - top != oldBottom - oldTop) host.post { if (!closed) settle(stop) }
    }

    // The screen was drawn again: the same sheet, at the stop it was at, on
    // the new frame.
    fun moveTo(to: FrameLayout) {
        if (closed || to === host) return
        host.removeOnLayoutChangeListener(resize)
        host.removeView(scrim)
        host.removeView(panel)
        host = to
        host.addView(scrim, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        host.addView(panel, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            .apply { topMargin = top() })
        host.addOnLayoutChangeListener(resize)
    }

    // Opens it at full height, from the strip (the ? list's Answer).
    fun expand() { if (!closed) settle(SheetGeometry.Stop.FULL) }

    // Back: a sheet with a strip goes back to it, and says so; any other
    // sheet closes.
    fun back(): Boolean {
        if (peek != null && stop == SheetGeometry.Stop.FULL) { settle(SheetGeometry.Stop.PEEK); return true }
        if (peek != null) return false
        close()
        return true
    }

    private fun settle(to: SheetGeometry.Stop) {
        stop = to
        scrim.visibility = if (to == SheetGeometry.Stop.PEEK) View.GONE else View.VISIBLE
        // The foot padded by the offset, so the content scrolls to the
        // screen's foot rather than below it (SheetGeometry; S24 run 1, D4).
        panel.setPadding(0, 0, 0, SheetGeometry.bottomPad(host.height, top(), to, peekHeight))
        panel.animate().translationY(SheetGeometry.offset(host.height, top(), to, peekHeight)).setDuration(180).start()
        onStop?.invoke(to)
    }

    // Swaps what the sheet shows (the answer sheet's next question).
    fun replace(content: View) = replace(Body(content, null))

    fun replace(body: Body) {
        fill(body.content, body.foot, body.head)
        scroll.scrollTo(0, 0)
    }

    // The content into the scroll; the foot into its pinned box, or under
    // the content when the slots give it none.
    private fun fill(content: View, foot: View?, head: View? = null) {
        column.removeAllViews()
        footBox.removeAllViews()
        headBox.removeAllViews()
        head?.let {
            if (pinnedHead) headBox.addView(it, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            else column.addView(it, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        column.addView(content, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        foot?.let {
            if (pinned) footBox.addView(it, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            else column.addView(it, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
    }

    // Over a sheet added after it: a list opened before the note's strip.
    fun raise() { scrim.bringToFront(); panel.bringToFront() }

    fun close() {
        if (closed) return
        closed = true
        stop = SheetGeometry.Stop.CLOSED
        host.removeOnLayoutChangeListener(resize)
        panel.animate().translationY(host.height.toFloat()).setDuration(160).withEndAction {
            host.removeView(panel)
            host.removeView(scrim)
        }.start()
        onClosed()
    }

    companion object {
        // The strip's words under the handle: "2 open questions", "drag up to answer".
        const val PEEK_DP = 24
    }
}

// The few icons the frames draw, as paths: the bell, the tree (three bars,
// indented), the magnifier, and a radio or a box for the answer sheet. No
// icon font or drawable resource: the APK has none.
class Icon(c: Context, private val kind: Kind, private val color: Int) : View(c) {
    enum class Kind { BELL, TREE, SEARCH, RADIO, CHECK, MENU, QUESTION, CONFLICT }
    var on = false
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeWidth = 2f * resources.displayMetrics.density
        strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
    }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }

    override fun onDraw(canvas: Canvas) {
        stroke.color = color; fill.color = color
        val w = width.toFloat(); val h = height.toFloat()
        val size = minOf(w, h); val x0 = (w - size) / 2; val y0 = (h - size) / 2
        fun x(f: Float) = x0 + f * size
        fun y(f: Float) = y0 + f * size
        when (kind) {
            Kind.BELL -> {
                val p = Path()
                p.moveTo(x(0.2f), y(0.72f))
                p.lineTo(x(0.26f), y(0.62f)); p.lineTo(x(0.26f), y(0.42f))
                p.cubicTo(x(0.26f), y(0.2f), x(0.74f), y(0.2f), x(0.74f), y(0.42f))
                p.lineTo(x(0.74f), y(0.62f)); p.lineTo(x(0.8f), y(0.72f)); p.close()
                canvas.drawPath(p, stroke)
                canvas.drawLine(x(0.44f), y(0.84f), x(0.56f), y(0.84f), stroke)
                canvas.drawLine(x(0.5f), y(0.12f), x(0.5f), y(0.2f), stroke)
            }
            Kind.TREE -> {
                canvas.drawLine(x(0.15f), y(0.25f), x(0.85f), y(0.25f), stroke)
                canvas.drawLine(x(0.35f), y(0.5f), x(0.85f), y(0.5f), stroke)
                canvas.drawLine(x(0.35f), y(0.75f), x(0.85f), y(0.75f), stroke)
            }
            // M2 (REVIEW 1908 item 1): the top bar's button that opens the tree.
            Kind.MENU -> {
                for (f in listOf(0.28f, 0.5f, 0.72f)) canvas.drawLine(x(0.18f), y(f), x(0.82f), y(f), stroke)
            }
            // M6: the bell became a question mark, since it only shows questions.
            Kind.QUESTION -> {
                canvas.drawCircle(w / 2, h / 2, size * 0.42f, stroke)
                val mark = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.color = color; textAlign = Paint.Align.CENTER; textSize = size * 0.6f; isFakeBoldText = true
                }
                canvas.drawText("?", w / 2, h / 2 - (mark.descent() + mark.ascent()) / 2, mark)
            }
            // PHONEQUEUE P5 (cl-7d-one-strip): a write conflict, two bars crossed
            // by two, as the frame draws it beside "Conflicts".
            Kind.CONFLICT -> {
                for (f in listOf(0.34f, 0.66f)) canvas.drawLine(x(f), y(0.14f), x(f), y(0.86f), stroke)
                for (f in listOf(0.38f, 0.62f)) canvas.drawLine(x(0.16f), y(f), x(0.84f), y(f), stroke)
            }
            Kind.SEARCH -> {
                val r = 0.22f * size
                canvas.drawCircle(x(0.44f), y(0.44f), r, stroke)
                canvas.drawLine(x(0.6f), y(0.6f), x(0.78f), y(0.78f), stroke)
            }
            Kind.RADIO -> {
                stroke.color = if (on) color else Palette.MUTED
                canvas.drawCircle(w / 2, h / 2, size * 0.42f, stroke)
                if (on) canvas.drawCircle(w / 2, h / 2, size * 0.24f, fill)
            }
            Kind.CHECK -> {
                stroke.color = if (on) color else Palette.MUTED
                val r = size * 0.4f
                if (on) canvas.drawRoundRect(w / 2 - r, h / 2 - r, w / 2 + r, h / 2 + r, 4f, 4f, fill)
                else canvas.drawRoundRect(w / 2 - r, h / 2 - r, w / 2 + r, h / 2 + r, 4f, 4f, stroke)
                if (on) {
                    val tick = Paint(stroke).apply { this.color = Color.WHITE }
                    canvas.drawLine(w / 2 - r * 0.5f, h / 2, w / 2 - r * 0.1f, h / 2 + r * 0.4f, tick)
                    canvas.drawLine(w / 2 - r * 0.1f, h / 2 + r * 0.4f, w / 2 + r * 0.55f, h / 2 - r * 0.4f, tick)
                }
            }
        }
    }
}
