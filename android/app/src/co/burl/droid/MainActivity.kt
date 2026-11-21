package co.burl.droid

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.LinearLayout
import android.window.OnBackInvokedDispatcher
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.Toast
import java.io.File

// burl's engine, in libburl.so. Every call answers "ok:<value>" or
// "error:<words>". Call these only on MainActivity's engine thread: the
// library refuses a call from any other thread.
object Engine {
    external fun open(path: String, host: String, appDir: String): String
    external fun publish(directory: String): String
    external fun answer(note: Long, question: Int, option: Int, want: Boolean): String
    external fun close(): String
    external fun pull(baseUrl: String, code: String, note: String, path: String, appDir: String, progress: PullProgress?): String
    external fun sync(baseUrl: String, code: String, note: String, progress: PullProgress?): String
    external fun offer(baseUrl: String, code: String, appDir: String): String
    external fun pending(path: String): String
    external fun held(): String
    external fun tree(): String
    external fun land(noteSid: String, lineSid: String): String
    // REVIEW 1588's screens (DROID-SCREENS): the bell's list, a note's open
    // questions for the answer sheet, and an Other field's text answer.
    external fun bell(): String
    external fun questions(note: Long): String
    external fun answerText(note: Long, question: Int, option: Int, text: String): String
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
        // The copy the phone holds: pulled from home (SLICE DROID-PULL), or
        // put there with `adb shell run-as` for a test.
        const val NOTEBOOK = "phone.burl"
        // What the phone remembers between runs: home's address and the
        // note it carries, so Sync asks only for the code.
        const val PREFS = "pull"

        // Wires every option of every answerable card to the bridge. `want`
        // is the state the tap asks for, so a doubled delivery cannot undo
        // an answer (a second tap on a chosen option asks for what it has).
        // A click answers only when a pointerdown on the same option, on
        // this page, began it in the last second: a click that reaches a
        // freshly loaded page with no touch of its own is dropped (TapGate
        // says why). GENERATION is the page's number from TapGate.
        const val TAP_JS = """
            document.querySelectorAll('section.burl-question[data-burl-note] li[data-burl-option]')
              .forEach(function (li) {
                li.style.cursor = 'pointer';
                var down = 0;
                li.addEventListener('pointerdown', function () { down = Date.now(); });
                li.addEventListener('click', function () {
                  var began = down; down = 0;
                  if (!began || Date.now() - began > 1000) return; // TAP-DOWN
                  var s = li.closest('section');
                  burl.answer(GENERATION, s.dataset.burlNote, +s.dataset.burlQuestion, +li.dataset.burlOption,
                              !li.classList.contains('burl-question-chosen'));
                });
              });
        """

