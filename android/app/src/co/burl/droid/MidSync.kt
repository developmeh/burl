package co.burl.droid

// Reading another notebook while one syncs (plan 1507, M7; Paul, REVIEW 1908
// item 4: "reading and switching never wait", built as 4b's (B): "each
// notebook keeps its own pages; read and switch at once mid-sync; writing in
// another notebook waits").
//
// The engine is one thread and a sync holds it for the whole transfer
// (NOTE 1907's correction), so another notebook cannot be opened in
// libburl until the sync ends. It can still be shown: each notebook keeps
// the pages its last open published, and beside them a reader file with the
// page to start on, the copy's age and the tree. A switch during a sync
// shows those at once and opens the notebook in libburl behind the sync.
// Until that open runs, the notebook is read-only: answers and remarks wait.
//
// No Android types here, so the build's JVM tests run it.
object MidSync {
    enum class Switch {
        // Nothing to show at once, or the notebook syncing: open as always.
        OPEN,
        // No sync holds the engine and the notebook has pages: show them
        // now, open it behind them.
        BEHIND,
        // A sync holds the engine and the notebook has pages: show them now,
        // open it behind the sync.
        FROM_PAGES,
        // A sync holds the engine and the notebook has no pages on this
        // phone yet (never opened since this build): it opens when the sync
        // ends.
        WAIT,
    }

    // `syncing` is the notebook whose sync holds the engine, or null.
    // Switching to the notebook that is syncing shows it as always: its
    // screens already know how to draw a sync in progress.
    fun switch(syncing: String?, target: String, hasPages: Boolean): Switch = when {
        syncing == target -> Switch.OPEN
        syncing == null -> if (hasPages) Switch.BEHIND else Switch.OPEN
        hasPages -> Switch.FROM_PAGES
        else -> Switch.WAIT
    }

    // Whether the notebook showing is still opening behind its pages, so what
    // is given in it is kept (Given) until it is open.
    fun behind(opening: String?, showing: String?): Boolean = opening != null && opening == showing

    // Drawing the page again never takes typing away: it waits for a sheet to
    // close, the answers to be lowered and a field to be left.
    fun reloadWaits(sheet: Boolean, raised: Boolean, field: Boolean): Boolean = sheet || raised || field

    // The reader file: what a notebook's last publish showed. Three parts,
    // one per line, the tree last since it is the engine's JSON as given
    // (one line, but kept whole whatever it holds).
    class Reader(val page: String, val held: String, val tree: String)

    fun write(r: Reader): String = r.page + "\n" + r.held + "\n" + r.tree

    // Null when the file is not three parts or names no page.
    fun read(text: String?): Reader? {
        val parts = text?.split("\n", limit = 3) ?: return null
        if (parts.size != 3 || parts[0].isBlank()) return null
        return Reader(parts[0], parts[1], parts[2])
    }

    // p9: the strip on a notebook that is not the one syncing names it.
    fun stripName(label: String, words: String) = "$label · $words"

    // p9b: the answers strip on a read-only notebook.
    fun answerAfter(label: String) = "answer after the $label sync"

    // A write tried on a read-only notebook.
    fun writesWait(label: String) = "Answers and remarks wait for the $label sync."

    // WAIT's words.
    fun opensAfter(target: String, label: String) = "$target opens when the $label sync ends."

    // A sync of another notebook ended while this one showed.
    fun syncedElsewhere(label: String) = "Synced $label"
    fun notSyncedElsewhere(label: String) = "$label did not sync"

    // Phone outcomes review item 2 (plan 1507, Paul 2026-11-28): a sync
    // stopped from its card on Notebooks, said where the person stays.
    fun canceledSync(label: String) = "$label sync canceled"
}
