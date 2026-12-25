package co.burl.droid

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import android.util.Log
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

// The screen's half of HandOver.kt: copy the tapped file off the main
// thread, then show it or hand the copy to another app.
object HandedOut {
    private const val TAG = "burl"
    // Room left after the copy, and how long a copy runs before it is said.
    private const val SPARE = 8L * 1024 * 1024
    private const val SAY_AFTER_MS = 300L

    private val busy = AtomicBoolean()

    private fun dir(c: Context) = File(c.cacheDir, "handed")

    private fun address(c: Context, token: String, name: String): Uri = Uri.Builder().scheme("content")
        .authority("${c.packageName}.files").appendPath(token).appendPath(name).build()

    // Old copies, or all of them, with their grants.
    fun sweep(c: Context, all: Boolean = false) =
        HandOver.sweep(dir(c), System.currentTimeMillis(), all) { token, name ->
            c.revokeUriPermission(address(c, token, name), Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }

    // A tap on the file at `url`. `stillHere` is asked once the copy is made:
    // the notebook may have changed under it. A tap while one is being copied
    // does nothing.
    fun open(a: Activity, root: FrameLayout, url: String, pagesDir: String, stillHere: () -> Boolean,
             picture: (String) -> Unit) {
        if (!busy.compareAndSet(false, true)) return
        val main = Handler(Looper.getMainLooper())
        val note = TextView(a).apply {
            text = HandOver.COPYING
            textSize = 15f
            setTextColor(Palette.INK)
            setBackgroundColor(Palette.PANEL)
            val pad = (16 * resources.displayMetrics.density).toInt()
            setPadding(pad, pad, pad, pad)
        }
        val show = Runnable {
            root.addView(note, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        }
        main.postDelayed(show, SAY_AFTER_MS)
        val app = a.applicationContext
        Thread {
            var said: String? = null
            var then: (() -> Unit)? = null
            var source: File? = null
            try {
                sweep(app)
                source = HandOver.source(url, pagesDir)
                if (source == null) said = HandOver.NOT_HERE
                else {
                    val name = HandOver.cleanName(source.name)
                    when (val kind = HandOver.kind(source, name)) {
                        HandOver.Kind.Installer -> said = HandOver.NO_INSTALL
                        HandOver.Kind.Picture -> then = { picture(url) }
                        is HandOver.Kind.Send ->
                            if (app.cacheDir.usableSpace < source.length() + SPARE) said = HandOver.NO_ROOM
                            else {
                                val token = UUID.randomUUID().toString().replace("-", "")
                                HandOver.copy(source, dir(app), name, kind.type, token)
                                then = { send(a, address(a, token, name), kind.type) }
                            }
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "attached file: ${e.message}")
                said = if (app.cacheDir.usableSpace < (source?.length() ?: 0L) + SPARE) HandOver.NO_ROOM else HandOver.FAILED
            }
            main.post {
                main.removeCallbacks(show)
                root.removeView(note)
                busy.set(false)
                if (a.isDestroyed || !stillHere()) return@post
                said?.let { Toast.makeText(a, it, Toast.LENGTH_LONG).show() }
                then?.invoke()
            }
        }.start()
    }

    // To another app, by a grant to read this one address. Android's chooser
    // names the app each time.
    private fun send(a: Activity, address: Uri, type: String) {
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(address, type)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        view.clipData = ClipData.newRawUri("", address)
        val takers = a.packageManager
            .queryIntentActivities(view, PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()))
            .filter { it.activityInfo.packageName != a.packageName }
        try {
            if (takers.isEmpty()) throw ActivityNotFoundException()
            Log.i(TAG, "file handed to another app as $type")
            a.startActivity(Intent.createChooser(view, null))
        } catch (e: ActivityNotFoundException) {
            Toast.makeText(a, HandOver.noApp(type), Toast.LENGTH_LONG).show()
        }
    }

    // What another app reaches: one copy, by the address it was granted, to
    // read. Not exported (AndroidManifest.xml), so without a grant nothing.
    class Provider : ContentProvider() {
        private fun copy(uri: Uri): File? = context?.let { HandOver.served(dir(it), uri.pathSegments) }

        override fun onCreate(): Boolean = true

        override fun getType(uri: Uri): String? = copy(uri)?.let { HandOver.typeOf(it) }

        // The name and the size, whatever else is asked.
        override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                           selectionArgs: Array<out String>?, sortOrder: String?): Cursor? {
            val file = copy(uri) ?: return null
            val columns = (projection ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE))
                .filter { it == OpenableColumns.DISPLAY_NAME || it == OpenableColumns.SIZE }
            return MatrixCursor(columns.toTypedArray(), 1).apply {
                addRow(columns.map { if (it == OpenableColumns.SIZE) file.length() else file.name })
            }
        }

        override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
            if (mode != "r") throw SecurityException("read only")
            val file = copy(uri) ?: throw FileNotFoundException()
            return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
        }

        override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
        override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int =
            throw UnsupportedOperationException()
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
            throw UnsupportedOperationException()
    }
}
