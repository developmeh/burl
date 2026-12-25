package co.burl.droid

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.URI
import java.nio.charset.CodingErrorAction
import java.util.zip.ZipFile

// A file attached to a note, tapped (Paul, REVIEW 3057): a picture opens in
// the picture viewer, and any other file is handed to another app on the
// phone, as a copy that app may read and nothing else.
//
// Pure Kotlin, no Android, so its test runs on the JVM inside the APK's
// build (android/test/HandOverTest.kt). The screen and the provider are
// HandedOut.kt's.
object HandOver {
    // SHOW: the page view. ATTACHED: a picture or another app. NOT_HERE: a
    // link to a file this copy does not have. LEAVE: what `leave` does.
    enum class Route { SHOW, ATTACHED, NOT_HERE, LEAVE }

    // `gesture`: a person's tap made this navigation. `from`: the page
    // showing when it did.
    fun route(url: String, pagesDir: String, gesture: Boolean, from: String?): Route {
        if (LinkPolicy.mayShow(url, pagesDir)) return Route.SHOW
        if (!gesture || !LinkPolicy.isPage(from, pagesDir)) return Route.LEAVE
        if (source(url, pagesDir) != null) return Route.ATTACHED
        val file = local(url) ?: return Route.LEAVE
        val notes = File(pagesDir, "notes").canonicalPath + File.separator
        return if (!file.exists() && file.canonicalPath.startsWith(notes)) Route.NOT_HERE else Route.LEAVE
    }

    private fun local(url: String): File? = try {
        val uri = URI(url)
        if (uri.scheme != "file" || uri.rawAuthority != null) null else uri.path?.let { File(it) }
    } catch (e: Exception) {
        null
    }

    private val FILES_DIR = Regex(Patterns.FILES_DIR)

    // The attached file `url` names: resolved, and directly in a
    // notes/<id>-files folder of this notebook's pages.
    fun source(url: String, pagesDir: String): File? = try {
        local(url)?.canonicalFile?.takeIf { file ->
            val folder = file.parentFile
            file.isFile && folder != null && FILES_DIR.matches(folder.name) &&
                folder.parentFile == File(pagesDir, "notes").canonicalFile
        }
    } catch (e: IOException) {
        null
    }

    // UTF-8 bytes; the ending is kept when the stem is cut.
    private const val MAX_NAME_BYTES = 200

    // The name the other app sees: the last part of a path, with nothing
    // that hides or reorders what it reads as.
    fun cleanName(name: String): String {
        val last = name.substringAfterLast('/').substringAfterLast('\\')
        val kept = StringBuilder()
        var at = 0
        while (at < last.length) {
            val c = last.codePointAt(at)
            at += Character.charCount(c)
            val type = Character.getType(c).toByte()
            if (Character.isISOControl(c) || type == Character.FORMAT || type == Character.LINE_SEPARATOR ||
                type == Character.PARAGRAPH_SEPARATOR || type == Character.SURROGATE) continue
            kept.appendCodePoint(c)
        }
        val trimmed = kept.toString().trimEnd('.', ' ').trimStart('.', ' ')
        if (trimmed.isEmpty()) return "file"
        if (trimmed.toByteArray().size <= MAX_NAME_BYTES) return trimmed
        val dot = trimmed.lastIndexOf('.')
        val ending = if (dot > 0 && trimmed.length - dot <= 16) trimmed.substring(dot) else ""
        var stem = trimmed.dropLast(ending.length)
        while (stem.toByteArray().size > MAX_NAME_BYTES - ending.toByteArray().size)
            stem = stem.dropLast(if (stem.last().isLowSurrogate()) 2 else 1)
        return stem + ending
    }

    sealed class Kind {
        object Picture : Kind()
        object Installer : Kind()
        data class Send(val type: String) : Kind()
    }

    const val OCTET = "application/octet-stream"

    private val INSTALLERS = setOf("apk", "apks", "apkm", "xapk", "aab")

    private val OFFICE = mapOf(
        "docx" to "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx" to "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx" to "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "odt" to "application/vnd.oasis.opendocument.text",
        "ods" to "application/vnd.oasis.opendocument.spreadsheet",
        "odp" to "application/vnd.oasis.opendocument.presentation")

