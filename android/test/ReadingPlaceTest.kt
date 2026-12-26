import co.burl.droid.PageGone
import co.burl.droid.ReadingPlace

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. ROTATEROOT (2026-12-02): a new Activity opened the
// notebook at its index page, wherever the reader was. It now opens at
// the note and scroll the old one saved, when that page is still there.
fun main() {
    val pages = "/data/user/0/co.burl.droid/cache/books/nb1/pages"
    val index = "$pages/index.html"
    val note = "$pages/notes/12-Watering plan.html"
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }
    val published = setOf(index, note)
    fun resume(saved: ReadingPlace.Saved?, nb: String? = "nb1") =
        ReadingPlace.resume(saved, nb, pages, index) { it in published }

    // The case Paul reported: a note open, scrolled, then a new Activity.
    val saved = ReadingPlace.save("nb1", "file://$pages/notes/12-Watering%20plan.html", pages, 840)
    check("a note page is saved relative to the pages (got $saved)",
        saved == ReadingPlace.Saved("nb1", "notes/12-Watering plan.html", 840))
    check("the new Activity opens at that note, not the index (got ${resume(saved)})",
        resume(saved) == note to 840)

    check("nothing saved opens the index", resume(null) == index to -1)
    check("another notebook's page opens the index",
        resume(ReadingPlace.Saved("nb2", "notes/12-Watering plan.html", 840)) == index to -1)
    check("a note a sync removed opens the index",
        resume(ReadingPlace.Saved("nb1", "notes/99-Gone.html", 840)) == index to -1)
    check("a saved page that climbs out of the pages opens the index",
        resume(ReadingPlace.Saved("nb1", "../../files/evil.html", 0)) == index to -1)
    check("an absolute saved page opens the index",
        ReadingPlace.resume(ReadingPlace.Saved("nb1", "/etc/hosts", 0), "nb1", pages, index) { true } == index to -1)

    check("an error message is not saved",
        ReadingPlace.save("nb1", "data:text/html,oops", pages, 0) == null)
    check("no page yet is not saved", ReadingPlace.save("nb1", null, pages, 0) == null)
    check("no notebook is not saved", ReadingPlace.save(null, "file://$index", pages, 0) == null)
    check("a page outside the pages is not saved",
        ReadingPlace.save("nb1", "file://$pages/../files/x.html", pages, 0) == null)
    check("a negative scroll saves as the top",
        ReadingPlace.save("nb1", "file://$index", pages, -5)?.scroll == 0)

    val attached = "$pages/notes/12-files/x.html"
    check("a file in a files folder is not saved",
        ReadingPlace.save("nb1", "file://$attached", pages, 0) == null)
    check("a saved place in a files folder is not resumed",
        ReadingPlace.resume(ReadingPlace.Saved("nb1", "notes/12-files/x.html", 7), "nb1", pages, index) { true } == index to -1)

    val text = "$pages/notes/12-files/a.txt"
    check("a text file is saved",
        ReadingPlace.save("nb1", "file://$text", pages, 30) == ReadingPlace.Saved("nb1", "notes/12-files/a.txt", 30))
    check("the new Activity opens at that text file",
        ReadingPlace.resume(ReadingPlace.Saved("nb1", "notes/12-files/a.txt", 30), "nb1", pages, index) { true } == text to 30)


    // The page whose renderer died is not opened by the app itself.
    val gone = "notes/12-Watering plan.html"
    check("the page that died gives way to the index", PageGone.instead(note, pages, gone) == index)
    check("another page is opened as saved", PageGone.instead("$pages/notes/13-Soil.html", pages, gone) == "$pages/notes/13-Soil.html")
    check("with nothing died, the page is opened", PageGone.instead(note, pages, null) == note)
    check("the index that died stays the index", PageGone.instead(index, pages, "index.html") == index)

    check("back from a text file returns to the note", PageGone.backReturns("file://$text", pages, true))
    check("back from a text file with nothing before it does not", !PageGone.backReturns("file://$text", pages, false))
    check("back from a note goes on to the tree", !PageGone.backReturns("file://$index", pages, true))
    check("back from the gone page goes on to the tree", !PageGone.backReturns("about:blank", pages, true))

    check("try again opens the page that died", PageGone.again("file://$index", pages) == "file://$index")
    check("not after another notebook was opened", PageGone.again("file://$index", "${pages}2") == null)
    check("with nothing died there is nothing to try", PageGone.again(null, pages) == null)

    check("the gone page says what happened", PageGone.WORDS in PageGone.html())
    check("it offers both ways on", PageGone.AGAIN in PageGone.html() && PageGone.INDEX in PageGone.html())

    if (failures > 0) { println("$failures reading-place check(s) failed"); kotlin.system.exitProcess(1) }
    println("reading place: all checks passed")
}
