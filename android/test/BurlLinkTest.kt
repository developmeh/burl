import co.burl.droid.BurlLink

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Which strings open as burl links (DROID-SCREENS).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    val n = "01a1f1b569d27f018cc196f20de1cb66"
    val l = "01a1f6626d66714a83f991b92dc289e4"

    check("a note and a line", BurlLink.parse("burl://note/$n#$l"), BurlLink(n, l))
    check("a note alone", BurlLink.parse("burl://note/$n"), BurlLink(n, null))
    check("pasted out of a sentence", BurlLink.parse("  <burl://note/$n#$l>. "), BurlLink(n, l))
    check("upper case is the same id", BurlLink.parse("BURL://note/${n.uppercase()}"), BurlLink(n, null))
    check("its address, as the frame shows it", BurlLink(n, l).address, "burl://note/$n#$l")
    check("not hex: refused", BurlLink.parse("burl://note/not-a-note"), null)
    check("a line that is not an id: refused", BurlLink.parse("burl://note/$n#heading"), null)
    check("another scheme: refused", BurlLink.parse("https://example.com/note/$n"), null)
    check("another kind of burl link: refused", BurlLink.parse("burl://notebook/$n"), null)
    val h = "a1b2c3d4"
    check("the longer form names the notebook too", BurlLink.parse("burl://note/$n$h#$l"), BurlLink(n, l, h))
    check("and is found inside a message", BurlLink.find("see burl://note/$n$h for it"), BurlLink(n, null, h))
    check("its address is the short form until burl writes the long one", BurlLink(n, l, h).address, "burl://note/$n#$l")
    check("its full form keeps the notebook, for the paste box", BurlLink(n, l, h).full, "burl://note/$n$h#$l")
    check("and reads back as the same link", BurlLink.parse(BurlLink(n, l, h).full), BurlLink(n, l, h))
    check("a link naming no notebook is its address", BurlLink(n, null).full, BurlLink(n, null).address)
    check("too short to be an id: refused", BurlLink.parse("burl://note/01a1"), null)
    check("nothing", BurlLink.parse(null), null)
    check("found inside a message", BurlLink.find("see burl://note/$n#$l for the question"), BurlLink(n, l))
    check("no link in a message", BurlLink.find("nothing to open here"), null)

    failures += findableMain()
    if (failures > 0) { println("$failures failure(s)"); kotlin.system.exitProcess(1) }
}

fun findableMain(): Int {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    check("a heading loses its #s and its question marker",
        co.burl.droid.Findable.of("## Where does Push go? {single}"), "Where does Push go?")
    check("a stale marker too", co.burl.droid.Findable.of("## Gone? {multi stale}"), "Gone?")
    check("an option loses its dash and box", co.burl.droid.Findable.of("- [x] Beside Pull"), "Beside Pull")
    check("a numbered item", co.burl.droid.Findable.of("2. Second step"), "Second step")
    check("a quote", co.burl.droid.Findable.of("> Nothing was sent."), "Nothing was sent.")
    check("emphasis and code", co.burl.droid.Findable.of("The **real** `fix`"), "The real fix")
    check("a wiki link reads as its label", co.burl.droid.Findable.of("See [[Plan 1507|the plan]] now"), "See the plan now")
    check("a markdown link reads as its text", co.burl.droid.Findable.of("Read [the notes](notes/a.html)."), "Read the notes.")
    check("a long paragraph is found by its start", co.burl.droid.Findable.of("x".repeat(100)).length, 60)
    check("a rule has nothing to find", co.burl.droid.Findable.of("---"), "")
    check("a table divider has nothing to find", co.burl.droid.Findable.of("|---|:--:|"), "")
    check("no line", co.burl.droid.Findable.of(null), "")
    return failures
}
