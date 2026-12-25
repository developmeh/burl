import co.burl.droid.LinkPolicy
import co.burl.droid.PageUrl
import co.burl.droid.ReadingPlace
import co.burl.droid.TreeModel

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. A note titled "Week #3" or "50% done" could not be
// opened from the drawer, and the second stopped the app.
fun main() {
    val pages = "/data/user/0/co.burl.droid/cache/books/nb1/pages"
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got $got, want $want") } else println("ok: $what")
    }
    // As the export names them: '"' and '?' are not file name characters.
    val names = listOf("4-50% done.html", "3-Week #3.html", "5-Why now- A check.html", "6-Code %23 here.html",
        "7-100%.html", "8-a+b & c.html", "9-Seedlings \uD83C\uDF31.html", "10-the -north- bed.html", "11-%.html",
        "12-Plain.html")
    val tree = TreeModel(names.mapIndexed { i, name ->
        TreeModel.Row(id = i + 1L, sid = "s$i", parent = null, title = name, open = 0, page = "notes/$name")
    }, 0)
    for ((i, name) in names.withIndex()) {
        val file = "$pages/notes/$name"
        val url = PageUrl.of(file)
        check("$name: the address reads back", PageUrl.path(url), file)
        check("$name: nothing in the address ends it early", url.any { it == '#' || it == '?' || it == ' ' }, false)
        check("$name: it is a page", LinkPolicy.isPage(url, pages), true)
        check("$name: with a fragment, the same page", PageUrl.path("$url#top"), file)
        check("$name: the drawer finds its row", tree.byPage(url)?.id, i + 1L)
        val saved = ReadingPlace.save("nb1", url, pages, 40)
        check("$name: its place is saved", saved, ReadingPlace.Saved("nb1", "notes/$name", 40))
        check("$name: and resumed",
            ReadingPlace.resume(saved, "nb1", pages, "$pages/index.html") { it == file }, file to 40)
    }

    // What the app itself once loaded, and a link a note's text may hold.
    for (bad in listOf("file://$pages/notes/4-50% done.html", "file://$pages/notes/4-50%%20done.html",
            "file://$pages/notes/11-%.html", "file://%", "not a url", "")) {
        check("an address that cannot be read is no path: $bad", PageUrl.path(bad), null)
        check("and no note's page: $bad", tree.byPage(bad), null)
        check("and is not saved: $bad", ReadingPlace.save("nb1", bad, pages, 0), null)
    }
    check("no address is no path", PageUrl.path(null), null)
    check("a web address is no path", PageUrl.path("https://example.invalid/a.html"), null)

    if (failures > 0) { println("$failures page-address check(s) failed"); kotlin.system.exitProcess(1) }
    println("page addresses: all checks passed")
}
