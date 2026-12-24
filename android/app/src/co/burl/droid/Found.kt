package co.burl.droid

// Plan 1507, SLICE DROID-MULTI, m3r-add-found (REVIEW 1628 Revision 1,
// Paul: "Yes, as drawn"): what "Add a notebook" lists from the _burl._tcp
// adverts on this network. MainActivity browses with NsdManager; this
// turns one resolved advert into a row. Plain Kotlin, so the JVM test
// (test/FoundTest.kt) runs it.
//
// An advert is a hint, never trust: the code (m3r-add-code) and the
// pairing words (m4) prove the home, as burl-ui's own list rules
// (advert.cr: a fingerprint in TXT is not trusted).
object Found {
    const val SERVICE = "_burl._tcp"
    // The TXT key a router puts a notebook's address prefix in, "/n/<name>/"
    // (plan 1629 D4, ROUTER-6; burl-router's Advert::KEY_PATH). An advert
    // without it is the main app's Serve or `serve`: one notebook, no path.
    const val KEY_PATH = "path"
    const val KEY_VERSION = "v"
    const val KEY_NAME = "name"

    private val PATH = Regex(Patterns.ROUTER_PATH)

    // `title` and `machine` split the advert's name, "<notebook> on
    // <machine>" (Advert.serving); `address` is what the row shows and
    // `baseUrl` what the phone pulls from and signs, path included.
    data class Row(val title: String, val machine: String, val address: String, val baseUrl: String)

    // The most bytes of UTF-8 a name may be, as the desk rules it
    // (Advert::MAX_NAME_BYTES).
    const val MAX_NAME_BYTES = 63

    // Whether a name can be shown: bounded, and with no control or format
    // character (a line break, a bidirectional override, a zero-width
    // space) and no byte that was not UTF-8. The desk's list holds a name
    // to the same (Advert.legible!).
    fun legible(value: String): Boolean =
        value.toByteArray(Charsets.UTF_8).size <= MAX_NAME_BYTES && value.none {
            Character.isISOControl(it) || Character.getType(it) == Character.FORMAT.toInt() || it == '\uFFFD'
        }

    private val HINT = Regex("[0-9a-f]{8}")

    // The DNS-SD subtype that asks who serves the notebook whose id begins
    // with `hint`, the eight characters a burl link names; null, and nothing
    // is asked, for anything else.
    fun subtype(hint: String?): String? = hint?.takeIf { HINT.matches(it) }?.let { "_$it" }

    // Null for an advert the phone cannot use: another version, a path
    // that is not a router's /n/<name>/, or a name that cannot be shown.
    fun row(name: String, host: String, port: Int, txt: Map<String, String>): Row? {
        val version = txt[KEY_VERSION]
        if (version != null && version != "1") return null
        val path = txt[KEY_PATH]
        if (path != null && !PATH.matches(path)) return null
        val shown = txt[KEY_NAME]?.ifEmpty { null } ?: name
        if (!legible(shown)) return null
        val at = shown.lastIndexOf(" on ")
        val title = if (at > 0) shown.substring(0, at) else shown
        val machine = if (at > 0) shown.substring(at + 4) else ""
        // An IPv6 address is bracketed, and a link-local one's scope ("%wlan0")
        // is spelled "%25" inside a URL (RFC 6874).
        val h = if (host.contains(':') && !host.startsWith("[")) "[${host.replace("%", "%25")}]" else host
        val address = "$h:$port${path ?: ""}"
        return Row(title, machine, address, "http://$address")
    }

    // The row's second line: where it is served, and whether it is
    // already on this phone. A row always adds a new notebook, even from a
    // home one already came from (F7, Paul at the desk, 1639: "When mdns is
    // setup we can just always prompt for a new notebook if adding"):
    // opening one you have is the Notebooks list's job.
    // `paired`: this phone keeps a pairing for the notebook that row serves
    // (o4, REVIEW 1672), found with a signed GET /host, so a tap adds it
    // with no code and no Accept.
    fun line(row: Row, onPhoneAs: String?, paired: Boolean = false): String {
        val where = if (row.machine.isEmpty()) "" else "on ${row.machine} · "
        if (paired) return "${where}paired · no code needed"
        return if (onPhoneAs != null) "${where}$onPhoneAs is on this phone · tap to add another part" else "${where}not on this phone yet"
    }

    // Which notebook on the phone a row is, by the address it pulled from.
    fun onPhone(row: Row, notebooks: List<Notebooks.Notebook>): Notebooks.Notebook? =
        notebooks.firstOrNull { Notebooks.same(it.address, row.baseUrl) }
}
