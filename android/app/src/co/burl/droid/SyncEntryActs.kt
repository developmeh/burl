package co.burl.droid

// What an intent's two sync extras ask MainActivity to do: sync again
// (SyncJob.EXTRA_SYNC_AGAIN) and open one sync's entry (SyncJob.EXTRA_ENTRY).
// MainActivity is exported, so any app can send it an intent with these
// extras. They are acted on only when the intent came through the alias
// that is not exported, which only burl's own notifications can reach.
// onCreate and onNewIntent both ask here. Plain Kotlin, so the JVM test
// (test/SyncEntryActsTest.kt) runs it.
object SyncEntryActs {
    // The alias's name in AndroidManifest.xml (".SyncEntry"), as an
    // intent's component names it.
    const val ALIAS = "co.burl.droid.SyncEntry"

    sealed class Act {
        object Again : Act()
        data class Entry(val at: Long) : Act()
    }

    // `className` is the intent's component class, `again` and `entry` its
    // two extras (false and 0 when absent). Nothing for an intent that
    // did not come through the alias.
    fun acts(className: String?, again: Boolean, entry: Long): List<Act> =
        if (className != ALIAS) emptyList()
        else listOfNotNull(if (again) Act.Again else null, if (entry != 0L) Act.Entry(entry) else null)
}
