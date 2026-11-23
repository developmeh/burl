import co.burl.droid.CopyAge
import co.burl.droid.CopyAge.State
import java.time.Instant
import java.time.ZoneId

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. The chip's and the drawer header's words, as the
// frames draw them (plan 1507, DROID-SCREENS).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    val zone = ZoneId.of("America/New_York")
    val pulled = Instant.parse("2026-11-18T19:22:05Z")           // 14:22 in New York
    val sameDay = Instant.parse("2026-11-18T19:31:00Z")          // 14:31
    val nextDay = Instant.parse("2026-11-19T15:00:00Z")
    val weekOn = Instant.parse("2026-11-25T15:00:00Z")

    check("android-note's chip: home's name and the pull's time",
        CopyAge.chip("nixos", pulled, State.HELD, sameDay, zone), "nixos · 14:22" to true)
    check("android-sync-done's chip: just now, inside a minute",
        CopyAge.chip("nixos", pulled, State.HELD, pulled.plusSeconds(30), zone), "nixos · just now" to true)
    check("a minute and a second on, the time again",
        CopyAge.chip("nixos", pulled, State.HELD, pulled.plusSeconds(61), zone), "nixos · 14:22" to true)
    // FIX B2 (REVIEW 1628, b2-banner-after and b3-refused-after, Paul: A
    // and "Yes, as drawn"): once a banner can be closed, the chip keeps the
    // state until a sync gets through, naming home and what happened.
    check("b2's chip after no answer: home, then no answer, grey",
        CopyAge.chip("Nixos Dev Box", pulled, State.NO_ANSWER, sameDay, zone), "Nixos Dev Box · no answer" to false)
    check("b3's chip after a refusal: home, then not sent, grey",
        CopyAge.chip("Nixos Dev Box", pulled, State.NOT_SENT, sameDay, zone), "Nixos Dev Box · not sent" to false)
    // A sync the person canceled, or Android stopped, says so in the chip
    // instead of "not sent", which reads as though something failed to go.
    check("a canceled sync: home, then canceled, grey",
        CopyAge.chip("nixos", pulled, State.CANCELED, sameDay, zone), "nixos · canceled" to false)
    check("a sync Android stopped: home, then stopped, grey",
        CopyAge.chip("nixos", pulled, State.STOPPED, sameDay, zone), "nixos · stopped" to false)
    check("android-sync-running's chip", CopyAge.chip("nixos", pulled, State.SYNCING, sameDay, zone), "syncing…" to true)
    check("the time is the phone's own zone, not UTC",
        CopyAge.shortAge(pulled, sameDay, ZoneId.of("UTC")), "19:22")
    // Paul, 2026-11-19, on note 1564: "Relative day".
    check("the next day, 'yesterday' and the time", CopyAge.shortAge(pulled, nextDay, zone), "yesterday 14:22")
    check("within a week, the weekday and the time",
        CopyAge.shortAge(pulled, Instant.parse("2026-11-22T15:00:00Z"), zone), "Wed 14:22")
    check("six days on, still the weekday",
        CopyAge.shortAge(pulled, Instant.parse("2026-11-24T15:00:00Z"), zone), "Wed 14:22")
    check("a week on, the date", CopyAge.shortAge(pulled, weekOn, zone), "Nov 18")
    check("the day boundary is the phone's midnight, not UTC's",
        CopyAge.shortAge(Instant.parse("2026-11-19T03:00:00Z"), Instant.parse("2026-11-19T15:00:00Z"), zone),
        "yesterday 22:00")
    check("a pull stamped ahead of the phone's clock is not 'just now' forever",
        CopyAge.shortAge(sameDay, pulled, zone), "14:31")

    check("android-tree's header", CopyAge.header("nixos", pulled, sameDay, zone),
        "Copy from nixos, pulled today 14:22")
    check("the header the next day", CopyAge.header("nixos", pulled, nextDay, zone),
        "Copy from nixos, pulled yesterday 14:22")
    check("the header within a week", CopyAge.header("nixos", pulled, Instant.parse("2026-11-22T15:00:00Z"), zone),
        "Copy from nixos, pulled Wed 14:22")
    check("the header a week on", CopyAge.header("nixos", pulled, weekOn, zone),
        "Copy from nixos, pulled Nov 18 14:22")

    check("android-link-missing's sentence", CopyAge.sentence(pulled, sameDay, zone),
        "Your copy was pulled today at 14:22.")
    check("its sentence a week on", CopyAge.sentence(pulled, weekOn, zone), "Your copy was pulled on Nov 18 at 14:22.")
    check("its sentence for a copy not pulled from home", CopyAge.sentence(null, sameDay, zone),
        "Your copy was not pulled from home.")

    check("Engine.held's answer parses to the instant",
        CopyAge.parseHeld("4820a20e\t2026-11-18T19:22:05.250Z"), Instant.parse("2026-11-18T19:22:05.250Z"))
    check("a copy that is not a fork has no age", CopyAge.parseHeld(""), null)
    check("an answer that will not parse has no age", CopyAge.parseHeld("x\tnot a time"), null)

    check("home's own name wins", CopyAge.homeName("nixos", "192.168.1.42:7373"), "nixos")
    check("a home too old to send one: the address's host",
        CopyAge.homeName(null, "192.168.1.42:7373"), "192.168.1.42")
    check("a blank name counts as none", CopyAge.homeName("  ", "http://192.168.1.42:7373/"), "192.168.1.42")

    if (failures > 0) { println("$failures failure(s)"); kotlin.system.exitProcess(1) }
}