    private val OLD_OFFICE = mapOf("doc" to "application/msword", "xls" to "application/vnd.ms-excel",
        "ppt" to "application/vnd.ms-powerpoint")

    private val TEXT = mapOf("csv" to "text/csv", "html" to "text/html", "htm" to "text/html",
        "txt" to "text/plain", "md" to "text/plain", "log" to "text/plain")

    private const val HEAD = 4096

    // What the file is taken to be: its first bytes and the ending of the
    // name the other app sees have to agree, or it is plain bytes. burl's own
    // record of a file's type is usually empty, so it is not asked.
    fun kind(file: File, name: String): Kind {
        val ending = name.substringAfterLast('.', "").lowercase()
        if (ending in INSTALLERS) return Kind.Installer
        val head = file.inputStream().use { input ->
            val buffer = ByteArray(HEAD)
            var n = 0
            while (n < HEAD) { val read = input.read(buffer, n, HEAD - n); if (read < 0) break; n += read }
            buffer.copyOf(n)
        }
        fun has(at: Int, vararg bytes: Int) =
            head.size >= at + bytes.size && bytes.indices.all { head[at + it] == bytes[it].toByte() }
        fun has(at: Int, s: String) = has(at, *IntArray(s.length) { s[it].code })
        fun send(type: String) = Kind.Send(type)

        // Any zip, whatever it is called, may hold an app.
        val zip = has(0, 0x50, 0x4B, 0x03, 0x04) || has(0, 0x50, 0x4B, 0x05, 0x06)
        if (zip) return when (scan(file)) {
            Zip.APP -> Kind.Installer
            Zip.UNREADABLE -> send(OCTET)
            Zip.PLAIN -> send(if (ending == "zip") "application/zip" else OFFICE[ending] ?: OCTET)
        }
        if (ending == "png" && has(0, 0x89, 0x50, 0x4E, 0x47)) return Kind.Picture
        if ((ending == "jpg" || ending == "jpeg") && has(0, 0xFF, 0xD8, 0xFF)) return Kind.Picture
        if (ending == "gif" && (has(0, "GIF87a") || has(0, "GIF89a"))) return Kind.Picture
        if (ending == "webp" && has(0, "RIFF") && has(8, "WEBP")) return Kind.Picture
        if (ending == "svg" && isText(head) && String(head).contains("<svg")) return Kind.Picture
        if (ending == "pdf" && has(0, "%PDF-")) return send("application/pdf")
        OLD_OFFICE[ending]?.let { return send(if (has(0, 0xD0, 0xCF, 0x11, 0xE0)) it else OCTET) }
        TEXT[ending]?.let { return send(if (isText(head)) it else OCTET) }
        val media = when (ending) {
            "mp3" -> "audio/mpeg".takeIf { has(0, "ID3") || has(0, 0xFF, 0xFB) || has(0, 0xFF, 0xF3) || has(0, 0xFF, 0xF2) }
            "m4a" -> "audio/mp4".takeIf { has(4, "ftyp") }
            "ogg" -> "audio/ogg".takeIf { has(0, "OggS") }
            "wav" -> "audio/wav".takeIf { has(0, "RIFF") && has(8, "WAVE") }
            "flac" -> "audio/flac".takeIf { has(0, "fLaC") }
            "mp4", "m4v" -> "video/mp4".takeIf { has(4, "ftyp") }
            "mov" -> "video/quicktime".takeIf { has(4, "ftyp") }
            "webm" -> "video/webm".takeIf { has(0, 0x1A, 0x45, 0xDF, 0xA3) }
            "mkv" -> "video/x-matroska".takeIf { has(0, 0x1A, 0x45, 0xDF, 0xA3) }
            else -> null
        }
        return send(media ?: OCTET)
    }

    // UTF-8 with no NUL. The last few bytes may be half a character.
    private fun isText(head: ByteArray): Boolean {
        if (head.any { it == 0.toByte() }) return false
        val decoder = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
        val out = java.nio.CharBuffer.allocate(head.size + 1)
        return !decoder.decode(java.nio.ByteBuffer.wrap(head), out, false).isError
    }

    // The most entries of a zip that are looked through.
    const val ZIP_BOUND = 10_000
    // And the most its list of entries may be: ZipFile reads the whole list into
    // memory, so the end of the file is asked before the zip is opened.
    private const val ZIP_LIST = 2L * 1024 * 1024

