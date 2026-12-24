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
    // The fingerprint of the key the computer says it serves with. An add from
    // a link's look requires it of the connection before a code is sent.
    const val KEY_NEW_FINGERPRINT = "fp2"
    private val KEY = Regex(Patterns.STATED_KEY)
    // The most rows one look lists.
    const val LINK_ROWS = 8
    // The most answers a look holds on to, so a flood of them costs a bounded
    // number of resolves and reads.
    const val LOOK_KEPT = 32

    private val PATH = Regex(Patterns.ROUTER_PATH)

    // `title` and `machine` split the advert's name, "<notebook> on
    // <machine>" (Advert.serving); `address` is what the row shows and
    // `baseUrl` what the phone pulls from and signs, path included.
    data class Row(val title: String, val machine: String, val address: String, val baseUrl: String,
                   val key: String? = null)

    // The most bytes of UTF-8 a name may be, as the desk rules it
    // (Advert::MAX_NAME_BYTES).
    const val MAX_NAME_BYTES = 63

    // Whether a stated name is one honest software sends: bounded, with no
    // control character and no byte that was not UTF-8. The desk's list holds
    // a name to the same (Advert.legible!).
    fun legible(value: String): Boolean =
        value.toByteArray(Charsets.UTF_8).size <= MAX_NAME_BYTES && value.none {
            Character.isISOControl(it) || it == '\uFFFD'
        }

    private val UNSHOWN = Regex(Patterns.UNSHOWN)

    private fun clean(name: String): String = UNSHOWN.replace(name) { m ->
        m.groups[1]?.value ?: if (m.value == "\u2028" || m.value == "\u2029") " " else ""
    }.trim()

    // The name a row shows: the stated one, else the service's own, without
    // what cannot be seen (Advert.shown_name).
    fun shownName(stated: String, service: String): String =
        clean(stated).ifEmpty { clean(service.filterNot(Character::isISOControl)) }.ifEmpty { "(no name)" }

    // How long after the tap a link that waits for its notebook is still opened:
    // a start of the app days later opens nothing by itself.
    const val PENDING_MILLIS = 15 * 60_000L

    fun pendingLives(tappedAt: Long, now: Long): Boolean = now - tappedAt in 0..PENDING_MILLIS

    private val HINT = Regex(Patterns.LINK_EIGHT)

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
        val stated = txt[KEY_NAME]?.ifEmpty { null } ?: name
        if (!legible(stated)) return null
        val shown = shownName(stated, name)
        val at = shown.lastIndexOf(" on ")
        val title = if (at > 0) shown.substring(0, at) else shown
        val machine = if (at > 0) shown.substring(at + 4) else ""
        // An IPv6 address is bracketed, and a link-local one's scope ("%wlan0")
        // is spelled "%25" inside a URL (RFC 6874).
        val h = if (host.contains(':') && !host.startsWith("[")) "[${host.replace("%", "%25")}]" else host
        val address = "$h:$port${path ?: ""}"
        val key = txt[KEY_NEW_FINGERPRINT]?.takeIf { KEY.matches(it) }
        return Row(title, machine, address, "http://$address", key)
    }

    // Whether an address an answer states may be dialed: private or link-local,
    // and inside one of `subnets`, the (address, prefix length) pairs of the
    // network the phone is on. A name is not looked up.
    fun near(host: String, subnets: List<Pair<ByteArray, Int>>): Boolean {
        val bare = host.substringBefore('%')
        if (!NUMERIC.matches(bare)) return false
        val at = try { java.net.InetAddress.getByName(bare).address } catch (e: java.net.UnknownHostException) { return false }
        return private(at) && subnets.any { (net, bits) -> net.size == at.size && sameStart(net, at, bits) }
    }

    private val NUMERIC = Regex(Patterns.NUMERIC_HOST)

    private fun private(a: ByteArray): Boolean {
        val first = a[0].toInt() and 0xff
        val second = a[1].toInt() and 0xff
        if (a.size == 4) return first == 10 || (first == 172 && second in 16..31) ||
            (first == 192 && second == 168) || (first == 169 && second == 254)
        return (first == 0xfe && second and 0xc0 == 0x80) || first and 0xfe == 0xfc
    }

    private fun sameStart(a: ByteArray, b: ByteArray, bits: Int): Boolean =
        bits in 1..a.size * 8 && (0 until bits).all { i ->
            (a[i / 8].toInt() xor b[i / 8].toInt()) and (0x80 shr (i % 8)) == 0
        }

    // What a link's look lists: the answers that state a key, one for each
    // address and key, those `met` before first, LINK_ROWS at most.
    fun linkRows(found: Collection<Row>, met: (Row) -> Boolean): List<Row> =
        found.filter { it.key != null }.distinctBy { it.address to it.key }
            .sortedByDescending { met(it) }.take(LINK_ROWS)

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
