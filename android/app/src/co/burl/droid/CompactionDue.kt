package co.burl.droid

// Which notebooks the phone compacts, and when (plan 247 slice B2; design
// note 1930, ruled by burl-coordinator on 2026-11-28).
//
// Under the diff sync a notebook's copy keeps home's history, so it grows at
// every sync that works. The engine's compaction (Engine.compactAt) asks
// home's gate first, and holds the one engine thread while it runs. So it
// runs only at the phone's idle points: once a line of syncs has ended (a
// lone sync, or the last of a Sync all), so that it never delays a sync
// waiting its turn, and when the app leaves the screen. It never runs while
// the person is looking at that notebook's pages; that notebook stays due
// until the app leaves the screen.
//
// No Android types here, so the build's JVM tests run it.
class CompactionDue {
    private val lock = Any()
    private val due = LinkedHashSet<String>()

    // A sync of `id` ended. Only one that worked can have grown the copy.
    fun synced(id: String, ok: Boolean) = synchronized(lock) { if (ok) due.add(id) }

    // A compaction of `id` was refused (the file busy): it is asked again at
    // the next idle point.
    fun again(id: String) = synchronized(lock) { due.add(id) }

    // The syncs to compact now that the line may have ended, in the order
    // they ended. `inFront` is the notebook whose pages are on the screen,
    // or null. Each one returned is no longer due.
    fun lineEnded(syncing: Boolean, inFront: String?): List<String> = synchronized(lock) {
        if (syncing) return emptyList()
        val now = due.filter { it != inFront }
        due.removeAll(now.toSet())
        now
    }

    // The app left the screen: every notebook due, then the open one.
    fun leaving(syncing: Boolean, open: String?): List<String> = synchronized(lock) {
        if (syncing) return emptyList()
        val now = (due + listOfNotNull(open)).distinct()
        due.clear()
        now
    }
}
