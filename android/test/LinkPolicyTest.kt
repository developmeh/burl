import co.burl.droid.LinkPolicy

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Finding F1 of burl-support2's break pass on
// DROID-ENGINE: the WebView, and with it the `burl` bridge, must never
// reach a page that is not the published notebook.
fun main() {
    val pages = "/data/user/0/co.burl.droid/cache/pages"
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    check("the index page is local", LinkPolicy.isLocal("file://$pages/index.html", pages))
    check("a note page is local", LinkPolicy.isLocal("file://$pages/notes/1-Phone%20test.html", pages))
    check("an attachment is local", LinkPolicy.isLocal("file://$pages/notes/1-files/card.png", pages))

    check("the web is not local", !LinkPolicy.isLocal("http://localhost:8099/evil.html", pages))
    check("https is not local", !LinkPolicy.isLocal("https://example.com/", pages))
    check("another app file is not local", !LinkPolicy.isLocal("file:///data/user/0/co.burl.droid/files/evil.html", pages))
    check("a sibling that shares the prefix is not local", !LinkPolicy.isLocal("file://${pages}2/evil.html", pages))
    check("climbing out with .. is not local", !LinkPolicy.isLocal("file://$pages/../files/evil.html", pages))
    check("an encoded climb is not local", !LinkPolicy.isLocal("file://$pages/%2E%2E/files/evil.html", pages))
    check("a trailing encoded climb is not local", !LinkPolicy.isLocal("file://$pages/%2e%2e", pages))
    check("a trailing upper-case encoded climb is not local", !LinkPolicy.isLocal("file://$pages/%2E%2E", pages))
    check("a mixed encoded climb is not local", !LinkPolicy.isLocal("file://$pages/.%2e/files/evil.html", pages))
    check("the directory itself, with a slash, is local", LinkPolicy.isLocal("file://$pages/", pages))
    check("a file URL with a host is not local", !LinkPolicy.isLocal("file://evil.example$pages/index.html", pages))
    check("javascript: is not local", !LinkPolicy.isLocal("javascript:burl.answer('1',0,0)", pages))
    check("data: is not local", !LinkPolicy.isLocal("data:text/html,<script>burl.answer('1',0,0)</script>", pages))
    check("about:blank is not local", !LinkPolicy.isLocal("about:blank", pages))
    check("no page at all is not local", !LinkPolicy.isLocal(null, pages))

    // The page view opens the exported pages and text files.
    fun page(p: String) = LinkPolicy.isPage("file://$pages/$p", pages)
    fun shows(p: String) = LinkPolicy.mayShow("file://$pages/$p", pages)
    check("index.html is a page", page("index.html"))
    check("a .html file directly in notes is a page", page("notes/12-Title.html"))
    check("a page with a line anchor is a page", page("notes/12-Title.html#L3"))
    for (name in listOf("x.html", "x.htm", "x.svg", "x.xhtml", "X.HTML", "x%2Ehtml", "x.%68tml", "x.%73vg", "x.%78html", "X%2EHTML")) {
        check("notes/12-files/$name is not a page", !page("notes/12-files/$name"))
        check("notes/12-files/$name is not shown", !shows("notes/12-files/$name"))
    }
    check("an encoded slash into a files folder is not a page", !page("notes/12-files%2Fx.html"))
    check("a picture is not a page", !page("notes/1-files/card.png"))
    check("a picture is not shown by a link", !shows("notes/1-files/card.png"))
    check("another .html file at the top is not a page", !page("other.html"))
    check("another extension in notes is not a page", !page("notes/x.svg"))
    check("a page outside the pages is not a page", !page("../files/index.html"))
    check("a web address is not a page", !LinkPolicy.isPage("https://example.com/index.html", pages))
    check("a text file is not a page", !page("notes/12-files/a.txt"))
    check("a page is shown", shows("notes/12-Title.html"))
    check("a text file is shown", shows("notes/12-files/a.txt"))
    check("a text file with an upper-case ending is shown", shows("notes/12-files/A.TXT"))
    check("a .txt in the query does not count", !shows("notes/12-files/x.html?a.txt"))
    check("a .txt in the anchor does not count", !shows("notes/12-files/x.html#a.txt"))
    check("a text file outside the pages is not shown", !shows("../files/a.txt"))

    check("the web opens in the browser", LinkPolicy.opensOutside("https://example.com/"))
    check("mail opens outside", LinkPolicy.opensOutside("mailto:paul@example.com"))
    check("intent: goes nowhere", !LinkPolicy.opensOutside("intent://x#Intent;end"))
    check("content: goes nowhere", !LinkPolicy.opensOutside("content://x/y"))
    check("javascript: goes nowhere", !LinkPolicy.opensOutside("javascript:alert(1)"))
    // A page cannot start a look for a notebook: a link in a note goes nowhere
    // else in the app, so only a tap on a screen of burl's own opens one.
    check("a burl link in a page goes nowhere", !LinkPolicy.opensOutside("burl://note/01a2a9adbb807f6286371a0bdbf0bee277778888"))

    // A long text file is not shown: from 16 MB it took a small phone's app down.
    val top = java.nio.file.Files.createTempDirectory("linkpolicy").toFile()
    fun textOf(name: String, bytes: Long): String {
        val file = java.io.File(top, "notes/1-files/$name").also { it.parentFile.mkdirs() }
        java.io.RandomAccessFile(file, "rw").use { it.setLength(bytes) }
        return "file://${file.path}"
    }
    check("a text file at the limit is shown", LinkPolicy.mayShow(textOf("at.txt", LinkPolicy.TEXT_LIMIT), top.path))
    check("a text file over the limit is not", !LinkPolicy.mayShow(textOf("over.txt", LinkPolicy.TEXT_LIMIT + 1), top.path))
    top.deleteRecursively()

    if (failures > 0) { println("$failures link-policy check(s) failed"); kotlin.system.exitProcess(1) }
    println("link policy: all checks passed")
}
