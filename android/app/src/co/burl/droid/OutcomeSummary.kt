package co.burl.droid

// Phone outcomes review (plan 1507, Paul 2026-11-28), items 1 and 4: when a
// sync ends while another's notice is still at the foot, the two become one
// summary instead of the second replacing the first. Kept free of Android
// types so the build's JVM tests read it; MainActivity draws it.
//
// Item 1 chose B, one summary ("2 syncs ended", a line per notebook,
// "Sync history ›"). Item 4 chose every notebook on its own line, with one
// rule for each row: a row that did not finish carries its own gray line,
// a synced row carries none, and there is no shared footer. The rows that
// did not finish come first, each group in the order it ended, as the
// five-notebook frame draws them.
object OutcomeSummary {
    // `detail` is the gray line under a row that did not finish.
    data class Row(val notebookId: String, val label: String, val outcome: String, val detail: String?, val finished: Boolean)

    // A sync that ended with notes brought in, or nothing to bring in.
    fun synced(id: String, label: String, sent: Int, conflicts: Int, changed: Int): Row =
        Row(id, label, "synced, " + SyncWords.snackLine(sent, conflicts, changed), null, true)

    // A sync that did not finish. A cut-off reads as item 3 words it; any
    // other reads as the notice it would have had alone: its title, then
    // its line in gray.
    fun unfinished(id: String, label: String, problem: String?, home: String, title: String, line: String): Row =
        when {
            SyncWords.cancelled(problem) -> Row(id, label, "canceled", line, false)
            SyncWords.cutOff(problem) -> Row(id, label, "$home stopped answering", "This copy stays as it was.", false)
            else -> Row(id, label, title.replaceFirstChar { it.lowercase() }, line, false)
        }

    // Unfinished rows first, then synced, each group in the order it ended.
    fun ordered(rows: List<Row>): List<Row> = rows.filter { !it.finished } + rows.filter { it.finished }

    fun title(rows: List<Row>): String =
        if (rows.any { it.finished }) "${rows.size} syncs ended" else "${rows.size} syncs did not finish"

    // A row's bold line: "Trips · canceled".
    fun head(row: Row): String = "${row.label} · ${row.outcome}"

    fun historyLink(): String = "Sync history ›"

    // How long the notice stays (device run (g), G3: a Sync all whose third
    // notebook took 36 s lost its first two rows, because their summary hid
    // after 10 s and the rest started a new one). While syncs in the line are
    // still to run, the notice stays, keeping every row; only the last one
    // to end starts the clock.
    //
    // `ended` is the notebook whose outcome this is. The line may not have
    // moved on yet when its outcome is shown (`running` still `ended`), or may
    // have (`running` the next one): either way it is busy while anything
    // else runs or waits.
    fun lineBusy(ended: String, running: String?, waiting: List<String>): Boolean =
        waiting.any { it != ended } || (running != null && running != ended)

    // 0: stays until something replaces it or it is closed.
    fun hideAfter(rows: Int, busy: Boolean, aloneMs: Long, summaryMs: Long): Long = when {
        busy -> 0
        rows == 1 -> aloneMs
        else -> summaryMs
    }
}
