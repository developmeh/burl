package co.burl.droid

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.WindowInsets
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.Toast
import java.io.File
import java.util.concurrent.Executors

// burl's engine, in libburl.so. Every call answers "ok:<value>" or
// "error:<words>". Call these only on MainActivity's engine thread: the
// library refuses a call from any other thread.
object Engine {
    external fun open(path: String, host: String, appDir: String): String
    external fun publish(directory: String): String
    external fun answer(note: Long, question: Int, option: Int, want: Boolean): String
    external fun close(): String
    external fun pull(baseUrl: String, code: String, note: String, path: String, appDir: String): String
    external fun sync(baseUrl: String, code: String, note: String): String
}

// Plan 1507, SLICE DROID-ENGINE: the phone shows its copy of a notebook as
// burl publishes it, and a tap on a question card answers it in that copy.
//
// **Only a tap answers** (burl-support2's break pass, F1 and F2). The
// WebView stays on the published notebook (LinkPolicy), it loads nothing
// from the network, and the bridge refuses a call unless the page showing
// is part of the notebook. There is no other way to answer: the intent
// extra an earlier build honoured, from any app, is gone.
class MainActivity : Activity() {
    companion object {
        const val TAG = "burl-engine"
        // A notebook reaches the app with `adb shell run-as` until the phone
        // pulls its own (SLICE DROID-PULL).
        const val NOTEBOOK = "phone.burl"

        // Wires every option of every answerable card to the bridge. `want`
        // is the state the tap asks for, so a doubled delivery cannot undo
        // an answer (a second tap on a chosen option asks for what it has).
        const val TAP_JS = """
            document.querySelectorAll('section.burl-question[data-burl-note] li[data-burl-option]')
              .forEach(function (li) {
                li.style.cursor = 'pointer';
                li.addEventListener('click', function () {
                  var s = li.closest('section');
                  burl.answer(s.dataset.burlNote, +s.dataset.burlQuestion, +li.dataset.burlOption,
                              !li.classList.contains('burl-question-chosen'));
                });
              });
        """
    }

