import co.burl.droid.Given
import co.burl.droid.Given.Entry
import co.burl.droid.Given.Kind
import java.io.File

// Answers given while another notebook's sync holds the engine: kept in a
// file beside the copy, shown as given, and written into the copy when the
// engine is free.
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    val dir = File("given-test").also { it.deleteRecursively(); it.mkdirs() }
    fun file(name: String) = File(dir, name)

    val tap = Entry(Kind.TAP, 7, "Spring beds", "Raise it, or move the herbs?", "Raise the bed", question = 0, option = 0)
    val fill = Entry(Kind.FILL, 7, "Spring beds", "Why?", "it floods\tevery\nApril \\ May", question = 1, option = 0, text = "it floods\tevery\nApril \\ May")
    val conflict = Entry(Kind.CONFLICT, 9, "Trip", "Which version of this line stays?", "Take the sent version", line = "L1", version = 1, text = "Go in May.")

    // Killed before the sync ends: what was given is read again, whole.
    Given.Store(file("a")).let { s -> s.add(tap); s.add(fill); s.add(conflict) }
    check("given answers are read again from the file, in order", Given.Store(file("a")).all(), listOf(tap, fill, conflict))
    check("no file holds nothing", Given.Store(file("none")).all(), emptyList<Entry>())

    Given.Store(file("b")).let { s ->
        s.add(tap); s.add(conflict); s.add(tap.copy(want = false))
        check("the same box again replaces what was given", s.all(), listOf(conflict, tap.copy(want = false)))
        s.add(conflict.copy(version = 0, text = "Go in April."))
        check("the same conflict line again replaces what was given", s.all(), listOf(tap.copy(want = false), conflict.copy(version = 0, text = "Go in April.")))
    }

    // Written when the engine is free, in the order given, each then gone.
    Given.Store(file("c")).let { s ->
        s.add(tap); s.add(fill)
        val written = mutableListOf<Entry>()
        Given.replay(s, apply = { written += it; "ok:page" }, shows = { false })
        check("written in the order given", written, listOf(tap, fill))
        check("nothing is left once written", s.all(), emptyList<Entry>())
    }

    // Killed between the write and its removal: written again.
    Given.Store(file("d")).let { s ->
        s.add(tap); s.add(fill)
        runCatching { Given.replay(s, apply = { if (it == fill) throw IllegalStateException("killed"); "ok:page" }, shows = { false }) }
        check("a kill keeps what was not yet removed", Given.Store(file("d")).all(), listOf(fill))
    }

    // A refused answer keeps its words and says why.
    Given.Store(file("e")).let { s ->
        s.add(tap); s.add(fill)
        var asked = 0
        Given.replay(s, apply = { asked++; if (it == tap) "error:that question is no longer on this note" else "ok:page" }, shows = { false })
        val refused = tap.copy(refused = "that question is no longer on this note")
        check("the refused one stays with the reason, the rest are written", Given.Store(file("e")).all(), listOf(refused))
        check("a refused one is not waiting", s.waiting(), emptyList<Entry>())
        Given.replay(s, apply = { asked++; "ok:page" }, shows = { false })
        check("a refused one is not tried again", asked, 2)
        s.remove(refused)
        check("discarded, it is gone", s.all(), emptyList<Entry>())
    }


    // Taps and filled fields are kept in a second file, which an earlier app
    // neither reads nor writes; conflict answers stay in the first.
    Given.Store(file("two/given2"), file("two/given")).let { s ->
        s.add(tap.copy(words = "d1")); s.add(conflict)
        check("a tap is in the second file", Given.Store(file("two/given2")).all(), listOf(tap.copy(words = "d1")))
        check("a conflict answer is in the first", Given.Store(file("two/given")).all(), listOf(conflict))
        check("the digest is read again", s.all().first { it.kind == Kind.TAP }.words, "d1")
    }

    // What the first file already holds is written first; a new answer to
    // the same box takes the old one out of it.
    Given.Store(file("order/given")).let { it.add(tap); it.add(fill) }
    Given.Store(file("order/given2"), file("order/given")).let { s ->
        check("an old entry is read from the first file", s.all(), listOf(tap, fill))
        s.add(tap.copy(want = false, words = "d2"))
        check("the same box again leaves one, in the second file", s.all(), listOf(fill, tap.copy(want = false, words = "d2")))
        check("and none for it in the first", Given.Store(file("order/given")).all(), listOf(fill))
        val written = mutableListOf<Entry>()
        Given.replay(s, apply = { written += it; "ok:page" }, shows = { false })
        check("the first file's entries, then the second's", written, listOf(fill, tap.copy(want = false, words = "d2")))
        check("both files are empty once written", s.all(), emptyList<Entry>())
    }

    // Refused and discarded where they lie; no reason is a refusal too.
    Given.Store(file("none2/given")).let { it.add(tap) }
    Given.Store(file("none2/given2"), file("none2/given")).let { s ->
        s.add(fill.copy(words = "d3"))
        Given.replay(s, apply = { "error:" }, shows = { false })
        check("both stay, refused with no reason", s.all().map { it.refused }, listOf<String?>("", ""))
        check("and neither waits", s.waiting(), emptyList<Entry>())
        s.remove(s.all()[0]); s.remove(s.all()[0])
        check("discarded from either file", s.all(), emptyList<Entry>())
    }

    // A conflict answer replayed after it was written.
    Given.Store(file("f")).let { s ->
        s.add(conflict)
        Given.replay(s, apply = { "error:that line has no write conflict waiting" }, shows = { Given.shows(it, "Go in May.") })
        check("the copy shows that same answer: dropped quietly", s.all(), emptyList<Entry>())
        s.add(conflict)
        Given.replay(s, apply = { "error:that line has no write conflict waiting" }, shows = { Given.shows(it, "Go in June.") })
        check("the copy shows something else: not saved", s.all(), listOf(conflict.copy(refused = "that line has no write conflict waiting")))
    }
    // Refused for another reason: Keep mine's line reads as the answer
    // already, so the line alone cannot say it was written.
    Given.Store(file("h")).let { s ->
        val keep = conflict.copy(version = 0, text = "Go in April.")
        s.add(keep)
        Given.replay(s, apply = { "error:another program added a table" }, shows = { Given.shows(it, "Go in April.") })
        check("Keep mine not allowed: kept as not saved", s.all(), listOf(keep.copy(refused = "another program added a table")))
    }
    check("a line that is gone shows nothing", Given.shows(conflict, null), false)
    Given.Store(file("g")).let { s ->
        s.add(tap)
        Given.replay(s, apply = { "error:no" }, shows = { true })
        check("only a conflict answer may be dropped quietly", s.all(), listOf(tap.copy(refused = "no")))
    }

    // What the notebook asked at its last publish, for its sheets meanwhile.
    val asked = listOf(Given.Asked(7, """[{"index":0,"title":"a\tb"}]""", ""), Given.Asked(9, "", """[{"line":"L1"}]"""))
    check("the questions and conflicts round-trip", Given.readAsked(Given.writeAsked(asked)), asked)
    check("no file asks nothing", Given.readAsked(null), emptyList<Given.Asked>())

    check("the line under the question", Given.under("Trips"), "Given. Saves after the Trips sync.")
    check("the foot, questions", Given.foot(0, 1, conflicts = false), "0 open · 1 given")
    check("the foot, conflicts", Given.foot(0, 1, conflicts = true), "0 conflicts · 1 given")
    check("the foot, one conflict left", Given.foot(1, 1, conflicts = true), "1 conflict · 1 given")
    check("the foot's right side", Given.after("Trips"), "saves after Trips")

    val app = File("app/src/co/burl/droid/MainActivity.kt").readLines()
    // Every open of a copy writes what waits for it before anything else, so
    // before its own next sync, however another notebook's sync ended.
    val opens = app.indices.filter { "Engine.open(" in app[it] }
    check("there are opens to hold", opens.isNotEmpty(), true)
    check("every open writes what was given", opens.filterNot { at -> app.subList(at, minOf(at + 6, app.size)).any { "writeGiven(" in it } }.map { it + 1 }, emptyList<Int>())
    check("what was kept is signed as its own notebook's pairing says",
        app.joinToString("\n").substringAfter("private fun writeGiven(").substringBefore("\n    }\n")
            .let { "answerSigner(keptPairing(id)" in it && "answerSigner()" !in it }, true)
    fun body(head: String): String {
        val at = app.indexOfFirst { head in it }
        if (at < 0) return ""
        val indent = app[at].takeWhile { it == ' ' }
        val end = (at + 1 until app.size).firstOrNull { app[it] == "$indent}" } ?: app.size - 1
        return app.subList(at, end + 1).joinToString("\n")
    }
    for ((write, keeps) in listOf("fun saveAnswers(" to "give(", "fun saveConflict(" to "give(",
            "fun answer(generation: Int, note: String" to "giveTap(", "private fun giveTap(" to "give(listOf("))
        check("$write keeps what is given while read-only", keeps in body(write), true)
    check("the list is beside the copy, and goes with it", app.any { "Given.Store(File(nbDir(id), " in it }, true)

    dir.deleteRecursively()
    if (failures > 0) { println("$failures failed"); kotlin.system.exitProcess(1) }
    println("all passed")
}
