import co.burl.droid.SyncLog
import co.burl.droid.SyncOutcome
import co.burl.droid.SyncWords
import java.io.File

// SYNCLOG (plan 1507; REVIEW 1671 A/A/A): every sync leaves one entry, the
// newest 200 are kept, and a line that cannot be read never stops anything.
private var failures = 0
private fun check(what: String, got: Any?, want: Any?) {
    if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
}

fun main() {
    val dir = java.nio.file.Files.createTempDirectory("synclog").toFile()
    val f = File(dir, "nb1/sync.log")
    val zone = java.time.ZoneId.of("UTC")

    val ch = listOf(SyncLog.Change("s1", "SLICE DROID-MULTI", "changed"), SyncLog.Change("s2", "A\ttitle\nwith breaks", "new"))
    val e1 = SyncLog.entryFor(1_000, SyncOutcome.parse("ok:2\t\t0\t\t"), ch, "Nixos Dev Box", "192.168.1.42:7373", 31, true)
    check("a sync that changed notes is Synced", e1.kind, SyncLog.Kind.SYNCED)
    check("its line is the snackbar's", e1.line, "2 answers merged · 2 notes changed")
    check("nothing to bring in is Already current (S2 A)",
        SyncLog.entryFor(2_000, SyncOutcome.parse("ok:0\t\t0\t\t"), emptyList(), "h", "a", 1, true).title, "Already current")
    check("no tree to hand makes no claim about notes",
        SyncLog.entryFor(3_000, SyncOutcome.parse("ok:1\t\t0\t\t"), null, "h", "a", 1, false).line, "1 answer merged")
    check("a failure that reached nobody", SyncLog.entryFor(4_000, SyncOutcome.parse("error:No answer from nixos.", 2), null, "h", "a", 30, true).kind, SyncLog.Kind.NO_ANSWER)
    check("a cancel", SyncLog.entryFor(5_000, SyncOutcome.parse("error:" + SyncWords.PULL_CANCELLED, 0), null, "h", "a", 3, true).kind, SyncLog.Kind.CANCELED)
    val stop = SyncLog.entryFor(7_000, SyncOutcome.parse("error:" + SyncWords.PULL_CANCELLED, 3), null, "h", "a", 180, false, null, true)
    check("a stop by Android is its own kind", stop.kind to stop.title, SyncLog.Kind.STOPPED to "Stopped by Android")
    check("and says what waits", stop.line, "nothing was merged · 3 answers wait on this phone")
    check("a refusal", SyncLog.entryFor(6_000, SyncOutcome.parse("refused:receive-off\tnot taking changes", 2), null, "h", "a", 3, true).kind, SyncLog.Kind.REFUSED)
    // Phone outcomes review item 3: another notebook's sync cut off (run (f),
    // S2) is recorded in plain words; one the list does not name, as it was.
    val cut = SyncLog.entryFor(8_000, SyncOutcome.parse("error:Invalid HTTP chunked content", 0), null, "nixos", "a", 33, true)
    check("a cut-off is a failure", cut.kind to cut.title, SyncLog.Kind.FAILED to "Sync did not finish")
    check("in plain words", cut.line, "nixos stopped answering. This copy stays as it was")
    check("anything else as it was",
        SyncLog.entryFor(9_000, SyncOutcome.parse("error:something new.", 0), null, "nixos", "a", 1, true).line, "something new")

    check("the first entry is written", SyncLog.append(f, e1), true)
    val back = SyncLog.read(f).single()
    check("and reads back whole", listOf(back.at, back.title, back.home, back.address, back.seconds, back.sent, back.watched),
        listOf(1_000L, "Synced", "Nixos Dev Box", "192.168.1.42:7373", 31L, 2, true))
    check("a tab or newline in a title cannot split the line", back.changes.map { it.title }, listOf("SLICE DROID-MULTI", "A title with breaks"))
    check("kinds and ids survive", back.changes.map { it.sid to it.kind }, listOf("s1" to "changed", "s2" to "new"))

    // Newest first, and only the newest CAP kept.
    for (i in 2..205) SyncLog.append(f, SyncLog.entryFor(i * 1000L, SyncOutcome.parse("ok:0\t\t0\t\t"), emptyList(), "h", "a", 1, true))
    val all = SyncLog.read(f)
    check("the newest 200 are kept (S3 A)", all.size, SyncLog.CAP)
    check("newest first", all.first().at, 205_000L)
    check("the oldest are the ones dropped", all.last().at, 6_000L)
    check("an entry is found by its identity", SyncLog.find(f, 100_000)?.at, 100_000L)

    // A damaged line is skipped; the rest survive.
    f.appendText("garbage line\n")
    check("a line that cannot be read is skipped", SyncLog.read(f).size, SyncLog.CAP)
    check("a missing log is empty", SyncLog.read(File(dir, "none/sync.log")), emptyList<SyncLog.Entry>())
    check("appending after damage still works", SyncLog.append(f, e1.let { SyncLog.entryFor(999_000, SyncOutcome.parse("ok:0\t\t0\t\t"), emptyList(), "h", "a", 1, true) }), true)
    check("and the damaged line is gone after it", SyncLog.read(f).first().at, 999_000L)

    // Words.
    val noon = java.time.ZonedDateTime.of(2026, 11, 23, 12, 0, 0, 0, zone).toInstant().toEpochMilli()
    check("today", SyncLog.day(noon - 3600_000, noon, zone), "TODAY")
    check("yesterday", SyncLog.day(noon - 86_400_000, noon, zone), "YESTERDAY")
    check("a date", SyncLog.day(noon - 3 * 86_400_000, noon, zone), "NOV 20")
    check("the clock", SyncLog.clock(noon, zone), "12:00")
    check("the drawer's line", SyncLog.last(listOf(e1), zone), "Last: 00:00 · 2 notes changed")
    check("an empty log", SyncLog.last(emptyList(), zone), "No syncs yet")

    dir.deleteRecursively()
    if (failures > 0) { println("$failures failures"); System.exit(1) }
    println("SyncLogTest: ok")
}
