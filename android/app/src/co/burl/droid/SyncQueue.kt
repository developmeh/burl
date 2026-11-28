package co.burl.droid

// The order notebooks sync in (plan 1507, M8; Paul, REVIEW 1908 item 4:
// "one sync at a time, the rest queue; Sync all walks the list").
//
// One notebook syncs at a time, because one engine thread does every sync
// (EngineThread). Asking for a second used to be refused (SyncRunner.begin);
// now it waits its turn here. This class only keeps the order: who runs,
// who waits and in what place. Starting each sync is the caller's.
//
// No Android types here, so the build's JVM tests run it.
class SyncQueue {
    sealed class Added {
        // Nothing was running: `id` runs now.
        object Runs : Added()
        // `id` waits, `place` syncs ahead of it (1: next).
        data class Waits(val place: Int) : Added()
        // `id` is already running or waiting; nothing changed.
        object Already : Added()
    }

    private val lock = Any()
    private val waiting = ArrayDeque<String>()
    @Volatile var running: String? = null
        private set

    fun add(id: String): Added = synchronized(lock) {
        when {
            running == id || id in waiting -> Added.Already
            running == null -> { running = id; Added.Runs }
            else -> { waiting.addLast(id); Added.Waits(waiting.size) }
        }
    }

    // Sync all: every id in list order, each added as `add` would. The
    // answers come back in the same order.
    fun addAll(ids: List<String>): List<Added> = ids.map { add(it) }

    // Takes `id` out of the line before it runs. A running sync is not
    // removed here; that is Cancel's, which stops it where it is.
    fun cancel(id: String): Boolean = synchronized(lock) { waiting.remove(id) }

    // The running sync ended, however it ended: the next one in line runs,
    // and is returned, or null when the line is empty.
    fun finished(): String? = synchronized(lock) {
        running = waiting.removeFirstOrNull()
        running
    }

    // 0 for the one running, 1 for the next, and on; null when `id` is in
    // neither.
    fun place(id: String): Int? = synchronized(lock) {
        if (running == id) 0 else waiting.indexOf(id).takeIf { it >= 0 }?.plus(1)
    }

    fun waitingIds(): List<String> = synchronized(lock) { waiting.toList() }

    // What a Notebooks card says and offers about syncing (frame p8): a Sync
    // button, "syncing · <how far>" with Stop, or "waits for <name>" with
    // Cancel.
    sealed class Card {
        object Idle : Card()
        data class Running(val words: String) : Card()
        data class Waits(val forLabel: String) : Card()
    }

    // `label` names a notebook; `progress` is how far the running sync is,
    // in SyncWords' MB words, or null before it reports.
    fun card(id: String, label: (String) -> String, progress: String?): Card {
        val now = running
        return when {
            now == id -> Card.Running(running(progress))
            place(id) != null && now != null -> Card.Waits(label(now))
            else -> Card.Idle
        }
    }

    companion object {
        fun running(progress: String?) = "syncing · " + (progress ?: "starting")
        fun waitsFor(label: String) = "waits for $label"

        // Sync all (p8): every notebook in list order that can sync with
        // no one at the screen (paired), and the others, which ask for a
        // code or a pairing on their own screens.
        fun syncAll(ids: List<String>, paired: (String) -> Boolean): Pair<List<String>, List<String>> =
            ids.partition(paired)

        fun skipped(labels: List<String>): String = when (labels.size) {
            0 -> ""
            1 -> "${labels[0]} is not paired: open it to sync."
            else -> labels.dropLast(1).joinToString(", ") + " and ${labels.last()} are not paired: open each to sync."
        }

        // A notebook that syncs with a code cannot wait in line: the code is
        // typed when it runs.
        fun codeWaits(label: String, runningLabel: String) =
            "$label syncs with a code: sync it when the $runningLabel sync ends."

        fun queued(label: String, place: Int, runningLabel: String) =
            if (place == 1) "$label syncs after $runningLabel." else "$label waits its turn: $place ahead of it."
    }
}
