package co.burl.droid

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log

// A sync that Android keeps alive when you leave the app or the screen
// turns off (plan 1507, SLEEP-2; REVIEW 1691, Paul: S1 A, S2 A, S3 A, S4 A).
//
// The Activity starts the sync on the engine thread, as SLEEP-1 left it, and
// schedules this user-initiated data-transfer job beside it. The job does
// not run the sync: it is what the system keeps alive (arm 4 of the probe:
// it survived screen-off with its notification), and it shows the ongoing
// notification, then the result, from SyncRunner's state. A push trigger
// would call SyncRunner.run from an expedited job instead (REVIEW 1691).
object SyncJob {
    const val JOB_ID = 7101
    const val NOTICE_ID = 7102
    const val CHANNEL_RUNNING = "sync-running"
    const val CHANNEL_DONE = "sync-done"
    const val ACTION_CANCEL = "co.burl.droid.SYNC_CANCEL"
    const val EXTRA_SYNC_AGAIN = "co.burl.droid.sync_again"
    const val EXTRA_ENTRY = "co.burl.droid.sync_entry"
    // The one way in for the two extras above: a non-exported alias of
    // MainActivity (AndroidManifest.xml). The activity itself is exported, so
    // any app can send it these extras; it acts on them only when the intent
    // arrived through the alias, which only burl's own PendingIntents can reach.
    const val ENTRY_ALIAS = "co.burl.droid.SyncEntry"

    // Ask the system to keep this process running for the sync that has just
    // begun. False when it would not: the sync then ends with the app, as
    // before.
    fun schedule(context: Context): Boolean {
        val scheduler = context.getSystemService(JobScheduler::class.java) ?: return false
        val info = JobInfo.Builder(JOB_ID, ComponentName(context, SyncJobService::class.java))
            .setUserInitiated(true)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .build()
        // A job that cannot be scheduled must never take the sync down with it: the
        // sync runs on the engine thread either way, and only loses its keep-alive.
        return try {
            scheduler.schedule(info) == JobScheduler.RESULT_SUCCESS
        } catch (e: RuntimeException) {
            Log.w("burl-engine", "sync job not scheduled: ${e.message}")
            false
        }
    }

    fun channels(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL_RUNNING, "Sync in progress", NotificationManager.IMPORTANCE_LOW))
        nm.createNotificationChannel(NotificationChannel(CHANNEL_DONE, "Sync finished", NotificationManager.IMPORTANCE_DEFAULT))
    }

    private fun open(context: Context, again: Boolean, entry: Long = 0L): PendingIntent {
        val intent = Intent().setComponent(ComponentName(context, ENTRY_ALIAS)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (again) intent.putExtra(EXTRA_SYNC_AGAIN, true)
        if (entry != 0L) intent.putExtra(EXTRA_ENTRY, entry)
        return PendingIntent.getActivity(context, if (again) 2 else if (entry != 0L) 4 else 1, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    // z1: the ongoing notification, with Cancel.
    fun ongoing(context: Context, card: SyncNotice.Card): Notification {
        val cancel = PendingIntent.getBroadcast(context, 3,
            Intent(context, SyncCancelReceiver::class.java).setAction(ACTION_CANCEL), PendingIntent.FLAG_IMMUTABLE)
        val b = Notification.Builder(context, CHANNEL_RUNNING)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(card.title).setContentText(card.text)
            .setContentIntent(open(context, false))
            .setOngoing(true).setOnlyAlertOnce(true)
            .addAction(Notification.Action.Builder(null, "Cancel", cancel).build())
        if (card.progress != null) b.setProgress(100, card.progress, false) else b.setProgress(0, 0, true)
        return b.build()
    }

    // z2 and z3: the notification that replaces it. `again` adds "Sync again".
    fun done(context: Context, card: SyncNotice.Card, again: Boolean, entry: Long = 0L): Notification {
        val b = Notification.Builder(context, CHANNEL_DONE)
            .setSmallIcon(android.R.drawable.stat_notify_sync_noanim)
            .setContentTitle(card.title).setContentText(card.text)
            .setStyle(Notification.BigTextStyle().bigText(card.text))
            .setContentIntent(open(context, false, entry)).setAutoCancel(true)
        if (again) b.addAction(Notification.Action.Builder(null, "Sync again", open(context, true)).build())
        return b.build()
    }
}

// The notification's Cancel: the same flag the strip's Cancel sets, which
// the engine reads at its next progress report.
class SyncCancelReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == SyncJob.ACTION_CANCEL) SyncRunner.cancelRequested = true
    }
}

