package co.burl.droid

import android.app.Activity
import android.graphics.Typeface
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView

// Frames k2-k6 and k9 of REVIEW 1625 (plan 1507, SLICE DROID-KEY), built as
// drawn with Paul's answers to Q1-Q4 applied (2026-11-21). k1 is the
// drawer's row (Drawer.kt), k7 the sync as built, k8 the foot banner
// (MobileViews.banner). The words and every decision are KeyWords'; this
// only lays them out, in Pull.kt's Screens style.
class KeyScreens(private val a: Activity, private val s: Screens) {
    private fun colours(tone: KeyWords.Tone): Pair<Int, Int> = when (tone) {
        KeyWords.Tone.OK -> Palette.OK to Palette.OK_BG
        KeyWords.Tone.WARN -> Palette.WARN to Palette.WARN_BG
        KeyWords.Tone.OFF -> Palette.OFF to Palette.OFF_BG
    }

    private fun column(top: Int = 18) = LinearLayout(a).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(0, s.dp(top), 0, s.dp(16))
    }

    private fun label(body: LinearLayout, words: String, top: Int) =
        body.addView(s.text(words, 12f, Palette.MUTED, bold = true), s.lp(top = top))

    // A panel with a bold first line and the rest under it (k2's key box,
    // k3's "Once, at the desk", k4-k6 and k9's answers).
    private fun box(title: String, lines: List<String>, ink: Int, fill: Int, stroke: Int? = null): View {
        val box = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(fill, 8f, stroke)
            setPadding(s.dp(14), s.dp(12), s.dp(14), s.dp(14))
        }
        box.addView(s.text(title, 14f, ink, bold = true))
        for (line in lines) box.addView(s.text(line, 13f), LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = s.dp(6) })
        return box
    }

    private fun mono(words: String) = s.text(words, 14f).apply { typeface = Typeface.MONOSPACE }

    // k2: this phone's name, its key's fingerprint and words, where the key
    // lives, and its pairings (o7 on REVIEW 1672, Paul: A on L2), one per
    // notebook on a home. When the open notebook is not paired, the foot
    // pairs it. There is no export and no unpair: Stop is done on home
    // (REVIEW 1557 item 2); Forget only drops a pairing nothing uses.
    fun thisPhone(name: String, fingerprint: String, words: String, level: Attestation.Level, kept: List<Kept>,
                  openPaired: Boolean, back: () -> Unit, onPair: () -> Unit): View {
        val body = column()
        label(body, "Name", 0)
        body.addView(s.text(name, 17f, bold = true), s.lp(top = 6))
        body.addView(s.text("Home sees this phone under this name.", 12f, Palette.MUTED), s.lp(top = 4))
        label(body, "Its key", 22)
        body.addView(mono(fingerprint), s.lp(top = 6))
        label(body, "Its words", 18)
        body.addView(s.text(words, 15f), s.lp(top = 6))
        val (title, line, tone) = KeyWords.levelBox(level)
        val (ink, fill) = colours(tone)
        body.addView(box(title, listOf(line), ink, fill), s.lp(top = 20))
        label(body, "PAIRED WITH", 26)
        if (kept.isEmpty()) body.addView(s.text("Not paired with home yet", 15f, bold = true), s.lp(top = 6))
        for (k in kept) body.addView(keptRow(k), s.lp(top = 10))
        if (kept.isNotEmpty()) body.addView(s.text(KeyWords.KEPT_NOTE, 13f, Palette.MUTED), s.lp(top = 16))
        if (openPaired) return s.screen(s.bar("This phone", back, null), body, null)
        val (foot, _) = s.bottom("Pair with home", true, null, onPair)
        return s.screen(s.bar("This phone", back, null), body, foot)
    }

    // One of o7's rows: the notebook, its home and since when, what uses
    // it, and Forget when nothing does.
    class Kept(val title: String, val home: String, val since: String, val usedBy: List<String>,
               val neverAdded: Boolean = false, val onForget: () -> Unit)

    private fun keptRow(k: Kept): View {
        val row = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val words = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        words.addView(s.text(k.title, 15f, bold = true))
        // c8 is titled by its home, so its line does not say the home again.
        words.addView(s.text(if (k.neverAdded) k.since else "${k.home} · ${k.since}", 13f, Palette.MUTED), s.lp(top = 2))
        if (k.neverAdded) words.addView(s.text(KeyWords.neverAddedLine(k.home), 12f, Palette.MUTED), s.lp(top = 2))
        else {
            val (use, tone) = KeyWords.pairingUse(k.usedBy)
            words.addView(s.text(use, 12f, colours(tone).first), s.lp(top = 2))
        }
        row.addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        if (KeyWords.canForget(k.usedBy)) row.addView(s.text("Forget", 14f, Palette.ACCENT, bold = true).apply {
            setPadding(s.dp(12), s.dp(8), 0, s.dp(8))
            setOnClickListener { k.onForget() }
        })
        return row
    }

    // k4's words for LINK-A's strip (o2, o3): both sets of words to compare,
    // in a sheet over the notebook, with Cancel.
    // c2 (PAIRCHECK, REVIEW 1685, C1 = A): the two rows home's request box
    // shows, in its order and with its labels: this phone, then home.
    fun waitingWords(home: String, homeWords: String, myWords: String, onCancel: () -> Unit): View {
        val body = column(4)
        body.setPadding(s.dp(16), s.dp(4), s.dp(16), s.dp(24))
        body.addView(s.text(KeyWords.checkTitle(home), 18f, bold = true), s.lp(top = 0))
        body.addView(s.text(KeyWords.checkLead(home), 13f, Palette.MUTED), s.lp(top = 4))
        val rows = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            background = s.rounded(Palette.BG, 8f, Palette.ACCENT)
            setPadding(s.dp(14), s.dp(10), s.dp(14), s.dp(12))
        }
        val (phoneLabel, homeLabel) = KeyWords.checkRows(home)
        rows.addView(s.text(phoneLabel, 12f, Palette.MUTED, bold = true))
        rows.addView(s.text(myWords, 15f, bold = true), s.lp(top = 2, side = 0))
        rows.addView(View(a).apply { setBackgroundColor(Palette.RULE) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, s.dp(1)).apply { topMargin = s.dp(8); bottomMargin = s.dp(8) })
        rows.addView(s.text(homeLabel, 12f, Palette.MUTED, bold = true))
        rows.addView(s.text(homeWords, 15f, bold = true), s.lp(top = 2, side = 0))
        body.addView(rows, s.lp(top = 12, side = 0))
        body.addView(s.text(KeyWords.checkRule(home), 14f), s.lp(top = 12))
        body.addView(s.text("The request lasts ${KeyWords.LIFETIME_WORDS} on $home.", 12f, Palette.MUTED), s.lp(top = 8))
        body.addView(s.text("Cancel the request", 14f, Palette.ACCENT, bold = true).apply {
            setPadding(0, s.dp(14), 0, s.dp(4))
            setOnClickListener { onCancel() }
        })
        return body
    }

    // k3: the phone's half of pairing. Today's connect screen with the pair
    // added: home's address, today's code, and this phone's name and words
    // to match against home's request box (pair-host-request, REVIEW 1557).
    fun pair(address: String, name: String, words: String, problem: String?, back: () -> Unit,
             onPair: (address: String, code: String) -> Unit): View {
        val body = column()
        label(body, "Home's address", 0)
        val field = EditText(a).apply {
            setText(address)
            hint = "address:port"
            textSize = 16f
            setTextColor(Palette.INK)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            background = s.rounded(Palette.BG, 6f, Palette.ACCENT, 2f)
            setPadding(s.dp(14), 0, s.dp(14), 0)
        }
        body.addView(field, s.lp(h = s.dp(48), top = 8))
        body.addView(s.webServerLine(field, code = true), s.lp(top = 8))
        if (problem != null) body.addView(s.text(problem, 13f, Palette.NOTE), s.lp(top = 14))
        label(body, "Code at home", 22)
        lateinit var button: TextView
        val codes = s.codeRow { c -> s.setEnabled(button, field.text.isNotBlank() && c.code().length == 6) }
        body.addView(codes.view, s.lp(top = 10))
        val hint = s.text(KeyWords.codeHint(address), 12f, Palette.MUTED)
        body.addView(hint, s.lp(top = 16))
        label(body, "This phone", 26)
        body.addView(s.text(name, 15f, bold = true), s.lp(top = 6))
        body.addView(s.text(words, 14f), s.lp(top = 4))
        body.addView(box("Once, at the desk", listOf(
            "Home shows this phone’s words and asks you to accept. After that, Sync never asks for a code."),
            Palette.INK, Palette.PANEL, Palette.RULE), s.lp(top = 22))
        val (foot, b) = s.bottom("Pair", false, null) { onPair(field.text.toString().trim(), codes.code()) }
        button = b
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(t: CharSequence?, st: Int, c: Int, after: Int) {}
            override fun onTextChanged(t: CharSequence?, st: Int, before: Int, c: Int) {}
            override fun afterTextChanged(e: Editable?) {
                hint.text = KeyWords.codeHint(e?.toString().orEmpty().trim())
                codes.refresh()
            }
        })
        codes.refresh()
        val view = s.screen(s.bar("Pair with home", back, null), body, foot)
        (if (address.isBlank()) field else codes.boxes[0]).requestFocus()
        return view
    }

    // The word check (plan 2583, PF10 and PF11; frames f3-phone-today-and-check,
    // f2r-phone-add-on-a-router): one of home's words, typed before anything
    // is sent. `bar` is the screen's title, `lead` and `note` what it says
    // above and below the field; `position` is the word asked for, 1 to 5.
    fun check(bar: String, home: String, lead: String, position: Int, note: String, back: () -> Unit,
              onContinue: (word: String) -> Unit): View {
        val body = column()
        body.addView(s.text(KeyWords.checkTitleFor(home), 18f, bold = true), s.lp(top = 0))
        body.addView(s.text(lead, 13f, Palette.MUTED), s.lp(top = 6))
        label(body, KeyWords.checkLabel(position), 14)
        val field = EditText(a).apply {
            textSize = 16f
            setTextColor(Palette.INK)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            background = s.rounded(Palette.BG, 6f, Palette.ACCENT, 2f)
            setPadding(s.dp(14), 0, s.dp(14), 0)
        }
        body.addView(field, s.lp(h = s.dp(48), top = 8))
        body.addView(s.text(note, 12f, Palette.MUTED), s.lp(top = 14))
        lateinit var button: TextView
        val (foot, b) = s.bottom("Continue", false, null) { onContinue(field.text.toString().trim()) }
        button = b
        field.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(t: CharSequence?, st: Int, c: Int, after: Int) {}
            override fun onTextChanged(t: CharSequence?, st: Int, before: Int, c: Int) {}
            override fun afterTextChanged(e: Editable?) { s.setEnabled(button, !e.isNullOrBlank()) }
        })
        val view = s.screen(s.bar(bar, back, null), body, foot)
        field.requestFocus()
        return view
    }

    private fun addressLine(body: LinearLayout, address: String) {
        label(body, "Home's address", 0)
        body.addView(s.text(address, 16f, Palette.MUTED), s.lp(top = 6))
    }

    // k4: after Pair, until home answers. Both sets of words, as the
    // desktop's waiting state shows them (app_pair.cr).
    fun waiting(address: String, home: String, homeWords: String, myWords: String, onCancel: () -> Unit): View {
        val body = column()
        addressLine(body, address)
        body.addView(box("Waiting for $home to accept", listOf(
            "$home’s words", homeWords, "This phone’s words", myWords,
            "Accept on $home only if its screen shows this phone’s words."),
            Palette.INK, Palette.ACCENT_BG), s.lp(top = 18))
        body.addView(s.text("The request lasts ${KeyWords.LIFETIME_WORDS} on home.", 12f, Palette.MUTED), s.lp(top = 14))
        val (foot, _) = s.bottom("Cancel", true, null, onCancel)
        return s.screen(s.bar("Pair with home", onCancel, null), body, foot)
    }

    // k5: home accepted. The foot carries on with what pairing came from.
    fun paired(home: String, at: String, homeWords: String, foot: String, onFoot: () -> Unit, back: () -> Unit): View {
        val body = column()
        body.addView(box("Paired with $home", listOf(
            "$home accepted this phone at $at.",
            "From now on Sync signs with this phone’s key. It will not ask for a code again.",
            "$home · $homeWords"), Palette.OK, Palette.OK_BG), s.lp(top = 0))
        val (bottom, _) = s.bottom(foot, true, null, onFoot)
        return s.screen(s.bar("Pair with home", back, null), body, bottom)
    }

    // k6: a pair that ended without a link, rejected on home or expired
    // there; only the one that happened is shown.
    fun refused(address: String, home: String, expired: Boolean, onAgain: () -> Unit, back: () -> Unit): View {
        val body = column()
        addressLine(body, address)
        val shown = if (expired) box("Pairing expired", listOf(
            "No one pressed Allow on $home within ${KeyWords.LIFETIME_WORDS}. Type a fresh code to ask again."),
            Palette.INK, Palette.PANEL, Palette.RULE)
        else box("Pairing rejected", listOf(
            "Someone pressed Reject on $home. Nothing was linked, and this phone still holds only its own key."),
            Palette.WARN, Palette.WARN_BG, Palette.WARN_RULE)
        body.addView(shown, s.lp(top = 18))
        val (foot, _) = s.bottom("Pair again", true, null, onAgain)
        return s.screen(s.bar("Pair with home", back, null), body, foot)
    }

    // k9: the Keystore would not make the key (1561's fail-safe). Sync
    // keeps today's code each time (REVIEW 1625 Q4); burl never keeps a
    // key in a file instead.
    fun noKey(reason: String, device: String, back: () -> Unit): View {
        val body = column()
        body.addView(box("This phone cannot make a key burl can use", listOf(
            reason,
            "burl will not keep a key in a file instead, so this phone cannot pair. Sync still works with a code typed each time, as before.",
            device), Palette.WARN, Palette.WARN_BG, Palette.WARN_RULE), s.lp(top = 0))
        val (foot, _) = s.bottom("Back", true, null, back)
        return s.screen(s.bar("Pair with home", back, null), body, foot)
    }

    // "What does stopped mean? ›" under k8's banner.
    fun stoppedHelp(home: String, name: String, address: String = ""): View {
        val body = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; setPadding(s.dp(20), 0, s.dp(20), s.dp(24)) }
        body.addView(s.text("What stopped means", 18f, bold = true), s.lp(top = 4, side = 0))
        for (line in KeyWords.stoppedHelpLines(home, name, address)) body.addView(s.text("•  $line", 14f), s.lp(top = 10, side = 0))
        return body
    }
}
