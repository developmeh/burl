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
    check("a stop by Android after the send says the answers went home",
        SyncLog.entryFor(7_500, SyncOutcome.parse("error:" + SyncWords.PULL_CANCELLED + "\tsent=1"), null, "nixos", "a", 180, false, null, true).line,
        "Your answers reached nixos; this copy stays as it was")
    check("a refusal", SyncLog.entryFor(6_000, SyncOutcome.parse("refused:receive-off\tnot taking changes", 2), null, "h", "a", 3, true).kind, SyncLog.Kind.REFUSED)
    // Phone outcomes review item 3: another notebook's sync cut off (run (f),
    // S2) is recorded in plain words; one the list does not name, as it was.
    val cut = SyncLog.entryFor(8_000, SyncOutcome.parse("error:Invalid HTTP chunked content", 0), null, "nixos", "a", 33, true)
    check("a cut-off is a failure", cut.kind to cut.title, SyncLog.Kind.FAILED to "Sync did not finish")
    check("in plain words", cut.line, "nixos stopped answering. This copy stays as it was")
    check("a key not signed has its own title",
        SyncLog.entryFor(8_500, SyncOutcome.parse("error:nixos has not signed its key. Sign its key on nixos, then sync again.", 0), null, "nixos", "a", 1, true).title,
        "Sync stopped")
    check("a computer to update has it too",
        SyncLog.entryFor(8_600, SyncOutcome.parse("error:Update burl on nixos, then sync again.", 0), null, "nixos", "a", 1, true).title,
        "Sync stopped")
    check("anything else as it was",
        SyncLog.entryFor(9_000, SyncOutcome.parse("error:something new.", 0), null, "nixos", "a", 1, true).line, "something new")

    check("the first entry is written", SyncLog.append(f, e1), true)
    val back = SyncLog.read(f).single()
    check("and reads back whole", listOf(back.at, back.title, back.home, back.address, back.seconds, back.sent, back.watched),
        listOf(1_000L, "Synced", "Nixos Dev Box", "192.168.1.42:7373", 31L, 2, true))
    check("a tab or newline in a title cannot split the line", back.changes.map { it.title }, listOf("SLICE DROID-MULTI", "A title with breaks"))
    check("kinds and ids survive", back.changes.map { it.sid to it.kind }, listOf("s1" to "changed", "s2" to "new"))

    // REVIEW 3088: the trust changes a sync brought are kept in its entry.
    val dana = "1\t\"Da\u001fna\" wn3N...HHg\ttrusted by studio-mac"
    val t1 = SyncLog.entryFor(500, SyncOutcome.parse("ok:0\t\t0\t\t\t$dana"), ch, "h", "a", 4, true)
    check("the row says trust changed, after the notes", t1.line, "2 notes changed · trust changed")
    val t2 = SyncLog.entryFor(600, SyncOutcome.parse("ok:0\t\t0\t\t\t$dana"), emptyList(), "h", "a", 4, true)
    check("a trust change with no note is a sync that brought something", t2.kind to t2.title, SyncLog.Kind.SYNCED to "Synced")
    check("and its line says only that", t2.line, "trust changed")
    check("with no tree to hand it is still said", SyncLog.entryFor(700, SyncOutcome.parse("ok:1\t\t0\t\t\t$dana"), null, "h", "a", 1, false).line,
        "1 answer merged · trust changed")
    val tf = File(dir, "nb2/sync.log")
    SyncLog.append(tf, t1)
    val tb = SyncLog.read(tf).single()
    check("who and what read back, a separator in a name made a space", tb.trust.map { it.who to it.what },
        listOf("\"Da na\" wn3N...HHg" to "trusted by studio-mac"))
    check("and the notes beside them", tb.changes.size to tb.trustUnread, 2 to false)
    val tu = SyncLog.entryFor(800, SyncOutcome.parse("ok:0\t\t0\t\t\t?"), emptyList(), "h", "a", 1, true)
    check("levels not read leave the row as it was", tu.title to tu.line, "Already current" to "nothing to bring in")
    SyncLog.append(tf, tu)
    check("and the entry keeps that they were not read", SyncLog.find(tf, 800)?.let { it.trustUnread to it.trust.size }, true to 0)
    check("an entry with no trust field reads as none",
        SyncLog.decode(SyncLog.encode(e1).substringBeforeLast('\t'))?.let { it.trust.size to it.trustUnread }, 0 to false)
    check("an entry with no change reads as none too", back.trust.size to back.trustUnread, 0 to false)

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

    // PHONEMSG (REVIEW 2133 Q3, Paul 2026-12-05): when the phone itself
    // cannot write a notebook a newer burl made, Sync history says so and
    // names the fix. Before, it blamed home: "nixos did not take this sync
    // -- this file's schema includes 2 objects ... Nothing was sent." (the
    // S24's sentence below, from a 1.80.2 phone, spells "recognise").
    val newerTitle = "Sync not sent -- update burl on this phone"
    val newerLine = "This notebook came from a newer burl. You can read it here; your changes send once this phone is updated."
    val phoneOwn = listOf(
        "this file's schema includes 2 objects this build does not recognise (a, b). Writing could silently apply this build's rules to structure it was not written for. Reading is unaffected -- open it with a build that understands this schema to write.",
        "this file's schema includes 1 object this build does not recognize (a). Writing could silently apply this build's rules to structure it was not written for.",
        "this file was written by a NEWER burl than this one, so it is open read-only. Your notes are fine and nothing here has changed them.",
        "this file is now format v40, and this burl writes up to v39: a newer burl upgraded it while it was open here. Nothing was written.",
        "a newer burl rewrote this file's notes in a form this burl does not read while it was open here. Nothing was written.",
    )
    for (p in phoneOwn) {
        val o = SyncOutcome.parse("error:$p", 2)
        val banner = SyncWords.refusalBanner(o.refusal, o.problem, "nixos", "a", 3, o.pending)
        val signed = SyncLog.entryFor(10_000, o, null, "nixos", "a", 3, true, banner)
        check("phone too old, signed sync, title: ${p.take(30)}", signed.title, newerTitle)
        check("phone too old, signed sync, line: ${p.take(30)}", signed.line, newerLine)
        val plain = SyncLog.entryFor(10_000, o, null, "nixos", "a", 3, true)
        check("phone too old, no banner, title: ${p.take(30)}", plain.title, newerTitle)
        // Without a banner an entry's line drops its last period, as every such entry's does.
        check("phone too old, no banner, line: ${p.take(30)}", plain.line, newerLine.trimEnd('.'))
        check("phone too old, its line elsewhere: ${p.take(30)}", SyncWords.problemLine(p, "nixos"), newerLine)
    }
    // The control: home refusing for the same reason still reads as home's,
    // with master's spelling.
    val homeSaid = "the host answered 409: this file's schema includes 2 objects this build does not recognize (a, b)."
    val fromHome = SyncWords.refusalBanner(null, homeSaid, "nixos", "a", 3, 0)
    check("home refusing keeps its title", fromHome.title, "nixos did not take this sync")
    check("home refusing keeps its line", fromHome.line,
        "the host answered 409: this file's schema includes 2 objects this build does not recognize (a, b). Nothing was sent.")
    check("home refusing is not the phone's", SyncWords.problemLine(homeSaid, "nixos"), homeSaid)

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