class SyncJobService : JobService(), SyncRunner.Listener {
    private val ui = Handler(Looper.getMainLooper())
    private var params: JobParameters? = null
    private var startedAt = 0L
    private var announced = false
    private val tick = object : Runnable {
        override fun run() {
            val p = params ?: return
            if (!SyncRunner.running) return
            show(p)
            ui.postDelayed(this, 1000)
        }
    }

    private fun card() = SyncNotice.ongoing(SyncRunner.label, SyncRunner.waiting, SyncRunner.got, SyncRunner.total,
        SyncRunner.sent, SyncRunner.sendTotal)

    private fun show(p: JobParameters) =
        setNotification(p, SyncJob.NOTICE_ID, SyncJob.ongoing(this, card()), JOB_END_NOTIFICATION_POLICY_DETACH)

    override fun onStartJob(p: JobParameters): Boolean {
        // The sync may have ended before the system got here.
        if (!SyncRunner.running) return false
        SyncJob.channels(this)
        params = p
        startedAt = System.nanoTime()
        announced = false
        show(p)
        SyncRunner.listener = this
        if (!SyncRunner.running) { SyncRunner.listener = null; return false }
        ui.postDelayed(tick, 1000)
        return true
    }

    // The sync ended, on the engine thread.
    override fun finished(outcome: SyncRunner.Outcome) {
        ui.post {
            val p = params
            SyncRunner.listener = null
            ui.removeCallbacks(tick)
            val nm = getSystemService(NotificationManager::class.java)
            val o = SyncOutcome.parse(outcome.answer)
            // SYNCLOG: the entry first, whatever is shown. With an Activity
            // attached it was written already, with the notes that changed;
            // with none, here.
            run {
                    if (!outcome.logged) {
                        val file = SyncRunner.logFile
                        val at = System.currentTimeMillis()
                        if (file != null && SyncLog.append(file, SyncLog.entryFor(at, o, null, SyncRunner.home, SyncRunner.address, outcome.seconds, false, null, SyncRunner.stoppedBySystem))) {
                            SyncRunner.lastEntryAt = at
                        }
                        outcome.logged = true
                    }
            }
            if (!announced) {
                if (SyncRunner.visible) {
                    // The app is in front and says it itself. The ongoing notification belongs to
                    // the job until the job ends, so `nm.cancel` is ignored and the DETACH policy
                    // then leaves it behind, frozen (found on the phone: Cancel, with the app
                    // open, left "Syncing" on the shade). Ending the job with the REMOVE policy
                    // takes it away.
                    if (p != null) setNotification(p, SyncJob.NOTICE_ID, SyncJob.ongoing(this, card()), JOB_END_NOTIFICATION_POLICY_REMOVE)
                    else nm.cancel(SyncJob.NOTICE_ID)
                }
                else {
                    nm.notify(SyncJob.NOTICE_ID, SyncJob.done(this, SyncNotice.result(SyncRunner.label, o, SyncRunner.home), again = !o.ok, entry = SyncRunner.lastEntryAt))
                }
            }
            params = null
            if (p != null) jobFinished(p, false)
        }
    }

    // Android ends the job (the quota, or the system's own reasons): say so
    // in plain words and retry nothing (S4 A). The engine stops at its next
    // progress report, the way Cancel does.
    override fun onStopJob(p: JobParameters): Boolean {
        SyncRunner.stoppedBySystem = true
        SyncRunner.cancelRequested = true
        announced = true
        val seconds = (System.nanoTime() - startedAt) / 1_000_000_000L
        val card = SyncNotice.stopped(SyncRunner.label, seconds, SyncRunner.got, SyncRunner.total, SyncRunner.sent, SyncRunner.sendTotal)
        SyncJob.channels(this)
        getSystemService(NotificationManager::class.java).notify(SyncJob.NOTICE_ID, SyncJob.done(this, card, again = true))
        // The listener stays: the sync still ends, and its entry is written then.
        ui.removeCallbacks(tick)
        params = null
        return false
    }
}
