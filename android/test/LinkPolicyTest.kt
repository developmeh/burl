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

    check("the web opens in the browser", LinkPolicy.opensOutside("https://example.com/"))
    check("mail opens outside", LinkPolicy.opensOutside("mailto:paul@example.com"))
    check("intent: goes nowhere", !LinkPolicy.opensOutside("intent://x#Intent;end"))
    check("content: goes nowhere", !LinkPolicy.opensOutside("content://x/y"))
    check("javascript: goes nowhere", !LinkPolicy.opensOutside("javascript:alert(1)"))
    // A page cannot start a look for a notebook: a link in a note goes nowhere
    // else in the app, so only a tap on a screen of burl's own opens one.
    check("a burl link in a page goes nowhere", !LinkPolicy.opensOutside("burl://note/01a2a9adbb807f6286371a0bdbf0bee277778888"))

    if (failures > 0) { println("$failures link-policy check(s) failed"); kotlin.system.exitProcess(1) }
    println("link policy: all checks passed")
}