    private enum class Zip { APP, PLAIN, UNREADABLE }

    private fun listFits(file: File): Boolean = RandomAccessFile(file, "r").use { f ->
        val length = f.length()
        val n = minOf(length, 22L + 0xFFFF).toInt()
        val tail = ByteArray(n)
        f.seek(length - n)
        f.readFully(tail)
        fun u16(at: Int) = (tail[at].toInt() and 0xFF) or ((tail[at + 1].toInt() and 0xFF) shl 8)
        fun u32(at: Int) = u16(at).toLong() or (u16(at + 2).toLong() shl 16)
        // The end record, which has to end where the file does.
        val end = (n - 22 downTo 0).firstOrNull { u32(it) == 0x06054b50L } ?: return false
        if (end + 22 + u16(end + 20) != n) return false
        // A zip64 record, pointed to from just before it, would say other sizes.
        val start = length - n + end
        if (start >= 20) {
            f.seek(start - 20)
            if (f.readInt() == 0x504B0607) return false
        }
        u16(end + 10) <= ZIP_BOUND && u32(end + 12) <= ZIP_LIST
    }

    private fun scan(file: File): Zip = try {
        if (!listFits(file)) Zip.UNREADABLE
        else ZipFile(file).use { zip ->
            if (zip.size() > ZIP_BOUND) Zip.UNREADABLE
            else if (zip.entries().asSequence().any {
                    it.name == "AndroidManifest.xml" || it.name.endsWith(".apk", ignoreCase = true) }) Zip.APP
            else Zip.PLAIN
        }
    } catch (e: Exception) {
        Zip.UNREADABLE
    } catch (e: OutOfMemoryError) {
        Zip.UNREADABLE
    }

    // The copies: <root>/<token>/<name>, and the type beside the folder in
    // <token>.type, where no address reaches it. One token a tap.
    const val KEEP_MS = 60 * 60 * 1000L

    fun copy(source: File, root: File, name: String, type: String, token: String): File {
        val folder = File(root, token)
        try {
            folder.mkdirs()
            File(root, "$token.type").writeText(type)
            return source.copyTo(File(folder, name), overwrite = false)
        } catch (e: IOException) {
            remove(root, token)
            throw e
        }
    }

    // The copy a provider address names, from its decoded path: two parts,
    // and the file they resolve to lies under `root`.
    fun served(root: File, segments: List<String>): File? {
        if (segments.size != 2) return null
        if (segments.any { it.isEmpty() || it == "." || it == ".." || '/' in it || '\u0000' in it }) return null
        return try {
            File(File(root, segments[0]), segments[1]).canonicalFile.takeIf {
                it.isFile && it.parentFile?.parentFile == root.canonicalFile
            }
        } catch (e: IOException) {
            null
        }
    }

    fun typeOf(copy: File): String =
        copy.parentFile?.let { File(it.path + ".type") }?.takeIf { it.isFile }?.readText() ?: OCTET

    private fun remove(root: File, token: String) {
        File(root, token).deleteRecursively()
        File(root, "$token.type").delete()
    }

    // Removes the copies an hour old, or every one. `revoke` is told of each
    // file first, to take the grant back with it.
    fun sweep(root: File, now: Long, all: Boolean = false, revoke: (token: String, name: String) -> Unit) {
        for (folder in root.listFiles().orEmpty().filter { it.isDirectory }) {
            if (!all && now - folder.lastModified() < KEEP_MS) continue
            for (file in folder.listFiles().orEmpty()) revoke(folder.name, file.name)
            remove(root, folder.name)
        }
    }

    const val NO_APP = "No app on this phone opens this file."
    const val UNKNOWN = "burl cannot tell what kind of file this is."
    const val NO_INSTALL = "burl does not open app installers."
    const val NOT_HERE = "This file is not on this phone."
    const val NO_ROOM = "There is no room on this phone to copy this file."
    const val FAILED = "This file could not be copied."
    const val COPYING = "Copying the file…"
    const val NO_DRAW = "This picture cannot be drawn."

    // Said when no app takes the file.
    fun noApp(type: String): String = if (type == OCTET) UNKNOWN else NO_APP
}
