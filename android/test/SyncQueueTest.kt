import co.burl.droid.SyncQueue

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. M8 (plan 1507, REVIEW 1908 item 4): one sync at a
// time, the rest wait their turn, and Sync all walks the list.
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    run {
        val q = SyncQueue()
        check("the first sync asked for runs", q.add("trips"), SyncQueue.Added.Runs)
        check("a second waits, next in line, where it used to be refused", q.add("recipes"), SyncQueue.Added.Waits(1))
        check("a third waits behind it", q.add("garden"), SyncQueue.Added.Waits(2))
        check("asking again for one that waits changes nothing", q.add("recipes"), SyncQueue.Added.Already)
        check("nor for the one running", q.add("trips"), SyncQueue.Added.Already)
        check("places: running 0, then 1, then 2", listOf(q.place("trips"), q.place("recipes"), q.place("garden")), listOf(0, 1, 2))
        check("one never asked for has no place", q.place("lisbon"), null)
        check("when the running one ends, the next runs", q.finished(), "recipes")
        check("and the last moves up", q.place("garden"), 1)
        check("then the last runs", q.finished(), "garden")
        check("and then the line is empty", q.finished(), null)
        check("with nothing running", q.running, null)
        check("so the next asked for runs at once", q.add("trips"), SyncQueue.Added.Runs)
    }

    run {
        val q = SyncQueue()
        check("Sync all: the first in the list runs, the rest wait in list order",
            q.addAll(listOf("garden", "recipes", "trips")),
            listOf(SyncQueue.Added.Runs, SyncQueue.Added.Waits(1), SyncQueue.Added.Waits(2)))
        check("Sync all again while it runs adds nothing", q.addAll(listOf("garden", "recipes", "trips")),
            listOf(SyncQueue.Added.Already, SyncQueue.Added.Already, SyncQueue.Added.Already))
        check("a waiting one can be taken out of the line", q.cancel("recipes"), true)
        check("and the rest close up", q.waitingIds(), listOf("trips"))
        check("the running one is not taken out by cancel", q.cancel("garden"), false)
        check("a failed or stopped sync ends like any other: the next runs", q.finished(), "trips")
    }

    // Frame p8's cards: Trips runs, Recipes waits for it, Garden is idle.
    run {
        val q = SyncQueue()
        q.add("trips"); q.add("recipes")
        val label = { id: String -> id.replaceFirstChar { it.uppercase() } }
        check("p8: the running card says how far", q.card("trips", label, "31.1 of 252 MB"),
            SyncQueue.Card.Running("syncing · 31.1 of 252 MB"))
        check("p8: before any report it says starting", q.card("trips", label, null), SyncQueue.Card.Running("syncing · starting"))
        check("p8: a waiting card names the one it waits for", q.card("recipes", label, null), SyncQueue.Card.Waits("Trips"))
        check("p8: the others offer Sync", q.card("garden", label, null), SyncQueue.Card.Idle)
        check("p8's words", SyncQueue.waitsFor("Trips"), "waits for Trips")
        q.finished(); q.finished()
        check("with nothing running every card offers Sync", q.card("recipes", label, null), SyncQueue.Card.Idle)
    }

    run {
        check("Sync all takes the paired, in list order, and names the rest",
            SyncQueue.syncAll(listOf("garden", "recipes", "trips")) { it != "recipes" },
            listOf("garden", "trips") to listOf("recipes"))
        check("one left out, said", SyncQueue.skipped(listOf("Recipes")), "Recipes is not paired: open it to sync.")
        check("several left out, said", SyncQueue.skipped(listOf("Recipes", "Trips", "Tools")),
            "Recipes, Trips and Tools are not paired: open each to sync.")
        check("none left out says nothing", SyncQueue.skipped(emptyList()), "")
        check("next in line, said", SyncQueue.queued("Garden", 1, "Trips"), "Garden syncs after Trips.")
        check("further back, said", SyncQueue.queued("Garden", 2, "Trips"), "Garden waits its turn: 2 ahead of it.")
        check("a code sync cannot wait in line, said", SyncQueue.codeWaits("Recipes", "Trips"),
            "Recipes syncs with a code: sync it when the Trips sync ends.")
    }

    if (failures > 0) { println("$failures failures"); System.exit(1) }
    println("all ok")
}