    // The one thread that loads libburl.so and makes every call into it,
    // so Boehm GC only ever sees the thread that ran JNI_OnLoad.
    private val engine = Executors.newSingleThreadExecutor()
    private lateinit var web: WebView
    private lateinit var pagesDir: String
    @Volatile private var opened = false
    // The page the WebView is showing, as of its last navigation: the
    // bridge answers only while this is part of the published notebook.
    @Volatile private var pageUrl: String? = null
    // Where the reader was when an answer redrew the page; -1 for none.
    // Without it the redraw jumped back to the top (seen on the S24).
    private var restoreScroll = -1

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pagesDir = File(cacheDir, "pages").path
        web = WebView(this)
        web.settings.javaScriptEnabled = true
        web.settings.allowFileAccess = true
        web.settings.allowContentAccess = false
        web.settings.blockNetworkLoads = true // NET-BLOCK
        web.addJavascriptInterface(Bridge(), "burl")
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url.toString()
                if (LinkPolicy.isLocal(url, pagesDir)) return false // NAV-POLICY
                leave(url)
                return true
            }

            override fun onPageStarted(view: WebView, url: String, favicon: android.graphics.Bitmap?) {
                pageUrl = url
            }

            override fun onPageFinished(view: WebView, url: String) {
                pageUrl = url
                view.evaluateJavascript(TAP_JS, null)
                val y = restoreScroll
                if (y >= 0) {
                    restoreScroll = -1
                    // After layout: the page's height is not known yet here.
                    view.postDelayed({ view.scrollTo(0, y) }, 150)
                }
            }
        }
        // targetSdk 35+ draws edge to edge: keep the page out from under
        // the status and navigation bars (found on Paul's S24, 2026-11-18).
        // The padding goes on a frame around the WebView, because a WebView
        // ignores its own padding: the first build padded the WebView and
        // the page still ran under both bars.
        val root = FrameLayout(this)
        root.addView(web, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        root.setOnApplyWindowInsetsListener { v, insets ->
            val bars = insets.getInsets(WindowInsets.Type.systemBars())
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            insets
        }
        setContentView(root)

        engine.execute {
            System.loadLibrary("burl")
            val notebook = File(filesDir, NOTEBOOK)
            if (!notebook.exists()) {
                show("No notebook on this phone yet. From the laptop: adb push copy.burl /data/local/tmp/ && " +
                     "adb shell run-as co.burl.droid cp /data/local/tmp/copy.burl files/$NOTEBOOK")
                return@execute
            }
            // The phone names its writes by its model: Android's own
            // hostname is "localhost".
            val opening = Engine.open(notebook.path, Build.MODEL, applicationInfo.dataDir)
            Log.i(TAG, "open ${notebook.path} as ${Build.MODEL}: $opening")
            if (!opening.startsWith("ok:")) { show(opening); return@execute }
            opened = true
            val index = Engine.publish(pagesDir)
            Log.i(TAG, "publish: $index")
            if (!index.startsWith("ok:")) { show(index); return@execute }
            load(index.removePrefix("ok:"))
        }
    }

    override fun onDestroy() {
        engine.execute { if (opened) Log.i(TAG, "close: ${Engine.close()}") }
        engine.shutdown()
        super.onDestroy()
    }

    // A link out of the notebook: the web and mail open in their own app,
    // anything else goes nowhere. The WebView itself never follows it.
    private fun leave(url: String) {
        if (!LinkPolicy.opensOutside(url)) {
            Log.w(TAG, "link refused, not opened anywhere: $url")
            return
        }
        Log.i(TAG, "link handed to another app: $url")
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE))
        } catch (e: ActivityNotFoundException) {
            Log.w(TAG, "no app opens $url")
        }
    }

    // On the engine thread.
    private fun answer(note: Long, question: Int, option: Int, want: Boolean) {
        val result = Engine.answer(note, question, option, want)
        Log.i(TAG, "answer note=$note question=$question option=$option want=$want: $result")
        if (result.startsWith("ok:")) runOnUiThread {
            restoreScroll = web.scrollY
            web.loadUrl("file://" + result.removePrefix("ok:"))
        }
        else runOnUiThread { Toast.makeText(this, result.removePrefix("error:"), Toast.LENGTH_LONG).show() }
    }

    private fun load(path: String) = runOnUiThread { web.loadUrl("file://$path") }

    private fun show(message: String) = runOnUiThread {
        Log.w(TAG, message)
        web.loadDataWithBaseURL(null, "<html><body><p>" + android.text.Html.escapeHtml(message) + "</p></body></html>",
            "text/html", "utf-8", null)
    }

    // Called by the page's script on WebView's own thread; hands the tap to
    // the engine thread and returns at once. It refuses unless the page
    // showing is part of the published notebook, so a page that got in by
    // some other road still cannot answer.
    //
    // **This check is not enough on its own, and it relies on the pages.**
    // Chromium does not promise onPageStarted reaches us before a new
    // document's first script runs, so for a moment pageUrl can still name
    // the last local page (burl-support2's second look, 2026-11-19). That is
    // safe only because no published page can lead anywhere non-local:
    // publish never passes cmark UNSAFE, so raw HTML, iframes and
    // javascript:/data:/file: links are stripped; a todo.txt word becomes a
    // link only for https?://; and every other href is one burl writes to its
    // own pages. A change that lets raw HTML or an arbitrary href into a page
    // must add a defence here first.
    inner class Bridge {
        @JavascriptInterface
        fun answer(note: String, question: Int, option: Int, want: Boolean) {
            val page = pageUrl
            if (!LinkPolicy.isLocal(page, pagesDir)) { // BRIDGE-GUARD
                Log.w(TAG, "bridge refused: $page is not the published notebook")
                return
            }
            val id = note.toLongOrNull() ?: return
            engine.execute { this@MainActivity.answer(id, question, option, want) }
        }
    }
}
