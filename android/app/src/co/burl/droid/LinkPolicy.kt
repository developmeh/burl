package co.burl.droid

import java.net.URI
import java.nio.file.Paths

// Which pages the app's WebView may show (burl-support2's break pass on
// DROID-ENGINE, finding F1): only the notebook the engine published, as
// file:// pages under its own directory. Any other page -- a link in a note
// to the web, another file, a frame -- would get the `burl` bridge too, and
// could write answers that drain home as the phone's own.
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
    fun isLocal(url: String?, pagesDir: String): Boolean {
        if (url == null) return false
        return try {
            val uri = URI(url)
            if (uri.scheme != "file" || uri.rawAuthority != null) return false
            val decoded = uri.path ?: return false
            val path = Paths.get(decoded).normalize()
            val root = Paths.get(pagesDir).normalize()
            path.isAbsolute && path.startsWith(root)
        } catch (e: Exception) {
            false // a malformed URI, or a path the filesystem cannot name (a NUL)
        }
    }

    // True when `url` is an exported page.
    fun isPage(url: String?, pagesDir: String): Boolean = isLocal(url, pagesDir)

    // True when a link may open `url` in the page view.
    fun mayShow(url: String?, pagesDir: String): Boolean = isLocal(url, pagesDir)

    // Where a link that is not local may go: the browser, for the web and
    // mail only. Everything else (file:, content:, intent:, javascript: and
    // so on) goes nowhere.
    fun opensOutside(url: String?): Boolean {
        val scheme = try { URI(url ?: return false).scheme?.lowercase() } catch (e: Exception) { return false }
        return scheme == "http" || scheme == "https" || scheme == "mailto"
    }
}
