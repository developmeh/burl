package co.burl.droid

import java.nio.file.Paths

// Where the reader was, kept across a new Activity (ROTATEROOT, 2026-12-02).
// Paul: "When I change orientation of my phone it changes to the root note
// of my fork". Rotation no longer makes a new Activity (the manifest's
// configChanges), but a dark-mode switch, a font-size change, or the
// system ending the app in the background still does. Each of those
// reopened the notebook at its index page. This is the note and the scroll
// that the new Activity opens at instead.
//
// Pure Kotlin, no Android, so its test runs on the JVM inside the APK's
// build (android/test/ReadingPlaceTest.kt).
object ReadingPlace {
    // The keys in the Activity's saved state.
    const val NOTEBOOK = "reading_notebook"
    const val PAGE = "reading_page"
    const val SCROLL = "reading_scroll"

    // `page` is relative to the notebook's pages directory, so a copy
    // republished into the same directory still finds it.
    data class Saved(val notebook: String, val page: String, val scroll: Int)

    // What to save for the page showing: null when it is not one of the
    // notebook's own pages (an error message, a page still loading).
    fun save(notebook: String?, url: String?, pagesDir: String, scroll: Int): Saved? {
        if (notebook == null || !LinkPolicy.isPage(url, pagesDir)) return null
        val path = Paths.get(java.net.URI(url).path).normalize()
        val page = Paths.get(pagesDir).normalize().relativize(path).toString()
        if (page.isEmpty()) return null
        return Saved(notebook, page, scroll.coerceAtLeast(0))
    }

    // Where to open, and the scroll to go back to (-1 for none). The saved
    // page wins only when it belongs to the notebook being opened and is
    // still published: a sync since may have removed the note.
    fun resume(saved: Saved?, notebook: String?, pagesDir: String, index: String,
               exists: (String) -> Boolean): Pair<String, Int> {
        if (saved == null || saved.notebook != notebook) return index to -1
        val root = Paths.get(pagesDir).normalize()
        val path = root.resolve(saved.page).normalize()
        // A saved page is ours, but it is read back from outside the
        // process: it still has to be one of the notebook's exported pages.
        if (!LinkPolicy.isPage(path.toUri().toString(), pagesDir) || !exists(path.toString())) return index to -1
        return path.toString() to saved.scroll
    }
}
