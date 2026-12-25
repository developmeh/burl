package co.burl.droid

import kotlin.math.abs

// DROID-IMAGE (plan 1507, note 1673; Paul, 2026-11-22, REVIEW 1676): a tap
// on a picture in a note opens it full screen, and a swipe pages through the
// note's pictures. An inline diagram opens the same viewer (the
// coordinator's ruling on 1673, open to Paul).
//
// Pure Kotlin, no Android, so its test runs on the JVM inside the APK's
// build (android/test/PicturesTest.kt). The touch handling and the WebView
// are PictureViewer.kt's, and the device run's.
object Pictures {
    // Between the pictures in what the page hands over. U+0001 cannot occur
    // in a URL or in serialized SVG markup, so a split on it is whole.
    const val SEP = '\u0001'

    // `svg` is a diagram's own markup; otherwise `value` is a file:// URL.
    data class Picture(val svg: Boolean, val value: String)

    // The pictures of the page and which one was tapped. `index` is -1 when
    // the tapped one was dropped, and nothing opens.
    data class Opened(val items: List<Picture>, val index: Int)

    // The page's script hands over every picture it found, in page order, as
    // "i:<file url>" or "s:<svg markup>" joined by SEP. Only pictures the
    // app itself published are kept: the viewer loads them with a file
    // base, so a URL outside the pages directory (the copy itself, say)
    // must never reach it. A page that got in some other way (see Bridge in
    // MainActivity.kt) cannot name a file to read through here.
    fun parse(raw: String, pagesDir: String): List<Picture> = parse(raw, pagesDir, 0).items

    // `tapped` counts the page's own list, before any drop, so a dropped
    // picture moves the ones after it up by one and the index follows.
    fun parse(raw: String, pagesDir: String, tapped: Int): Opened {
        val kept = ArrayList<Picture>()
        var index = -1
        if (raw.isEmpty()) return Opened(kept, index)
        raw.split(SEP).forEachIndexed { at, entry ->
            val picture = when {
                entry.startsWith("i:") -> entry.substring(2).takeIf { LinkPolicy.isLocal(it, pagesDir) }?.let { Picture(false, it) }
                entry.startsWith("s:") -> Picture(true, entry.substring(2))
                else -> null
            }
            if (picture != null) {
                if (at == tapped) index = kept.size
                kept.add(picture)
            }
        }
        return Opened(kept, index)
    }

    // The next picture, or the same one at either end.
    fun step(index: Int, size: Int, delta: Int): Int = (index + delta).coerceIn(0, maxOf(size - 1, 0))

    // What a finger's travel means in the viewer: 1 for the next picture, -1
    // for the previous, 0 for nothing. Only at fit size: zoomed in, the same
    // swipe pans the picture, and the WebView does that. It must be mostly
    // sideways, so a scroll that drifts does not page.
    fun swipe(dx: Float, dy: Float, zoomed: Boolean, minPx: Float): Int {
        if (zoomed || abs(dx) < minPx || abs(dx) < 2 * abs(dy)) return 0
        return if (dx < 0) 1 else -1
    }

    // Zoomed means a good deal over the fit scale, so the scale the WebView
    // settles on at fit size (it rounds) is not read as a zoom.
    fun zoomed(scale: Float, fitScale: Float): Boolean = scale > fitScale * 1.05f

    // A double-tap, the viewer's own: the WebView's did nothing on a picture
    // that already fills the width (the S24 run, check C, 2026-11-22). The
    // factor to hand `WebView.zoomBy`, which multiplies the current scale:
    // at fit size it zooms in by DOUBLE_TAP_ZOOM, held under `maxScale` (the
    // viewport's top zoom) so a request past it is clamped, not refused; and
    // zoomed in it goes back to fit in one step.
    const val DOUBLE_TAP_ZOOM = 2.5f

    fun doubleTapFactor(scale: Float, fitScale: Float, maxScale: Float): Float =
        if (zoomed(scale, fitScale)) fitScale / scale else minOf(DOUBLE_TAP_ZOOM, maxScale / scale)

    // Where to scroll after the scale changes from `scale` to `newScale` so
    // the content point under the finger at `tap` (screen px along one axis)
    // stays under it. `scroll` is the offset before; never negative.
    fun anchoredScroll(tap: Float, scroll: Float, scale: Float, newScale: Float): Float =
        maxOf(0f, (scroll + tap) / scale * newScale - tap)

    fun count(index: Int, size: Int): String = if (size <= 1) "" else "${index + 1} / $size"

    fun dots(index: Int, size: Int): String =
        if (size <= 1) "" else (0 until size).joinToString(" ") { if (it == index) "●" else "○" }

    // The viewer's page. At scale 1 the picture is fitted to the screen, and
    // the viewport lets the person pinch it up (the WebView does the pinch,
    // the pan and the double-tap, PictureViewer.kt). A diagram sits on white
    // because its strokes are drawn for a light page.
    fun html(picture: Picture, pagesDir: String): String {
        val meta = "<!doctype html><meta charset=\"utf-8\"><meta name=\"viewport\" " +
            "content=\"width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=8, user-scalable=yes\">"
        if (picture.svg)
            return "$meta<style>html,body{margin:0;background:#fff}svg{display:block;width:100vw;height:100vh}</style>" + picture.value
        // An svg file's dark strokes need white behind them, as a diagram's do.
        val drawing = picture.value.endsWith(".svg", ignoreCase = true)
        val back = if (drawing) "#fff" else "#000"
        val ink = if (drawing) "#000" else "#fff"
        return "$meta<style>html,body{margin:0;background:$back;color:$ink}img{display:block;width:100vw;height:100vh;object-fit:contain}</style>" +
            "<img src=\"${attr(picture.value)}\" alt=\"${HandOver.NO_DRAW}\">"
    }

    private fun attr(s: String): String =
        s.replace("&", "&amp;").replace("\"", "&quot;").replace("<", "&lt;").replace(">", "&gt;").replace("'", "&#39;")

    // The page's half, injected once a page has loaded (as TAP_JS is). A
    // click on a picture or on a diagram, however deep in it, hands the
    // page's pictures over and does nothing else: the click does not follow
    // the link the picture sits in (a picture that is also a link loses its
    // link on a plain tap, REVIEW 1676 item 1; the long-press sheet keeps
    // it). Marks too small to be a picture, an icon or a rule, are not
    // pictures.
    const val CLICK_JS = """
        (function () {
          if (window.burlPictures) return;
          window.burlPictures = true;
          function outer(e) {
            if (e.tagName.toLowerCase() !== 'svg') return e;
            for (var p = e.parentElement; p; p = e.parentElement) {
              var s = p.closest('svg');
              if (!s) break;
              e = s;
            }
            return e;
          }
          function big(e) { var r = e.getBoundingClientRect(); return r.width >= 24 && r.height >= 24; }
          function all() {
            var out = [];
            document.querySelectorAll('img, svg').forEach(function (e) {
              if (outer(e) !== e || !big(e)) return;
              out.push(e);
            });
            return out;
          }
          document.addEventListener('click', function (ev) {
            var t = ev.target && ev.target.closest ? ev.target.closest('img, svg') : null;
            if (!t) return;
            t = outer(t);
            var list = all(), at = list.indexOf(t);
            if (at < 0) return;
            ev.preventDefault();
            ev.stopPropagation();
            var raw = list.map(function (e) {
              return e.tagName.toLowerCase() === 'svg'
                ? 's:' + new XMLSerializer().serializeToString(e)
                : 'i:' + e.currentSrc;
            }).join('\u0001');
            burl.pictures(at, raw);
          }, true);
        })();
    """
}
