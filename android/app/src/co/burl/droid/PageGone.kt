package co.burl.droid

import java.nio.file.Paths

// The page view's renderer process can die: too little memory for the
// page, or a fault of its own. Unhandled, that ends the whole app. The
// view is replaced, this page says so, and the page that died is not
// opened again until the reader asks for it (PHONE-BIG-TEXT, 2026-12-25).
//
// Pure Kotlin, no Android, so its test runs on the JVM inside the APK's
// build (android/test/ReadingPlaceTest.kt).
object PageGone {
    const val WORDS = "This page could not be shown. It may be too large for this phone."

    // The two links of the page below, which MainActivity follows itself.
    const val AGAIN = "burl-page:again"
    const val INDEX = "burl-page:index"

    // The preference that keeps the page that died, per notebook.
    const val KEY = "page_gone"

    fun html(): String =
        "<!DOCTYPE html><html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" +
            "<style>body{font-family:sans-serif;margin:24px;line-height:1.5}a{display:inline-block;margin-right:24px;padding:12px 0}</style>" +
            "</head><body><p>$WORDS</p><p><a href=\"$AGAIN\">Try again</a><a href=\"$INDEX\">Index</a></p></body></html>"

    // What the app opens by itself: `page`, or the index when `page` is the
    // one that died. `gone` is relative to the pages, as ReadingPlace saves.
    fun instead(page: String, pagesDir: String, gone: String?): String =
        if (gone != null && Paths.get(page).normalize() == Paths.get(pagesDir).resolve(gone).normalize())
            "$pagesDir/index.html" else page

    // What "Try again" opens: the page that died, when it is one of the open
    // notebook's. The reader may have switched notebooks since.
    fun again(gone: String?, pagesDir: String): String? = gone?.takeIf { LinkPolicy.mayShow(it, pagesDir) }

    // Back from a text file returns to the note it was opened from; from a
    // note it goes on to the tree, as before.
    fun backReturns(url: String?, pagesDir: String, canGoBack: Boolean): Boolean =
        canGoBack && LinkPolicy.mayShow(url, pagesDir) && !LinkPolicy.isPage(url, pagesDir)
}
