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
    external fun answer(note: Long, question: Int, option: Int, want: Boolean, key: PhoneKey?, raw: ByteArray?, name: String?): String
    external fun close(): String
    external fun pull(baseUrl: String, code: String, note: String, path: String, appDir: String, progress: PullProgress?): String
    external fun sync(baseUrl: String, code: String, note: String, progress: PullProgress?): String
    external fun offer(baseUrl: String, code: String, appDir: String): String
    external fun pending(path: String): String
    external fun holds(path: String, noteSid: String): String
    external fun held(): String
    external fun tree(): String
    external fun land(noteSid: String, lineSid: String): String
    // REVIEW 1588's screens (DROID-SCREENS): the bell's list, a note's open
    // questions for the answer sheet, and an Other field's text answer.
    external fun bell(): String
    external fun questions(note: Long): String
    external fun answerText(note: Long, question: Int, option: Int, text: String, key: PhoneKey?, raw: ByteArray?, name: String?): String
    // DROID-KEY (REVIEW 1625): this phone's key and pairing. `key` signs
    // through the Keystore; `raw` is its public half and `name` the phone's
    // own name. syncSigned can also answer "stopped:<words>" (k8).
    // LINK-A (ADR-0059 §7, REVIEW 1672): pairings live in `store`, one per
    // (home, notebook id); a notebook's directory `dir` names the one it uses.
    external fun me(raw: ByteArray): String
    external fun paired(store: String, dir: String): String
    external fun pairings(store: String): String
    external fun forget(store: String, fingerprint: String, notebook: String): String
    external fun connect(baseUrl: String, code: String, appDir: String, store: String, key: PhoneKey?, raw: ByteArray?, name: String?): String
    external fun bindKept(dir: String): String
    // o4 (REVIEW 1672): the pairing this phone keeps for what home serves,
    // found with a signed GET /host, and the add made with it, no code.
    external fun keptAt(baseUrl: String, store: String, key: PhoneKey, raw: ByteArray, name: String): String
    external fun offerKept(baseUrl: String, appDir: String, store: String, key: PhoneKey, raw: ByteArray, name: String): String
    // REVIEW 1744: one signed GET /host to a new address for the notebook in `dir`: "ok:same" (the
    // pairing kept, its address replaced), "ok:other" (nothing saved), or an error.
    external fun changeAddress(newUrl: String, store: String, dir: String, key: PhoneKey, raw: ByteArray, name: String): String
    external fun pullKept(baseUrl: String, note: String, path: String, appDir: String, key: PhoneKey, raw: ByteArray, name: String,
                          progress: PullProgress?): String
    external fun pairAsk(baseUrl: String, code: String, appDir: String, key: PhoneKey, raw: ByteArray, name: String): String
    external fun pairPoll(store: String, dir: String, key: PhoneKey, raw: ByteArray, name: String): String
    external fun pairCancel(): String
    external fun syncSigned(store: String, dir: String, note: String, progress: PullProgress?, key: PhoneKey, raw: ByteArray, name: String): String
    // The debug build's device check of the JNI signing round trip.
    external fun signCheck(key: PhoneKey, raw: ByteArray, name: String): String
}

