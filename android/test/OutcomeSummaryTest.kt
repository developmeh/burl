import co.burl.droid.OutcomeSummary
import co.burl.droid.SyncWords

// Phone outcomes review (plan 1507), items 1 and 4: the combined notice's
// words and order, against the frames Paul chose (outcomes-b-combine.svg,
// outcomes-b-rows.svg, outcomes-b-many.svg).
private var failures = 0
private fun eq(what: String, got: Any?, want: Any?) {
    if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
}

fun main() {
    val cancelLine = "Your answers reached nixos; this copy stays as it was."

    // S1 under B: Trips canceled, then Recipes synced with nothing changed.
    val trips = OutcomeSummary.unfinished("nb3", "Trips", SyncWords.PULL_CANCELLED, "nixos", "Sync canceled", cancelLine)
    val recipes = OutcomeSummary.synced("nb2", "Recipes", 0, 0, 0)
    val s1 = OutcomeSummary.ordered(listOf(trips, recipes))
    eq("S1: title", OutcomeSummary.title(s1), "2 syncs ended")
    eq("S1: Trips's row", OutcomeSummary.head(s1[0]), "Trips · canceled")
    eq("S1: its gray line is the cancel line", s1[0].detail, cancelLine)
    eq("S1: Recipes's row", OutcomeSummary.head(s1[1]), "Recipes · synced, nothing else changed")
    eq("S1: a synced row carries no gray line", s1[1].detail, null)

    // S2 under the row rule: two cut-offs, each with its own gray line.
    val t2 = OutcomeSummary.unfinished("nb3", "Trips", "Invalid HTTP chunked content", "nixos", "Sync did not finish", "x")
    val r2 = OutcomeSummary.unfinished("nb2", "Recipes", "Unexpected end of http response", "nixos", "Sync did not finish", "x")
    val s2 = OutcomeSummary.ordered(listOf(t2, r2))
    eq("S2: none finished", OutcomeSummary.title(s2), "2 syncs did not finish")
    eq("S2: a cut-off row", OutcomeSummary.head(s2[0]), "Trips · nixos stopped answering")
    eq("S2: its own gray line, not a footer", s2.map { it.detail }, listOf("This copy stays as it was.", "This copy stays as it was."))

    // Item 4: five notebooks, every one on its own line, unfinished first,
    // each group in the order it ended.
    val ended = listOf(
        OutcomeSummary.synced("nb2", "Recipes", 0, 0, 0),
        trips,
        OutcomeSummary.synced("nb1", "Garden", 0, 0, 1),
        OutcomeSummary.unfinished("nb4", "House", "Unexpected end of http response", "nixos", "Sync did not finish", "x"),
        OutcomeSummary.synced("nb5", "Reading list", 0, 0, 0),
    )
    val many = OutcomeSummary.ordered(ended)
    eq("item 4: every notebook has a line", many.size, 5)
    eq("item 4: unfinished first, then synced, each in the order it ended",
        many.map { it.label }, listOf("Trips", "House", "Recipes", "Garden", "Reading list"))
    eq("item 4: title counts all five", OutcomeSummary.title(many), "5 syncs ended")
    eq("item 4: a synced row says what changed", OutcomeSummary.head(many[3]), "Garden · synced, 1 note changed")

    // A failure the review did not draw reads as its own notice would.
    val other = OutcomeSummary.unfinished("nb6", "Desk", "No answer from nixos: nothing was sent.", "nixos",
        "No answer from nixos", "192.168.1.42:7373, 30 s. Nothing was sent.")
    eq("an undrawn failure: its notice's title", OutcomeSummary.head(other), "Desk · no answer from nixos")
    eq("an undrawn failure: its notice's line in gray", other.detail, "192.168.1.42:7373, 30 s. Nothing was sent.")

    eq("the link", OutcomeSummary.historyLink(), "Sync history ›")

    // Device run (g), G3: a Sync all whose third notebook took 36 s lost
    // its first two rows. The notice is held while the line has more to run.
    eq("line: the next one already running", OutcomeSummary.lineBusy("nb2", "nb3", listOf("nb4")), true)
    eq("line: not moved on yet, more waiting", OutcomeSummary.lineBusy("nb2", "nb2", listOf("nb3")), true)
    eq("line: not moved on yet, nothing waiting", OutcomeSummary.lineBusy("nb2", "nb2", emptyList()), false)
    eq("line: moved on to nothing", OutcomeSummary.lineBusy("nb2", null, emptyList()), false)
    eq("line: the last one running is the next", OutcomeSummary.lineBusy("nb2", "nb5", emptyList()), true)
    eq("held while busy, even alone", OutcomeSummary.hideAfter(1, true, 8_000, 10_000), 0L)
    eq("held while busy, a summary", OutcomeSummary.hideAfter(3, true, 8_000, 10_000), 0L)
    eq("the last alone hides as its notice does", OutcomeSummary.hideAfter(1, false, 8_000, 10_000), 8_000L)
    eq("the last summary hides after the summary's time", OutcomeSummary.hideAfter(5, false, 8_000, 10_000), 10_000L)

    // Device run (g), G4 and G5: a home killed outright says "End of file
    // reached"; it is a cut-off as the other two are.
    eq("the cut-off sentences", SyncWords.CUT_OFF,
        listOf("invalid http chunked content", "unexpected end of http response", "end of file reached"))
    val eof = OutcomeSummary.unfinished("nb3", "Trips", "End of file reached", "nixos", "nixos did not take this sync", "End of file reached. Nothing was sent.")
    eq("a killed home's row", OutcomeSummary.head(eof), "Trips · nixos stopped answering")
    eq("its gray line", eof.detail, "This copy stays as it was.")
    eq("and its line alone", SyncWords.problemLine("End of file reached", "nixos"), "nixos stopped answering. This copy stays as it was.")
    eq("control: an unnamed break stays as it is", SyncWords.problemLine("Connection reset by peer", "nixos"), "Connection reset by peer")

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("OutcomeSummaryTest: ok")
}
