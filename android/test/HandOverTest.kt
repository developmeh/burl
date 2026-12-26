// A file attached to a note, tapped: where it goes, what it is taken to be,
// and what the other app can reach (HandOver.kt).
import co.burl.droid.HandOver
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

private var failures = 0
private fun check(what: String, got: Any?, want: Any?) {
    if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
}

fun main() {
    val top = java.nio.file.Files.createTempDirectory("handover").toFile()
    val pages = File(top, "pages")
    fun put(path: String, bytes: ByteArray): File = File(top, path).also { it.parentFile.mkdirs(); it.writeBytes(bytes) }
    fun url(path: String) = "file://${pages.path}/$path"
    val page = url("notes/3-Soup.html")

    // --- where a tapped link goes ---
    put("pages/notes/3-Soup.html", byteArrayOf())
    val pdf = put("pages/notes/3-files/a.pdf", "%PDF-1.7".toByteArray())
    put("pages/notes/3-files/a.txt", "a".toByteArray())
    put("pages/notes/3-files/x.html", "<p>".toByteArray())
    fun route(u: String, gesture: Boolean = true, from: String = page) = HandOver.route(u, pages.path, gesture, from)
    check("a page shows", route(url("notes/3-Soup.html")), HandOver.Route.SHOW)
    check("a text file shows", route(url("notes/3-files/a.txt")), HandOver.Route.SHOW)
    put("pages/notes/3-files/long.txt", ByteArray(1_000_001))
    check("a long text file is opened by another app", route(url("notes/3-files/long.txt")), HandOver.Route.ATTACHED)
    check("without a tap a long text file is not", route(url("notes/3-files/long.txt"), gesture = false), HandOver.Route.LEAVE)
    check("an attached file is opened", route(url("notes/3-files/a.pdf")), HandOver.Route.ATTACHED)
    check("an attached page is opened, not shown", route(url("notes/3-files/x.html")), HandOver.Route.ATTACHED)
    check("without a tap nothing is opened", route(url("notes/3-files/a.pdf"), gesture = false), HandOver.Route.LEAVE)
    check("from a text file nothing is opened", route(url("notes/3-files/a.pdf"), from = url("notes/3-files/a.txt")), HandOver.Route.LEAVE)
    check("a file that is not there", route(url("notes/big.mov")), HandOver.Route.NOT_HERE)
    check("the web is left", route("https://example.org/a.pdf"), HandOver.Route.LEAVE)
    check("a file outside the pages is left", route("file://${top.path}/secret"), HandOver.Route.LEAVE)
    check("a step out of the pages is left", route(url("notes/3-files/%2e%2e/%2e%2e/%2e%2e/secret")), HandOver.Route.LEAVE)

    check("the file of an address", HandOver.source(url("notes/3-files/a.pdf"), pages.path), pdf.canonicalFile)
    put("secret", "s".toByteArray())
    java.nio.file.Files.createSymbolicLink(File(pages, "notes/3-files/out.pdf").toPath(), File(top, "secret").toPath())
    check("a link out of the folder has no file", HandOver.source(url("notes/3-files/out.pdf"), pages.path), null)
    check("a page has no attached file", HandOver.source(page, pages.path), null)

    // A name may hold #, ? or %: the export writes them escaped, and an
    // address that holds them bare names no file.
    for ((name, written) in listOf("50% off.pdf" to "50%25%20off.pdf", "list #2.pdf" to "list%20%232.pdf")) {
        val file = put("pages/notes/3-files/$name", "%PDF-1.7".toByteArray())
        check("$name is opened", route(url("notes/3-files/$written")), HandOver.Route.ATTACHED)
        check("$name is the file", HandOver.source(url("notes/3-files/$written"), pages.path), file.canonicalFile)
    }
    check("a bare % names no file", HandOver.source(url("notes/3-files/50% off.pdf"), pages.path), null)

    // --- the name the other app sees ---
    check("a plain name stays", HandOver.cleanName("Soup notes.pdf"), "Soup notes.pdf")
    check("only the last part", HandOver.cleanName("../../a/b\\c.pdf"), "c.pdf")
    check("control and direction characters go", HandOver.cleanName("in\u202Efdp.a\u0007pk\n"), "infdp.apk")
    check("trailing dots and spaces go", HandOver.cleanName("app.apk . ."), "app.apk")
    check("leading dots go", HandOver.cleanName(".hidden"), "hidden")
    check("nothing left", HandOver.cleanName(" .. "), "file")
    check("a long name keeps its ending", HandOver.cleanName("é".repeat(400) + ".pdf").let { it.endsWith(".pdf") && it.toByteArray().size <= 200 }, true)

    // --- what it is taken to be: first bytes and ending together ---
    fun kind(name: String, bytes: ByteArray) = HandOver.kind(put("k/$name", bytes), name)
    fun send(type: String) = HandOver.Kind.Send(type)
    val octet = send("application/octet-stream")
    val png = byteArrayOf(0x89.toByte(), 'P'.code.toByte(), 'N'.code.toByte(), 'G'.code.toByte(), 13, 10, 26, 10, 0)
    check("a png", kind("a.PNG", png), HandOver.Kind.Picture)
    check("a jpeg", kind("a.jpg", byteArrayOf(-1, -40, -1, 0)), HandOver.Kind.Picture)
    check("a gif", kind("a.gif", "GIF89a".toByteArray()), HandOver.Kind.Picture)
    check("a webp", kind("a.webp", "RIFF0000WEBPVP8 ".toByteArray()), HandOver.Kind.Picture)
    check("an svg", kind("a.svg", "<?xml version=\"1.0\"?><svg/>".toByteArray()), HandOver.Kind.Picture)
    check("a pdf", kind("a.pdf", "%PDF-1.7".toByteArray()), send("application/pdf"))
    check("an html file", kind("a.html", "<p>hi".toByteArray()), send("text/html"))
    check("a csv", kind("a.csv", "a,b".toByteArray()), send("text/csv"))
    check("markdown is text", kind("a.md", "# a".toByteArray()), send("text/plain"))
    check("an mp3", kind("a.mp3", "ID3\u0003".toByteArray()), send("audio/mpeg"))
    check("an mp4", kind("a.mp4", "\u0000\u0000\u0000\u0018ftypisom".toByteArray()), send("video/mp4"))
    check("a pdf that says png", kind("b.png", "%PDF-1.7".toByteArray()), octet)
    check("a png that says pdf", kind("b.pdf", png), octet)
    check("a certificate", kind("a.crt", "-----BEGIN CERTIFICATE-----".toByteArray()), octet)
    check("no ending", kind("README", "hello".toByteArray()), octet)

    // --- app installers ---
    fun zip(vararg names: String): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        ZipOutputStream(out).use { z -> for (n in names) { z.putNextEntry(ZipEntry(n)); z.write(1); z.closeEntry() } }
        return out.toByteArray()
    }
    val installer = HandOver.Kind.Installer
    for (e in listOf("apk", "APKS", "apkm", "xapk", "aab")) check("an .$e", kind("c.$e", "x".toByteArray()), installer)
    check("an app under another name", kind("c.docx", zip("AndroidManifest.xml", "classes.dex")), installer)
    check("a zip holding an app", kind("d.zip", zip("a/base.APK")), installer)
    check("a zip", kind("e.zip", zip("a.txt")), send("application/zip"))
    check("a word document", kind("e.docx", zip("word/document.xml")),
        send("application/vnd.openxmlformats-officedocument.wordprocessingml.document"))
    check("a zip that does not read", kind("f.zip", "PK\u0003\u0004junk".toByteArray()), octet)
    check("a zip past the scan's bound", kind("g.zip", zip(*Array(HandOver.ZIP_BOUND + 1) { "f$it" })), octet)
    val long = "x".repeat(20_000)
    check("a zip with a long list is not opened", kind("h.zip", zip(*Array(200) { "$long$it" })), octet)

    // --- the copy, and what the provider may serve ---
    val handed = File(top, "handed")
    val copy = HandOver.copy(pdf, handed, "a.pdf", "application/pdf", "t1")
    check("the copy holds the file", copy.readText(), "%PDF-1.7")
    check("the provider serves it", HandOver.served(handed, listOf("t1", "a.pdf")), copy.canonicalFile)
    check("its type is the one decided", HandOver.typeOf(copy), "application/pdf")
    for (s in listOf(listOf("t1"), listOf("t1.type"), listOf("t1", ".."), listOf("..", "secret"), listOf("t1/..", "t1"),
            listOf("t1", "a.pdf", "x"), listOf("t2", "a.pdf"), listOf("", "t1.type"), listOf(".", "t1.type")))
        check("the provider does not serve $s", HandOver.served(handed, s), null)

    // --- old copies ---
    HandOver.copy(pdf, handed, "b.pdf", "application/pdf", "t2")
    val now = File(handed, "t2").lastModified()
    File(handed, "t1").setLastModified(now - HandOver.KEEP_MS)
    val gone = mutableListOf<String>()
    HandOver.sweep(handed, now) { token, name -> gone.add("$token/$name") }
    check("a copy an hour old goes", gone.toList(), listOf("t1/a.pdf"))
    check("a newer one stays", File(handed, "t2/b.pdf").isFile, true)
    check("the old type file goes with it", File(handed, "t1.type").exists(), false)
    HandOver.sweep(handed, now, all = true) { _, _ -> }
    check("all of them go", handed.listFiles().orEmpty().size, 0)

    top.deleteRecursively()
    if (failures > 0) { println("$failures hand-over check(s) failed"); kotlin.system.exitProcess(1) }
    println("hand-over: all checks passed")
}