        // Whether the element at (__X__, __Y__), in CSS pixels, or one of its
        // ancestors scrolls sideways: a table or code block wider than the
        // page. A swipe there scrolls it, so it never opens the tree (REVIEW
        // 1588 §3's "Fails" line).
        const val SIDE_SCROLL_JS = """
            (function () {
              for (var e = document.elementFromPoint(__X__, __Y__); e; e = e.parentElement) {
                var o = getComputedStyle(e).overflowX;
                if ((o === 'auto' || o === 'scroll') && e.scrollWidth > e.clientWidth) return true;
              }
              return false;
            })()
        """
    }

    // The one thread that loads libburl.so and makes every call into it,
    // the same for every activity of the process (EngineThread.kt),
    // so Boehm GC only ever sees the thread that ran JNI_OnLoad.
    private val engine = EngineThread.acquire()
    private lateinit var web: WebView
    private lateinit var pagesDir: String
    @Volatile private var opened = false
    // The page the WebView is showing, as of its last navigation: the
    // bridge answers only while this is part of the published notebook.
    @Volatile private var pageUrl: String? = null
    // Where the reader was when an answer redrew the page; -1 for none.
    // Without it the redraw jumped back to the top (seen on the S24).
    private var restoreScroll = -1
    // One answer per page, from the page showing.
    private val taps = TapGate()
    // Holds whichever screen is showing, inside the system bars' insets.
    private lateinit var root: FrameLayout
    private lateinit var screens: Screens
    private val prefs by lazy { getSharedPreferences(PREFS, MODE_PRIVATE) }
    // Set from the UI thread to stop the pull running now (PROGRESS); read
    // on the engine thread by the listener below.
    @Volatile private var cancelRequested = false
    // The bytes logged last, so the log gets a line per 4 MB, not per 256 KB.
    private var loggedAt = 0L
    private val pullProgress = PullProgress { got, total -> onPullProgress(got, total) }
    // Asks for the local-network permission before a call home (DROID-LANNET).
    private val localNetwork = LocalNetwork(
        granted = { checkSelfPermission(LocalNetwork.PERMISSION) == android.content.pm.PackageManager.PERMISSION_GRANTED },
        ask = { requestPermissions(arrayOf(LocalNetwork.PERMISSION), LocalNetwork.REQUEST) })
    // What Back does on the screen showing; null leaves the app.
    private var back: (() -> Unit)? = null
    // When home made the fork the open copy is (Engine.held), read on the
    // engine thread after every open and sync; null for a copy that is
    // not a fork. The chip's age is this, not the app's memory.
    @Volatile private var pulledAt: java.time.Instant? = null
    // The open copy's tree (Engine.tree), read with the age; the drawer
    // draws it. Null until a copy is published.
    @Volatile private var tree: TreeModel? = null
    private val drawer by lazy { Drawer(this, screens) }
    // The notebook screen's frame, which the drawer goes on top of, and the
    // drawer while it is open.
    private var notebookFrame: FrameLayout? = null
    private var drawerView: View? = null
    private val links by lazy { LinkScreens(this, screens) }
    // A burl link that arrived before the copy was open (a cold start from
    // a link), routed once it is published.
    @Volatile private var pendingLink: BurlLink? = null
    // The landed page, what to highlight on it once it loads, and the
    // "Opened from a link" strip, which goes when the reader leaves that page.
    private var landedPage: String? = null
    private var landingJs: String? = null
    private var stripView: View? = null
    private var pasteView: View? = null
    // REVIEW 1588's chrome (DROID-SCREENS): the bar's bell, the pill at the
    // foot, the sheet open over the page (one at a time), and what shows at
    // the foot above the pill: the snackbar after a sync, or the banner
    // when home did not answer.
    private val views by lazy { MobileViews(this, screens) }
    private var bellBox: FrameLayout? = null
    private var pill: MobileViews.Pill? = null
    private var sheet: Sheet? = null
    private var footView: View? = null
    // A sync running: what it sends, how far its pull is, and the strip
    // under the bar that says so (6-sync.png B). `treeBefore` is the copy's
    // rows from before, for the snackbar's "See what".
    private var syncStrip: MobileViews.Strip? = null
    @Volatile private var syncing = false
    @Volatile private var syncWaiting = 0
    @Volatile private var syncGot: Long? = null
    @Volatile private var syncTotal = 0L
    private var treeBefore: TreeModel? = null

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
                if (stripView != null && !samePage(url, landedPage)) dropStrip()
            }

            override fun onPageFinished(view: WebView, url: String) {
                pageUrl = url
                paintCounts()
                view.evaluateJavascript(TAP_JS.replace("GENERATION", taps.newPage().toString()), null)
                val js = landingJs
                if (js != null && samePage(url, landedPage)) {
                    landingJs = null
                    // After layout, as the scroll restore below waits for.
                    view.postDelayed({ view.evaluateJavascript(js) { found -> Log.i(TAG, "landed, line found: $found") } }, 150)
                }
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
        pageGestures()
        root = FrameLayout(this)
        screens = Screens(this)
        root.setOnApplyWindowInsetsListener { v, insets ->
            val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime()) // the keyboard too, so the connect button stays above it
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            insets
        }
        setContentView(root)
        onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT) {
            // The paste box sits over every screen, so Back closes it first,
            // then a sheet over the page.
            val open = sheet
            when {
                pasteView != null -> closeLinkBox()
                open != null && !open.closed -> open.close()
                else -> back?.invoke() ?: finish()
            }
        }

        pendingLink = BurlLink.parse(intent?.dataString)
        engine.execute {
            System.loadLibrary("burl")
            if (File(filesDir, NOTEBOOK).exists()) openNotebook() else runOnUiThread { firstRun() }
        }
        debugPullOnly(intent)
    }

    // --- REVIEW 1588 §3's gestures, each beside a button that does the same ---
    //
    // Gestures decides; this measures. The page's own touch listener only
    // watches (it returns false), so the WebView still scrolls, selects and
    // follows links as before.

    // The zones Android keeps for itself: Back at either edge, Home at the
    // bottom. A gesture never starts in one.
    private fun systemGestures(): android.graphics.Insets =
        root.rootWindowInsets?.getInsets(WindowInsets.Type.systemGestures()) ?: android.graphics.Insets.NONE

    @android.annotation.SuppressLint("ClickableViewAccessibility")
    private fun pageGestures() {
        val density = resources.displayMetrics.density
        var downX = 0f; var downY = 0f; var atTop = false
        web.setOnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downX = e.x; downY = e.y; atTop = !web.canScrollVertically(-1) }
                MotionEvent.ACTION_UP -> {
                    val dx = e.x - downX; val dy = e.y - downY
                    val edges = systemGestures()
                    val edge = maxOf(edges.left, edges.right, (24 * density).toInt()).toFloat()
                    // Each decision's inputs, for the device run: on the S24 a
                    // thumb's swipe right did nothing while adb's opened the
                    // tree (S24 run 1, D7), and only these numbers can say why.
                    Log.d(TAG, "gesture page: down=($downX,$downY) d=($dx,$dy) top=$atTop edge=$edge width=${web.width} density=$density")
                    if (Gestures.pullToSync(atTop, dx, dy, 120 * density)) startSync()
                    else if (dx > 0 && Gestures.swipeForTree(downX, web.width.toFloat(), edge, false, dx, dy, 110 * density)) {
                        // Whether the finger went down on something that scrolls
                        // sideways (a wide table, a code block): asked of the page,
                        // which knows, then decided with that answer.
                        val x = downX / web.scale; val y = downY / web.scale
                        web.evaluateJavascript(SIDE_SCROLL_JS.replace("__X__", x.toString()).replace("__Y__", y.toString())) { side ->
                            val open = Gestures.swipeForTree(downX, web.width.toFloat(), edge, side == "true", dx, dy, 110 * density)
                            Log.d(TAG, "gesture tree: side-scroller=$side open=$open")
                            if (open) openDrawer()
                        }
                    }
                }
                // Something above the page took the gesture: the listener sees
                // no lift at all, which a device run cannot tell from a refusal.
                MotionEvent.ACTION_CANCEL -> Log.d(TAG, "gesture page: cancelled at (${e.x},${e.y})")
            }
            false
        }
        // A long-press on a burl link: copy or share it (1588 §3). A link to
        // another page of the copy is that note's burl link; anything else
        // keeps the WebView's own long-press.
        web.setOnLongClickListener {
            val hit = web.hitTestResult
            val href = if (hit.type == WebView.HitTestResult.SRC_ANCHOR_TYPE ||
                           hit.type == WebView.HitTestResult.SRC_IMAGE_ANCHOR_TYPE) hit.extra else null
            val link = burlLinkFor(href) ?: return@setOnLongClickListener false
            openSheet(views.linkBody(link,
                onCopy = {
                    (getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager)
                        .setPrimaryClip(android.content.ClipData.newPlainText("burl link", link))
                    closeSheet()
                    Toast.makeText(this, "Link copied.", Toast.LENGTH_SHORT).show()
                },
                onShare = {
                    closeSheet()
                    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, link), "Share the burl link"))
                }))
            true
        }
    }

    // The burl link a page's href names: a burl:// link as written, or the
    // note whose page a local link opens.
    private fun burlLinkFor(href: String?): String? {
        if (href == null) return null
        BurlLink.parse(href)?.let { return it.address }
        if (!LinkPolicy.isLocal(href, pagesDir)) return null
        val row = tree?.byPage(href) ?: return null
        return BurlLink(row.sid, null).address
    }

    // Swipe up from the pill's Answer to answer (1588 §3), beside its tap:
    // the touch is the Answer's own, so a tap still answers it as a button.
    @android.annotation.SuppressLint("ClickableViewAccessibility")
    private fun swipeUpToAnswer(p: MobileViews.Pill) {
        val density = resources.displayMetrics.density
        var downX = 0f; var downY = 0f
        p.answer.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downX = e.rawX; downY = e.rawY }
                MotionEvent.ACTION_UP -> {
                    val dx = e.rawX - downX; val dy = e.rawY - downY
                    // The window's own height, in the screen coordinates rawY is
                    // in. displayMetrics.heightPixels leaves out the navigation
                    // bar, and the home zone below is that bar again under
                    // three-button navigation, so the Answer target sat on the
                    // line it was refused at (S24 run 1, D7; to confirm by
                    // this log on the next run).
                    val height = windowManager.currentWindowMetrics.bounds.height().toFloat()
                    val home = systemGestures().bottom.toFloat()
                    val swipe = Gestures.swipeToAnswer(true, downY, height, home, dx, dy, 48 * density)
                    Log.d(TAG, "gesture answer: down=($downX,$downY) d=($dx,$dy) height=$height metrics=${resources.displayMetrics.heightPixels} home=$home swipe=$swipe")
                    if (swipe) openAnswers()
                    else if (kotlin.math.abs(dx) < 12 * density && kotlin.math.abs(dy) < 12 * density) v.performClick()
                }
                MotionEvent.ACTION_CANCEL -> Log.d(TAG, "gesture answer: cancelled")
            }
            true
        }
    }

    // A burl link while the app is running (launchMode singleTask), or a
    // second one. Routed now if the copy is open, or once it is.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = BurlLink.parse(intent.dataString) ?: return
        Log.i(TAG, "link from another app: ${link.address}")
        if (tree != null) engine.execute { route(link) } else pendingLink = link
    }

    private fun showScreen(view: View, onBack: (() -> Unit)?) {
        // The WebView is kept across screens. Detach it from the screen it
        // was on, unless `view` is the screen that now holds it: detaching
        // it unconditionally emptied the notebook screen (seen on the S24).
        var at = web.parent
        while (at != null && at !== view) at = at.parent
        if (at == null) (web.parent as? ViewGroup)?.removeView(web)
        root.removeAllViews()
        root.addView(view, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))
        back = onBack
    }

    private fun address() = prefs.getString("address", "") ?: ""

    // "192.168.1.42:7373" as typed, or a whole URL.
    private fun baseUrl(address: String) = if (address.contains("://")) address else "http://$address"

    // android-first-run.svg.
    private fun firstRun() = showScreen(screens.firstRun(
        onConnect = { connect(Purpose.Offer, null) },
        onLink = { openLinkBox() }), null)

    // android-connect.svg, for whichever call needs the code next.
    private fun connect(purpose: Purpose, problem: String?) {
        val held = File(filesDir, NOTEBOOK).exists()
        showScreen(screens.connect(address(), purpose, problem,
            back = { if (held) showNotebook() else firstRun() },
            onConnect = { addr, code ->
                prefs.edit().putString("address", addr).apply()
                localNetwork.beforeConnect {
                    when (purpose) {
                        is Purpose.Offer -> offer(addr, code)
                        is Purpose.Pull -> pull(addr, code, purpose.note)
                        is Purpose.Sync -> sync(addr, code, purpose.note)
                    }
                }
            }), { if (held) showNotebook() else firstRun() })
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == LocalNetwork.REQUEST) localNetwork.answered()
    }

    private fun busy(words: String) = showScreen(screens.screen(screens.bar("burl", null, null),
        screens.text(words, 15f, Palette.MUTED, gravity = Gravity.CENTER).apply { setPadding(0, screens.dp(120), 0, 0) },
        null), null)

    private fun offer(addr: String, code: String) {
        busy("Asking home what it holds…")
        engine.execute {
            val answer = Engine.offer(baseUrl(addr), code, applicationInfo.dataDir)
            Log.i(TAG, "offer $addr: ${answer.take(80)}")
            runOnUiThread {
                if (!answer.startsWith("ok:")) { connect(Purpose.Offer, answer.removePrefix("error:")); return@runOnUiThread }
                val offered = Offer.parse(answer.removePrefix("ok:"))
                // What the chip calls home (Paul, 2026-11-19: "Home sends its name").
                prefs.edit().putString("home", offered.name).apply()
                pick(addr, code, offered)
            }
        }
    }

    // android-pick.svg.
    private fun pick(addr: String, code: String, offered: Offer) {
        val host = Uri.parse(baseUrl(addr)).host ?: addr
        showScreen(screens.pick(host, offered, prefs.getString("note", null),
            back = { connect(Purpose.Offer, null) },
            onPull = { id ->
                prefs.edit().putString("label", offered.label(id)).apply()
                pull(addr, code, id)
            }), { connect(Purpose.Offer, null) })
    }

    // The first pull, or a pull of a different note: the copy held is
    // closed and replaced. The code is the one the list was fetched with,
    // and when it has changed since, the connect screen asks for the
    // current one and pulls straight after.
    //
    // The engine moves the fork into place itself, and refuses while an
    // answer in the copy held waits for home (DROID-QUEUE): the refusal
    // comes back as an error here and the copy is kept.
    private fun pull(addr: String, code: String, note: String) {
        val label = prefs.getString("label", note) ?: note
        busy("Pulling $label…")
        engine.execute {
            if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            val target = File(filesDir, NOTEBOOK)
            cancelRequested = false; loggedAt = 0L
            val answer = Engine.pull(baseUrl(addr), code, note, target.path, applicationInfo.dataDir, pullProgress)
            Log.i(TAG, "pull $note from $addr: $answer")
            if (!answer.startsWith("ok:")) {
                runOnUiThread {
                    if (target.exists()) Toast.makeText(this, "Kept the copy you had.", Toast.LENGTH_LONG).show()
                    connect(Purpose.Pull(note, label), answer.removePrefix("error:"))
                }
                if (target.exists()) openNotebook(quiet = true)
                return@execute
            }
            prefs.edit().putString("note", note).apply()
            openNotebook()
        }
    }

    // A debug build only: `--es debug pull-only` pulls the note the phone
    // carries without sending first, so DROID-QUEUE's guard can be shown
    // refusing it on the device (1563, AC step 5). The pull goes through
    // the engine like any other and is refused while an answer waits.
    private fun debugPullOnly(intent: Intent?) {
        if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE == 0) return
        if (intent?.getStringExtra("debug") != "pull-only") return
        val addr = prefs.getString("address", null) ?: return
        val note = prefs.getString("note", null) ?: return
        val code = intent.getStringExtra("code") ?: return
        Log.i(TAG, "debug: pull only, no send")
        pull(addr, code, note)
    }

    // Send first, then pull (DROID-QUEUE): the engine confirms the answers
    // only once home has merged them, and pulls only after that. A sync
    // that fails sent nothing and pulled nothing, and its answers wait.
    //
    // REVIEW 1588 §6 B: the page stays showing and readable while it runs,
    // with a strip under the bar saying the step, how far the pull is, and
    // Cancel. The answers waiting are counted first, so the strip can say
    // what it sends before the pull reports anything.
    private fun sync(addr: String, code: String, note: String) {
        clearFoot()
        treeBefore = tree
        syncing = true; syncWaiting = 0; syncGot = null; syncTotal = 0L
        showNotebook()
        val started = System.nanoTime()
        engine.execute {
            syncWaiting = SyncOutcome.count(Engine.pending(File(filesDir, NOTEBOOK).path)).coerceAtLeast(0)
            runOnUiThread { paintSync() }
            cancelRequested = false; loggedAt = 0L
            val answer = Engine.sync(baseUrl(addr), code, note, pullProgress)
            Log.i(TAG, "sync $note with $addr: $answer")
            val pending = if (answer.startsWith("ok:")) 0
                else SyncOutcome.count(Engine.pending(File(filesDir, NOTEBOOK).path))
            onSyncOutcome(SyncOutcome.parse(answer, pending), note, addr, (System.nanoTime() - started) / 1_000_000_000L)
        }
    }

    // The strip's words and bar, and the chip's "syncing…".
    private fun paintSync() {
        val st = syncStrip ?: return
        views.paintStrip(st, SyncWords.strip(syncWaiting, syncGot, syncTotal), SyncWords.fraction(syncGot, syncTotal))
    }

    // On the engine thread, called by libburl during a pull: `got` of
    // `total` bytes so far (total 0 when home did not say). DROID-SCREENS
    // draws android-sync-running.svg's counter from here; until then it is
    // logged. Answering false stops the pull.
    private fun onPullProgress(got: Long, total: Long): Boolean {
        if (got - loggedAt >= 4L * 1024 * 1024 || got == total) {
            loggedAt = got
            Log.i(TAG, "pull: $got of $total bytes")
        }
        val first = syncGot == null
        syncGot = got; syncTotal = total
        // A redraw per 256 KB report is many a second; the strip needs a
        // few, so it repaints on the first report and every 1 MB after.
        if (syncing && (first || got % (1024L * 1024) < 256L * 1024 || got == total)) runOnUiThread { paintSync() }
        return !cancelRequested
    }

    // The sync sheet's "Cancel the pull" (DROID-SCREENS): stops the pull
    // at its next progress report. The copy on the phone stays as it was.
    fun requestCancelPull() { cancelRequested = true }

    // On the engine thread: what the person sees after a sync (REVIEW 1588
    // §6). It worked: the snackbar, with "See what" for the notes it brought
    // in. Home did not answer: the banner at the foot, Try again under the
    // thumb. Anything else (a wrong code, a different home) is the connect
    // screen's to explain, as before.
    private fun onSyncOutcome(o: SyncOutcome, note: String, addr: String, seconds: Long) {
        syncing = false
        if (!o.ok) {
            runOnUiThread {
                showNotebook()
                if (SyncWords.unreachable(o.problem)) showBanner(note, addr, seconds, o.pending)
                else {
                    val waiting = when (o.pending) {
                        0 -> ""
                        1 -> " 1 answer waits on this phone."
                        -1 -> " Your answers wait on this phone."
                        else -> " ${o.pending} answers wait on this phone."
                    }
                    connect(Purpose.Sync(note), "Nothing was sent: ${o.problem}.$waiting")
                }
            }
            return
        }
        publishAndShow()
        val before = treeBefore?.rows ?: emptyList()
        val changes = SyncWords.changed(before, tree?.rows ?: emptyList())
        val clock = java.time.format.DateTimeFormatter.ofPattern("HH:mm").format(java.time.LocalTime.now())
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        runOnUiThread {
            showFoot(views.snackbar(SyncWords.snackTitle(home, clock), SyncWords.snackLine(o.sentAnswers, o.conflicts, changes.size),
                if (changes.isEmpty()) null else { { openSheet(views.changedBody(changes) { sid -> closeSheet(); openLink(BurlLink(sid, null)) }) } }),
                hideAfterMs = 8_000)
        }
    }

    // The unreachable banner at the foot (6-sync.png C).
    private fun showBanner(note: String, addr: String, seconds: Long, pending: Int) {
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        showFoot(views.banner(SyncWords.bannerTitle(home), SyncWords.bannerLine(addr, seconds, pending),
            onTryAgain = { clearFoot(); connect(Purpose.Sync(note), null) },
            onWhy = { openSheet(views.helpBody(home, addr)) }), hideAfterMs = 0)
    }

    // On the engine thread: open the copy held and show it.
    private fun openNotebook(quiet: Boolean = false) {
        val notebook = File(filesDir, NOTEBOOK)
        // The phone names its writes by its model: Android's own
        // hostname is "localhost".
        val opening = Engine.open(notebook.path, Build.MODEL, applicationInfo.dataDir)
        Log.i(TAG, "open ${notebook.path} as ${Build.MODEL}: $opening")
        if (!opening.startsWith("ok:")) { show(opening); return }
        opened = true
        if (!quiet) publishAndShow()
    }

    // On the engine thread. Runs after every open and every sync, which
    // replaces the copy, so the age is read again here.
    private fun publishAndShow() {
        val held = Engine.held()
        Log.i(TAG, "held: $held")
        pulledAt = if (held.startsWith("ok:")) CopyAge.parseHeld(held.removePrefix("ok:")) else null
        val rows = Engine.tree()
        Log.i(TAG, "tree: ${rows.take(80)}")
        tree = if (rows.startsWith("ok:")) Drawer.parse(rows.removePrefix("ok:")) else null
        val index = Engine.publish(pagesDir)
        Log.i(TAG, "publish: $index")
        if (!index.startsWith("ok:")) { show(index); return }
        runOnUiThread { showNotebook() }
        load(index.removePrefix("ok:"))
        pendingLink?.let { link -> pendingLink = null; route(link) }
    }

    // On the engine thread: where `link` lands in this copy, then that
    // page (android-open-link.svg) or the missing state (android-link-missing.svg).
    private fun route(link: BurlLink) {
        val answer = Engine.land(link.note, link.line ?: "")
        Log.i(TAG, "land ${link.address}: ${answer.take(120)}")
        if (!answer.startsWith("ok:")) { show(answer.removePrefix("error:")); return }
        val json = answer.removePrefix("ok:")
        if (json.isEmpty()) { runOnUiThread { showMissing(link) }; return }
        val o = org.json.JSONObject(json)
        val page = File(pagesDir, o.getString("page")).path
        val question = if (o.isNull("question")) -1 else o.getInt("question")
        val text = Findable.of(if (o.isNull("text")) null else o.getString("text"))
        runOnUiThread {
            landedPage = page
            landingJs = if (link.line == null) null
                        else LinkScreens.HIGHLIGHT_JS.replace("__Q__", question.toString())
                            .replace("__TEXT__", org.json.JSONObject.quote(text))
            showNotebook(links.strip(link, o.getString("title")))
            web.loadUrl("file://$page")
        }
    }

    // android-link-missing.svg. Back, like its second button, goes to the tree.
    private fun showMissing(link: BurlLink) {
        val note = prefs.getString("note", null)
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val (words, ok) = chipWords()
        val toTree = { showNotebook(); openDrawer() }
        val view = links.missing(screens.bar("burl", null, screens.chip(words, ok), onMenu = toTree), link,
            CopyAge.sentence(pulledAt, java.time.Instant.now(), java.time.ZoneId.systemDefault()), home,
            onSync = note?.let { n -> { connect(Purpose.Sync(n), null) } },
            onTree = toTree)
        showScreen(view, toTree)
    }

    // The paste box (Paul, 2026-11-19, on note 1564: "Paste box,
    // prefilled"), over whatever screen is showing.
    private fun openLinkBox() {
        if (pasteView != null) return
        val clip = (getSystemService(CLIPBOARD_SERVICE) as android.content.ClipboardManager).primaryClip
        val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(this)?.toString()
        val view = links.pasteBox(BurlLink.find(text),
            onOpen = { link -> closeLinkBox(); openLink(link) },
            onCancel = { closeLinkBox() })
        root.addView(view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        pasteView = view
    }

    private fun closeLinkBox() {
        pasteView?.let { root.removeView(it) }
        pasteView = null
    }

    // A link typed or pasted in the app: routed like one from another app.
    private fun openLink(link: BurlLink) {
        if (tree != null) engine.execute { route(link) }
        else Toast.makeText(this, "There is no copy on this phone yet to open it in. Connect to home first.",
            Toast.LENGTH_LONG).show()
    }

    private fun samePage(url: String?, page: String?): Boolean {
        if (url == null || page == null) return false
        val path = java.net.URLDecoder.decode(url.removePrefix("file://").substringBefore('#').replace("+", "%2B"), "UTF-8")
        return path == page
    }

    private fun dropStrip() {
        stripView?.let { (it.parent as? ViewGroup)?.removeView(it) }
        stripView = null
        landedPage = null
        landingJs = null
    }

    // The chip's words now: home's name and the copy's age (android-note.svg).
    private fun chipWords(): Pair<String, Boolean> = CopyAge.chip(
        CopyAge.homeName(prefs.getString("home", null), address()), pulledAt,
        CopyAge.State.HELD, java.time.Instant.now(), java.time.ZoneId.systemDefault())

    // Sync, from the chip, the pull-down or Try again: the connect screen
    // asks for the code, then the strip shows it running.
    private fun startSync() {
        val note = prefs.getString("note", null)
        if (note == null) Toast.makeText(this,
            "This copy was not pulled from home, so there is nothing to sync it with.", Toast.LENGTH_LONG).show()
        else if (!syncing) connect(Purpose.Sync(note), null)
    }

    // The page under REVIEW 1588 §2 C's chrome: the top bar as ruled (the
    // title, the bell with its count, and the chip that reads the copy's
    // age and syncs when tapped), the sync strip while one runs, and a
    // floating pill at the foot for the tree, search and the note's next
    // open question. The menu left the top bar for the pill. The age ticks
    // over while the page shows: "just now" becomes the time.
    private fun showNotebook(strip: View? = null) {
        val (words, ok) = if (syncing) CopyAge.chip("", pulledAt, CopyAge.State.SYNCING, java.time.Instant.now(),
            java.time.ZoneId.systemDefault()) else chipWords()
        val chip = screens.chip(words, ok).apply { setOnClickListener { startSync() } }
        val tick = object : Runnable {
            override fun run() {
                if (!chip.isAttachedToWindow || syncing) return
                val (w, o) = chipWords()
                screens.paintChip(chip, w, o)
                chip.postDelayed(this, 20_000)
            }
        }
        chip.postDelayed(tick, 20_000)
        val bell = views.bell(tree?.rows?.sumOf { it.open } ?: 0) { openBell() }
        bellBox = bell
        val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        column.addView(views.topBar("burl", bell, chip))
        syncStrip = if (syncing) views.strip(onCancel = { requestCancelPull() }).also { column.addView(it.view) } else null
        stripView = strip
        if (strip != null) column.addView(strip)
        (web.parent as? ViewGroup)?.removeView(web)
        column.addView(web, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        val frame = FrameLayout(this)
        frame.addView(column, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        val p = views.pill(onTree = { pillTap(search = false) }, onSearch = { pillTap(search = true) }, onAnswer = { openAnswers() })
        frame.addView(p.view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, screens.dp(56),
            Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = screens.dp(20) })
        pill = p
        swipeUpToAnswer(p)
        notebookFrame = frame
        drawerView = null
        sheet = null
        footView?.let { (it.parent as? ViewGroup)?.removeView(it); frame.addView(it, footParams()) }
        // Back goes note -> tree -> out of the app (Paul, 2026-11-19, on
        // note 1564: "Note → tree → exit").
        showScreen(frame) { if (drawerView != null) finish() else openDrawer() }
        paintCounts()
        if (syncing) frame.post { paintSync() }
    }

    // The bell's count (every open question in the copy) and the pill's
    // "Answer N" (the note showing), from the tree's rows.
    private fun paintCounts() {
        val model = tree
        bellBox?.let { views.paintBell(it, model?.rows?.sumOf { r -> r.open } ?: 0) }
        pill?.let { views.paintPill(it, model?.byPage(pageUrl)?.open ?: 0) }
    }

    // --- The foot: the snackbar or the banner, above the pill ---

    private fun footParams() = FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        Gravity.BOTTOM).apply { setMargins(screens.dp(12), 0, screens.dp(12), screens.dp(88)) }

    private fun showFoot(view: View, hideAfterMs: Long) {
        clearFoot()
        footView = view
        notebookFrame?.addView(view, footParams())
        if (hideAfterMs > 0) view.postDelayed({ if (footView === view) clearFoot() }, hideAfterMs)
    }

    private fun clearFoot() {
        footView?.let { (it.parent as? ViewGroup)?.removeView(it) }
        footView = null
    }

    // --- The sheets over the page (1588 §4 B, §5 B) ---

    private fun openSheet(content: View): Sheet? {
        val frame = notebookFrame ?: return null
        sheet?.takeIf { !it.closed }?.close()
        val opened = Sheet(this, screens, frame, content) { }
        sheet = opened
        opened.open()
        return opened
    }

    private fun closeSheet() { sheet?.takeIf { !it.closed }?.close() }

    // The bell's list (5-bell.png B). A row lands on its question as a burl
    // link does.
    private fun openBell() {
        engine.execute {
            val answer = Engine.bell()
            Log.i(TAG, "bell: ${answer.take(80)}")
            if (!answer.startsWith("ok:")) { runOnUiThread { Toast.makeText(this, answer.removePrefix("error:"), Toast.LENGTH_LONG).show() }; return@execute }
            val asked = EngineJson.bell(answer.removePrefix("ok:"))
            runOnUiThread {
                openSheet(views.bellBody(asked) { sid, line -> closeSheet(); openLink(BurlLink(sid, line)) })
            }
        }
    }

    // The answer sheet (4-answer.png B), over the note showing, stepping
    // through its open questions. "Save, next" writes the picks on the
    // engine thread, redraws the page and the counts, and moves on; Skip
    // moves on. Past the last question the sheet closes.
    private fun openAnswers() {
        val row = tree?.byPage(pageUrl) ?: return
        engine.execute {
            val answer = Engine.questions(row.id)
            if (!answer.startsWith("ok:")) { runOnUiThread { Toast.makeText(this, answer.removePrefix("error:"), Toast.LENGTH_LONG).show() }; return@execute }
            val steps = AnswerModel.Steps(EngineJson.questions(answer.removePrefix("ok:")))
            if (steps.done) return@execute
            runOnUiThread {
                var opened: Sheet? = null
                lateinit var show: () -> Unit
                val onSkip = { steps.next(); show() }
                val onSave = { writes: List<AnswerModel.Write> -> saveAnswers(row.id, steps, writes) { show() } }
                show = {
                    val s = opened
                    if (steps.done) s?.close()
                    else if (s == null) opened = openSheet(views.answerBody(steps, onSkip, onSave))
                    else s.replace(views.answerBody(steps, onSkip, onSave))
                }
                show()
            }
        }
    }

    // On the engine thread: the sheet's writes for the question showing, in
    // order. A refusal stops there and says why, and the sheet stays on the
    // question; otherwise the page and the counts are redrawn and `then`
    // runs with the sheet moved on.
    private fun saveAnswers(note: Long, steps: AnswerModel.Steps, writes: List<AnswerModel.Write>, then: () -> Unit) {
        val q = steps.current ?: return
        engine.execute {
            var page: String? = null
            for (w in writes) {
                val result = when (w) {
                    is AnswerModel.Write.Tap -> Engine.answer(note, q.index, w.option, w.want)
                    is AnswerModel.Write.Fill -> Engine.answerText(note, q.index, w.option, w.text)
                }
                Log.i(TAG, "sheet answer note=$note question=${q.index} $w: ${result.take(80)}")
                if (!result.startsWith("ok:")) {
                    runOnUiThread { Toast.makeText(this, result.removePrefix("error:"), Toast.LENGTH_LONG).show() }
                    return@execute
                }
                page = result.removePrefix("ok:")
            }
            val rows = Engine.tree()
            if (rows.startsWith("ok:")) tree = Drawer.parse(rows.removePrefix("ok:"))
            runOnUiThread {
                page?.let { restoreScroll = web.scrollY; web.loadUrl("file://$it") }
                paintCounts()
                steps.next()
                then()
            }
        }
    }

    // android-tree.svg, over the page. `focusSearch` is the pill's Search:
    // the drawer opens with its search box focused and the keyboard up.
    private fun openDrawer(focusSearch: Boolean = false) {
        val frame = notebookFrame ?: return
        val model = tree ?: return
        if (drawerView != null) return
        closeSheet()
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val now = java.time.Instant.now()
        val view = drawer.build(model,
            // The bold line waits on Paul's answer on 1564 (the header's
            // question); until then, the subtree as the picker named it.
            title = prefs.getString("label", null) ?: "burl",
            subline = CopyAge.header(home, pulledAt, now, java.time.ZoneId.systemDefault()),
            showing = model.byPage(pageUrl)?.id,
            onOpen = { row -> closeDrawer(); web.loadUrl("file://" + File(pagesDir, row.page).path) },
            onOpenLink = { link -> closeDrawer(); openLink(link) },
            onLink = { closeDrawer(); openLinkBox() },
            onClose = { closeDrawer() },
            focusSearch = focusSearch,
            // The pill stays over the drawer as its way out (D1), so the
            // drawer keeps room for it: the pill, its margin, and a gap.
            bottomRoom = screens.dp(56 + 20 + 8))
        frame.addView(view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        drawerView = view
    }

    // The pill's Tree and magnifier: open the drawer, or close it when it
    // is open (Gestures.pillTap; S24 run 1, D1).
    private fun pillTap(search: Boolean) {
        when (Gestures.pillTap(drawerView != null, search)) {
            Gestures.Drawer.OPEN -> openDrawer()
            Gestures.Drawer.OPEN_SEARCHING -> openDrawer(focusSearch = true)
            Gestures.Drawer.CLOSE -> closeDrawer()
        }
    }

    private fun closeDrawer() {
        drawerView?.let { notebookFrame?.removeView(it) }
        drawerView = null
    }

    override fun onDestroy() {
        engine.execute { if (opened) Log.i(TAG, "close: ${Engine.close()}") }
        EngineThread.release(engine)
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
    private fun answer(generation: Int, note: Long, question: Int, option: Int, want: Boolean) {
        val result = Engine.answer(note, question, option, want)
        Log.i(TAG, "answer note=$note question=$question option=$option want=$want: $result")
        if (result.startsWith("ok:")) runOnUiThread {
            restoreScroll = web.scrollY
            web.loadUrl("file://" + result.removePrefix("ok:"))
        }
        else {
            // Nothing reloads, so this page may answer again.
            taps.release(generation)
            runOnUiThread { Toast.makeText(this, result.removePrefix("error:"), Toast.LENGTH_LONG).show() }
        }
    }

    private fun load(path: String) = runOnUiThread { web.loadUrl("file://$path") }

    private fun show(message: String) = runOnUiThread {
        Log.w(TAG, message)
        showNotebook()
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
        fun answer(generation: Int, note: String, question: Int, option: Int, want: Boolean) {
            val page = pageUrl
            if (!LinkPolicy.isLocal(page, pagesDir)) { // BRIDGE-GUARD
                Log.w(TAG, "bridge refused: $page is not the published notebook")
                return
            }
            val id = note.toLongOrNull() ?: return
            if (!taps.admit(generation)) { // TAP-GATE
                Log.w(TAG, "tap dropped: page $generation already answered or replaced (note=$id option=$option want=$want)")
                return
            }
            engine.execute { this@MainActivity.answer(generation, id, question, option, want) }
        }
    }
}
