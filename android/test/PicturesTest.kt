import co.burl.droid.Pictures

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. DROID-IMAGE (plan 1507, note 1673): a tap on a
// picture in a note opens it full screen, and a swipe pages through the
// note's pictures. This is the part of that which is a decision, so the
// JVM can see it; the touch handling and the WebView are the device run's.
fun main() {
    val pages = "/data/user/0/co.burl.droid/cache/pages"
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }
    val sep = Pictures.SEP
    fun near(a: Float, b: Float) = kotlin.math.abs(a - b) < 0.01f
    val a = "file://$pages/notes/1-files/a.png"
    val b = "file://$pages/notes/1-files/b.svg"

    // --- what the page hands over ---
    val two = Pictures.parse("i:$a${sep}s:<svg xmlns=\"http://www.w3.org/2000/svg\"/>", pages)
    check("a picture and a diagram both arrive", two.size == 2)
    check("the first is a picture file", two[0].svg.not() && two[0].value == a)
    check("the second is an inline diagram, markup kept", two[1].svg && two[1].value.startsWith("<svg"))
    check("a picture outside the published notebook is dropped",
        Pictures.parse("i:https://example.com/x.png${sep}i:$a", pages).map { it.value } == listOf(a))
    check("a file outside the pages directory is dropped",
        Pictures.parse("i:file:///data/user/0/co.burl.droid/files/copy.burl", pages).isEmpty())
    check("a '..' out of the pages directory is dropped",
        Pictures.parse("i:file://$pages/../files/copy.burl", pages).isEmpty())
    check("an entry with no kind is dropped", Pictures.parse("$a${sep}x:$a", pages).isEmpty())
    check("nothing at all is no pictures", Pictures.parse("", pages).isEmpty())

    // --- which picture the tap named, after the drops ---
    // The page numbers every picture it found; a dropped one moves the rest.
    val mixed = "i:https://example.com/x.png${sep}i:$a${sep}i:$b"
    check("a tap on the picture after a dropped one still opens that picture",
        Pictures.parse(mixed, pages, 2).let { it.items[it.index].value == b })
    check("a tap on a dropped picture opens nothing", Pictures.parse(mixed, pages, 0).items.isEmpty().not() &&
        Pictures.parse(mixed, pages, 0).index == -1)
    check("an index past the end opens nothing", Pictures.parse("i:$a", pages, 5).index == -1)

    // --- paging ---
    check("next from the first", Pictures.step(0, 3, 1) == 1)
    check("previous from the first stays", Pictures.step(0, 3, -1) == 0)
    check("next from the last stays", Pictures.step(2, 3, 1) == 2)

    // --- the swipe: left or right pages at fit size, and only then ---
    val min = 120f
    check("a swipe left at fit size is the next picture", Pictures.swipe(-300f, 10f, false, min) == 1)
    check("a swipe right at fit size is the previous picture", Pictures.swipe(300f, -10f, false, min) == -1)
    check("a swipe zoomed in pans, it never pages", Pictures.swipe(-300f, 10f, true, min) == 0)
    check("a short swipe does nothing", Pictures.swipe(-60f, 0f, false, min) == 0)
    check("a mostly vertical swipe does nothing", Pictures.swipe(-200f, 200f, false, min) == 0)
    check("a swipe exactly at the threshold pages", Pictures.swipe(-120f, 0f, false, min) == 1)

    // --- the zoom state, from the viewer's scale and the fit scale ---
    check("at the fit scale it is not zoomed", !Pictures.zoomed(2.75f, 2.75f))
    check("a hair over the fit scale is still not zoomed", !Pictures.zoomed(2.78f, 2.75f))
    check("pinched in is zoomed", Pictures.zoomed(5.5f, 2.75f))

    // --- double-tap, the viewer's own (the S24 run, C: the WebView's did nothing) ---
    // The factor to hand `WebView.zoomBy`: fit zooms in to 2.5x, zoomed goes back to fit.
    val fit = 2.75f
    check("a double-tap at fit size zooms in 2.5x", Pictures.doubleTapFactor(fit, fit, fit * 8) == 2.5f)
    check("a double-tap when zoomed goes back to fit", Pictures.doubleTapFactor(5.5f, fit, fit * 8) == 0.5f)
    check("a hair over fit counts as fit, so it zooms in", Pictures.doubleTapFactor(2.78f, fit, fit * 8) == 2.5f)
    check("zoomed far in, a double-tap goes all the way back to fit", Pictures.doubleTapFactor(fit * 4, fit, fit * 8) == 0.25f)
    check("at fit size it never asks past the viewer's top zoom: clamped, not refused",
        Pictures.doubleTapFactor(fit, fit, fit * 2) == 2.0f)
    // The scroll that keeps the point under the finger fixed while the scale changes.
    check("zooming in at the screen's middle keeps the middle", near(Pictures.anchoredScroll(540f, 0f, 2.75f, 6.875f), 810f))
    check("zooming in at the left edge needs no scroll", Pictures.anchoredScroll(0f, 0f, 2.75f, 6.875f) == 0f)
    check("a scroll is never negative", Pictures.anchoredScroll(10f, 0f, 2.75f, 1.0f) == 0f)
    check("zooming in from a scrolled view keeps the same content under the finger",
        near(Pictures.anchoredScroll(300f, 100f, 3f, 6f), 500f))

    // --- the labels ---
    check("one picture has no count", Pictures.count(0, 1) == "")
    check("the second of three", Pictures.count(1, 3) == "2 / 3")
    check("one picture has no dots", Pictures.dots(0, 1) == "")
    check("dots mark the current one", Pictures.dots(1, 3) == "○ ● ○")

    // --- the viewer's own page ---
    val img = Pictures.html(Pictures.Picture(false, a), pages)
    check("a picture page shows the file", img.contains("src=\"$a\""))
    check("a picture page lets the person zoom", img.contains("user-scalable=yes") && img.contains("maximum-scale"))
    check("a picture page fits the picture to the screen", img.contains("object-fit:contain"))
    val tricky = Pictures.html(Pictures.Picture(false, "file://$pages/notes/a\"onerror=\"x.png"), pages)
    check("a quote in a file name cannot leave the attribute", !tricky.contains("a\"onerror"))
    val svg = Pictures.html(Pictures.Picture(true, "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\"/>"), pages)
    check("a diagram page carries the diagram", svg.contains("<svg xmlns"))
    check("a diagram page fits it to the screen over white", svg.contains("100vw") && svg.contains("#fff"))
    val file = Pictures.html(Pictures.Picture(false, "file://$pages/notes/1-files/d.SVG"), pages)
    check("an svg file is drawn as an image, over white", file.contains("<img") && file.contains("#fff"))
    check("a picture that does not draw says so", file.contains("alt=\"This picture cannot be drawn.\""))


    if (failures > 0) { println("$failures picture check(s) failed"); kotlin.system.exitProcess(1) }
    println("pictures: all checks passed")
}
