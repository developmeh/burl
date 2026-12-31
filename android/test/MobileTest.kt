import co.burl.droid.AnswerModel
import co.burl.droid.AnswerModel.Choice
import co.burl.droid.AnswerModel.Open
import co.burl.droid.AnswerModel.Write
import co.burl.droid.BellModel
import co.burl.droid.Gestures
import co.burl.droid.SyncWords
import co.burl.droid.TreeModel

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. The decisions and words behind REVIEW 1588's
// screens (plan 1507, DROID-SCREENS): the bell, the answer sheet, the
// sync strip, snackbar and banner, and the four gestures.
private const val ADDR = "192.168.1.42:7373"

fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }
    fun eq(what: String, got: Any?, want: Any?) = check(if (got == want) what else "$what: got <$got>", got == want)

    // --- The bell (1588 §5 B) ---
    val asked = listOf(
        BellModel.Asked("s1", 1564, "REVIEW -- DROID-SCREENS", listOf("Plans", "Backlog"), "2026-11-20",
            listOf(BellModel.Asking("l1", "header?", "single", 3), BellModel.Asking("l2", "search?", "single", 2))),
        BellModel.Asked("s2", null, "Made here", emptyList(), "2026-11-19",
            listOf(BellModel.Asking("l3", "home?", "single", 2))))
    check("the bell counts every open question", BellModel.count(asked) == 3)
    check("no pill when nothing is open", BellModel.badge(0) == null)
    check("the pill caps at 99+", BellModel.badge(120) == "99+" && BellModel.badge(8) == "8")
    check("the pill cuts after 99", BellModel.badge(99) == "99" && BellModel.badge(100) == "99+")
    check("a screen reader hears the whole number", BellModel.heading(120) == "120 open questions")
    check("the sheet's heading counts questions", BellModel.heading(3) == "3 open questions" && BellModel.heading(1) == "1 open question")
    check("the sheet's subline counts notes and says to pull up", BellModel.subline(asked) == "In 2 notes. Pull up for all of them.")
    check("a card's path line starts with home's id", BellModel.pathLine(asked[0]) == "1564 · Plans › Backlog")
    check("a note the fork made has no id and no path", BellModel.pathLine(asked[1]) == "")

    // --- The answer sheet (1588 §4 B) ---
    val rec = AnswerModel.parts(Choice("(Recommended) Beside Pull, in the Serve panel. Cost: none. Buys: reach. Fails: nothing.", false, false, null))
    check("a recommended option is marked and loses its prefix", rec.recommended && rec.head == "Beside Pull, in the Serve panel.")
    check("cost, buys and fails fold under the option", rec.detail == "Cost: none. Buys: reach. Fails: nothing.")
    // S24 run 1, D6: burl's notes mark a recommended option either way,
    // leading "(Recommended) …" or trailing "… (recommended)"; note 1605's
    // trailing one showed no Recommended, and the card's three-line cut
    // then hid the marker itself.
    val trailing = AnswerModel.parts(Choice("One amber cell at the row's right end, as drawn (recommended)", false, false, null))
    check("a trailing (recommended) is marked and loses its suffix", trailing.recommended && trailing.head == "One amber cell at the row's right end, as drawn")
    val shouted = AnswerModel.parts(Choice("(recommended) Lower case, leading", false, false, null))
    check("the marker is read ignoring case", shouted.recommended && shouted.head == "Lower case, leading")
    check("a mention of the word inside an option is not the marker",
        !AnswerModel.parts(Choice("Take the (recommended) path's opposite, then decide", false, false, null)).recommended)
    // S24 run 1, D5: the sheet's title and the bell's rows showed the
    // question's marker ("... with? {single}").
    check("a question's title loses its marker", AnswerModel.title("What does the board compare a seat's burl-mcp with? {single}") == "What does the board compare a seat's burl-mcp with?")
    check("a stale multi's marker goes too", AnswerModel.title("Which? {multi stale}") == "Which?")
    check("a title with no marker is unchanged", AnswerModel.title("Where does {it} go?") == "Where does {it} go?")
    val plain = AnswerModel.parts(Choice("Right", false, false, null))
    check("a plain option has nothing to fold", !plain.recommended && plain.head == "Right" && plain.detail == null)
    check("a field shows its label, not its blank", AnswerModel.parts(Choice("Other: ___", false, true, "Other: ")).head == "Other…")
    check("the counter reads as the frame", AnswerModel.counter(0, 2, "single") == "Question 1 of 2 · single")

    val single = Open(2, "h", "Where?", "single", listOf(
        Choice("A", false, false, null), Choice("B", false, false, null), Choice("Other: ___", false, true, "Other: ")))
    check("a single pick is one tap", AnswerModel.writes(single, setOf(1), emptyMap()) == listOf(Write.Tap(1, true)))
    check("no pick, nothing to save", !AnswerModel.canSave(single, emptySet(), emptyMap()))
    check("Other ticked with nothing typed is not an answer", AnswerModel.writes(single, setOf(2), emptyMap()).isEmpty())
    check("Other with text fills the field, trimmed",
        AnswerModel.writes(single, setOf(2), mapOf(2 to "  mine  ")) == listOf(Write.Fill(2, "mine")))
    val multi = Open(0, "h", "Which?", "multi", listOf(
        Choice("L", true, false, null), Choice("R", false, false, null)))
    check("a multi writes each change by the state it asks for",
        AnswerModel.writes(multi, setOf(1), emptyMap()) == listOf(Write.Tap(0, false), Write.Tap(1, true)))
    check("a multi left as it was writes nothing", AnswerModel.writes(multi, setOf(0), emptyMap()).isEmpty())

    val steps = AnswerModel.Steps(listOf(single, multi))
    check("the sheet starts on the first question", steps.current == single && !steps.done)
    steps.pick(0); steps.pick(1)
    check("a single keeps the last pick only", steps.pickedNow() == setOf(1))
    steps.next()
    check("next moves on", steps.current == multi)
    check("a multi starts from what is ticked", steps.pickedNow() == setOf(0))
    steps.pick(1)
    check("a multi pick adds", steps.pickedNow() == setOf(0, 1) && steps.writesNow() == listOf(Write.Tap(1, true)))
    steps.next()
    check("past the last question the sheet is done", steps.done && steps.current == null)

    // REVIEW 2043 item 4 (A): an option's words are drawn whole. The card
    // stopped at three lines with "…", which cut 2037 item 5's options
    // mid-word ("and t…").
    check("an option's words are never cut to a few lines", AnswerModel.HEAD_LINES == Int.MAX_VALUE)

    // REVIEW 2043 items 2 (B) and 3 (A): Back in Skip's place; one right
    // button that reads Next while the picks match what is saved and
    // "Save, next" once they differ, so moving on never rewrites an answer;
    // Back on a question saved here shows that answer, editable.
    val q1 = Open(0, "h1", "Where?", "single", listOf(
        Choice("A", false, false, null), Choice("B", false, false, null), Choice("Other: ___", false, true, "Other: ")))
    val q2 = Open(1, "h2", "When?", "single", listOf(Choice("Now", false, false, null), Choice("Later", false, false, null)))
    val q3 = Open(3, "h3", "Which?", "multi", listOf(Choice("L", false, false, null), Choice("R", false, false, null)))
    val walk = AnswerModel.Steps(listOf(q1, q2, q3))
    check("Back is gray on the first question", !walk.canBack)
    eq("nothing picked: the right button moves on", walk.right(), "Next ›")
    walk.back()
    check("Back on the first question stays there", walk.at == 0)
    walk.pick(1)
    eq("a pick: the right button saves", walk.right(), "Save, next ›")
    val made = walk.writesNow()
    walk.saved(made)
    walk.next()
    check("past the first question, Back is live", walk.canBack && walk.current == q2)
    walk.back()
    check("Back returns to the question before", walk.at == 0)
    check("Back shows the answer saved here", walk.pickedNow() == setOf(1))
    eq("an answer left as saved moves on without a write", walk.right(), "Next ›")
    check("an answer left as saved has nothing to write", walk.writesNow().isEmpty())
    walk.pick(0)
    eq("a changed answer saves again", walk.right(), "Save, next ›")
    check("the change is one tap, as on a fresh question", walk.writesNow() == listOf(Write.Tap(0, true)))
    walk.saved(walk.writesNow())
    check("a saved change replaces the pick under single", walk.questions[0].choices.map { it.checked } == listOf(true, false, false))
    walk.pick(2); walk.type(2, "  Juniper ")
    walk.saved(walk.writesNow())
    check("Other's words are kept with the question saved here",
        walk.questions[0].choices[2].let { it.checked && it.field && it.filled == "Juniper" } && walk.questions[0].choices[0].checked.not())
    check("Back on a saved Other shows its words", walk.typedNow(2) == "Juniper" && walk.pickedNow() == setOf(2))
    eq("Other's words left as saved move on without a write", walk.right(), "Next ›")
    walk.type(2, "Juniper ")
    check("the same words, respaced, are not a change", walk.writesNow().isEmpty())
    walk.type(2, "Cedar")
    check("new words fill the field again", walk.writesNow() == listOf(Write.Fill(2, "Cedar")))
    walk.next(); walk.next()
    eq("the last question with nothing picked: Done", walk.right(), "Done")
    walk.pick(0)
    eq("the last question with a pick: Save", walk.right(), "Save")
    walk.next()
    check("Done past the last closes the sheet", walk.done)
    walk.back()
    check("Back from past the end is the last question", walk.at == 2)
    val m = AnswerModel.Steps(listOf(Open(0, "h", "Which?", "multi", listOf(Choice("L", true, false, null), Choice("R", false, false, null)))))
    m.pick(0); m.pick(1)
    m.saved(m.writesNow())
    check("a multi saved here keeps each tick as written", m.questions[0].choices.map { it.checked } == listOf(false, true))
    check("and its picks read from the saved copy", m.pickedNow() == setOf(1) && m.writesNow().isEmpty())

    // REVIEW 2043 item 1 (A): a tap on Other in the page opens the sheet on
    // that question, Other picked and its field ready. The question is
    // named by its place among the note's questions, as the page sends it.
    val page = AnswerModel.Steps(listOf(q1, q2, q3))
    check("an Other tap starts the sheet on its question", page.startAt(0, 2) && page.at == 0 && page.pickedNow() == setOf(2))
    val later = AnswerModel.Steps(listOf(q2, q3, Open(4, "h4", "Who?", "single", listOf(Choice("Me", false, false, null), Choice("Other: ___", false, true, "Other: ")))))
    check("a question later in the note is found by its place, not its step", later.startAt(4, 1) && later.at == 2 && later.pickedNow() == setOf(1))
    check("a tap on a plain option does not open the sheet", !AnswerModel.Steps(listOf(q2)).startAt(1, 0))
    val gone = AnswerModel.Steps(listOf(q2))
    check("a question not open in the sheet is not found", !gone.startAt(0, 2) && gone.at == 0)
    eq("an Other tap the sheet cannot take is said plainly",
        AnswerModel.pageRefusal("item 2 is a short-answer field: answer it with text"),
        "This question is answered. Other can be typed only while a question is open.")
    eq("any other refusal passes as the engine sent it", AnswerModel.pageRefusal("a stale question"), "a stale question")

    // --- Sync (1588 §6 B and C) ---
    check("before the pull reports, the strip says what it sends", SyncWords.strip(2, null, 0) == "Sending 2 answers…")
    check("with nothing waiting, it asks home", SyncWords.strip(0, null, 0) == "Asking home what changed…")
    // REVIEW 1908 item 8: remarks wait and go home as answers do.
    check("remarks alone: the strip says it sends them", SyncWords.strip(0, null, 0, remarks = 1) == "Sending 1 remark…")
    check("answers and remarks: both named", SyncWords.strip(2, null, 0, remarks = 3) == "Sending 2 answers and 3 remarks…")
    check("the send names remarks too", SyncWords.sending(0, 0, 0, remarks = 2).startsWith("Sending 2 remarks,"))
    val mb = 1024L * 1024L
    check("during the pull, what was sent and how far",
        SyncWords.strip(2, 31 * mb, 72 * mb) == "Sent 2 answers · bringing in changes, 31 of 72 MB…")
    check("small sizes keep one decimal", SyncWords.mb(3 * mb + mb / 2) == "3.5")
    check("an unknown total shows the bytes alone", SyncWords.strip(0, 12 * mb, 0) == "bringing in changes, 12 MB…")
    check("the bar's share", SyncWords.fraction(36 * mb, 72 * mb) == 0.5f && SyncWords.fraction(null, 72 * mb) == 0f)
    // FIX F1 (desk test 1639): while the send reports, the strip says it is
    // sending and how far, not "Asking home what changed…".
    check("during the send, nothing waiting", SyncWords.sending(0, 31 * mb, 83 * mb) == "Sending to home, 31 of 83 MB…")
    check("during the send, answers waiting", SyncWords.sending(2, 3 * mb, 0) == "Sending 2 answers, 3.0 MB…")
    check("a cancelled send is its own banner, not home refusing",
        SyncWords.refusalBanner(null, "the sync was cancelled while it was sending, so home merged nothing; your answers still wait on this phone",
            "nixos", "a", 0, 1).let { it.title == "Sync canceled" && it.line == "nixos merged nothing. 1 answer waits on this phone." && it.act == SyncWords.Act.TRY_AGAIN })
    val pullStopped = "the pull was cancelled; nothing was kept"
    val arrived = "Your answers reached nixos; this copy stays as it was."
    check("a cancelled pull says the answers went home",
        SyncWords.refusalBanner(null, pullStopped, "nixos", "a", 0, 0, sent = 1).line == arrived)
    check("and claims none when none waited",
        SyncWords.refusalBanner(null, pullStopped, "nixos", "a", 0, 0).line == "This copy stays as it was.")
    // The answers go up before the pull, so a sync can fail after them (plan
    // 1507, BUG FORKREASON).
    check("a refusal after the send says the answers went home",
        SyncWords.refusalBanner(null, "home said no.", "nixos", "a", 3, 0, sent = 2).line == "home said no. $arrived")
    check("so does no answer after the send",
        SyncWords.refusalBanner(null, "No answer from http://h:1: nothing was sent.", "nixos", "h:1", 3, 0, sent = 1).line == "h:1, 3 s. $arrived")
    check("remarks alone are named as remarks",
        SyncWords.refusalBanner(null, "home said no.", "nixos", "a", 3, 0, sent = 0).line ==
            "home said no. Your remarks reached nixos; this copy stays as it was.")
    check("cancelled is neither unreachable nor a refusal kind",
        SyncWords.cancelled("the pull was cancelled; nothing was kept") && !SyncWords.cancelled("No answer from x") &&
            !SyncWords.cancelled(null))
    check("no strip word says upload or replace",
        listOf(SyncWords.strip(2, null, 0), SyncWords.strip(2, mb, 2 * mb), SyncWords.sending(0, mb, 2 * mb)).none {
            it.contains("upload", true) || it.contains("replac", true) || it.contains("notebook", true)
        })
    check("the snackbar's title", SyncWords.snackTitle("nixos", "14:31") == "Synced with nixos at 14:31")
    check("the snackbar's line", SyncWords.snackLine(2, 0, 3) == "2 answers merged · 3 notes changed")
    check("a conflict is named", SyncWords.snackLine(1, 1, 1) == "1 answer merged · 1 conflict waits at home · 1 note changed")
    check("a quiet sync says so", SyncWords.snackLine(0, 0, 0) == "nothing else changed")

    fun row(sid: String, title: String, updated: String) = TreeModel.Row(0, sid, null, title, 0, "", null, updated)
    val before = listOf(row("a", "A", "1"), row("b", "B", "1"), row("c", "C", "1"))
    val after = listOf(row("a", "A", "1"), row("b", "B", "2"), row("d", "D", "1"))
    check("the changed list: changed, new, then gone", SyncWords.changed(before, after) == listOf(
        SyncWords.Change("b", "B", SyncWords.Kind.CHANGED), SyncWords.Change("d", "D", SyncWords.Kind.NEW),
        SyncWords.Change("c", "C", SyncWords.Kind.GONE)))
    check("a rename is a change", SyncWords.changed(listOf(row("a", "A", "1")), listOf(row("a", "A2", "1"))).size == 1)
    check("nothing moved, nothing listed", SyncWords.changed(before, before).isEmpty())

    check("the banner's title", SyncWords.bannerTitle("nixos") == "No answer from nixos")
    check("the banner's line, with what waits",
        SyncWords.bannerLine("192.168.1.42:7373", 10, 2) == "192.168.1.42:7373, 10 s. Nothing was sent. 2 answers wait on this phone.")
    check("one answer waits", SyncWords.bannerLine("h:1", 3, 1).endsWith("1 answer waits on this phone."))
    check("nothing waiting, no clause", SyncWords.bannerLine("h:1", 3, 0) == "h:1, 3 s. Nothing was sent.")
    check("no answer is the banner's", SyncWords.unreachable("No answer from http://h:7373: nothing was sent. The host may not be serving."))
    check("a refusal is not", !SyncWords.unreachable("the host answered 403: wrong code") && !SyncWords.unreachable(null))

    // --- The pill's taps (S24 run 1, D1) ---
    // Tree and the magnifier open the drawer; with it open, either closes
    // it, as Paul reached for them to do ("the tree button and seach do not
    // toggle so thats why i hit back to close them").
    check("Tree opens a closed drawer", Gestures.pillTap(false, false) == Gestures.Drawer.OPEN)
    check("the magnifier opens it searching", Gestures.pillTap(false, true) == Gestures.Drawer.OPEN_SEARCHING)
    check("Tree closes an open drawer", Gestures.pillTap(true, false) == Gestures.Drawer.CLOSE)
    check("the magnifier closes an open drawer", Gestures.pillTap(true, true) == Gestures.Drawer.CLOSE)

    // --- The gestures (1588 §3) ---
    check("pull down at the top syncs", Gestures.pullToSync(true, 5f, 200f, 150f))
    check("not when the page is scrolled", !Gestures.pullToSync(false, 5f, 200f, 150f))
    check("not a short pull", !Gestures.pullToSync(true, 0f, 100f, 150f))
    check("not a diagonal one", !Gestures.pullToSync(true, 150f, 200f, 150f))

    check("swipe right on the page opens the tree", Gestures.swipeForTree(300f, 1080f, 60f, false, 250f, 20f, 200f))
    check("not from the left edge, which is Back", !Gestures.swipeForTree(30f, 1080f, 60f, false, 250f, 20f, 200f))
    check("not from the right edge either", !Gestures.swipeForTree(1050f, 1080f, 60f, false, 250f, 20f, 200f))
    check("not on a table or code block that scrolls sideways", !Gestures.swipeForTree(300f, 1080f, 60f, true, 250f, 20f, 200f))
    check("not a mostly vertical swipe", !Gestures.swipeForTree(300f, 1080f, 60f, false, 250f, 200f, 200f))
    check("not a left swipe", !Gestures.swipeForTree(300f, 1080f, 60f, false, -250f, 0f, 200f))

    check("swipe up from Answer answers", Gestures.swipeToAnswer(true, 2000f, 2340f, 60f, 10f, -200f, 150f))
    check("not from elsewhere", !Gestures.swipeToAnswer(false, 2000f, 2340f, 60f, 10f, -200f, 150f))
    check("not from the home-swipe zone at the very bottom", !Gestures.swipeToAnswer(true, 2300f, 2340f, 60f, 10f, -200f, 150f))
    check("not a downward swipe", !Gestures.swipeToAnswer(true, 2000f, 2340f, 60f, 10f, 200f, 150f))

    // FIX B2 (REVIEW 1628, Paul: A): a banner at the foot closes with ×,
    // with a swipe down, or by itself after 10 s; the chip keeps the state.
    check("a foot banner hides itself after 10 s", SyncWords.BANNER_HIDE_MS == 10_000L)
    check("swipe down on a banner closes it", Gestures.swipeAwayBanner(10f, 120f, 96f))
    check("not a short drag", !Gestures.swipeAwayBanner(10f, 60f, 96f))
    check("not an upward swipe", !Gestures.swipeAwayBanner(10f, -120f, 96f))
    check("not a mostly sideways swipe", !Gestures.swipeAwayBanner(200f, 120f, 96f))

    // FIX B3 (REVIEW 1628, b3-refused-after, Paul: "Yes, as drawn"): a
    // refused sync says why, and only "not paired" leads to pairing.
    val b3Off = SyncWords.refusalBanner("receive-off", "the host answered 403: receiving is disabled on this host",
        "Nixos Dev Box", "http://192.168.1.42:7373", 0, 1)
    check("receiving off: what home is not doing", b3Off.title == "Nixos Dev Box is not taking changes")
    check("receiving off: why, and what waits",
        b3Off.line == "Its Serve panel lets no device send changes back. 1 answer waits on this phone.")
    check("receiving off: Try again, and what to change there",
        b3Off.act == SyncWords.Act.TRY_AGAIN && b3Off.why == SyncWords.Why.RECEIVE_OFF)
    check("receiving off's sheet names B4's box", SyncWords.receiveHelp("Nixos Dev Box").any {
        it.contains("“Let other devices send changes back”") })
    // A notebook a router serves has no Serve panel: its address has /n/ in it, and the setting is the Receiving
    // tick on the notebook's Pairings page in the router window.
    val routerOff = SyncWords.refusalBanner("receive-off", "x", "Nixos", "http://127.0.0.1:7374/n/garden/", 0, 1)
    check("router receiving off: same title", routerOff.title == "Nixos is not taking changes")
    check("router receiving off: says where Receiving is, not the Serve panel",
        routerOff.line == "Tick Receiving on its Pairings page in the router window. 1 answer waits on this phone.")
    check("router receiving off: Try again, and what to change there",
        routerOff.act == SyncWords.Act.TRY_AGAIN && routerOff.why == SyncWords.Why.RECEIVE_OFF)
    check("router receiving off's sheet names the router window and no Stop", SyncWords.receiveHelp("Nixos", "http://127.0.0.1:7374/n/garden/").let { steps ->
        steps.any { it.contains("router window") } && steps.any { it.contains("“Let other devices send changes back”") } &&
            steps.none { it.contains("Serve") || it.contains("Stop") } })
    check("the Serve panel's sheet is as it was", SyncWords.receiveHelp("Nixos Dev Box", "http://192.168.1.42:7373").let { steps ->
        steps == SyncWords.receiveHelp("Nixos Dev Box") && steps.any { it.contains("Press Stop") } })
    check("a router address is told from a Serve address", SyncWords.servedByRouter("http://h:7374/n/garden/") && !SyncWords.servedByRouter("http://h:7373"))
    val b3Other = SyncWords.refusalBanner("no-common-root", "the host answered 409: the drain was refused: no common root",
        "Nixos Dev Box", "http://192.168.1.42:7373", 0, 1)
    check("no shared history: home holds another copy", b3Other.title == "Nixos Dev Box holds another copy")
    check("no shared history: why, and that the answer cannot reach it",
        b3Other.line == "They share no history, so nothing can merge. 1 answer waits; it cannot reach this home.")
    check("no shared history: offers a fresh copy, not pairing",
        b3Other.act == SyncWords.Act.ADD_FRESH_COPY && b3Other.why == SyncWords.Why.NONE)
    check("no shared history, two answers", SyncWords.refusalBanner("no-common-root", null, "h", "a", 0, 2).line
        .endsWith("2 answers wait; they cannot reach this home."))
    // c7 (REVIEW 1685, C3 = A): the banner names this notebook and both causes
    // the phone cannot tell apart, and keeps Remove › (finding 2 of the run).
    val b3Unlinked = SyncWords.refusalBanner("unlinked", "the host answered 401: not linked", "Nixos Dev Box", "a", 0, 1,
        label = "Recipes")
    check("c7: names the notebook", b3Unlinked.title == "Not paired for Recipes on Nixos Dev Box")
    check("c7: both causes, and the copy stays", b3Unlinked.line ==
        "Nixos Dev Box answered: it serves another notebook there now, or this pairing was removed there. Your copy stays.")
    check("c7: Pair again, or Remove", b3Unlinked.act == SyncWords.Act.PAIR_AGAIN && b3Unlinked.why == SyncWords.Why.REMOVE)
    val b3Gone = SyncWords.refusalBanner(null, "No answer from http://192.168.1.42:7373: nothing was sent.",
        "Nixos Dev Box", "http://192.168.1.42:7373", 0, 0)
    check("no answer: as today", b3Gone.title == "No answer from Nixos Dev Box" &&
        b3Gone.line == "http://192.168.1.42:7373, 0 s. Nothing was sent." && b3Gone.why == SyncWords.Why.UNREACHABLE)
    val b3Plain = SyncWords.refusalBanner(null, "the host answered 500: the host could not answer that", "Nixos Dev Box", "a", 0, 0)
    check("a refusal with no kind says home's words and never leads to pairing",
        b3Plain.line.contains("the host could not answer that") && b3Plain.act == SyncWords.Act.TRY_AGAIN)
    check("the buttons read as b3 draws them", SyncWords.actLabel(SyncWords.Act.TRY_AGAIN) == "Try again" &&
        SyncWords.actLabel(SyncWords.Act.PAIR_AGAIN) == "Pair again" &&
        SyncWords.actLabel(SyncWords.Act.ADD_FRESH_COPY) == "Add a fresh copy")
    check("the why links read as b3 draws them", SyncWords.whyLabel(SyncWords.Why.UNREACHABLE) == "Why it might not answer ›" &&
        SyncWords.whyLabel(SyncWords.Why.RECEIVE_OFF) == "What to change there ›")
    check("no banner leads to pairing but not paired", listOf("receive-off", "no-common-root", null, "stopped", "something-new", "not-served")
        .none { SyncWords.refusalBanner(it, "x", "h", "a", 0, 0).act == SyncWords.Act.PAIR_AGAIN })

    // LINK-A (REVIEW 1672): o5, a home that answers but no longer serves this
    // notebook (the router's X-Burl-Refusal: not-served), and o6, a pairing
    // made before links named a notebook, which home now refuses.
    val o5 = SyncWords.refusalBanner("not-served", "the host answered 404: no notebook is served at that path",
        "Desk", "http://192.168.1.44:7373", 0, 0)
    check("o5: says home no longer serves it", o5.title == "Desk no longer serves this notebook")
    check("o5: and that the copy stays", o5.line == "It answered, but this notebook is not attached there now. Your copy stays.")
    check("o5: a fresh copy, or Remove", o5.act == SyncWords.Act.ADD_FRESH_COPY && o5.why == SyncWords.Why.REMOVE &&
        SyncWords.whyLabel(SyncWords.Why.REMOVE) == "Remove ›")
    val o6 = SyncWords.refusalBanner("unlinked", "the host answered 401: not linked", "Desk", "a", 0, 0, v1 = true)
    check("o6: home was updated", o6.title == "Desk was updated")
    check("o6: and asks once more", o6.line == "It now pairs each notebook on its own, and asks this phone to pair once more.")
    check("o6: Pair again", o6.act == SyncWords.Act.PAIR_AGAIN && o6.why == SyncWords.Why.NONE)
    check("o6 only for unlinked: a v1 pairing home stopped is not 'updated'",
        SyncWords.refusalBanner("receive-off", "x", "Desk", "a", 0, 0, v1 = true).title == "Desk is not taking changes")
    check("a v2 pairing home does not know reads c7", SyncWords.refusalBanner("unlinked", "x", "Desk", "a", 0, 0, v1 = false,
        label = "Plans").title == "Not paired for Plans on Desk")
    // Paul, 2026-11-23: "not allowed", never "refused".
    check("a refusal b3 did not draw: home rejected it", SyncWords.refusalBanner("other", null, "Desk", "a", 0, 0).line
        .startsWith("Desk rejected it."))
    // c6 (REVIEW 1685): the connect screen names the fix, not the engine's words.
    eq("c6: closed without answering", SyncWords.connectProblem("Unexpected end of http response", "Desk", ADDR),
        "Desk answered, but not as burl: something at that address closed the connection without answering. " +
        "On Desk, open burl’s Serve, tick “Allow connections from other devices”, then Start.")
    // The phone's real answer to a wrong or stale code (Host#admit; the S24
    // run of 2026-11-23 saw it). "wrong code" is only the browser session's.
    eq("c6: wrong code", SyncWords.connectProblem(
        "the host answered 401: a current code is required in X-Burl-Code, or sign in at /", "Desk", ADDR),
        "The code changed: type the one Desk shows now.")
    eq("c6: no forks", SyncWords.connectProblem("the host answered 403: forking is disabled on this host", "Desk", ADDR),
        "On Desk, Serve does not share notebooks: run it from burl, not burl-backend serve.")
    eq("c6: headless", SyncWords.connectProblem("the host answered 409: this serve has no window to accept a pair on: " +
        "pair with burl open on that machine", "Desk", ADDR),
        "Desk serves from the command line, which cannot accept a pair: serve from burl to pair.")
    eq("c6: anything else as it was", SyncWords.connectProblem("something new", "Desk", ADDR), "something new")

    // c6 on a first connect (REVIEW 1685's finding): the phone does not know
    // home's name yet, so each sentence names the machine by its address.
    val wrong = "the host answered 401: a current code is required in X-Burl-Code, or sign in at /"
    eq("c6, no name: wrong code", SyncWords.connectProblem(wrong, null, ADDR),
        "The code changed: type the one the machine at 192.168.1.42:7373 shows now.")
    eq("c6, no name: a URL names its host and port", SyncWords.connectProblem(wrong, null, "http://192.168.1.42:7373/"),
        "The code changed: type the one the machine at 192.168.1.42:7373 shows now.")
    eq("c6, blank name: as no name", SyncWords.connectProblem(wrong, "  ", ADDR),
        "The code changed: type the one the machine at 192.168.1.42:7373 shows now.")
    eq("c6, no name: closed without answering", SyncWords.connectProblem("Unexpected end of http response", null, ADDR),
        "The machine at 192.168.1.42:7373 answered, but not as burl: something at that address closed the connection " +
        "without answering. On the machine at 192.168.1.42:7373, open burl’s Serve, tick “Allow connections from other " +
        "devices”, then Start.")
    eq("c6, router: closed without answering names the router window's LAN box",
        SyncWords.connectProblem("Unexpected end of http response", "Desk", "http://192.168.1.42:7374/n/garden/"),
        "Desk answered, but not as burl: something at that address closed the connection without answering. " +
        "On Desk, open the router window, tick “Allow connections from other devices on this network (LAN)”, then Restart the service.")
    // Phone outcomes review item 3 (1507, Paul 2026-11-28): a sync home
    // stopped answering partway says so, in place of the engine's sentence.
    // The two sentences are the ones device run (f) recorded.
    eq("item 3: a chunked pull cut off", SyncWords.problemLine("Invalid HTTP chunked content", "nixos"),
        "nixos stopped answering. This copy stays as it was.")
    eq("item 3: a response cut off", SyncWords.problemLine("Unexpected end of http response", "nixos"),
        "nixos stopped answering. This copy stays as it was.")
    check("item 3: a cut-off is told apart", SyncWords.cutOff("Invalid HTTP chunked content"))
    // The absence controls: what the list does not name is shown as it is.
    check("item 3: a refusal is not a cut-off", !SyncWords.cutOff("the host answered 403: forking is disabled on this host"))
    eq("item 3: anything else as it was", SyncWords.problemLine("something new", "nixos"), "something new")
    eq("item 3: no problem, no words", SyncWords.problemLine(null, "nixos"), "")
    // Item 5: the open notebook's own sync cut off gets its own banner, not
    // the fallback's "did not take this sync ... Nothing was sent."
    val cut = SyncWords.refusalBanner(null, "Invalid HTTP chunked content", "nixos", "a", 33, 2)
    check("item 5: Sync did not finish", cut.title == "Sync did not finish")
    eq("item 5: item 3's line, then what waits", cut.line,
        "nixos stopped answering. This copy stays as it was. 2 answers wait on this phone.")
    check("item 5: Try again, no why", cut.act == SyncWords.Act.TRY_AGAIN && cut.why == SyncWords.Why.NONE)
    // REVIEW 2851, 2: a computer whose key is not signed. Its own title, the
    // sentence once, then what waits.
    val unsigned = "nixos has not signed its key. Sign its key on nixos, then sync again. Nothing was sent or fetched."
    val stop = SyncWords.refusalBanner(null, unsigned, "nixos", "a", 1, 2)
    check("2851: Sync stopped", stop.title == "Sync stopped")
    eq("2851: the sentence, then what waits", stop.line, "$unsigned 2 answers wait on this phone.")
    // SyncOutcome.parse has taken the last sentence off by then.
    val late = "nixos has not signed its key. Sign its key on nixos, then sync again."
    eq("2851: when the answers went up first, it says so and not that nothing was sent",
        SyncWords.refusalBanner(null, late, "nixos", "a", 1, 0, sent = 1).line,
        "$late Your answers reached nixos; this copy stays as it was.")
    // A computer that has not updated stops this phone the same way.
    val old = "Update burl on nixos, then sync again. Nothing was sent or fetched."
    val update = SyncWords.refusalBanner(null, old, "nixos", "a", 1, 2)
    check("a computer to update: Sync stopped", update.title == "Sync stopped")
    eq("a computer to update: the sentence once, then what waits", update.line, "$old 2 answers wait on this phone.")
    check("2851: Try again, no why", stop.act == SyncWords.Act.TRY_AGAIN && stop.why == SyncWords.Why.NONE)
    // The control: a refusal home really made still reaches the fallback.
    check("item 5: other refusals unchanged", SyncWords.refusalBanner("other", "home said no", "nixos", "a", 0, 0).title ==
        "nixos did not take this sync")
    // 1723 follow-up 3: a connect that got no answer at all names the likely
    // causes, the host not serving or its firewall not letting the port in.
    // "nothing was sent" stays. A router's address names the router's port.
    eq("no answer on a Serve address names the firewall and the port",
        SyncWords.connectProblem("No answer from http://192.168.1.42:7373: nothing was sent. The host may not be serving.", "Desk", "http://192.168.1.42:7373"),
        "No answer from http://192.168.1.42:7373: nothing was sent. The host may not be serving, or its firewall may not let port 7373 in.")
    eq("no answer on a router address names port 7374",
        SyncWords.connectProblem("No answer from http://192.168.1.42:7374/n/garden/: nothing was sent. The host may not be serving.", "Desk", "http://192.168.1.42:7374/n/garden/"),
        "No answer from http://192.168.1.42:7374/n/garden/: nothing was sent. The host may not be serving, or its firewall may not let port 7374 in.")
    eq("no answer on a router address with no port: the router's default",
        SyncWords.connectProblem("No answer from h/n/g/: nothing was sent. The host may not be serving.", "Desk", "h/n/g/"),
        "No answer from h/n/g/: nothing was sent. The host may not be serving, or its firewall may not let port 7374 in.")
    eq("unreachable causes name the firewall, by the port the address uses",
        SyncWords.unreachableCauses("http://h:7374/n/garden/")[2], "Its firewall may not let port 7374 in.")
    eq("unreachable causes: the Serve port", SyncWords.unreachableCauses("http://h:7373")[2],
        "Its firewall may not let port 7373 in.")
    eq("unreachable causes on a Serve address",SyncWords.unreachableCauses("http://h:7373").last(),
        "burl is not serving on the laptop: open burl there and turn on Serve.")
    eq("unreachable causes on a router address", SyncWords.unreachableCauses("http://h:7374/n/garden/").last(),
        "The router is not running on the laptop: open the router window there and press Start the service now.")
    eq("c6, no name: no forks", SyncWords.connectProblem("the host answered 403: forking is disabled on this host", null, ADDR),
        "On the machine at 192.168.1.42:7373, Serve does not share notebooks: run it from burl, not burl-backend serve.")
    eq("c6, no name: headless", SyncWords.connectProblem("the host answered 409: this serve has no window to accept a pair on: " +
        "pair with burl open on that machine", null, ADDR),
        "The machine at 192.168.1.42:7373 serves from the command line, which cannot accept a pair: serve from burl to pair.")

    // --- c7 (REVIEW 1744): the No answer banner's way to a new address ---
    check("the banner's button reads Change address", SyncWords.CHANGE_LABEL == "Change address")
    check("only the No answer banner offers it",
        SyncWords.offersChange(SyncWords.refusalBanner(null, "No answer from http://x: nothing was sent.", "Desk", "x", 30, 0))
            && !SyncWords.offersChange(SyncWords.refusalBanner("unlinked", null, "Desk", "x", 1, 0))
            && !SyncWords.offersChange(SyncWords.refusalBanner("receive-off", null, "Desk", "x", 1, 0))
            && !SyncWords.offersChange(SyncWords.refusalBanner("no-common-root", null, "Desk", "x", 1, 0))
            && !SyncWords.offersChange(SyncWords.refusalBanner("not-served", null, "Desk", "x", 1, 0))
            && !SyncWords.offersChange(SyncWords.refusalBanner(null, "the pull was cancelled", "Desk", "x", 1, 0)))
    val rowed = AnswerModel.Steps(listOf(Open(0, "h1", "One", "single", emptyList()), Open(1, "h2", "Two", "single", emptyList())))
    eq("a bell row's question starts the sheet", rowed.startAtLine("h2") to rowed.at, true to 1)
    eq("a heading not open moves nothing", rowed.startAtLine("h9") to rowed.at, false to 1)


    // The words a sheet showed, against what the note says now: ticks and
    // what was filled in are not words.
    run {
        fun c(text: String, checked: Boolean = false, field: Boolean = false, label: String? = null) =
            AnswerModel.Choice(text, checked, field, label)
        val saw = AnswerModel.Open(1, "h", "Ship it? {single}", "single",
            listOf(c("Yes"), c("No"), c("Other: ___", field = true, label = "Other: ")))
        fun seen(now: AnswerModel.Open) = AnswerModel.asSeen(listOf(now), 1, saw.title, AnswerModel.words(saw), 3)
        check("the same question reads as seen", seen(saw))
        check("a tick and a filled field are not new words",
            seen(saw.copy(choices = listOf(c("Yes", checked = true), c("No"), c("Other: later", field = true, label = "Other: ")))))
        check("a reworded question", !seen(saw.copy(title = "Drop it? {single}")))
        check("a reworded option", !seen(saw.copy(choices = listOf(c("No"), c("No"), saw.choices[2]))))
        check("an option added", !seen(saw.copy(choices = saw.choices + c("Maybe"))))
        check("the question gone", !AnswerModel.asSeen(emptyList(), 1, saw.title, AnswerModel.words(saw), 3))
        check("a kept answer compares the one option it holds", AnswerModel.asSeen(listOf(saw), 1, "Ship it?", mapOf(1 to "No")))
        check("a kept answer whose option reads otherwise", !AnswerModel.asSeen(listOf(saw), 1, "Ship it?", mapOf(1 to "Yes")))
    }
    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all mobile checks passed")
}