// Plan 1507, SLICE DROID-ENGINE: the phone shows its copy of a notebook as
// burl publishes it, and a tap on a question card answers it in that copy.
//
// **Only a tap answers** (burl-support2's break pass, F1 and F2). The
// WebView stays on the published notebook (LinkPolicy), it loads nothing
// from the network, and the bridge refuses a call unless the page showing
// is part of the notebook. There is no other way to answer: the intent
// extra an earlier build honoured, from any app, is gone.
class MainActivity : Activity(), SyncRunner.Viewer {
    companion object {
        const val TAG = "burl-engine"
        // Where the one copy lived before DROID-MULTI: pulled from home
        // (SLICE DROID-PULL), or put there with `adb shell run-as` for a
        // test. The first start of this build moves it to notebooks/nb1/.
        const val NOTEBOOK = "phone.burl"
        // The app's own preferences: what is not a notebook's (the Keystore
        // refusing a key). Before DROID-MULTI they held home's address and
        // the note carried too, which now live in each notebook's own.
        const val PREFS = "pull"
        // SLEEP-3: the notification permission the sync job's ongoing notification needs (Android 13+).
        const val NOTIFY_PERMISSION = "android.permission.POST_NOTIFICATIONS"
        const val NOTIFY_REQUEST = 18

        // Wires every option of every answerable card to the bridge. `want`
        // is the state the tap asks for, so a doubled delivery cannot undo
        // an answer (a second tap on a chosen option asks for what it has).
        // A click answers only when a pointerdown on the same option, on
        // this page, began it in the last second: a click that reaches a
        // freshly loaded page with no touch of its own is dropped (TapGate
        // says why). GENERATION is the page's number from TapGate.
        // TAP-DOWN is load-bearing (STRAYTAP, RESULTS 1709): a touch that lands in the
        // ~40 ms while an answer replaces the page reaches the new page as a pointerup and
        // a trusted click with no pointerdown, which only this check drops.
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
    // Whether libburl has the notebook open. Process-wide (ReaderMemory), as the
    // engine is: a new Activity after a rotation must know what the old one left.
    private var opened: Boolean
        get() = ReaderMemory.engineOpen
        set(v) { ReaderMemory.engineOpen = v }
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
    private val appPrefs by lazy { getSharedPreferences(PREFS, MODE_PRIVATE) }

    // DROID-MULTI: the notebooks on this phone (Notebooks.Index) and the one
    // the screens are on. `nb` is usually the index's open one; while a
    // notebook is being added it is the new one, not yet in the index, so
    // what the add learns (home's name, the note) lands in its own
    // preferences. Read and written on the engine thread and the UI thread.
    @Volatile private var books = Notebooks.EMPTY
    @Volatile private var nb: String? = null
    // The notebook open before an add began, to return to if it fails.
    @Volatile private var addingFrom: String? = null
    // This notebook's preferences: home's address and name, the note it
    // carries, its label, and whether home stopped this phone.
    private val prefs get() = getSharedPreferences(Notebooks.prefsName(nb ?: "none"), MODE_PRIVATE)
    private fun nbDir(id: String = nb ?: "none") = File(File(filesDir, Notebooks.DIR), id)
    private fun copyFile(id: String = nb ?: "none") = File(nbDir(id), Notebooks.COPY)
    // This notebook's directory, where it names the pairing it uses
    // (PhoneEngine::REF_FILE; the record itself is in `store`).
    private fun pairDir(id: String = nb ?: "none") = nbDir(id).also { it.mkdirs() }.path
    // Set from the UI thread to stop the pull running now (PROGRESS); read
    // on the engine thread by the listener below. Held by SyncRunner, so a
    // new Activity's Cancel reaches a sync the old one started (SLEEP-1).
    private var cancelRequested: Boolean
        get() = SyncRunner.cancelRequested
        set(v) { SyncRunner.cancelRequested = v }
    // The bytes logged last, so the log gets a line per 4 MB, not per 256 KB.
    private var loggedAt = 0L
    private val pullProgress = object : PullProgress {
        override fun onProgress(got: Long, total: Long) = onPullProgress(got, total)
        override fun onSend(got: Long, total: Long) = onSendProgress(got, total)
    }
    // Asks for the local-network permission before a call home (DROID-LANNET).
    private val localNetwork = LocalNetwork(
        granted = { checkSelfPermission(LocalNetwork.PERMISSION) == android.content.pm.PackageManager.PERMISSION_GRANTED },
        ask = { requestPermissions(arrayOf(LocalNetwork.PERMISSION), LocalNetwork.REQUEST) })
    // SLEEP-3: the first sync asks about notifications, once (NotifyAsk; frame z5).
    private val notifyAsk = NotifyAsk(
        sdk = { Build.VERSION.SDK_INT },
        granted = { checkSelfPermission(NOTIFY_PERMISSION) == android.content.pm.PackageManager.PERMISSION_GRANTED },
        asked = { appPrefs.getBoolean("notify_asked", false) },
        remember = { appPrefs.edit().putBoolean("notify_asked", true).apply() },
        sheet = { skip, proceed, dismissed ->
            Log.i(TAG, "notify: showing the sheet")
            showNotifySheet({ Log.i(TAG, "notify: Skip"); skip() }, { Log.i(TAG, "notify: Continue"); proceed() },
                { Log.i(TAG, "notify: sheet closed"); dismissed() })
        },
        prompt = { requestPermissions(arrayOf(NOTIFY_PERMISSION), NOTIFY_REQUEST) })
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
    // DROID-IMAGE: the full-screen picture viewer over the page (Pictures.kt).
    private var pictureViewer: PictureViewer? = null
    // REVIEW 1588's chrome (DROID-SCREENS): the bar's bell, the pill at the
    // foot, the sheet open over the page (one at a time), and what shows at
    // the foot above the pill: the snackbar after a sync, or the banner
    // when home did not answer.
    private val views by lazy { MobileViews(this, screens) }
    // DROID-KEY (REVIEW 1625): k2-k6 and k9, and the home this phone is
    // paired with as Engine.paired last read it, for k1's row.
    private val keyScreens by lazy { KeyScreens(this, screens) }
    @Volatile private var pairedHome: String? = null
    // The pair request waiting on home (k4): when Pair was pressed, and
    // whether Cancel was, so a poll already queued does nothing.
    private var pairStarted = 0L
    @Volatile private var pairCancelled = false
    // LINK-A (ADR-0059 §7, REVIEW 1672): where the phone keeps its pairings,
    // one per (home, notebook id), beside the notebooks and inside none, so
    // Remove keeps them (F2 = A).
    private val store get() = filesDir.path
    // Whether the open notebook's pairing names no notebook: made before
    // LINK-2, so home now refuses it and the banner says so (o6).
    @Volatile private var pairedV1 = false
    // An add's pair request, sent at Connect with the code just typed
    // (ONECODE), and polled while the pick and the pull go on. Its strip
    // shows above the picker (o2) and then above the new notebook (o3,
    // Paul: A on L1). `dir` is the new notebook's directory, which an
    // Accept binds, whatever is open by then.
    private class AddPair(val home: String, val homeWords: String, val myWords: String, val dir: String,
                          val key: PhoneKey, val name: String, val started: Long) {
        @Volatile var state = MobileViews.PairTone.WAITING
        @Volatile var refused = false
        @Volatile var pulled = false
    }
    @Volatile private var addPair: AddPair? = null
    // Why an add could not pair (a router's notebook until ROUTER-3, in
    // home's words), said once its pull is done.
    @Volatile private var addPairProblem: String? = null
    private val ui by lazy { android.os.Handler(mainLooper) }
    private var bellBox: FrameLayout? = null
    private var pill: MobileViews.Pill? = null
    private var sheet: Sheet? = null
    private var footView: View? = null
    // A sync running: what it sends, how far its pull is, and the strip
    // under the bar that says so (6-sync.png B). `treeBefore` is the copy's
    // rows from before, for the snackbar's "See what".
    private var syncStrip: MobileViews.Strip? = null
    // SLEEP-1: all of these live in SyncRunner, one per process, so a sync
    // outlives the Activity that started it (rotation, Back) and the new one
    // draws the strip at once instead of waiting behind it.
    private var syncing: Boolean
        get() = SyncRunner.running
        set(v) { SyncRunner.running = v }
    // What the chip says between syncs (FIX B2, REVIEW 1628): HELD, or what
    // the last sync's banner said, kept after the banner closes and until a
    // sync gets through.
    @Volatile private var chipState = CopyAge.State.HELD
    private var syncWaiting: Int
        get() = SyncRunner.waiting
        set(v) { SyncRunner.waiting = v }
    private var syncGot: Long?
        get() = SyncRunner.got
        set(v) { SyncRunner.got = v }
    private var syncTotal: Long
        get() = SyncRunner.total
        set(v) { SyncRunner.total = v }
    // How far the send has got, before the pull reports (FIX F1).
    private var syncSent: Long?
        get() = SyncRunner.sent
        set(v) { SyncRunner.sent = v }
    private var syncSendTotal: Long
        get() = SyncRunner.sendTotal
        set(v) { SyncRunner.sendTotal = v }
    private val treeBefore: TreeModel?
        get() = (SyncRunner.context as? SyncCtx)?.treeBefore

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
                view.evaluateJavascript(Pictures.CLICK_JS, null)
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
                pictureViewer?.isOpen == true -> pictureViewer?.close()
                pasteView != null -> closeLinkBox()
                open != null && !open.closed -> open.close()
                else -> back?.invoke() ?: finish()
            }
        }

        pendingLink = BurlLink.parse(intent?.dataString)
        // SLEEP-1: a sync the Activity before this one started may still be
        // running on the engine thread. Opening the notebook would queue
        // behind it and draw nothing until it ends (the white screen after a
        // rotation), so this Activity takes the sync's state and the last page
        // it showed, and hears how the sync ends.
        val midSync = SyncRunner.running
        SyncRunner.attach(this)
        if (midSync) {
            restoreMidSync()
        } else engine.execute {
            System.loadLibrary("burl")
            loadBooks()
            // The engine may still hold the notebook an earlier Activity left
            // open under a sync that ended after it was destroyed.
            if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            if (nb != null && copyFile().exists()) openNotebook()
            else {
                runOnUiThread { firstRun() }
                // A link this start came with, over a missing copy: another notebook may hold it.
                pendingLink?.let { link -> pendingLink = null; routeOrSearch(link) }
            }
            SyncRunner.takePending()?.let { syncDone(it) }
        }
        debugPullOnly(intent)
        engine.execute { debugFrame(intent) } // after the open queued above
        // SLEEP-2: "Sync again" tapped when no Activity was alive. Queued after the load.
        if (intent?.getBooleanExtra(SyncJob.EXTRA_SYNC_AGAIN, false) == true) {
            intent.removeExtra(SyncJob.EXTRA_SYNC_AGAIN)
            engine.execute { runOnUiThread { startSync() } }
        }
        intent?.getLongExtra(SyncJob.EXTRA_ENTRY, 0L)?.takeIf { it != 0L }?.let { at ->
            intent.removeExtra(SyncJob.EXTRA_ENTRY)
            engine.execute { runOnUiThread { openEntry(at) } }
        }
    }

    // A debug build only: `--es debug frame --es frame <k>` draws one of
    // REVIEW 1625's frames through the real screen code, with sample words
    // for home, so it can be photographed beside its frame. k4-k8 need a
    // home that pairs, which only the desk run with Paul gives; this is
    // for comparing the drawing, never evidence that the flow works.
    // On the engine thread.
    private fun debugFrame(intent: Intent?) {
        if (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE == 0) return
        if (intent?.getStringExtra("debug") != "frame") return
        val frame = intent.getStringExtra("frame") ?: return
        val key = (PhoneKey.load() as? PhoneKey.Loaded.Ok)?.key
        val (fingerprint, words) = key?.let { me(it) } ?: ("" to "")
        val homeWords = "harbor · violet · anchor · copper · tiger"
        val addr = address().ifBlank { "192.168.1.42:7373" }
        val name = deviceName()
        Log.i(TAG, "debug frame $frame, with sample words for home")
        if (frame == "sign") {
            // The JNI round trip: libburl calls PhoneKey.sign and checks the
            // answer against the key's public half before it says ok.
            Log.i(TAG, "sign check: key ${if (key == null) "none" else "level ${key.level}, fp $fingerprint, words $words"}")
            if (key != null) Log.i(TAG, "sign check: ${Engine.signCheck(key, key.publicKey, name)}")
            return
        }
        runOnUiThread {
            val back = { showNotebook() }
            when (frame) {
                "k2p" -> if (key != null) showScreen(keyScreens.thisPhone(name, fingerprint, words, key.level, listOf(
                    KeyScreens.Kept("Plans", "nixos", KeyWords.since(java.time.Instant.now(), java.time.ZoneId.systemDefault()),
                        listOf("Plans", "Plans › Active")) {},
                    KeyScreens.Kept("Garden", "nixos", "since Nov 18, 09:12", emptyList()) {}),
                    openPaired = true, back = back, onPair = back), back)
                "k4" -> showScreen(keyScreens.waiting(addr, "nixos", homeWords, words, onCancel = back), back)
                "k5" -> showScreen(keyScreens.paired("nixos", "23:59", homeWords, "Sync now", back, back), back)
                "k6" -> showScreen(keyScreens.refused(addr, "nixos", false, back, back), back)
                "k6e" -> showScreen(keyScreens.refused(addr, "nixos", true, back, back), back)
                "k7" -> { syncing = true; syncWaiting = 1; showNotebook(); paintSync() }
                "k7s" -> showFoot(views.snackbar(SyncWords.snackTitle("nixos", "23:59"), SyncWords.snackLine(1, 0, 4), null), 0)
                "k8" -> showStopped(name, 1)
                "k9" -> showScreen(keyScreens.noKey("this phone’s Keystore would not make an Ed25519 key: (a sample reason)",
                    "$name · Android ${Build.VERSION.RELEASE}", back), back)
            }
        }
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
        // SLEEP-2: "Sync again" on the notification of a sync Android stopped.
        if (intent.getBooleanExtra(SyncJob.EXTRA_SYNC_AGAIN, false)) { intent.removeExtra(SyncJob.EXTRA_SYNC_AGAIN); startSync() }
        intent.getLongExtra(SyncJob.EXTRA_ENTRY, 0L).takeIf { it != 0L }?.let { intent.removeExtra(SyncJob.EXTRA_ENTRY); openEntry(it) }
        val link = BurlLink.parse(intent.dataString) ?: return
        Log.i(TAG, "link from another app: ${link.address}")
        // Queued behind any open in progress, so tree says whether a copy loaded.
        engine.execute { routeOrSearch(link) }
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
        onConnect = { startAdd() },
        onLink = { openLinkBox() }), null)

    // android-connect.svg, for whichever call needs the code next.
    private fun connect(purpose: Purpose, problem: String?) {
        // Back leaves an add (DROID-MULTI) as it leaves a sync: to the
        // notebook open before, or to first run.
        val leave = { if (adding) cancelAdd() else if (copyFile().exists()) showNotebook() else firstRun() }
        // c6 (REVIEW 1685): the problem in words that name the fix.
        val said = problem?.let { SyncWords.connectProblem(it, prefs.getString("home", null), address()) }
        showScreen(screens.connect(address(), purpose, said,
            back = leave,
            onConnect = { addr, code ->
                prefs.edit().putString("address", addr).apply()
                localNetwork.beforeConnect {
                    when (purpose) {
                        is Purpose.Offer -> offer(addr, code)
                        is Purpose.Pull -> pull(addr, code, purpose.note)
                        is Purpose.Sync -> sync(addr, code, purpose.note)
                    }
                }
            }), leave)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == LocalNetwork.REQUEST) localNetwork.answered()
        if (requestCode == NOTIFY_REQUEST) notifyAsk.answered()
    }

    private fun busy(words: String) = showScreen(screens.screen(screens.bar("burl", null, null),
        screens.text(words, 15f, Palette.MUTED, gravity = Gravity.CENTER).apply { setPadding(0, screens.dp(120), 0, 0) },
        null), null)

    private fun offer(addr: String, code: String) {
        busy("Asking home what it holds…")
        keptAdd = null // a code add pulls with the code (o4's is offerKept)
        engine.execute {
            if (adding) connectForAdd(addr, code)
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

    // On the engine thread: an add's Connect (ONECODE, o1 on REVIEW 1672).
    // Home is asked to pair now, with the code just typed and still good,
    // or the pairing this phone keeps for that notebook is bound to the new
    // one (F2 = A), with nothing to Accept. A phone with no key (k9) asks
    // nothing. Nothing here stops the add: whatever fails, the notebook is
    // still pulled, unpaired, as before.
    private fun connectForAdd(addr: String, code: String) {
        addPair = null
        addPairProblem = null
        val key = if (appPrefs.getString("nokey", null) != null) null else (loadKey() as? PhoneKey.Loaded.Ok)?.key
        val name = deviceName()
        val answer = Engine.connect(baseUrl(addr), code, applicationInfo.dataDir, store, key, key?.publicKey, key?.let { name })
        Log.i(TAG, "connect $addr: ${answer.take(200)}")
        if (!answer.startsWith("ok:")) return
        val o = org.json.JSONObject(answer.removePrefix("ok:"))
        // A notebook the router serves cannot pair yet (ROUTER-3): home's
        // sentence is said once the add is pulled.
        if (!o.isNull("problem")) { addPairProblem = o.getString("problem"); return }
        val dir = pairDir()
        if (o.getBoolean("kept")) {
            Log.i(TAG, "connect: this phone keeps a pairing for that notebook: ${Engine.bindKept(dir)}")
            return
        }
        if (key == null || !o.getBoolean("asking")) return
        val p = AddPair(o.getString("home"), o.getString("words"), me(key).second, dir, key, name, System.currentTimeMillis())
        addPair = p
        runOnUiThread { pollAddPair(p) }
    }

    // The add's request, polled every 2 s on the engine thread until home
    // answers or the request runs out (KeyWords.afterPoll). An Accept binds
    // the new notebook's directory, whatever is open by then. A poll that
    // fails in time is tried again, since the add goes on meanwhile.
    private fun pollAddPair(p: AddPair) {
        ui.postDelayed({
            if (addPair !== p || p.state != MobileViews.PairTone.WAITING) return@postDelayed
            engine.execute {
                if (addPair !== p) return@execute
                val answer = Engine.pairPoll(store, p.dir, p.key, p.key.publicKey, p.name)
                val next = KeyWords.afterPoll(answer, System.currentTimeMillis() - p.started)
                Log.i(TAG, "add pair poll: $answer -> $next")
                when (next) {
                    KeyWords.Next.WAIT, KeyWords.Next.PROBLEM -> {}
                    KeyWords.Next.ACCEPTED -> {
                        p.state = MobileViews.PairTone.ACCEPTED
                        val id = File(p.dir).name
                        // The chip keeps the name home's /host sent at the
                        // offer ("Home sends its name"); the root's name is
                        // only a fallback. At the 2026-11-22 device run an
                        // Accept renamed the chip, and a kept add did not.
                        val nbPrefs = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE)
                        nbPrefs.edit().apply { if (nbPrefs.getString("home", null) == null) putString("home", p.home) }
                            .putBoolean("stopped", false).apply()
                        if (id == nb) readPaired()
                    }
                    KeyWords.Next.REFUSED -> { p.state = MobileViews.PairTone.ENDED; p.refused = true }
                    KeyWords.Next.EXPIRED -> p.state = MobileViews.PairTone.ENDED
                }
                runOnUiThread {
                    paintAddPair()
                    if (p.state == MobileViews.PairTone.WAITING) pollAddPair(p)
                    // Accepted: green for 3 s, then gone (o3's note).
                    if (p.state == MobileViews.PairTone.ACCEPTED) ui.postDelayed({
                        if (addPair === p) { addPair = null; paintAddPair() }
                    }, 3_000)
                }
            }
        }, 2_000)
    }

    // The strip for the add's request, or null when there is none, or it is
    // for a notebook other than the open one once the pull is done.
    private fun addPairStrip(): View? {
        val p = addPair ?: return null
        if (p.pulled && File(p.dir).name != nb) return null
        val (title, line) = when (p.state) {
            MobileViews.PairTone.WAITING -> KeyWords.waitingTitle(p.home) to KeyWords.waitingLine(p.myWords)
            MobileViews.PairTone.ACCEPTED -> KeyWords.APPROVED to KeyWords.ACCEPTED_SUB
            MobileViews.PairTone.ENDED -> KeyWords.notAccepted(p.refused) to "Pairing needs a fresh code now"
        }
        return views.pairStrip(title, line, p.state) { tapAddPair(p) }
    }

    // The slot the strip is drawn in on the screen showing (the picker or
    // the notebook), repainted when a poll changes it.
    private var pairSlot: FrameLayout? = null

    private fun newPairSlot(): FrameLayout = FrameLayout(this).also { slot ->
        pairSlot = slot
        addPairStrip()?.let { slot.addView(it) }
    }

    private fun paintAddPair() {
        val slot = pairSlot ?: return
        slot.removeAllViews()
        addPairStrip()?.let { slot.addView(it) }
    }

    // A tap on the strip: the two rows home's box shows while it waits (c2),
    // Pair again once it ended. Accepted needs nothing.
    private fun tapAddPair(p: AddPair) {
        when (p.state) {
            MobileViews.PairTone.WAITING -> {
                // c2 everywhere (PAIRCHECK): a sheet on the notebook, a dialog
                // on the picker. It was a Toast there, cut to one line on the
                // S24, so the phone never showed its own words (run, 1680).
                var dialog: android.app.AlertDialog? = null
                val words = keyScreens.waitingWords(p.home, p.homeWords, p.myWords) {
                    addPair = null
                    engine.execute { Log.i(TAG, "add pair cancel: ${Engine.pairCancel()}") }
                    if (sheet != null) closeSheet()
                    dialog?.dismiss()
                    paintAddPair()
                }
                if (notebookFrame != null && p.pulled) openSheet(words)
                else dialog = android.app.AlertDialog.Builder(this).setView(android.widget.ScrollView(this).apply { addView(words) })
                    .setPositiveButton("Done", null).show()
            }
            MobileViews.PairTone.ENDED -> {
                addPair = null
                paintAddPair()
                prefs.getString("note", null)?.let { pairScreen(PairFrom.Sync(it), null) }
            }
            MobileViews.PairTone.ACCEPTED -> {}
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
            }, top = if (adding) newPairSlot() else null), { connect(Purpose.Offer, null) })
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
            // An added notebook's directory is cleared by startAdd and made here,
            // where the pull first writes into it (desk test 1639, 17:08: "No such
            // file or directory" for nb1/phone.burl.pulling.part).
            val target = copyFile().also { it.parentFile?.mkdirs() }
            cancelRequested = false; loggedAt = 0L
            val kept = keptAdd?.takeIf { adding }
            val answer = if (kept != null)
                Engine.pullKept(baseUrl(addr), note, target.path, applicationInfo.dataDir, kept, kept.publicKey, deviceName(), pullProgress)
            else Engine.pull(baseUrl(addr), code, note, target.path, applicationInfo.dataDir, pullProgress)
            Log.i(TAG, "pull $note from $addr${if (kept != null) " (signed, kept pairing)" else ""}: $answer")
            if (!answer.startsWith("ok:")) {
                runOnUiThread {
                    if (target.exists()) Toast.makeText(this, "Kept the copy you had.", Toast.LENGTH_LONG).show()
                    connect(Purpose.Pull(note, label), answer.removePrefix("error:"))
                }
                if (target.exists()) openNotebook(quiet = true)
                return@execute
            }
            prefs.edit().putString("note", note).apply()
            markSynced()
            val added = adding
            if (kept != null) {
                Log.i(TAG, "pull: the kept pairing binds the new notebook: ${Engine.bindKept(pairDir())}")
                keptAdd = null
            }
            openNotebook()
            if (added) afterAdd(addr, code, note)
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
    private fun sync(addr: String, code: String, note: String) = notifyAsk.beforeSync { startSync(addr, code, note) }

    private fun startSync(addr: String, code: String, note: String) {
        clearFoot()
        if (!SyncRunner.begin(SyncCtx(tree, note, addr, signed = false))) return
        keepAlive(note)
        showNotebook()
        SyncRunner.run(engine) {
            syncWaiting = SyncOutcome.count(Engine.pending(copyFile().path)).coerceAtLeast(0)
            runOnUiThread { paintSync() }
            loggedAt = 0L
            val answer = Engine.sync(baseUrl(addr), code, note, pullProgress)
            Log.i(TAG, "sync $note with $addr: $answer")
            answer
        }
    }

    // SLEEP-2: ask Android to keep the process alive for the sync that has
    // just begun, and name the notebook in its notification.
    private fun keepAlive(note: String) {
        SyncRunner.label = prefs.getString("label", null) ?: note
        SyncRunner.logFile = logFile()
        SyncRunner.home = CopyAge.homeName(prefs.getString("home", null), address())
        SyncRunner.address = address()
        if (!SyncJob.schedule(this)) Log.w(TAG, "sync job not scheduled: the sync ends with the app")
    }

    // SLEEP-1: how a sync ended, on the engine thread, told to whichever
    // Activity is attached, which is not always the one that started it.
    override fun syncDone(outcome: SyncRunner.Outcome) {
        val ctx = outcome.context as? SyncCtx ?: return
        val answer = outcome.answer
        val pending = if (answer.startsWith("ok:")) 0
            else SyncOutcome.count(Engine.pending(copyFile().path))
        if (!ctx.signed) {
            onSyncOutcome(SyncOutcome.parse(answer, pending), ctx.note, ctx.addr, outcome.seconds, outcome = outcome)
            return
        }
        if (KeyWords.stopped(answer)) {
            val name = deviceName()
            prefs.edit().putBoolean("stopped", true).apply()
            syncing = false
            chipState = CopyAge.State.NOT_SENT
            runOnUiThread { showNotebook(); showStopped(name, pending) }
            return
        }
        if (answer.startsWith("ok:")) prefs.edit().putBoolean("stopped", false).apply()
        onSyncOutcome(SyncOutcome.parse(answer, pending), ctx.note, ctx.addr, outcome.seconds, signed = true, outcome = outcome)
    }

    // The strip's words and bar, and the chip's "syncing…".
    private fun paintSync() {
        val st = syncStrip ?: return
        val sent = syncSent
        if (syncGot == null && sent != null) {
            views.paintStrip(st, SyncWords.stripWith(SyncWords.sending(syncWaiting, sent, syncSendTotal), notifyAsk.allowed()),
                SyncWords.fraction(sent, syncSendTotal))
            return
        }
        views.paintStrip(st, SyncWords.stripWith(SyncWords.strip(syncWaiting, syncGot, syncTotal), notifyAsk.allowed()),
            SyncWords.fraction(syncGot, syncTotal))
    }

    // On the engine thread, called by libburl as a sync's send goes out
    // (FIX F1): `got` of `total` bytes of the copy. Cancel stops it here,
    // before home has the whole body, so home merges nothing. The strip
    // repaints on the first report and about every 1 MB, as the pull's.
    private fun onSendProgress(got: Long, total: Long): Boolean {
        val first = syncSent == null
        val before = syncSent ?: 0L
        syncSent = got; syncSendTotal = total
        if (got / (4L * 1024 * 1024) != before / (4L * 1024 * 1024) || got == total) Log.i(TAG, "send: $got of $total bytes")
        if (syncing && (first || got / (1024L * 1024) != before / (1024L * 1024) || got == total)) runOnUiThread { paintSync() }
        return !cancelRequested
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
    // in. Home did not answer, or refused a paired phone's sync: a banner at
    // the foot that says why (FIX B3, REVIEW 1628), and only "not paired"
    // leads to pairing. A sync with a code that home refused (a wrong code,
    // a different home) is the connect screen's to explain, as before.
    // SYNCLOG: the entry is written before anything is shown. A sync that
    // ended with no Activity attached was already logged by the job.
    private fun record(outcome: SyncRunner.Outcome?, entry: SyncLog.Entry) {
        if (outcome?.logged == true) return
        if (SyncLog.append(logFile(), entry)) SyncRunner.lastEntryAt = entry.at
        outcome?.logged = true
    }

    private fun onSyncOutcome(o: SyncOutcome, note: String, addr: String, seconds: Long, signed: Boolean = false,
                              outcome: SyncRunner.Outcome? = null) {
        syncing = false
        val at = System.currentTimeMillis()
        val homeName = CopyAge.homeName(prefs.getString("home", null), address())
        chipState = when {
            o.ok -> CopyAge.State.HELD
            SyncWords.unreachable(o.problem) -> CopyAge.State.NO_ANSWER
            SyncWords.cancelled(o.problem) -> if (SyncRunner.stoppedBySystem) CopyAge.State.STOPPED else CopyAge.State.CANCELED
            else -> CopyAge.State.NOT_SENT
        }
        if (!o.ok) {
            val banner = if (signed || SyncWords.unreachable(o.problem) || SyncWords.cancelled(o.problem))
                SyncWords.refusalBanner(o.refusal, o.problem, homeName, addr, seconds, o.pending, v1 = pairedV1) else null
            record(outcome, SyncLog.entryFor(at, o, null, homeName, addr, seconds, SyncRunner.visible, banner, SyncRunner.stoppedBySystem))
            runOnUiThread {
                showNotebook()
                if (signed || SyncWords.unreachable(o.problem) || SyncWords.cancelled(o.problem)) showRefusal(o, note, addr, seconds)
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
        markSynced()
        publishAndShow()
        val before = treeBefore?.rows ?: emptyList()
        val changes = SyncWords.changed(before, tree?.rows ?: emptyList())
        record(outcome, SyncLog.entryFor(at, o, changes.map { SyncLog.Change(it.sid, it.title, it.kind.name.lowercase()) },
            homeName, addr, seconds, SyncRunner.visible))
        val clock = java.time.format.DateTimeFormatter.ofPattern("HH:mm").format(java.time.LocalTime.now())
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        runOnUiThread {
            showFoot(views.snackbar(SyncWords.snackTitle(home, clock), SyncWords.snackLine(o.sentAnswers, o.conflicts, changes.size),
                if (changes.isEmpty()) null else { { openEntry(at) } }),
                hideAfterMs = 8_000)
        }
    }

    // The banner at the foot for a sync that failed: unreachable
    // (6-sync.png C) or refused (b3-refused-after), as SyncWords says.
    private fun showRefusal(o: SyncOutcome, note: String, addr: String, seconds: Long) {
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val b = SyncWords.refusalBanner(o.refusal, o.problem, home, addr, seconds, o.pending, v1 = pairedV1, label = nb?.let { book(it).label })
        val onAction: (() -> Unit)? = when (b.act) {
            SyncWords.Act.TRY_AGAIN -> { { clearFoot(); startSync() } }
            SyncWords.Act.PAIR_AGAIN -> { { clearFoot(); pairScreen(PairFrom.Sync(note), null) } }
            // A fresh copy is a new notebook (m3); the old copy stays, with
            // its answers, until it is removed (m6).
            SyncWords.Act.ADD_FRESH_COPY -> { { clearFoot(); startAdd() } }
        }
        val onWhy: (() -> Unit)? = when (b.why) {
            SyncWords.Why.UNREACHABLE -> { { openSheet(views.helpBody(home, addr)) } }
            SyncWords.Why.RECEIVE_OFF -> { { openSheet(views.receiveHelpBody(home, addr)) } }
            SyncWords.Why.REMOVE -> { { clearFoot(); nb?.let { askRemove(it) } } }
            SyncWords.Why.NONE -> null
        }
        val onChange: (() -> Unit)? = if (SyncWords.offersChange(b)) { { clearFoot(); nb?.let { askChange(it, fromList = false) } } } else null
        showFoot(views.banner(b.title, b.line, onAction, onWhy, onClose = { clearFoot() }, onChange = onChange,
            whyLabel = SyncWords.whyLabel(b.why), actionLabel = SyncWords.actLabel(b.act)), hideAfterMs = SyncWords.BANNER_HIDE_MS)
    }

    // --- DROID-MULTI: the notebooks on this phone (REVIEW 1628, m1-m6) ---

    // On the engine thread, at start: read the index, after moving today's
    // single copy into notebooks/nb1/ if this is the first start of a
    // build that holds several (m2's note: "Today's single copy becomes the
    // first card, untouched, with its pairing moved beside it").
    private fun loadBooks() {
        val index = File(filesDir, Notebooks.INDEX)
        val legacy = File(filesDir, NOTEBOOK)
        if (Notebooks.migrate(legacy.exists(), index.exists())) moveLegacy(legacy)
        // A move cut short before its index was written left nb1's copy
        // in place and no index: finish it rather than show first run.
        if (!index.exists() && copyFile(Notebooks.LEGACY_ID).exists()) saveBooks(Notebooks.add(Notebooks.EMPTY, Notebooks.LEGACY_ID))
        books = if (index.exists()) Notebooks.parse(index.readText()) else Notebooks.EMPTY
        nb = books.open
        Log.i(TAG, "notebooks: ${books.ids} open ${books.open}")
    }

    private fun moveLegacy(legacy: File) {
        val id = Notebooks.LEGACY_ID
        val dir = nbDir(id).also { it.mkdirs() }
        // The copy, SQLite's files beside it, and the engine's queue baseline
        // (PhoneEngine::QUEUE_SUFFIX), which says which answers still wait.
        for (suffix in listOf("", "-wal", "-shm", "-journal", ".queue")) {
            val from = File(legacy.path + suffix)
            if (from.exists() && !from.renameTo(File(dir, Notebooks.COPY + suffix))) Log.w(TAG, "notebooks: could not move ${from.name}")
        }
        File(applicationInfo.dataDir, "paired.json").let { if (it.exists()) it.renameTo(File(dir, "paired.json")) }
        val to = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).edit()
        val was = appPrefs.edit()
        for (key in Notebooks.PER_NOTEBOOK) {
            when (val v = appPrefs.all[key]) {
                is String -> to.putString(key, v)
                is Boolean -> to.putBoolean(key, v)
            }
            was.remove(key)
        }
        to.commit()
        saveBooks(Notebooks.add(Notebooks.EMPTY, id))
        was.commit()
        Log.i(TAG, "notebooks: moved the one copy to $id")
    }

    // The index, written whole and renamed into place, so a crash leaves
    // the old one or the new one.
    private fun saveBooks(index: Notebooks.Index) {
        val file = File(filesDir, Notebooks.INDEX)
        val tmp = File(filesDir, Notebooks.INDEX + ".tmp")
        tmp.writeText(Notebooks.format(index))
        if (!tmp.renameTo(file)) Log.w(TAG, "notebooks: could not write the index")
        books = index
    }

    // A notebook as m2 and m6 show it, read from its own preferences.
    private fun book(id: String): Notebooks.Notebook {
        val p = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE)
        val address = p.getString("address", "") ?: ""
        return Notebooks.Notebook(id, p.getString("label", null) ?: "burl",
            CopyAge.homeName(p.getString("home", null), address), baseUrl(address), p.getString("note", null))
    }

    private val multi by lazy { MultiScreens(this, screens) }
    private val synclogs by lazy { SyncLogScreens(this, screens) }
    private val notifyScreens by lazy { NotifyScreens(this, screens) }
    private fun logFile(id: String = nb ?: "none") = File(nbDir(id), SyncLog.FILE)
    private var browse: Browse? = null
    // The frame m2 is drawn in, which m6's sheet rises over.
    private var listFrame: FrameLayout? = null
    private var listSheet: Sheet? = null
    // True from "Add a notebook" until the new notebook is pulled, or the
    // add is left; `nb` is the new one meanwhile.
    @Volatile private var adding = false
    // o4: found rows this phone keeps a pairing for, by base URL: true once
    // a signed GET /host found one, false while asking or when it needs a
    // code. UI thread only.
    private val keptRows = mutableMapOf<String, Boolean>()
    // The key an add made with a kept pairing pulls with (offerKept), or
    // null for an add made with a code.
    @Volatile private var keptAdd: PhoneKey? = null

    // When a notebook last synced, kept in its preferences after every pull
    // and sync that worked, for m2's cards (only the open copy can be asked).
    private fun markSynced() = prefs.edit().putLong("synced", System.currentTimeMillis()).apply()

    private fun syncedWords(id: String): String {
        val p = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE)
        val at = p.getLong("synced", 0L).takeIf { it > 0 } ?: copyFile(id).lastModified().takeIf { it > 0 } ?: return "never"
        return CopyAge.shortAge(java.time.Instant.ofEpochMilli(at), java.time.Instant.now(), java.time.ZoneId.systemDefault())
    }

    private fun pairingOf(id: String): Notebooks.Pairing = when {
        // The ref a notebook keeps for its pairing (LINK-A), or one written
        // before LINK-A, which the engine moves on its next read.
        !File(nbDir(id), "pairing.json").exists() && !File(nbDir(id), "paired.json").exists() -> Notebooks.Pairing.NOT_PAIRED
        getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).getBoolean("stopped", false) -> Notebooks.Pairing.STOPPED
        else -> Notebooks.Pairing.PAIRED
    }

    // "Add a notebook" (m2's foot, first run's Connect): a new notebook,
    // not yet in the index, becomes `nb` so what the add learns lands in
    // its own preferences, and m3r lists what this network serves.
    private fun startAdd() {
        closeDrawer()
        if (!adding) {
            addingFrom = nb
            adding = true
            val id = Notebooks.nextId(books)
            // Whatever an add that never finished left under this id goes.
            nbDir(id).deleteRecursively()
            deleteSharedPreferences(Notebooks.prefsName(id))
            nb = id
        }
        showFound()
    }

    // Leaving an add before its pull worked: back to the notebook open
    // before, or to first run when there was none.
    private fun cancelAdd() {
        stopBrowse()
        if (!adding) return
        val id = nb
        adding = false
        nb = addingFrom
        addingFrom = null
        engine.execute {
            if (id != null && id !in books.ids) { nbDir(id).deleteRecursively(); deleteSharedPreferences(Notebooks.prefsName(id)) }
            when {
                nb == null || !copyFile().exists() -> runOnUiThread { firstRun() }
                opened -> runOnUiThread { showNotebook() }
                else -> openNotebook()
            }
        }
    }

    // m3r-add-found.
    private fun showFound() {
        val list = multi.found(back = { cancelAdd() }, onType = { stopBrowse(); connect(Purpose.Offer, null) })
        showScreen(list.view) { cancelAdd() }
        val others = books.ids.map { book(it) }
        stopBrowse()
        keptRows.clear() // asked afresh each time: a pairing made or forgotten since counts
        localNetwork.beforeConnect {
            var shown: Collection<Found.Row> = emptyList()
            fun paint() {
                list.rows.removeAllViews()
                list.status.text = if (shown.isEmpty()) "On this network · looking…" else "On this network"
                for (row in shown) {
                    val there = Found.onPhone(row, others)
                    val paired = keptRows[row.baseUrl] == true
                    list.rows.addView(multi.foundRow(row, Found.line(row, there?.label, paired), { pickFound(row) }, paired),
                        screens.lp(top = 10, side = 0))
                }
            }
            browse = Browse(this) { rows ->
                shown = rows.values
                paint()
                probeKept(rows.values) { paint() }
            }.also { it.start() }
        }
    }

    // o4 (REVIEW 1672): asks each found row once, with this phone's
    // signature, whether it keeps a pairing for the notebook that row serves
    // now (a signed GET /host, LINK-2c). Rows it does are repainted "paired ·
    // no code needed". A phone with no key asks nothing.
    private fun probeKept(rows: Collection<Found.Row>, repaint: () -> Unit) {
        val fresh = rows.filter { it.baseUrl !in keptRows }
        if (fresh.isEmpty()) return
        fresh.forEach { keptRows[it.baseUrl] = false }
        engine.execute {
            val key = if (appPrefs.getString("nokey", null) != null) null else (loadKey() as? PhoneKey.Loaded.Ok)?.key
            if (key == null) return@execute
            val name = deviceName()
            for (row in fresh) {
                val answer = Engine.keptAt(row.baseUrl, store, key, key.publicKey, name)
                Log.i(TAG, "kept at ${row.baseUrl}: ${answer.take(120)}")
                if (answer.startsWith("ok:{")) runOnUiThread { keptRows[row.baseUrl] = true; repaint() }
            }
        }
    }

    private fun stopBrowse() { browse?.stop(); browse = null }

    // o4: a found row this phone keeps a pairing for goes straight to the
    // picker, signed: no code, no Accept. Anything that stops it (home now
    // refuses the key, or serves another notebook) falls back to the code.
    private fun offerKept(row: Found.Row) {
        stopBrowse()
        prefs.edit().putString("address", row.baseUrl).apply()
        busy("Asking home what it holds…")
        engine.execute {
            val key = (loadKey() as? PhoneKey.Loaded.Ok)?.key
            val answer = if (key == null) "error:no key"
                else Engine.offerKept(row.baseUrl, applicationInfo.dataDir, store, key, key.publicKey, deviceName())
            Log.i(TAG, "offer ${row.baseUrl} with the kept pairing: ${answer.take(80)}")
            runOnUiThread {
                if (key == null || !answer.startsWith("ok:")) {
                    keptRows[row.baseUrl] = false
                    pickFound(row, withCode = true)
                    return@runOnUiThread
                }
                val offered = Offer.parse(answer.removePrefix("ok:"))
                prefs.edit().putString("home", offered.name).apply()
                keptAdd = key
                pick(row.baseUrl, "", offered)
            }
        }
    }

    // m3r-add-code: the code for a notebook found on this network.
    private fun pickFound(row: Found.Row, withCode: Boolean = false) {
        if (!withCode && keptRows[row.baseUrl] == true) { offerKept(row); return }
        stopBrowse()
        prefs.edit().putString("address", row.baseUrl).apply()
        showScreen(screens.connect(row.baseUrl, Purpose.Offer, null, back = { showFound() },
            onConnect = { addr, code -> localNetwork.beforeConnect { offer(addr, code) } }, from = row)) { showFound() }
    }

    // On the engine thread, after an added notebook's pull worked: it joins
    // the index and opens (m4's "Pulled"). Its pairing was settled at
    // Connect (LINK-A, REVIEW 1672): a kept one is already bound, and a
    // request sent then keeps waiting in the strip above the notebook (o3,
    // Paul: A on L1). The pairing is never taken from another notebook at
    // the same address: a pairing belongs to one (home, notebook id).
    private fun afterAdd(addr: String, code: String, note: String) {
        val id = nb ?: return
        adding = false
        addingFrom = null
        saveBooks(Notebooks.add(books, id))
        readPaired()
        addPair?.let { p -> if (File(p.dir).name == id) p.pulled = true }
        val problem = addPairProblem
        addPairProblem = null
        val label = prefs.getString("label", note) ?: note
        runOnUiThread {
            if (addPair != null) showNotebook()
            if (problem != null) showFoot(views.snackbar("Added $label without pairing", problem, null), hideAfterMs = 8_000)
            else showFoot(views.snackbar("Pulled $label", "A new notebook on this phone", null), hideAfterMs = 4_000)
        }
    }

    // m5: open another notebook, and say which.
    private fun switchTo(id: String) {
        if (id == nb && opened) { showNotebook(); return }
        engine.execute {
            if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            saveBooks(Notebooks.switch(books, id))
            nb = id
            chipState = CopyAge.State.HELD
            tree = null
            pulledAt = null
            if (!copyFile().exists()) { runOnUiThread { firstRun() }; return@execute }
            openNotebook()
            val n = book(id)
            val synced = CopyAge.shortAge(pulledAt, java.time.Instant.now(), java.time.ZoneId.systemDefault())
            runOnUiThread {
                showFoot(views.snackbar(Notebooks.openedTitle(n), Notebooks.openedLine(n.home, synced), null), hideAfterMs = 4_000)
            }
        }
    }

    // m2: every notebook on this phone, read on the engine thread.
    private fun showNotebooks(then: ((FrameLayout) -> Unit)? = null) {
        closeDrawer()
        engine.execute {
            val cards = books.ids.map { id ->
                val pending = if (copyFile(id).exists()) SyncOutcome.count(Engine.pending(copyFile(id).path)) else 0
                MultiScreens.Card(book(id), pairingOf(id), syncedWords(id), pending.coerceAtLeast(0), id == nb)
            }
            runOnUiThread {
                val frame = multi.notebooks(cards, back = { showNotebook() },
                    onOpen = { id -> switchTo(id) },
                    onPair = { id -> if (id == nb) pairScreen(PairFrom.Phone, null) else pairAfterSwitch(id) },
                    onChange = { id -> askChange(id, fromList = true) },
                    onRemove = { id -> askRemove(id) },
                    onAdd = { startAdd() })
                listFrame = frame
                showScreen(frame) { showNotebook() }
                then?.invoke(frame)
            }
        }
    }

    private fun pairAfterSwitch(id: String) {
        switchTo(id)
        engine.execute { runOnUiThread { pairScreen(PairFrom.Phone, null) } }
    }

    // REVIEW 1744 (Paul, 2026-11-24): the phone changes a notebook's home
    // address, from the card's menu (c1) over the Notebooks screen, or from
    // the No answer banner (c7) over the open notebook. A paired notebook's
    // Save asks the new address one signed request and only the same home
    // answering saves it, with the pairing kept (c4); another home or nobody
    // saves nothing (c5, c6). A notebook that is not paired has nothing to
    // sign with, so Save saves at once (c8). Cancel drops a request still
    // waiting: its answer is read and ignored.
    @Volatile private var changeAsk = 0

    private fun askChange(id: String, fromList: Boolean) {
        engine.execute {
            val n = book(id)
            val signed = pairingOf(id) != Notebooks.Pairing.NOT_PAIRED
            runOnUiThread {
                val frame = (if (fromList) listFrame else notebookFrame) ?: return@runOnUiThread
                lateinit var shown: AddressSheet
                var host: Sheet? = null
                val close = { host?.takeIf { !it.closed }?.close(); Unit }
                shown = AddressSheet(this, screens, n, signed,
                    onCancel = { changeAsk++; close() },
                    onSave = { typed -> saveAddress(id, n, signed, typed, shown, close, frame, fromList) })
                (if (fromList) listSheet else sheet)?.takeIf { !it.closed }?.close()
                val opened = Sheet(this, screens, frame, shown.view) { changeAsk++ }
                host = opened
                if (fromList) listSheet = opened else sheet = opened
                opened.open()
            }
        }
    }

    private fun saveAddress(id: String, n: Notebooks.Notebook, signed: Boolean, typed: String, shown: AddressSheet,
                            close: () -> Unit, frame: FrameLayout, fromList: Boolean) {
        val address = baseUrl(typed)
        val done = { line: String ->
            getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).edit().putString("address", address).apply()
            close()
            val snack = { on: FrameLayout -> showFoot(views.snackbar(Notebooks.CHANGED, line, null), hideAfterMs = 6_000, frame = on) }
            if (fromList) showNotebooks(snack) else snack(frame)
        }
        if (!signed) {
            engine.execute { runOnUiThread { done(Notebooks.addressSavedLine(n, typed)) } }
            return
        }
        shown.checking()
        val ask = ++changeAsk
        engine.execute {
            val key = (loadKey() as? PhoneKey.Loaded.Ok)?.key
            val answer = if (key == null) "error:This phone's key could not be read."
                else Engine.changeAddress(address, store, pairDir(id), key, key.publicKey, deviceName())
            Log.i(TAG, "change address of $id to $address: ${answer.take(120)}")
            runOnUiThread {
                if (ask != changeAsk) return@runOnUiThread // cancelled while it waited
                when (Notebooks.moveOutcome(answer)) {
                    Notebooks.Move.SAME -> done(Notebooks.addressChangedLine(n, typed))
                    Notebooks.Move.OTHER -> shown.other()
                    Notebooks.Move.NO_ANSWER -> shown.noAnswer(null)
                    Notebooks.Move.FAILED -> shown.noAnswer(Notebooks.moveProblem(answer))
                }
            }
        }
    }

    // m6.
    private fun askRemove(id: String) {
        engine.execute {
            val pending = if (copyFile(id).exists()) SyncOutcome.count(Engine.pending(copyFile(id).path)) else 0
            val n = book(id)
            val device = deviceName()
            runOnUiThread {
                val frame = listFrame ?: return@runOnUiThread
                listSheet?.takeIf { !it.closed }?.close()
                val sheet = Sheet(this, screens, frame, multi.remove(n, pending, device,
                    onKeep = { listSheet?.close() },
                    onRemove = { listSheet?.close(); remove(id) })) { }
                listSheet = sheet
                sheet.open()
            }
        }
    }

    // Removing deletes the copy and its pairing on this phone, and nothing
    // else: home keeps the key linked, and the key stays for the others.
    // Removing the open notebook opens the next; removing the last returns
    // to first run.
    private fun remove(id: String) {
        engine.execute {
            val wasOpen = id == nb
            if (wasOpen && opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            nbDir(id).deleteRecursively()
            deleteSharedPreferences(Notebooks.prefsName(id))
            saveBooks(Notebooks.remove(books, id))
            Log.i(TAG, "notebooks: removed $id, left ${books.ids}")
            if (wasOpen) {
                nb = books.open
                tree = null
                pulledAt = null
                if (nb == null) { runOnUiThread { firstRun() }; return@execute }
                openNotebook(quiet = true)
                publishAndShow()
            }
            runOnUiThread { showNotebooks() }
        }
    }

    // On the engine thread: open the copy held and show it.
    private fun openNotebook(quiet: Boolean = false) {
        val notebook = copyFile()
        // The phone names its writes by its model: Android's own
        // hostname is "localhost".
        val opening = Engine.open(notebook.path, Build.MODEL, applicationInfo.dataDir)
        Log.i(TAG, "open ${notebook.path} as ${Build.MODEL}: $opening")
        if (!opening.startsWith("ok:")) { show(opening); return }
        opened = true
        readPaired() // k1's row reads it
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
        ReaderMemory.page = index.removePrefix("ok:"); ReaderMemory.tree = tree; ReaderMemory.pulledAt = pulledAt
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
        if (json.isEmpty()) {
            // Not in the open notebook (which wins when it holds the note):
            // another notebook on the phone may (plan 1507, LINKALL).
            val other = LinkSearch.pick(books.ids, nb) { id ->
                id != nb && Engine.holds(copyFile(id).path, link.note).removePrefix("ok:") == "true"
            }
            if (other != null) { openLinkIn(other, link); return }
            runOnUiThread { showMissing(link) }
            return
        }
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

    // On the engine thread: open notebook `id`, the one that holds the linked
    // note, and land the link there (plan 1507, LINKALL). The link waits in
    // pendingLink, which publishAndShow routes once the copy is drawn, then
    // m5's snackbar says which notebook it opened.
    private fun openLinkIn(id: String, link: BurlLink) {
        Log.i(TAG, "link ${link.address} is in $id, not in $nb")
        if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
        saveBooks(Notebooks.switch(books, id))
        nb = id
        chipState = CopyAge.State.HELD
        tree = null
        pulledAt = null
        pendingLink = link
        openNotebook()
        val n = book(id)
        val synced = CopyAge.shortAge(pulledAt, java.time.Instant.now(), java.time.ZoneId.systemDefault())
        runOnUiThread {
            showFoot(views.snackbar(Notebooks.openedTitle(n), Notebooks.openedLine(n.home, synced), null), hideAfterMs = 4_000)
        }
    }

    // android-link-missing.svg. Back, like its second button, goes to the tree.
    private fun showMissing(link: BurlLink) {
        val note = prefs.getString("note", null)
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val (words, ok) = chipWords()
        val toTree = { showNotebook(); openDrawer() }
        val view = links.missing(screens.bar("burl", null, screens.chip(words, ok), onMenu = toTree), link,
            books.ids.size, home,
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
    private fun openLink(link: BurlLink) = engine.execute { routeOrSearch(link) }

    // On the engine thread. A copy is open: route there, and route() looks in
    // the other notebooks when it lacks the note. None is loaded (first run
    // over a missing copy, say), but some may be on the phone: search them
    // all (plan 1507, LINKALL). "No copy yet" is for a phone with none.
    private fun routeOrSearch(link: BurlLink) {
        if (tree != null) { route(link); return }
        val said = when (val found = LinkSearch.find(books.ids, nb) { id ->
            Engine.holds(copyFile(id).path, link.note).removePrefix("ok:") == "true" }) {
            is LinkSearch.Found.In -> { openLinkIn(found.id, link); null }
            is LinkSearch.Found.Nowhere -> LinkWords.MISSING_TITLE + ". " + LinkWords.missingLine(found.notebooks)
            LinkSearch.Found.NoNotebooks -> "There is no copy on this phone yet to open it in. Connect to home first."
        }
        if (said != null) runOnUiThread { Toast.makeText(this, said, Toast.LENGTH_LONG).show() }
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
        chipState, java.time.Instant.now(), java.time.ZoneId.systemDefault())

    // Sync, from the chip, the pull-down or Try again. A paired phone signs
    // and asks for nothing (k7). An unpaired one is asked to pair first (k3,
    // in place of the code screen), unless its Keystore cannot make a key,
    // when the code screen asks for today's code, as before (Q4).
    private fun startSync() {
        val note = prefs.getString("note", null)
        if (note == null) { Toast.makeText(this,
            "This copy was not pulled from home, so there is nothing to sync it with.", Toast.LENGTH_LONG).show(); return }
        if (syncing) return
        engine.execute {
            if (readPaired() != null) {
                when (val loaded = loadKey()) {
                    is PhoneKey.Loaded.Ok -> runOnUiThread { signedSync(note, loaded.key) }
                    is PhoneKey.Loaded.Refused -> runOnUiThread { noKey(loaded.reason, PairFrom.Sync(note)) }
                }
            } else if (appPrefs.getString("nokey", null) != null) {
                runOnUiThread { connect(Purpose.Sync(note), null) }
            } else runOnUiThread { pairScreen(PairFrom.Sync(note), null) }
        }
    }

    // --- DROID-KEY: this phone's key and pairing (REVIEW 1625, k1-k9) ---

    // Where a pairing began, which decides k5's foot and where Back goes.
    sealed class PairFrom {
        class Sync(val note: String) : PairFrom()
        object Phone : PairFrom()
    }

    // The phone's own name (REVIEW 1625 Q2: "the phone's own name from
    // Android's settings"). The model only if the setting cannot be read,
    // which the log says.
    private fun deviceName(): String {
        val named = try {
            android.provider.Settings.Global.getString(contentResolver, android.provider.Settings.Global.DEVICE_NAME)
        } catch (e: Exception) {
            Log.w(TAG, "device name: ${e.javaClass.simpleName}: ${e.message}")
            null
        }
        Log.i(TAG, "device name: ${named ?: "(unreadable; using ${Build.MODEL})"}")
        return named?.takeIf { it.isNotBlank() } ?: Build.MODEL
    }

    // On the engine thread: the key, made the first time. A refusal is
    // remembered, so later syncs go straight to the code (Q4).
    private fun loadKey(): PhoneKey.Loaded {
        val loaded = PhoneKey.load() ?: PhoneKey.Loaded.Refused("the Keystore gave no key")
        if (loaded is PhoneKey.Loaded.Refused) {
            Log.w(TAG, "phone key refused: ${loaded.reason}")
            appPrefs.edit().putString("nokey", loaded.reason).apply()
        } else appPrefs.edit().remove("nokey").apply()
        return loaded
    }

    // On the engine thread: the key that signs an answer, and the phone's
    // name, once this phone is paired (DROID-KEY AC 3; Paul, REVIEW 1512
    // item 2a: "After that it signs each sync"). Before pairing, no key:
    // the answer is written unsigned, as it always was. The key is read,
    // never made, here: pairing made it.
    private fun answerSigner(): Pair<PhoneKey?, String?> {
        if (pairedHome == null) return null to null
        val key = (PhoneKey.load(create = false) as? PhoneKey.Loaded.Ok)?.key ?: return null to null
        return key to deviceName()
    }

    // On the engine thread: the open notebook's pairing, or null; kept for
    // k1, for o6's banner (a v1 pairing), and for o7's names.
    private fun readPaired(): org.json.JSONObject? {
        val answer = Engine.paired(store, pairDir())
        val json = if (answer.startsWith("ok:") && answer.length > 3) org.json.JSONObject(answer.removePrefix("ok:")) else null
        pairedHome = json?.getString("home")
        pairedV1 = json?.optBoolean("v1", false) ?: false
        json?.let { rememberLabel(it, prefs.getString("label", null)) }
        return json
    }

    // o7 names a kept pairing by the notebook that used it last, which the
    // record does not hold: remembered here whenever a notebook uses it,
    // so it still has a name after that notebook is removed.
    private fun pairingKey(json: org.json.JSONObject) =
        "pairlabel:" + json.getString("fingerprint") + "|" + (if (json.isNull("notebook")) "" else json.getString("notebook"))

    private fun rememberLabel(json: org.json.JSONObject, label: String?) {
        if (label != null) appPrefs.edit().putString(pairingKey(json), label).apply()
    }

    // On the engine thread: "<fingerprint>\t<words>" for `key`.
    private fun me(key: PhoneKey): Pair<String, String> {
        val answer = Engine.me(key.publicKey).removePrefix("ok:").split('\t')
        return answer[0] to answer.getOrElse(1) { "" }
    }

    private fun backFrom(from: PairFrom) = when (from) {
        is PairFrom.Sync -> showNotebook()
        is PairFrom.Phone -> openThisPhone()
    }

    // k1's row, then k2.
    private fun phoneRow(): PhoneRow {
        val stopped = prefs.getBoolean("stopped", false)
        val homes = books.ids.filter { pairingOf(it) == Notebooks.Pairing.PAIRED }.map { book(it).home }.toSet()
        val (words, tone) = Notebooks.phoneState(homes)?.takeIf { !stopped }?.let { it to KeyWords.Tone.OK }
            ?: KeyWords.drawerState(pairedHome, stopped)
        val colour = when (tone) { KeyWords.Tone.OK -> Palette.OK; KeyWords.Tone.WARN -> Palette.WARN; KeyWords.Tone.OFF -> Palette.OFF }
        return PhoneRow(words, colour) { closeDrawer(); openThisPhone() }
    }

    // k2 with o7's list: made from the key, its words, and every pairing
    // the store keeps, read off the engine thread, each named by the
    // notebooks on this phone that use it. A key the Keystore will not
    // make shows k9 instead.
    private fun openThisPhone() {
        engine.execute {
            val paired = readPaired()
            when (val loaded = loadKey()) {
                is PhoneKey.Loaded.Refused -> runOnUiThread { noKey(loaded.reason, PairFrom.Phone) }
                is PhoneKey.Loaded.Ok -> {
                    val (fingerprint, words) = me(loaded.key)
                    val kept = keptPairings()
                    runOnUiThread {
                        showScreen(keyScreens.thisPhone(deviceName(), fingerprint, words, loaded.key.level, kept, paired != null,
                            back = { showNotebook() }, onPair = { pairScreen(PairFrom.Phone, null) })) { showNotebook() }
                    }
                }
            }
        }
    }

    // On the engine thread: o7's rows. A notebook uses a pairing when its
    // directory names that (home, notebook id).
    private fun keptPairings(): List<KeyScreens.Kept> {
        val answer = Engine.pairings(store)
        if (!answer.startsWith("ok:")) return emptyList()
        val all = org.json.JSONArray(answer.removePrefix("ok:"))
        val uses = books.ids.mapNotNull { id ->
            val a = Engine.paired(store, nbDir(id).path)
            if (!a.startsWith("ok:") || a.length <= 3) null
            else { val j = org.json.JSONObject(a.removePrefix("ok:")); rememberLabel(j, book(id).label); pairingKey(j) to book(id).label }
        }.groupBy({ it.first }, { it.second })
        return (0 until all.length()).map { i ->
            val j = all.getJSONObject(i)
            val key = pairingKey(j)
            val usedBy = uses[key].orEmpty()
            // c8: no notebook uses it and none ever did (no label was kept): its
            // add never pulled.
            val label = usedBy.firstOrNull() ?: appPrefs.getString(key, null)
            val title = label ?: j.getString("home") // c8 (1685 C5): titled by its home
            val since = KeyWords.since(java.time.Instant.parse(j.getString("since")), java.time.ZoneId.systemDefault())
            KeyScreens.Kept(title, j.getString("home"), since, usedBy, neverAdded = label == null) {
                engine.execute {
                    Log.i(TAG, "forget pairing $key: ${Engine.forget(store, j.getString("fingerprint"),
                        if (j.isNull("notebook")) "" else j.getString("notebook"))}")
                    appPrefs.edit().remove(key).apply()
                    runOnUiThread { openThisPhone() }
                }
            }
        }
    }

    // k3. `problem` is what went wrong last time.
    private fun pairScreen(from: PairFrom, problem: String?) {
        engine.execute {
            when (val loaded = loadKey()) {
                is PhoneKey.Loaded.Refused -> runOnUiThread { noKey(loaded.reason, from) }
                is PhoneKey.Loaded.Ok -> {
                    val (_, words) = me(loaded.key)
                    val name = deviceName()
                    runOnUiThread {
                        showScreen(keyScreens.pair(address(), name, words, problem, back = { backFrom(from) },
                            onPair = { addr, code ->
                                prefs.edit().putString("address", addr).apply()
                                localNetwork.beforeConnect { pairAsk(addr, code, from, loaded.key, name, words) }
                            })) { backFrom(from) }
                    }
                }
            }
        }
    }

    // k3's Pair: the request, then k4 while home has not answered.
    private fun pairAsk(addr: String, code: String, from: PairFrom, key: PhoneKey, name: String, myWords: String) {
        busy("Asking home to pair…")
        engine.execute {
            val answer = Engine.pairAsk(baseUrl(addr), code, applicationInfo.dataDir, key, key.publicKey, name)
            Log.i(TAG, "pair ask $addr: ${answer.take(120)}")
            if (!answer.startsWith("ok:")) { runOnUiThread { pairScreen(from, answer.removePrefix("error:")) }; return@execute }
            val (home, homeWords) = answer.removePrefix("ok:").split('\t').let { it[0] to it.getOrElse(1) { "" } }
            pairStarted = System.currentTimeMillis()
            pairCancelled = false
            runOnUiThread {
                showScreen(keyScreens.waiting(addr, home, homeWords, myWords, onCancel = { cancelPair(from) })) { cancelPair(from) }
                pollPair(addr, from, key, name, home, homeWords)
            }
        }
    }

    private fun cancelPair(from: PairFrom) {
        pairCancelled = true
        engine.execute { Log.i(TAG, "pair cancel: ${Engine.pairCancel()}") }
        backFrom(from)
    }

    // k4's poll, every 2 s on the engine thread, until home answers, the
    // request runs out, or Cancel.
    private fun pollPair(addr: String, from: PairFrom, key: PhoneKey, name: String, home: String, homeWords: String) {
        ui.postDelayed({
            if (pairCancelled) return@postDelayed
            engine.execute {
                if (pairCancelled) return@execute
                val answer = Engine.pairPoll(store, pairDir(), key, key.publicKey, name)
                val next = KeyWords.afterPoll(answer, System.currentTimeMillis() - pairStarted)
                Log.i(TAG, "pair poll: $answer -> $next")
                if (next == KeyWords.Next.ACCEPTED) {
                    readPaired()
                    prefs.edit().putString("home", home).putBoolean("stopped", false).apply()
                }
                runOnUiThread {
                    if (pairCancelled) return@runOnUiThread
                    when (next) {
                        KeyWords.Next.WAIT -> pollPair(addr, from, key, name, home, homeWords)
                        KeyWords.Next.ACCEPTED -> {
                            val at = java.time.format.DateTimeFormatter.ofPattern("HH:mm").format(java.time.LocalTime.now())
                            val (foot, go) = when (from) {
                                is PairFrom.Sync -> "Sync now" to { signedSync(from.note, key) }
                                is PairFrom.Phone -> "Done" to { openThisPhone() }
                            }
                            showScreen(keyScreens.paired(home, at, homeWords, foot, go, back = { backFrom(from) })) { backFrom(from) }
                        }
                        KeyWords.Next.REFUSED, KeyWords.Next.EXPIRED ->
                            showScreen(keyScreens.refused(addr, home, next == KeyWords.Next.EXPIRED,
                                onAgain = { pairScreen(from, null) }, back = { backFrom(from) })) { backFrom(from) }
                        KeyWords.Next.PROBLEM -> pairScreen(from, answer.removePrefix("error:"))
                    }
                }
            }
        }, 2_000)
    }

    // k9. Back carries on with what was asked: a sync goes to the code
    // screen, as before (Q4).
    private fun noKey(reason: String, from: PairFrom) {
        val onBack = { if (from is PairFrom.Sync) connect(Purpose.Sync(from.note), null) else showNotebook() }
        showScreen(keyScreens.noKey(reason, "${deviceName()} · Android ${Build.VERSION.RELEASE}", onBack), onBack)
    }

    // k7: a sync with no code, signed by this phone's key. As `sync`, with
    // one more ending: home has stopped this phone (k8).
    private fun signedSync(note: String, key: PhoneKey) = notifyAsk.beforeSync { startSignedSync(note, key) }

    private fun startSignedSync(note: String, key: PhoneKey) {
        clearFoot()
        if (!SyncRunner.begin(SyncCtx(tree, note, address(), signed = true))) return
        keepAlive(note)
        showNotebook()
        val name = deviceName()
        SyncRunner.run(engine) {
            syncWaiting = SyncOutcome.count(Engine.pending(copyFile().path)).coerceAtLeast(0)
            runOnUiThread { paintSync() }
            loggedAt = 0L
            val answer = Engine.syncSigned(store, pairDir(), note, pullProgress, key, key.publicKey, name)
            Log.i(TAG, "signed sync $note: ${answer.take(160)}")
            answer
        }
    }

    // k8: the banner at the foot, as the unreachable one is drawn.
    private fun showStopped(name: String, pending: Int) {
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        showFoot(views.banner(KeyWords.stoppedTitle(home), KeyWords.stoppedLine(home, pending, address()),
            onAction = { clearFoot(); startSync() },
            onWhy = { openSheet(keyScreens.stoppedHelp(home, name, address())) },
            onClose = { clearFoot() },
            whyLabel = "What does stopped mean? ›"), hideAfterMs = SyncWords.BANNER_HIDE_MS)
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
        // LINK-A (o3): the add's pair request, still waiting above the new notebook.
        column.addView(newPairSlot())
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

    private fun showFoot(view: View, hideAfterMs: Long, frame: FrameLayout? = notebookFrame) {
        clearFoot()
        footView = view
        frame?.addView(view, footParams())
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

    // SLEEP-3, frame z5: the sheet before the first sync. It goes over the notebook when one is showing and over the
    // connect screen when not: a sync typed with a code starts from the connect screen, where there is no notebook
    // frame (found on the S24, 2026-11-23: the first build asked nothing there).
    private fun showNotifySheet(skip: () -> Unit, proceed: () -> Unit, dismissed: () -> Unit): Boolean {
        val frame = notebookFrame?.takeIf { it.isAttachedToWindow } ?: root
        // The keyboard of the connect screen would cover the sheet (found on the S24): put it away first.
        currentFocus?.let { (getSystemService(INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager).hideSoftInputFromWindow(it.windowToken, 0) }
        sheet?.takeIf { !it.closed }?.close()
        var opened: Sheet? = null
        val content = notifyScreens.body({ skip(); opened?.close() }, { proceed(); opened?.close() })
        opened = Sheet(this, screens, frame, content) { dismissed() }
        sheet = opened
        opened.open()
        return true
    }

    // SYNCLOG y2: this notebook's syncs, newest first; a tap opens one (y3).
    private var historyFrame: FrameLayout? = null
    private fun openHistory() {
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val frame = FrameLayout(this)
        frame.addView(synclogs.history(SyncLog.read(logFile()), prefs.getString("label", null) ?: "burl", home, System.currentTimeMillis(),
            back = { historyFrame = null; showNotebook() },
            onOpen = { e -> showEntrySheet(frame, e) }),
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        historyFrame = frame
        showScreen(frame) { historyFrame = null; showNotebook() }
    }

    private fun showEntrySheet(frame: FrameLayout, e: SyncLog.Entry) {
        sheet?.takeIf { !it.closed }?.close()
        val opened = Sheet(this, screens, frame, synclogs.entry(e, System.currentTimeMillis()) { sid ->
            sheet?.takeIf { !it.closed }?.close(); historyFrame = null; showNotebook(); openLink(BurlLink(sid, null))
        }) { }
        sheet = opened
        opened.open()
    }

    // The entry written at `at`: the sheet over the notebook, as the
    // snackbar's "See what" and the result notification open it.
    private fun openEntry(at: Long) {
        val e = SyncLog.find(logFile(), at) ?: return
        val frame = notebookFrame ?: return
        showEntrySheet(frame, e)
    }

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
                    is AnswerModel.Write.Tap -> answerSigner().let { (k, n) -> Engine.answer(note, q.index, w.option, w.want, k, k?.publicKey, n) }
                    is AnswerModel.Write.Fill -> answerSigner().let { (k, n) -> Engine.answerText(note, q.index, w.option, w.text, k, k?.publicKey, n) }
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
            // m1 (DROID-MULTI): the note this notebook carries, where it came
            // from and when it synced, and how many notebooks the phone holds,
            // a tap on which lists them (m2).
            title = prefs.getString("label", null) ?: "burl",
            subline = Notebooks.headLine(home, CopyAge.shortAge(pulledAt, now, java.time.ZoneId.systemDefault())),
            showing = model.byPage(pageUrl)?.id,
            onOpen = { row -> closeDrawer(); web.loadUrl("file://" + File(pagesDir, row.page).path) },
            onOpenLink = { link -> closeDrawer(); openLink(link) },
            onLink = { closeDrawer(); openLinkBox() },
            onClose = { closeDrawer() },
            focusSearch = focusSearch,
            // The pill stays over the drawer as its way out (D1), so the
            // drawer keeps room for it: the pill, its margin, and a gap.
            bottomRoom = screens.dp(56 + 20 + 8),
            phone = phoneRow(),
            history = HistoryRow(SyncLog.last(SyncLog.read(logFile()))) { closeDrawer(); openHistory() },
            count = Notebooks.headCount(books),
            onNotebooks = { showNotebooks() })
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

    override fun onStart() {
        super.onStart()
        SyncRunner.visible = true
    }

    override fun onStop() {
        SyncRunner.visible = false
        super.onStop()
    }

    override fun onDestroy() {
        SyncRunner.detach(this)
        // A sync still running owns the notebook: closing it here would run
        // after the sync and shut the copy under the Activity that took over.
        if (!SyncRunner.running) engine.execute { if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false } }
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
        val result = answerSigner().let { (k, n) -> Engine.answer(note, question, option, want, k, k?.publicKey, n) }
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

    // SLEEP-1, on the UI thread: a new Activity while a sync runs. The notebook
    // is open under the sync and nothing may call libburl until it ends, so
    // the screen comes from what the last Activity published: the page's
    // file, the tree and the copy's age. The strip draws from SyncRunner.
    private fun restoreMidSync() {
        loadBooks()
        pulledAt = ReaderMemory.pulledAt
        tree = ReaderMemory.tree
        showNotebook()
        ReaderMemory.page?.let { load(it) }
        // A sync that ended between the check and the attach left its outcome.
        engine.execute { SyncRunner.takePending()?.let { syncDone(it) } }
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

        // A tap on a picture or a diagram in the page (Pictures.CLICK_JS):
        // `index` is the tapped one in `raw`, the page's pictures. The same
        // guard as an answer's, since it opens a screen over the notebook.
        @JavascriptInterface
        fun pictures(index: Int, raw: String) {
            val page = pageUrl
            if (!LinkPolicy.isLocal(page, pagesDir)) { // BRIDGE-GUARD
                Log.w(TAG, "bridge refused: $page is not the published notebook")
                return
            }
            val opened = Pictures.parse(raw, pagesDir, index)
            if (opened.index < 0) return
            runOnUiThread {
                val viewer = pictureViewer ?: PictureViewer(this@MainActivity, pagesDir) { }.also { pictureViewer = it }
                viewer.show(root, opened.items, opened.index)
            }
        }
    }
}

// SLEEP-1: what a sync was asked to do and what the screen was before it,
// carried through SyncRunner so the Activity attached at its end can finish
// it, whichever Activity that is.
internal class SyncCtx(val treeBefore: TreeModel?, val note: String, val addr: String, val signed: Boolean)

// What the last Activity left for the next one: the page it showed, the
// tree and the copy's age, and whether libburl has the notebook open. One per
// process, like `EngineThread`.
internal object ReaderMemory {
    @Volatile var page: String? = null
    @Volatile var tree: TreeModel? = null
    @Volatile var pulledAt: java.time.Instant? = null
    @Volatile var engineOpen = false
}
