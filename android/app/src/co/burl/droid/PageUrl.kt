package co.burl.droid

import java.net.URI

// The one place that makes a page's address from its file name, and the one
// that reads it back. A page is named after its note's title, which may hold
// '#', '?' or '%': pasted after "file://" as it is, "Week #3" loads a file
// that is not there, and "50% done" is an address nothing can read.
//
// Pure Kotlin, no Android, so its test runs on the JVM inside the APK's
// build (android/test/PageUrlTest.kt).
object PageUrl {
    // The file:// URL of the file at absolute `path`: every byte of its
    // UTF-8 but a letter, a digit and "-._~/" is written %XX.
    fun of(path: String): String {
        val out = StringBuilder("file://")
        for (byte in path.toByteArray(Charsets.UTF_8)) {
            val c = (byte.toInt() and 0xff).toChar()
            if (c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c in "-._~/") out.append(c)
            else out.append('%').append(HEX[c.code shr 4]).append(HEX[c.code and 0xf])
        }
        return out.toString()
    }

    // The path a file:// URL names, without its query and fragment. Null,
    // never a throw, for any other URL and for one that cannot be read.
    fun path(url: String?): String? {
        if (url == null) return null
        return try {
            val uri = URI(url)
            if (uri.scheme != "file" || uri.rawAuthority != null) null else uri.path
        } catch (e: Exception) {
            null
        }
    }

    private const val HEX = "0123456789ABCDEF"
}
