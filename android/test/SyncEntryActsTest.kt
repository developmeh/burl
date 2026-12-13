import co.burl.droid.SyncEntryActs

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Which intents' sync extras MainActivity acts on.
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }
    val none = emptyList<SyncEntryActs.Act>()

    check("sent to the activity itself: nothing", SyncEntryActs.acts("co.burl.droid.MainActivity", true, 5L), none)
    check("no component: nothing", SyncEntryActs.acts(null, true, 5L), none)
    check("through the alias: both, sync first",
        SyncEntryActs.acts(SyncEntryActs.ALIAS, true, 5L), listOf(SyncEntryActs.Act.Again, SyncEntryActs.Act.Entry(5L)))
    check("through the alias, sync again alone", SyncEntryActs.acts(SyncEntryActs.ALIAS, true, 0L), listOf<SyncEntryActs.Act>(SyncEntryActs.Act.Again))
    check("through the alias, an entry alone", SyncEntryActs.acts(SyncEntryActs.ALIAS, false, 7L), listOf<SyncEntryActs.Act>(SyncEntryActs.Act.Entry(7L)))
    check("through the alias with neither extra: nothing", SyncEntryActs.acts(SyncEntryActs.ALIAS, false, 0L), none)

    if (failures > 0) { println("$failures failure(s)"); kotlin.system.exitProcess(1) }
}
