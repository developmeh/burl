package co.burl.droid

import java.net.URI
import java.nio.file.Path
import java.nio.file.Paths

// Which pages the app's WebView may show (burl-support2's break pass on
// DROID-ENGINE, finding F1): only the notebook the engine published -- its
// exported pages, and text files under its own directory. Any other page -- a
// link in a note to the web, another file, a frame -- would get the `burl`
// bridge too, and could write answers that drain home as the phone's own.
//
// Pure Kotlin, no Android, so its test runs on the JVM inside the APK's
// build (android/test/LinkPolicyTest.kt) and a wrong answer fails the build.
object LinkPolicy {
    // True when `url` is a file:// page inside `pagesDir`, after `.` and
    // `..` are resolved, so "pages/../files/x.html" is not inside.
    //
    // The path is decoded first and normalised second, by components. The
    // other order missed a trailing "%2e%2e": URI.normalize() works on the
    // raw path and leaves it, getPath() then decodes it to "/pages/..", and
    // Chromium reads %2e%2e as ".." and loads the parent (burl-support2's
    // second look, 2026-11-19). Comparing components, not strings, also
    // keeps out a sibling that shares the prefix ("pages2").
    fun isLocal(url: String?, pagesDir: String): Boolean = localPath(url, pagesDir) != null

    // The path `url` names inside `pagesDir`, or null when it is not there.
    private fun localPath(url: String?, pagesDir: String): Path? {
        if (url == null) return null
        return try {
            val path = Paths.get(PageUrl.path(url) ?: return null).normalize()
            val root = Paths.get(pagesDir).normalize()
            path.takeIf { it.isAbsolute && it.startsWith(root) }
        } catch (e: Exception) {
            null // a malformed URI, or a path the filesystem cannot name (a NUL)
        }
    }

    // True when `url` is an exported page: index.html, or a .html file directly
    // in notes/.
    fun isPage(url: String?, pagesDir: String): Boolean {
        val path = localPath(url, pagesDir) ?: return false
        val root = Paths.get(pagesDir).normalize()
        if (path == root) return false
        val inside = root.relativize(path)
        return inside.toString() == "index.html" ||
            (inside.nameCount == 2 && inside.getName(0).toString() == "notes" && inside.getName(1).toString().endsWith(".html"))
    }

    // True when a link may open `url` in the page view.
    fun mayShow(url: String?, pagesDir: String): Boolean =
        isPage(url, pagesDir) || localPath(url, pagesDir)?.let { path ->
            path.toString().endsWith(".txt", ignoreCase = true) && path.toFile().length() <= TEXT_LIMIT
        } == true

    // A longer text file goes to another app, like any other file: from 16 MB
    // the page view's process died on a small phone and took the app with it
    // (measured 2026-12-25; 8 MB held).
    const val TEXT_LIMIT = 1_000_000L

    // Where a link the page view does not open may go: the browser, for the web and
    // mail only. Everything else (file:, content:, intent:, javascript: and
    // so on) goes nowhere.
    fun opensOutside(url: String?): Boolean {
        val scheme = try { URI(url ?: return false).scheme?.lowercase() } catch (e: Exception) { return false }
        return scheme == "http" || scheme == "https" || scheme == "mailto"
    }
}
