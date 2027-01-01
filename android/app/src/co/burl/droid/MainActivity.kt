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
import android.webkit.RenderProcessGoneDetail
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
    external fun publishIfChanged(directory: String): String
    // `words` is the digest the question was shown with: nothing is written
    // when the note's differs. Null compares nothing.
    external fun answer(note: Long, question: Int, option: Int, want: Boolean, key: PhoneKey?, raw: ByteArray?, name: String?, words: String?): String
    external fun close(): String
    external fun pull(baseUrl: String, code: String, note: String, path: String, appDir: String, progress: PullProgress?, expect: String = "", hint: String = ""): String
    external fun sync(baseUrl: String, code: String, note: String, progress: PullProgress?): String
    external fun offer(baseUrl: String, code: String, appDir: String, expect: String = "", hint: String = ""): String
    external fun pending(path: String): String
    // Plan 247 slice B2: compacts the copy at `path` when home's gate says
    // it is worth it, and answers what it did.
    external fun compactAt(path: String): String
    external fun holds(path: String, noteSid: String): String
    external fun openQuestions(path: String): String
    external fun notebookOf(path: String): String
    external fun met(baseUrl: String, fingerprint: String, appDir: String): String
    external fun held(): String
    external fun tree(): String
    external fun land(noteSid: String, lineSid: String): String
    // REVIEW 1588's screens (DROID-SCREENS): the bell's list, a note's open
    // questions for the answer sheet, and an Other field's text answer.
    external fun bell(): String
    external fun conflictList(): String
    external fun conflictsAt(path: String): String
    external fun questions(note: Long): String
    external fun everyQuestion(note: Long): String
    external fun answerText(note: Long, question: Int, option: Int, text: String, key: PhoneKey?, raw: ByteArray?, name: String?, words: String?): String
    // REMARKS (REVIEW 1908): write a remark on a line, a note's remarks as
    // JSON, and how many remarks in a copy home does not hold yet.
    external fun remark(note: Long, line: String, text: String): String
    external fun remarks(note: Long): String
    external fun remarksWaiting(path: String): String
    external fun lines(note: Long): String
    // PHONEQUEUE (plan 2052 P4): a note's write conflicts as JSON, each
    // note's count of lines owed an answer, and an answer: version 0 keeps
    // mine, N takes version N. Read by EngineJson into ConflictModel.
    external fun conflicts(note: Long): String
    external fun conflictCounts(): String
    // What an older app kept in this copy, told once (PHONE-KEPT-ANSWER).
    external fun kept(): String
    external fun keptWaiting(path: String): String
    external fun answerConflict(note: Long, line: String, version: Int, key: PhoneKey?, raw: ByteArray?, name: String?): String
    // DROID-KEY (REVIEW 1625): this phone's key and pairing. `key` signs
    // through the Keystore; `raw` is its public half and `name` the phone's
    // own name. syncSigned can also answer "stopped:<words>" (k8).
    // LINK-A (ADR-0059 §7, REVIEW 1672): pairings live in `store`, one per
    // (home, notebook id); a notebook's directory `dir` names the one it uses.
    external fun me(raw: ByteArray): String
    external fun paired(store: String, dir: String): String
    external fun pairings(store: String): String
    // `notebooks` is notebooksAt(): what still uses an address keeps its pin.
    external fun forget(appDir: String, store: String, fingerprint: String, notebook: String, notebooks: String): String
    external fun releasePin(appDir: String, store: String, address: String, notebooks: String): String
    external fun connect(baseUrl: String, code: String, appDir: String, store: String, dir: String, key: PhoneKey?, raw: ByteArray?, name: String?, expect: String = "", hint: String = ""): String
    external fun bindKept(dir: String): String
    // o4 (REVIEW 1672): the pairing this phone keeps for what home serves,
    // found with a signed GET /host, and the add made with it, no code.
    external fun keptAt(baseUrl: String, store: String, key: PhoneKey, raw: ByteArray, name: String): String
    external fun offerKept(baseUrl: String, appDir: String, store: String, key: PhoneKey, raw: ByteArray, name: String, hint: String = ""): String
    // REVIEW 1744: one signed GET /host to a new address for the notebook in `dir`: "ok:same" (the
    // pairing kept, its address replaced), "ok:other" (nothing saved), or an error.
    external fun changeAddress(newUrl: String, store: String, dir: String, key: PhoneKey, raw: ByteArray, name: String): String
    // PHONECODE: home's code for the notebook in `dir`, as JSON (EngineJson.code). `ask` "show" has home
    // show one when none does; "read" starts none.
    external fun code(store: String, dir: String, ask: String, key: PhoneKey, raw: ByteArray, name: String): String
    external fun pullKept(baseUrl: String, note: String, path: String, appDir: String, key: PhoneKey, raw: ByteArray, name: String,
                          progress: PullProgress?, hint: String = ""): String
    external fun pairAsk(baseUrl: String, code: String, appDir: String, key: PhoneKey, raw: ByteArray, name: String, expect: String = "", hint: String = ""): String
    external fun pairSend(word: String, key: PhoneKey, raw: ByteArray, name: String): String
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
        // The engine's words for a write whose note reads otherwise now.
        private const val CHANGED = "The note changed before your answer was saved."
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
        // The page text menu's Remark (REVIEW 1908 item 6).
        const val REMARK_ITEM = 0x6275

        // REMARKS (Paul, REVIEW 1908 item 5): a mark at the right margin of
        // each block holding a remarked source line, with the count, amber
        // while one of this phone's waits to go home. A block names its
        // lines as `data-sourcepos="first:col-last:col"`, and consecutive
        // lines of markdown are one paragraph, so a line is found in the
        // innermost block whose range holds it, and the lines of one block
        // share one mark. The page keeps a margin for it. A tap lists the
        // block's remarks (its first and last line). MARKS is
        // RemarkModel.marks as JSON [{l, n, w}].
        const val REMARK_JS = """
            (function (marks) {
              document.body.style.paddingRight = '34px';
              document.querySelectorAll('.burl-remark-mark').forEach(function (e) { e.remove(); });
              var blocks = [];
              document.querySelectorAll('[data-sourcepos]').forEach(function (e) {
                var p = e.getAttribute('data-sourcepos').split('-');
                blocks.push({ el: e, a: parseInt(p[0], 10), b: parseInt(p[1], 10) });
              });
              var shown = [];
              marks.forEach(function (m) {
                var best = null;
                blocks.forEach(function (k) {
                  if (k.a <= m.l && m.l <= k.b && (!best || k.b - k.a <= best.b - best.a)) best = k;
                });
                if (!best) return;
                var at = shown.filter(function (x) { return x.k === best; })[0];
                if (!at) { at = { k: best, n: 0, w: false }; shown.push(at); }
                at.n += m.n; at.w = at.w || m.w;
              });
              shown.forEach(function (x) {
                var s = document.createElement('span');
                s.className = 'burl-remark-mark';
                s.textContent = '✎' + x.n;
                s.style.cssText = 'position:absolute;right:-32px;top:0;font-size:12px;font-weight:700;' +
                  'padding:1px 5px;border-radius:6px;' +
                  (x.w ? 'background:#fff3dd;color:#9a5b00' : 'background:#e8eefc;color:#2f5fd0');
                x.k.el.style.position = 'relative';
                s.addEventListener('click', function (e) { e.stopPropagation(); e.preventDefault(); burl.remarks(x.k.a, x.k.b); });
                x.k.el.appendChild(s);
              });
            })(MARKS);
        """

        // REMARKS (items 6 and 9): where the selection starts, as
        // "first,last,at" (RemarkModel.selected reads it): the source lines
        // of the innermost block it starts in, and the line inside that
        // block. cmark writes the breaks between a paragraph's source lines
        // into the page as newlines, so `at` is `first` plus the newlines
        // between the block's start and the selection's. "" outside any
        // block.
        const val SELECTED_LINE_JS = """
            (function () {
              var s = window.getSelection();
              if (!s || !s.rangeCount) return '';
              var r = s.getRangeAt(0);
              var n = r.startContainer;
              var e = n.nodeType === 1 ? n : n.parentElement;
              e = e && e.closest('[data-sourcepos]');
              if (!e) return '';
              var p = e.getAttribute('data-sourcepos').split('-');
              var a = parseInt(p[0], 10), b = parseInt(p[1], 10);
              var before = document.createRange();
              before.setStart(e, 0);
              before.setEnd(r.startContainer, r.startOffset);
              var breaks = before.toString().split('\n').length - 1;
              return a + ',' + b + ',' + Math.min(b, a + breaks);
            })()
        """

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
        // What was given and is not yet written, marked on its box, with a
        // line under the question's options.
        const val GIVEN_JS = """
            MARKS.forEach(function (m) {
              var s = document.querySelector('section.burl-question[data-burl-question="' + m.q + '"]');
              if (!s) return;
              var one = /\(/.test(s.querySelector('.burl-question-mark').textContent);
              s.querySelectorAll('li[data-burl-option]').forEach(function (li) {
                var mine = +li.dataset.burlOption === m.o;
                if (!mine && !(one && m.want)) return;
                var on = mine && m.want;
                li.classList.toggle('burl-question-chosen', on);
                li.querySelector('.burl-question-mark').textContent = one ? (on ? '(o)' : '( )') : (on ? '[x]' : '[ ]');
              });
              if (!s.querySelector('.burl-given')) {
                var p = document.createElement('p');
                p.className = 'burl-given';
                p.style.cssText = 'color:#9a5b00;font-weight:bold;font-size:0.85em';
                p.textContent = WORDS;
                s.appendChild(p);
              }
            });
        """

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
                              !li.classList.contains('burl-question-chosen'), s.dataset.burlWords || '');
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
    // M7 (REVIEW 1908 item 4b): each notebook keeps its own pages, so
    // another notebook can be read while one syncs (MidSync). The pages
    // showing are the open notebook's.
    private fun pagesFor(id: String) = File(cacheDir, "books/$id/pages")
    private fun readerFile(id: String) = File(cacheDir, "books/$id/reader")
    private val pagesDir: String get() = pagesFor(nb ?: "none").path
    // The notebook whose sync holds the engine, or null.
    private val syncingId: String? get() = if (SyncRunner.running) (SyncRunner.context as? SyncCtx)?.id else null
    // A sync is running and it is the showing notebook's (the chip says
    // "syncing" only then).
    private val syncingHere: Boolean get() = syncing && syncingId.let { it == null || it == nb }
    // While another notebook's sync holds the engine, the notebook showing
    // was drawn from its pages and is not open in libburl yet: this is the
    // syncing notebook's label, and answers and remarks wait. Null otherwise.
    // Process-wide (ReaderMemory), as `opened` is: an Activity made after a
    // rotation must not take writes the engine cannot do yet.
    private var readOnlyFor: String?
        get() = ReaderMemory.readOnlyFor
        set(v) { ReaderMemory.readOnlyFor = v }
    // The dir the picture viewer was made for: a switch makes a new one.
    private var pictureDir: String? = null
    // Whether libburl has the notebook open. Process-wide (ReaderMemory), as the
    // engine is: a new Activity after a rotation must know what the old one left.
    private var opened: Boolean
        get() = ReaderMemory.engineOpen
        set(v) { ReaderMemory.engineOpen = v }
    // The notebook whose copy the engine opened last; `opened` says it still is.
    private var openId: String? = null
    // The page the WebView is showing, as of its last navigation: the
    // bridge answers only while this is part of the published notebook.
    @Volatile private var pageUrl: String? = null
    // The page whose renderer died, for the gone page's "Try again".
    private var goneUrl: String? = null
    // Where the reader was when an answer redrew the page; -1 for none.
    // Without it the redraw jumped back to the top (seen on the S24).
    private var restoreScroll = -1
    // ROTATEROOT: the note and scroll the Activity before this one saved,
    // opened once in place of the index page; null when there was none.
    @Volatile private var resumeAt: ReadingPlace.Saved? = null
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
    private val syncLink = SyncLink()
    // The landed page, what to highlight on it once it loads, and the
    // "Opened from a link" strip, which goes when the reader leaves that page.
    private var landedPage: String? = null
    private var landingJs: String? = null
    private var stripView: View? = null
    private var pasteView: View? = null
    // DROID-IMAGE: the full-screen picture viewer over the page (Pictures.kt).
    private var pictureViewer: PictureViewer? = null
    // REVIEW 1588's chrome (DROID-SCREENS), as REVIEW 1908 item 1 changed it:
    // the bar's question mark, the sheet open over the page (one at a time),
    // the answers strip, and what shows at the foot above it: the snackbar
    // after a sync, or the banner when home did not answer.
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
        // Home accepted, but its statement does not name the machine that
        // answered (plan 2622, HK6c, F5c).
        @Volatile var notSigned = false
        @Volatile var pulled = false
    }
    @Volatile private var addPair: AddPair? = null
    // Why an add could not pair (a router's notebook until ROUTER-3, in
    // home's words), said once its pull is done.
    @Volatile private var addPairProblem: String? = null
    // Home's own words, read at an add's Connect, for the pick line
    // (REVIEW 2558 item 5). Null when Connect met no home key.
    @Volatile private var addHomeWords: String? = null
    private val ui by lazy { android.os.Handler(mainLooper) }
    // Where a press on a pill or a list row is going: the note whose sheet
    // comes up, the line it starts on, and which tab (REVIEW 3116). Null
    // once the sheet is asked for or the page has landed.
    private data class Aim(val sid: String, val line: String, val conflicts: Boolean)
    private var aim: Aim? = null
    private var conflictBox: FrameLayout? = null

    private var bellBox: FrameLayout? = null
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
    private var syncRemarks: Int
        get() = SyncRunner.remarks
        set(v) { SyncRunner.remarks = v }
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
        // Before M7 the one open notebook's pages were cache/pages; each
        // notebook now has its own (pagesFor), so the old ones go, off the
        // UI thread since they can be a notebook's attachments over again.
        File(cacheDir, "pages").takeIf { it.exists() }?.let { old -> Thread { old.deleteRecursively() }.start() }
        applicationContext.let { app -> Thread { HandedOut.sweep(app) }.start() }
        web = makeWeb()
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
            // then a sheet over the page, then the answers sheet back to its
            // strip (REVIEW 1908 item 1).
            val open = sheet
            val answers = answerStrip?.takeIf { !it.closed && it.stop == SheetGeometry.Stop.FULL }
            when {
                pictureViewer?.isOpen == true -> pictureViewer?.close()
                pasteView != null -> closeLinkBox()
                open != null && !open.closed -> open.close()
                answers != null -> answers.back()
                else -> back?.invoke() ?: finish()
            }
        }

        resumeAt = savedInstanceState?.let { b ->
            val notebook = b.getString(ReadingPlace.NOTEBOOK)
            val page = b.getString(ReadingPlace.PAGE)
            if (notebook != null && page != null) ReadingPlace.Saved(notebook, page, b.getInt(ReadingPlace.SCROLL)) else null
        }
        // A new Activity in place of one the system ended still has the
        // intent that started the first, link and all. That link was
        // followed then; following it again would leave the note the
        // reader went on to.
        pendingLink = if (savedInstanceState == null) BurlLink.parse(intent?.dataString) else null
        linkOutside = pendingLink != null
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
            savedLink()?.let { if (pendingLink == null) pendingLink = it }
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
        for (act in takeSyncActs(intent)) when (act) {
            is SyncEntryActs.Act.Again -> engine.execute { runOnUiThread { startSync() } }
            is SyncEntryActs.Act.Entry -> engine.execute { runOnUiThread { openEntry(act.at) } }
        }
    }

    // What `intent`'s two sync extras ask for, taken off it so the next
    // delivery does not read them again. They are acted on only when the
    // intent came through the non-exported alias (SyncEntryActs): this
    // Activity is exported, so another app can send them to it directly.
    private fun takeSyncActs(intent: Intent?): List<SyncEntryActs.Act> {
        intent ?: return emptyList()
        val acts = SyncEntryActs.acts(intent.component?.className,
            intent.getBooleanExtra(SyncJob.EXTRA_SYNC_AGAIN, false), intent.getLongExtra(SyncJob.EXTRA_ENTRY, 0L))
        intent.removeExtra(SyncJob.EXTRA_SYNC_AGAIN)
        intent.removeExtra(SyncJob.EXTRA_ENTRY)
        return acts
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

    // The page view. Made again when its renderer process dies (PageGone).
    private fun makeWeb(): PageWebView {
        val web = PageWebView(this, remarkable = { tree?.byPage(pageUrl) != null }, onRemark = ::remarkSelection)
        web.settings.javaScriptEnabled = true
        web.settings.allowFileAccess = true
        web.settings.allowContentAccess = false
        web.settings.blockNetworkLoads = true // NET-BLOCK
        web.addJavascriptInterface(Bridge(), "burl")
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val url = request.url.toString()
                if (url == PageGone.AGAIN || url == PageGone.INDEX) {
                    val again = PageGone.again(goneUrl, pagesDir).takeIf { url == PageGone.AGAIN }
                    view.loadUrl(again ?: PageUrl.of(File(pagesDir, "index.html").path))
                    return true
                }
                if (LinkPolicy.mayShow(url, pagesDir)) return false // NAV-POLICY
                val tapped = request.isForMainFrame && request.hasGesture()
                when (HandOver.route(url, pagesDir, tapped, pageUrl)) {
                    HandOver.Route.ATTACHED -> openAttached(url)
                    HandOver.Route.NOT_HERE -> Toast.makeText(this@MainActivity, HandOver.NOT_HERE, Toast.LENGTH_LONG).show()
                    else -> leave(url)
                }
                return true
            }

            // Unhandled, a dead renderer ends the app. Every view in the
            // app answers this: one that does not is enough.
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (view === web) pageDied(detail.didCrash()) else view.destroy()
                return true
            }

            override fun onPageStarted(view: WebView, url: String, favicon: android.graphics.Bitmap?) {
                pageUrl = url
                // A page's remarks are its own: until paintRemarks reads
                // the new page's, none are known (M7: it may be another
                // notebook's page, read before the engine has it open).
                remarkNote = null; pageLines = emptyList(); pageRemarks = emptyList()
                if (stripView != null && !samePage(url, landedPage)) dropStrip()
            }

            override fun onPageFinished(view: WebView, url: String) {
                pageUrl = url
                ReadingPlace.save(nb, url, pagesDir, 0)?.let {
                    if (prefs.getString(PageGone.KEY, null) == it.page) prefs.edit().remove(PageGone.KEY).apply()
                }
                paintCounts()
                if (samePage(url, landedPage)) aim = null
                view.evaluateJavascript(TAP_JS.replace("GENERATION", taps.newPage().toString()), null)
                view.evaluateJavascript(Pictures.CLICK_JS, null)
                paintRemarks()
                paintGivenPage()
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
        return web
    }

    // On the UI thread. The dead view can only be thrown away: a new one
    // takes its place and says so. The page is remembered, so that neither
    // a new Activity nor the next start walks into it again by itself.
    private fun pageDied(crashed: Boolean) {
        val url = pageUrl
        Log.w(TAG, "page view gone (crashed=$crashed) on $url")
        ReadingPlace.save(nb, url, pagesDir, 0)?.let {
            goneUrl = url
            prefs.edit().putString(PageGone.KEY, it.page).commit()
        }
        val dead = web
        val holder = dead.parent as? ViewGroup
        val at = holder?.indexOfChild(dead) ?: -1
        val params = dead.layoutParams
        holder?.removeView(dead)
        dead.destroy()
        web = makeWeb()
        pageGestures()
        holder?.addView(web, at, params)
        pageUrl = null
        restoreScroll = -1
        landingJs = null
        remarkNote = null; pageLines = emptyList(); pageRemarks = emptyList()
        if (stripView != null) dropStrip()
        taps.newPage()
        web.loadDataWithBaseURL(null, PageGone.html(), "text/html", "utf-8", null)
    }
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

    // A burl link while the app is running (launchMode singleTask), or a
    // second one. Routed now if the copy is open, or once it is.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // SLEEP-2: "Sync again" on the notification of a sync Android stopped.
        for (act in takeSyncActs(intent)) when (act) {
            is SyncEntryActs.Act.Again -> startSync()
            is SyncEntryActs.Act.Entry -> openEntry(act.at)
        }
        val link = BurlLink.parse(intent.dataString) ?: return
        Log.i(TAG, "link from another app: ${link.address}")
        // Queued behind any open in progress, so tree says whether a copy loaded.
        engine.execute { linkOutside = true; routeOrSearch(link) }
    }

    private fun showScreen(view: View, onBack: (() -> Unit)?) {
        // The WebView is kept across screens. Detach it from the screen it
        // was on, unless `view` is the screen that now holds it: detaching
        // it unconditionally emptied the notebook screen (seen on the S24).
        var at = web.parent
        while (at != null && at !== view) at = at.parent
        if (at == null) (web.parent as? ViewGroup)?.removeView(web)
        root.removeAllViews()
        // The paste box went with the rest. Forget it too: a stale pasteView
        // made every later openLinkBox return at once, so the link row did
        // nothing (seen on the S24, 2026-11-27; read, not reproduced).
        pasteView = null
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
        // An add from a link's look keeps the row it was tapped on: its
        // address, its key, and the words for a computer never met.
        val found = linkAdd?.takeIf { adding && purpose !is Purpose.Sync }
        // Back leaves an add (DROID-MULTI) as it leaves a sync: to the
        // notebook open before, or to first run.
        val leave = { if (found != null) cancelAdd { startLook(found.link) }
                      else if (adding) cancelAdd() else if (copyFile().exists()) showNotebook() else firstRun() }
        // c6 (REVIEW 1685): the problem in words that name the fix.
        val said = problem?.let { SyncWords.connectProblem(it, prefs.getString("home", null), address()) }
        val warning = found?.takeIf { !it.met }?.row?.let {
            val machine = it.machine.ifEmpty { it.title }
            LinkWords.notMet(machine) to LinkWords.onlyItsCode(machine)
        }
        showScreen(screens.connect(address(), purpose, said,
            back = leave,
            onConnect = { addr, code ->
                // Titles go to the home whose word matched, whatever the field says.
                if (purpose !is Purpose.Titles) prefs.edit().putString("address", addr).apply()
                localNetwork.beforeConnect {
                    when (purpose) {
                        is Purpose.Offer ->
                            if (found != null) offer(addr, code, "Add ${found.row.title}") else offer(addr, code)
                        is Purpose.Pull -> pull(addr, code, purpose.note)
                        is Purpose.Sync -> sync(addr, code, purpose.note)
                        is Purpose.Titles -> titlesAfterCheck(purpose.address, code)
                    }
                }
            }, from = found?.row, warning = warning), leave)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == LocalNetwork.REQUEST) localNetwork.answered()
        if (requestCode == NOTIFY_REQUEST) notifyAsk.answered()
    }

    private fun busy(words: String) = showScreen(screens.screen(screens.bar("burl", null, null),
        screens.text(words, 15f, Palette.MUTED, gravity = Gravity.CENTER).apply { setPadding(0, screens.dp(120), 0, 0) },
        null), null)

    // `bar` is the connect screen's title, which the add's check keeps.
    private fun offer(addr: String, code: String, bar: String = "Connect to home") {
        busy("Asking home what it holds…")
        keptAdd = null // a code add pulls with the code (o4's is offerKept)
        engine.execute {
            addHomeWords = null
            val gate = if (adding) connectForAdd(addr, code) else AddGate.Pull
            if (gate is AddGate.Stop) { runOnUiThread { connect(Purpose.Offer, gate.said) }; return@execute }
            // REVIEW 2611 N1b (Paul: "Read titles after the word matches"):
            // with a word to check, titles wait for it (`titlesAfterCheck`).
            if (!KeyWords.titlesAtConnect(gate.next)) { runOnUiThread { addCheck(addr, code, bar, gate as AddGate.Check) }; return@execute }
            val answer = Engine.offer(baseUrl(addr), code, applicationInfo.dataDir, foundKey(), foundHint())
            Log.i(TAG, "offer $addr: ${answer.take(80)}")
            runOnUiThread {
                if (!answer.startsWith("ok:")) { connect(Purpose.Offer, answer.removePrefix("error:")); return@runOnUiThread }
                offerPick(addr, code, Offer.parse(answer.removePrefix("ok:")).withHomeWords(addHomeWords))
            }
        }
    }

    // Home's titles, once its word matched. A code home no longer takes
    // comes back as its 401, "a current code is required", which the code
    // screen words as "The code changed: type the one <home> shows now."
    // (SyncWords), and the code typed there reads the titles again; a home
    // not showing a code says so in its own sentence.
    private fun titlesAfterCheck(addr: String, code: String) {
        busy("Asking home what it holds…")
        engine.execute {
            val answer = Engine.offer(baseUrl(addr), code, applicationInfo.dataDir, foundKey(), foundHint())
            Log.i(TAG, "titles $addr: ${answer.take(80)}")
            runOnUiThread {
                if (!answer.startsWith("ok:")) { connect(Purpose.Titles(addr), answer.removePrefix("error:")); return@runOnUiThread }
                offerPick(addr, code, Offer.parse(answer.removePrefix("ok:")).withHomeWords(addHomeWords))
            }
        }
    }

    private fun offerPick(addr: String, code: String, offered: Offer) {
        // What the chip calls home (Paul, 2026-11-19: "Home sends its name").
        prefs.edit().putString("home", offered.name).apply()
        pick(addr, code, offered)
    }

    // What an add does after Connect (PF11): pull, check a word of home's
    // first, or stop with nothing pulled and `said` above the code.
    private sealed class AddGate(val next: KeyWords.AddNext) {
        object Pull : AddGate(KeyWords.AddNext.PULL)
        class Stop(val said: String) : AddGate(KeyWords.AddNext.STOP)
        class Check(val home: String, val homeWords: String, val position: Int, val key: PhoneKey, val name: String,
                    val dir: String) : AddGate(KeyWords.AddNext.CHECK)
    }

    // On the engine thread: an add's Connect (ONECODE, o1 on REVIEW 1672).
    // The pairing this phone keeps for that notebook is bound to the new one
    // (F2 = A), with nothing to Accept; a phone with no key (k9) asks
    // nothing; a home that cannot pair at all is pulled from unpaired, as
    // before. Otherwise one of home's words is checked before the pick
    // (PF11, REVIEW 2558 item 9), and a home that shows none to check, or a
    // Connect that fails, stops the add with nothing pulled.
    private fun connectForAdd(addr: String, code: String): AddGate {
        addPair = null
        addPairProblem = null
        val key = if (appPrefs.getString("nokey", null) != null) null else (loadKey() as? PhoneKey.Loaded.Ok)?.key
        val name = deviceName()
        val answer = Engine.connect(baseUrl(addr), code, applicationInfo.dataDir, store, pairDir(), key, key?.publicKey, key?.let { name },
            foundKey(), foundHint())
        Log.i(TAG, "connect $addr: ${answer.take(200)}")
        if (!answer.startsWith("ok:")) return if (key != null) AddGate.Stop(answer.removePrefix("error:")) else AddGate.Pull
        val o = org.json.JSONObject(answer.removePrefix("ok:"))
        if (!o.isNull("home")) addHomeWords = o.getString("words")
        fun text(field: String) = if (o.isNull(field)) null else o.getString(field)
        val kept = o.getBoolean("kept")
        val problem = text("problem")
        val stop = text("stop")
        val check = if (o.isNull("check")) null else o.getInt("check")
        return when (KeyWords.addNext(kept, key != null, check, problem, stop)) {
            KeyWords.AddNext.PULL -> {
                // A home that cannot pair says why, once the add is pulled.
                if (problem != null) addPairProblem = problem
                else if (kept) Log.i(TAG, "connect: this phone keeps a pairing for that notebook: ${Engine.bindKept(pairDir())}")
                AddGate.Pull
            }
            KeyWords.AddNext.STOP -> AddGate.Stop(stop ?: KeyWords.checkStopped(text("home") ?: "home", add = true))
            KeyWords.AddNext.CHECK -> AddGate.Check(o.getString("home"), o.getString("words"), check!!, key!!, name, pairDir())
        }
    }

    // f2r's check, straight after Connect. The titles, the pick and the
    // request wait for the word; a wrong word stops the add with nothing pulled.
    private fun addCheck(addr: String, code: String, bar: String, gate: AddGate.Check) {
        showScreen(keyScreens.check(bar, gate.home, KeyWords.checkLead(gate.home, baseUrl(addr)), gate.position,
            KeyWords.ADD_CHECK_NOTE, back = { connect(Purpose.Offer, null) },
            onContinue = { word ->
                busy("Asking home what it holds…")
                engine.execute {
                    val answer = Engine.pairSend(word, gate.key, gate.key.publicKey, gate.name)
                    Log.i(TAG, "add pair send $addr: ${answer.take(120)}")
                    val sent = KeyWords.afterSend(answer)
                    if (!KeyWords.addGoesOn(sent)) {
                        // A wrong word, or a request that did not go: the add
                        // stops on the code screen with nothing pinned or
                        // pulled, and says why (plan 2622, HK6c, Q2).
                        val said = if (sent == KeyWords.Sent.WRONG_WORD) KeyWords.checkStopped(gate.home, add = true)
                            else answer.removePrefix("error:")
                        runOnUiThread { connect(Purpose.Offer, said) }
                        return@execute
                    }
                    val p = AddPair(gate.home, gate.homeWords, me(gate.key).second, gate.dir, gate.key, gate.name,
                        System.currentTimeMillis())
                    addPair = p
                    runOnUiThread { pollAddPair(p); titlesAfterCheck(addr, code) }
                }
            })) { connect(Purpose.Offer, null) }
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
                    KeyWords.Next.NOT_SIGNED -> { p.state = MobileViews.PairTone.ENDED; p.notSigned = true }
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
            MobileViews.PairTone.ENDED ->
                if (p.notSigned) KeyWords.NOT_SIGNED_TITLE to KeyWords.notSignedLine(p.home)
                else KeyWords.notAccepted(p.refused) to "Pairing needs a fresh code now"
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
        val found = linkAdd?.takeIf { adding }
        found?.offered = offered
        val part = found?.let { f -> LinkPart.chosen(offered.titles.associate { it.id to it.parent }, f.link.note) }
        showScreen(screens.pick(host, offered, part ?: prefs.getString("note", null),
            back = { connect(Purpose.Offer, null) },
            onPull = { id ->
                prefs.edit().putString("label", offered.label(id)).apply()
                pull(addr, code, id)
            }, top = if (adding) newPairSlot() else null, linked = found?.link?.note, holds = part),
            { connect(Purpose.Offer, null) })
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
                Engine.pullKept(baseUrl(addr), note, target.path, applicationInfo.dataDir, kept, kept.publicKey, deviceName(), pullProgress, foundHint())
            else Engine.pull(baseUrl(addr), code, note, target.path, applicationInfo.dataDir, pullProgress,
                foundKey(), foundHint())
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
            val found = linkAdd?.takeIf { added }
            var elsewhere: (() -> Unit)? = null
            if (found != null) {
                linkAdd = null
                dropPending()
                val offered = found.offered
                val parents = offered?.titles?.associate { it.id to it.parent }.orEmpty()
                val holder = LinkPart.chosen(parents, found.link.note)
                if (offered == null || holder == null || LinkPart.holds(parents, note, found.link.note)) {
                    linkOutside = false
                    pendingLink = found.link
                } else elsewhere = {
                    showElsewhere(found.link, offered.byId[note]?.title ?: note,
                        found.row.machine.ifEmpty { found.row.title }, offered.label(holder))
                }
            }
            if (kept != null) {
                Log.i(TAG, "pull: the kept pairing binds the new notebook: ${Engine.bindKept(pairDir())}")
                keptAdd = null
            }
            openNotebook()
            if (added) afterAdd(addr, code, note)
            elsewhere?.let { runOnUiThread(it) }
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
    // that fails pulled nothing, and its answers wait unless they went first.
    //
    // REVIEW 1588 §6 B: the page stays showing and readable while it runs,
    // with a strip under the bar saying the step, how far the pull is, and
    // Cancel. The answers waiting are counted first, so the strip can say
    // what it sends before the pull reports anything.
    private fun sync(addr: String, code: String, note: String) = notifyAsk.beforeSync { startSync(addr, code, note) }

    private fun startSync(addr: String, code: String, note: String) {
        clearFoot()
        if (!SyncRunner.begin(SyncCtx(tree, note, addr, signed = false, id = nb))) return
        keepAlive(note)
        showNotebook()
        SyncRunner.run(engine) {
            syncWaiting = SyncOutcome.count(Engine.pending(copyFile().path)).coerceAtLeast(0)
            syncRemarks = SyncOutcome.count(Engine.remarksWaiting(copyFile().path)).coerceAtLeast(0)
            runOnUiThread { paintSync() }
            loggedAt = 0L
            val answer = Engine.sync(baseUrl(addr), code, note, pullProgress)
            Log.i(TAG, "sync $note with $addr: $answer")
            answer
        }
    }

    // SLEEP-2: ask Android to keep the process alive for the sync that has
    // just begun, and name the notebook in its notification.
    private fun keepAlive(note: String, id: String = nb ?: "none") {
        val p = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE)
        val address = baseUrl(p.getString("address", "") ?: "")
        SyncRunner.label = p.getString("label", null) ?: note
        SyncRunner.logFile = logFile(id)
        SyncRunner.home = CopyAge.homeName(p.getString("home", null), address)
        SyncRunner.address = address
        if (!SyncJob.schedule(this)) Log.w(TAG, "sync job not scheduled: the sync ends with the app")
    }

    // --- M8 (Paul, REVIEW 1908 item 4; frame p8): syncs wait their turn ---

    private val queue get() = ReaderMemory.queue

    // Asks for a sync of notebook `id`. One runs at a time and the rest
    // wait in line (SyncQueue). A notebook that is not paired syncs with a
    // code typed on its own screens, so it is opened and asked there, and
    // only when nothing is running.
    private fun requestSync(id: String) {
        // A sync started before the line knew of it (a code sync) holds the
        // engine all the same: it is the one running.
        syncingId?.let { if (queue.running == null) queue.add(it) }
        val label = book(id).label
        if (pairingOf(id) != Notebooks.Pairing.PAIRED) {
            if (syncing) {
                val now = syncingId?.let { book(it).label } ?: ""
                showFoot(views.snackbar(SyncQueue.codeWaits(label, now), "", null), hideAfterMs = 6_000)
                return
            }
            if (id == nb) startSync() else { switchTo(id); engine.execute { runOnUiThread { if (nb == id) startSync() } } }
            return
        }
        when (val added = queue.add(id)) {
            SyncQueue.Added.Runs -> runQueued(id)
            is SyncQueue.Added.Waits -> {
                val now = queue.running?.let { book(it).label } ?: ""
                if (root.getChildAt(0) === listFrame) showNotebooks()
                else showFoot(views.snackbar(SyncQueue.queued(label, added.place, now), "", null), hideAfterMs = 4_000)
            }
            SyncQueue.Added.Already -> {}
        }
    }

    // p8's Sync all: every paired notebook in list order; the others are
    // named, since each asks for a code on its own screen.
    private fun syncAll() {
        val (go, skip) = SyncQueue.syncAll(books.ids) { pairingOf(it) == Notebooks.Pairing.PAIRED }
        go.forEach { requestSync(it) }
        if (skip.isNotEmpty()) showFoot(views.snackbar(SyncQueue.skipped(skip.map { book(it).label }), "", null), hideAfterMs = 8_000)
        if (root.getChildAt(0) === listFrame) showNotebooks()
    }

    private fun cancelQueued(id: String) {
        queue.cancel(id)
        if (root.getChildAt(0) === listFrame) showNotebooks()
    }

    // On the UI thread: `id` is first in line. The notebook showing syncs
    // as its chip does; another is synced with the engine on its copy.
    private fun runQueued(id: String) {
        val p = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE)
        val note = p.getString("note", null)
        if (note == null) { nextQueued(); return }
        engine.execute {
            val loaded = loadKey()
            runOnUiThread {
                if (loaded !is PhoneKey.Loaded.Ok) {
                    showFoot(views.snackbar(MidSync.notSyncedElsewhere(book(id).label),
                        (loaded as? PhoneKey.Loaded.Refused)?.reason ?: "", null), hideAfterMs = 8_000)
                    nextQueued(); return@runOnUiThread
                }
                if (id == nb && readOnlyFor == null) { signedSync(note, loaded.key); return@runOnUiThread }
                syncOther(id, note, loaded.key)
            }
        }
    }

    // On the UI thread: syncs notebook `id`, not the one showing. The engine
    // closes the one showing, opens `id`, syncs it, and finishElsewhere
    // opens the one showing again; meanwhile it is read-only (M7).
    private fun syncOther(id: String, note: String, key: PhoneKey) = notifyAsk.beforeSync {
        val p = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE)
        val before = MidSync.read(readerFile(id).takeIf { it.exists() }?.readText())
            ?.let { r -> runCatching { Drawer.parse(r.tree) }.getOrNull() }
        if (!SyncRunner.begin(SyncCtx(before, note, baseUrl(p.getString("address", "") ?: ""), signed = true, id = id))) return@beforeSync
        keepAlive(note, id)
        // The notebook showing is read-only while another one's sync holds
        // the engine; syncing the one showing ends as its chip's sync does.
        readOnlyFor = if (nb != null && nb != id) book(id).label else null
        when (root.getChildAt(0)) {
            notebookFrame -> showNotebook()
            listFrame -> showNotebooks()
        }
        val name = deviceName()
        SyncRunner.run(engine) {
            if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            val opening = Engine.open(copyFile(id).path, Build.MODEL, applicationInfo.dataDir)
            Log.i(TAG, "open $id to sync it: $opening")
            if (!opening.startsWith("ok:")) return@run opening
            opened = true
            nowOpen(id)
            writeGiven(id)
            syncWaiting = SyncOutcome.count(Engine.pending(copyFile(id).path)).coerceAtLeast(0)
            syncRemarks = SyncOutcome.count(Engine.remarksWaiting(copyFile(id).path)).coerceAtLeast(0)
            runOnUiThread { paintSync() }
            loggedAt = 0L
            val answer = Engine.syncSigned(store, pairDir(id), note, pullProgress, key, key.publicKey, name)
            Log.i(TAG, "signed sync of $id: ${answer.take(160)}")
            answer
        }
    }

    // On any thread: the running sync ended; the next in line runs.
    private fun nextQueued() {
        val next = queue.finished() ?: return
        runOnUiThread { runQueued(next) }
    }

    // SLEEP-1: how a sync ended, on the engine thread, told to whichever
    // Activity is attached, which is not always the one that started it.
    // M8: then the next sync in line runs.
    override fun syncDone(outcome: SyncRunner.Outcome) {
        finishSync(outcome)
        (outcome.context as? SyncCtx)?.let { ctx ->
            (ctx.id ?: nb)?.let { compaction.synced(it, outcome.answer.startsWith("ok:")) }
        }
        if (!SyncRunner.running) nextQueued()
        // Plan 247 slice B2: the line has ended (nextQueued started nothing),
        // so the copies it grew are compacted, never ahead of a waiting sync.
        if (!SyncRunner.running && queue.running == null) runOnUiThread {
            compactEach(compaction.lineEnded(syncing = SyncRunner.running, inFront = pagesInFront()))
        }
    }

    private val compaction get() = ReaderMemory.compaction

    // The notebook whose pages the person is looking at, or null on
    // Notebooks or with the app off the screen. On the UI thread.
    private fun pagesInFront(): String? =
        if (SyncRunner.visible && root.getChildAt(0).let { it != null && it === notebookFrame }) nb else null

    // Compacts each copy in `ids`, one engine task each, so that a sync asked
    // for meanwhile runs before the rest; those it overtook stay due. Each
    // logs its outcome and wall time, which the device run reads.
    private fun compactEach(ids: List<String>) {
        for (id in ids) engine.execute {
            if (SyncRunner.running || queue.running != null) { compaction.again(id); return@execute }
            val file = copyFile(id)
            if (!file.exists()) return@execute
            val started = System.nanoTime()
            val said = Engine.compactAt(file.path)
            Log.i(TAG, "compact $id: $said (${(System.nanoTime() - started) / 1_000_000} ms)")
            if (said.startsWith("ok:") && said.contains("not compacted")) compaction.again(id)
        }
    }

    private fun finishSync(outcome: SyncRunner.Outcome) {
        val ctx = outcome.context as? SyncCtx ?: return
        if (ctx.id != null && ctx.id != nb) { finishElsewhere(ctx, outcome); return }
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
            runOnUiThread { showNotebook(); showStopped(name, pending, SyncOutcome.sentIn(answer)) }
            return
        }
        if (answer.startsWith("ok:")) prefs.edit().putBoolean("stopped", false).apply()
        onSyncOutcome(SyncOutcome.parse(answer, pending), ctx.note, ctx.addr, outcome.seconds, signed = true, outcome = outcome)
    }

    // M7, on the engine thread: a sync ended while another notebook showed.
    // It is finished for its own notebook: its log, its age and stopped
    // state, its waiting counts, and, when it worked, its pages and reader
    // file, published from the copy the sync left open (the open queued
    // behind the sync comes next). The screen showing only loses its strip,
    // or, on Notebooks, redraws the cards, and a snackbar says how it went.
    private fun finishElsewhere(ctx: SyncCtx, outcome: SyncRunner.Outcome) {
        val id = ctx.id ?: return
        val answer = outcome.answer
        val p = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE)
        val n = book(id)
        val stopped = ctx.signed && KeyWords.stopped(answer)
        val pending = if (answer.startsWith("ok:")) 0 else SyncOutcome.count(Engine.pending(copyFile(id).path))
        val o = SyncOutcome.parse(answer, pending)
        syncing = false
        val at = System.currentTimeMillis()
        var changes: List<SyncWords.Change> = emptyList()
        if (o.ok && !stopped) {
            p.edit().putLong("synced", at).putBoolean("stopped", false).apply()
            val held = Engine.held()
            val rows = Engine.tree()
            val index = publishPages(id, held, rows)
            Log.i(TAG, "sync of $id ended while ${nb} showed; publish: ${index.take(120)}")
            val after = if (rows.startsWith("ok:")) Drawer.parse(rows.removePrefix("ok:")).rows else emptyList()
            changes = SyncWords.changed(ctx.treeBefore?.rows ?: emptyList(), after)
        } else if (stopped) p.edit().putBoolean("stopped", true).apply()
        if (!outcome.logged) {
            val entry = SyncLog.entryFor(at, o, if (o.ok) changes.map { SyncLog.Change(it.sid, it.title, it.kind.name.lowercase()) } else null,
                n.home, ctx.addr, outcome.seconds, SyncRunner.visible, null, SyncRunner.stoppedBySystem)
            if (SyncLog.append(logFile(id), entry)) SyncRunner.lastEntryAt = entry.at
            outcome.logged = true
        }
        // Phone outcomes review item 2: the card says a stopped sync was
        // stopped. Set before the list redraws below, which reads it.
        val mark = Notebooks.mark(o.ok, SyncWords.cancelled(o.problem), SyncRunner.stoppedBySystem)
        val canceled = mark == Notebooks.Mark.CANCELED
        p.edit().putBoolean("canceled", canceled).putBoolean("failed", mark == Notebooks.Mark.FAILED).apply()
        refreshWaiting(id)
        reopenShowing()
        runOnUiThread {
            when (root.getChildAt(0)) {
                notebookFrame -> { showNotebook(); paintRemarks() }
                listFrame -> showNotebooks()
            }
            if (o.ok && !stopped) {
                val (line, more) = SyncWords.snackLines(o.sentAnswers, o.conflicts, changes.size, o.trust.size)
                showOutcome(OutcomeSummary.synced(id, n.label, o.sentAnswers, o.conflicts, changes.size),
                    views.snackbar(MidSync.syncedElsewhere(n.label), line, null, more), 8_000)
            } else if (canceled) {
                val line = SyncWords.refusalBanner(o.refusal, o.problem, n.home, ctx.addr, outcome.seconds, o.pending, sent = o.sent).line
                showOutcome(OutcomeSummary.unfinished(id, n.label, o.problem, n.home, MidSync.canceledSync(n.label), line),
                    views.snackbar(MidSync.canceledSync(n.label), line, null), 8_000)
            } else {
                val line = SyncWords.problemLine(o.problem, n.home)
                showOutcome(OutcomeSummary.unfinished(id, n.label, o.problem, n.home, "did not sync", line),
                    views.snackbar(MidSync.notSyncedElsewhere(n.label), line, null), 8_000)
            }
        }
    }

    // On the engine thread, after another notebook's sync: the engine goes
    // back to the notebook showing, which can be written in again. (M7's
    // open queued behind the sync may follow and open it once more.)
    private fun reopenShowing() {
        val showing = nb ?: return
        if (!copyFile(showing).exists()) return
        if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
        val opening = Engine.open(copyFile(showing).path, Build.MODEL, applicationInfo.dataDir)
        Log.i(TAG, "open $showing again after another notebook's sync: $opening")
        if (!opening.startsWith("ok:")) return
        opened = true
        nowOpen(showing)
        writeGiven(showing)
        readPaired(showing)
        republish(showing)
        readOnlyFor = null
    }

    // On the engine thread, after an open that showed nothing new: publish
    // `id`'s pages again, so the engine knows where they are. An answer or
    // a remark writes its page there, and without a publish in this open
    // the engine refuses it ("nothing is published yet", seen on the S24,
    // run (e)). The WebView keeps the page it has.
    private fun republish(id: String) {
        val held = Engine.held()
        val rows = Engine.tree()
        val index = publishPages(id, held, rows)
        Log.i(TAG, "republish $id: ${index.take(120)}")
    }

    // The running card's words on Notebooks (p8), repainted with the strip.
    private var runningCardWords: android.widget.TextView? = null

    // How far the running sync is, in the strip's MB words; null before it reports.
    private fun syncProgress(): String? {
        val got = syncGot
        val sent = syncSent
        return when {
            got != null -> if (syncTotal > 0) "${SyncWords.mb(got)} of ${SyncWords.mb(syncTotal)} MB" else "${SyncWords.mb(got)} MB"
            sent != null -> "sending ${SyncWords.mb(sent)} of ${SyncWords.mb(syncSendTotal)} MB"
            else -> null
        }
    }

    // The strip's words and bar, and the chip's "syncing…".
    private fun paintSync() {
        runningCardWords?.takeIf { it.isAttachedToWindow }?.text = SyncQueue.running(syncProgress())
        val st = syncStrip ?: return
        val sent = syncSent
        // p9: on another notebook the strip names the one syncing.
        val named = { words: String -> syncingId?.takeIf { it != nb }?.let { MidSync.stripName(book(it).label, words) } ?: words }
        if (syncGot == null && sent != null) {
            views.paintStrip(st, named(SyncWords.stripWith(SyncWords.sending(syncWaiting, sent, syncSendTotal, syncRemarks), notifyAsk.allowed())),
                SyncWords.fraction(sent, syncSendTotal))
            return
        }
        views.paintStrip(st, named(SyncWords.stripWith(SyncWords.strip(syncWaiting, syncGot, syncTotal, syncRemarks), notifyAsk.allowed())),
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
                SyncWords.refusalBanner(o.refusal, o.problem, homeName, addr, seconds, o.pending, v1 = pairedV1, sent = o.sent) else null
            record(outcome, SyncLog.entryFor(at, o, null, homeName, addr, seconds, SyncRunner.visible, banner, SyncRunner.stoppedBySystem))
            // Only a code to type again keeps the link: that sync is still asked for.
            if (signed || SyncWords.unreachable(o.problem) || SyncWords.cancelled(o.problem)) syncLink.drop()
            // Phone outcomes review item 2: the card says a stopped sync was stopped.
            val mark = Notebooks.mark(false, SyncWords.cancelled(o.problem), SyncRunner.stoppedBySystem)
            val canceled = mark == Notebooks.Mark.CANCELED
            prefs.edit().putBoolean("canceled", canceled).putBoolean("failed", mark == Notebooks.Mark.FAILED).apply()
            runOnUiThread {
                // Item 2: Stop on the open notebook's card on Notebooks keeps
                // Notebooks, with the drawn snackbar; it used to jump to the
                // notebook's page (seen on the S24, run (f)).
                val onList = root.getChildAt(0).let { it != null && it === listFrame }
                if (canceled && banner != null && onList) {
                    showNotebooks()
                    val label = openLabel()
                    showOutcome(OutcomeSummary.unfinished(nb ?: "none", label, o.problem, homeName, MidSync.canceledSync(label), banner.line),
                        views.snackbar(MidSync.canceledSync(label), banner.line, null), 8_000, listFrame)
                    return@runOnUiThread
                }
                // Device run (g), (a), the coordinator's ruling (2): any other
                // failure of a sync started on Notebooks stays there too, said
                // as another notebook's failure is ("Trips did not sync" and
                // its line, no actions); Try again is the card's Sync. On the
                // notebook's page the banner with its actions stays as it was.
                // A stop by Android keeps its own notice, below.
                if (banner != null && onList && !SyncWords.cancelled(o.problem)) {
                    showNotebooks()
                    val label = openLabel()
                    val line = SyncWords.problemLine(o.problem, homeName)
                    showOutcome(OutcomeSummary.unfinished(nb ?: "none", label, o.problem, homeName, "did not sync", line),
                        views.snackbar(MidSync.notSyncedElsewhere(label), line, null), 8_000, listFrame)
                    return@runOnUiThread
                }
                showNotebook()
                if (signed || SyncWords.unreachable(o.problem) || SyncWords.cancelled(o.problem)) showRefusal(o, note, addr, seconds)
                else {
                    val waiting = when (o.pending) {
                        0 -> ""
                        1 -> " 1 answer waits on this phone."
                        -1 -> " Your answers wait on this phone."
                        else -> " ${o.pending} answers wait on this phone."
                    }
                    val reached = SyncWords.reached(homeName, o.sent)
                    connect(Purpose.Sync(note), if (reached == null) "Nothing was sent: ${(o.problem ?: "").trimEnd('.')}.$waiting" else "${(o.problem ?: "").trimEnd('.')}. $reached$waiting")
                }
            }
            return
        }
        markSynced()
        // M8: on Notebooks (Sync all, a card's Sync) the list stays and
        // redraws; it used to jump to the notebook (seen on the S24, run (e)).
        val onList = root.getChildAt(0).let { it != null && it === listFrame }
        publishAndShow(show = !onList)
        // The link a person synced for: its page when the sync brought the note,
        // else the screen that says it is not on this phone.
        val asked = syncLink.take(nb ?: "none", System.currentTimeMillis())
        if (asked != null && !onList) route(asked, afterSync = true)
        if (onList) runOnUiThread { showNotebooks() }
        val before = treeBefore?.rows ?: emptyList()
        val changes = SyncWords.changed(before, tree?.rows ?: emptyList())
        record(outcome, SyncLog.entryFor(at, o, changes.map { SyncLog.Change(it.sid, it.title, it.kind.name.lowercase()) },
            homeName, addr, seconds, SyncRunner.visible))
        val clock = java.time.format.DateTimeFormatter.ofPattern("HH:mm").format(java.time.LocalTime.now())
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val (line, more) = SyncWords.snackLines(o.sentAnswers, o.conflicts, changes.size, o.trust.size)
        runOnUiThread {
            showOutcome(OutcomeSummary.synced(nb ?: "none", openLabel(), o.sentAnswers, o.conflicts, changes.size),
                views.snackbar(SyncWords.snackTitle(home, clock), line,
                    if (changes.isEmpty() && o.trust.isEmpty() && !o.trustUnread) null else { { openEntry(at) } },
                    more).also { entryNotice = at to it },
                8_000, frame = when {
                    onList -> listFrame
                    // The not-here screen is up, so the notice goes over it.
                    asked != null && root.getChildAt(0) !== notebookFrame -> root
                    else -> notebookFrame
                })
        }
    }

    // The open notebook's name, as its card and the summary's rows say it.
    private fun openLabel(): String = nb?.let { book(it).label } ?: prefs.getString("label", null) ?: "burl"

    // The banner at the foot for a sync that failed: unreachable
    // (6-sync.png C) or refused (b3-refused-after), as SyncWords says.
    private fun showRefusal(o: SyncOutcome, note: String, addr: String, seconds: Long) {
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val b = SyncWords.refusalBanner(o.refusal, o.problem, home, addr, seconds, o.pending, v1 = pairedV1, label = nb?.let { book(it).label }, sent = o.sent)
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
        showOutcome(OutcomeSummary.unfinished(nb ?: "none", openLabel(), o.problem, home, b.title, b.line),
            views.banner(b.title, b.line, onAction, onWhy, onClose = { clearFoot() }, onChange = onChange,
                whyLabel = SyncWords.whyLabel(b.why), actionLabel = SyncWords.actLabel(b.act)), SyncWords.BANNER_HIDE_MS)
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
    private fun markSynced() = prefs.edit().putLong("synced", System.currentTimeMillis()).putBoolean("canceled", false).putBoolean("failed", false).apply()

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
        beginAdd()
        showFound()
    }

    private fun beginAdd() {
        linkAdd = null
        closeDrawer()
        if (!adding) {
            addingFrom = nb
            adding = true
            val id = Notebooks.nextId(books)
            // Whatever an add that never finished left under this id goes.
            nbDir(id).deleteRecursively(); pagesFor(id).parentFile?.deleteRecursively()
            deleteSharedPreferences(Notebooks.prefsName(id))
            nb = id
        }
    }

    // Leaving an add before its pull worked: back to the notebook open
    // before, or to first run when there was none.
    // `then` runs in place of the screen the add was started from.
    private fun cancelAdd(then: (() -> Unit)? = null) {
        linkAdd = null
        dropPending()
        stopBrowse()
        if (!adding) return
        val id = nb
        adding = false
        nb = addingFrom
        addingFrom = null
        engine.execute {
            if (id != null && id !in books.ids) { nbDir(id).deleteRecursively(); pagesFor(id).parentFile?.deleteRecursively(); deleteSharedPreferences(Notebooks.prefsName(id)) }
            if (then != null) { runOnUiThread { then() }; return@execute }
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

    // --- LINKHOME part 6 (REVIEW 3020): a link whose notebook is not on
    // this phone. The computers on this network that say they serve it, and
    // an add from the one tapped. Nothing is connected to before that tap.

    // The add under way from such a look, or null. `offered` is what the
    // computer listed, once it has.
    private class LinkAdd(val link: BurlLink, val row: Found.Row, val met: Boolean) {
        var offered: Offer? = null
    }

    @Volatile private var linkAdd: LinkAdd? = null

    // The link waiting to be routed came from outside burl: the network is
    // asked nothing until a tap on burl's own screen.
    @Volatile private var linkOutside = false

    private fun foundKey() = linkAdd?.row?.key ?: ""
    private fun foundHint() = linkAdd?.link?.notebook ?: ""

    // On the engine thread.
    private fun notebookOf(id: String) = Engine.notebookOf(copyFile(id).path).removePrefix("ok:")

    // On the engine thread. True when the link names a notebook that no copy
    // here is, and the look, or the screen that offers it, takes the place
    // of what is said today.
    private fun lookFor(link: BurlLink): Boolean {
        if (Found.subtype(link.notebook) == null) return false
        if (LinkSearch.named(books.ids, link.notebook) { notebookOf(it) } != null) return false
        val outside = linkOutside
        runOnUiThread { if (outside) offerLook(link) else startLook(link) }
        return true
    }

    private fun hasCopy() = books.ids.isNotEmpty() && copyFile().exists()

    private fun leaveLook() {
        stopBrowse()
        if (hasCopy()) { showNotebook(); openDrawer() } else firstRun()
    }

    // The bar, and the button that leaves: the tree's, or on a phone with no
    // notebook the way to add one by hand.
    private fun lookBar(): View {
        if (!hasCopy()) return screens.bar("burl", null, null)
        val (words, ok) = chipWords()
        return screens.bar("burl", null, screens.chip(words, ok), onMenu = { leaveLook() })
    }

    private fun leavePill() =
        if (hasCopy()) LinkScreens.Pill("Back to the tree", false) { leaveLook() }
        else LinkScreens.Pill("Connect to a computer yourself", false) { stopBrowse(); startAdd() }

    private fun showLook(link: BurlLink, above: List<String>, rows: List<LinkScreens.LookRow> = emptyList(),
                         below: List<String> = emptyList(), pills: List<LinkScreens.Pill> = listOf(leavePill()),
                         under: String? = null): View {
        val view = links.look(lookBar(), link, above, rows, below, pills, under)
        showScreen(view) { leaveLook() }
        return view
    }

    private fun offerLook(link: BurlLink) {
        linkOutside = false
        showLook(link, listOf(LinkWords.OUTSIDE),
            pills = listOf(LinkScreens.Pill("Look on this network", true) { startLook(link) }, leavePill()))
    }

    // What burl said before there was a look, for a phone that cannot ask by
    // subtype.
    private fun withoutLook(link: BurlLink) {
        if (hasCopy()) { showMissing(link); return }
        firstRun()
        Toast.makeText(this, LinkWords.MISSING_TITLE + ". " + LinkWords.missingLine(books.ids.size), Toast.LENGTH_LONG).show()
    }

    private fun startLook(link: BurlLink) {
        stopBrowse()
        linkOutside = false
        var found: Collection<Found.Row> = emptyList()
        val met = mutableMapOf<Found.Row, Boolean>()
        var waited = false
        var shown: View? = null
        lateinit var asking: Browse
        fun paint() {
            // Something else took the screen: the look is over.
            if (shown != null && root.getChildAt(0) !== shown) { if (browse === asking) stopBrowse(); return }
            val rows = Found.linkRows(found) { met[it] == true }
            shown = if (rows.isNotEmpty()) showLook(link, listOf(LinkWords.found(rows.size)),
                rows.map { row ->
                    val host = row.address.substringBefore(':')
                    LinkScreens.LookRow(row.title, if (row.machine.isEmpty()) host else "on ${row.machine} · $host",
                        if (met[row] == true) null else LinkWords.NOT_MET) { takeRow(link, row, met[row] == true) }
                },
                below = listOf(if (rows.size == 1) LinkWords.TAP else LinkWords.PICK))
            else if (!waited) showLook(link, listOf(LinkWords.LOOKING))
            else lookFailed(link)
        }
        localNetwork.beforeConnect {
            asking = Browse(this, Found.subtype(link.notebook)) { got ->
                found = got.values.toList()
                val fresh = found.filter { it.key != null && it !in met }
                engine.execute {
                    val answers = fresh.associateWith {
                        Engine.met(it.baseUrl, it.key!!, applicationInfo.dataDir) == "ok:true"
                    }
                    runOnUiThread { met.putAll(answers); if (browse === asking) paint() }
                }
            }
            if (!asking.start()) { withoutLook(link); return@beforeConnect }
            browse = asking
            paint()
            root.postDelayed({ if (browse === asking) { waited = true; paint() } }, LOOK_MILLIS)
        }
    }

    // The not-found screen: what is offered today, under the new line.
    private fun lookFailed(link: BurlLink): View {
        val above = mutableListOf(LinkWords.NONE)
        if (books.ids.isNotEmpty()) above += LinkWords.missingLine(books.ids.size)
        val pills = mutableListOf<LinkScreens.Pill>()
        val note = if (hasCopy()) prefs.getString("note", null) else null
        if (note != null) {
            val home = CopyAge.homeName(prefs.getString("home", null), address())
            pills += LinkScreens.Pill("Sync with $home now", true) { stopBrowse(); syncFor(link) }
        }
        pills += LinkScreens.Pill("Look again", note == null) { startLook(link) }
        pills += leavePill()
        return showLook(link, above, pills = pills, under = LinkWords.ELSEWHERE_NETWORK)
    }

    // A tap on a row: "Add a notebook" for that computer, with the kept
    // pairing for its address when there is one, else its code.
    private fun takeRow(link: BurlLink, row: Found.Row, met: Boolean) {
        // With no key to require, the code would go to whoever answers.
        if (row.key == null) return
        stopBrowse()
        beginAdd()
        linkAdd = LinkAdd(link, row, met)
        savePending(link)
        prefs.edit().putString("address", row.baseUrl).apply()
        busy("Asking home what it holds…")
        engine.execute {
            val key = if (appPrefs.getString("nokey", null) != null) null else (loadKey() as? PhoneKey.Loaded.Ok)?.key
            val kept = key != null &&
                Engine.keptAt(row.baseUrl, store, key, key.publicKey, deviceName()).startsWith("ok:{")
            runOnUiThread {
                if (linkAdd?.row != row) return@runOnUiThread
                if (kept) offerKept(row) else connect(Purpose.Offer, null)
            }
        }
    }

    // The part taken did not hold the linked note (REVIEW 3020, frame 9).
    private fun showElsewhere(link: BurlLink, part: String, machine: String, holder: String) =
        showLook(link, listOf(LinkWords.tookElsewhere(part, machine, holder)))

    // The link a tap started an add for, kept while the add runs, so an app
    // that was stopped halfway opens it once its notebook is here.
    private fun savePending(link: BurlLink) = appPrefs.edit().putString("pendingLink", link.full)
        .putLong("pendingLinkAt", System.currentTimeMillis()).apply()

    private fun dropPending() = appPrefs.edit().remove("pendingLink").remove("pendingLinkAt").apply()

    // On the engine thread, at a start: the link an add was stopped under,
    // if it is still young and its notebook did arrive. Dropped either way.
    private fun savedLink(): BurlLink? {
        val link = BurlLink.parse(appPrefs.getString("pendingLink", null))
        val at = appPrefs.getLong("pendingLinkAt", 0L)
        dropPending()
        if (link == null || !Found.pendingLives(at, System.currentTimeMillis())) return null
        return link.takeIf { LinkSearch.named(books.ids, it.notebook) { id -> notebookOf(id) } != null }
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

    // How long a look waits for its first answer before it says none came.
    private val LOOK_MILLIS = 6_000L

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
                else Engine.offerKept(row.baseUrl, applicationInfo.dataDir, store, key, key.publicKey, deviceName(), foundHint())
            Log.i(TAG, "offer ${row.baseUrl} with the kept pairing: ${answer.take(80)}")
            runOnUiThread {
                if (key == null || !answer.startsWith("ok:")) {
                    keptRows[row.baseUrl] = false
                    if (linkAdd != null) connect(Purpose.Offer, null) else pickFound(row, withCode = true)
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
        val asked = KeyWords.addCheckMaybe(row.machine, canSign = appPrefs.getString("nokey", null) == null,
            kept = keptRows[row.baseUrl] == true)
        showScreen(screens.connect(row.baseUrl, Purpose.Offer, null, back = { showFound() },
            onConnect = { addr, code -> localNetwork.beforeConnect { offer(addr, code, "Add ${row.title}") } }, from = row, asked = asked)) { showFound() }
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
        if (id == nb && opened && openId == id) { showNotebook(); return }
        // M7: a sync holds the engine. The notebook shows from its own
        // pages at once, and opens in libburl behind the sync (MidSync).
        val running = syncingId
        val reader = MidSync.read(readerFile(id).takeIf { it.exists() }?.readText())
            ?.takeIf { File(it.page).exists() && runCatching { Drawer.parse(it.tree) }.isSuccess }
            // The engine saves this list after the last file of a publish.
            ?.takeIf { File(pagesFor(id).path + ".kept").exists() }
        when (MidSync.switch(running, id, reader != null)) {
            MidSync.Switch.OPEN -> ReaderMemory.opening = null
            MidSync.Switch.BEHIND -> { openBehind(id, reader!!); return }
            MidSync.Switch.WAIT -> {
                val waitsFor = book(running!!).label
                showFoot(views.snackbar(MidSync.opensAfter(book(id).label, waitsFor), "", null), hideAfterMs = 6_000)
            }
            MidSync.Switch.FROM_PAGES -> {
                showFromPages(id, reader!!, readOnly = book(running!!).label)
                engine.execute {
                    // Behind the sync. The person may have moved on since.
                    if (nb != id && given(id).waiting().isEmpty()) return@execute
                    if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
                    val opening = Engine.open(copyFile(id).path, Build.MODEL, applicationInfo.dataDir)
                    Log.i(TAG, "open $id behind the sync: $opening")
                    if (!opening.startsWith("ok:")) { show(opening); return@execute }
                    opened = true
                    nowOpen(id)
                    writeGiven(id)
                    if (nb != id) return@execute
                    readPaired(id)
                    republish(id)
                    runOnUiThread {
                        if (nb != id) return@runOnUiThread
                        readOnlyFor = null
                        showNotebook()
                        paintRemarks()
                    }
                }
                return
            }
        }
        // Back to the notebook that is syncing: its pages, at once, as the
        // sync's own screen; the sync's end opens it as before.
        if (running != null && running == id && reader != null) { showFromPages(id, reader, readOnly = null); return }
        // Which notebook shows is set here, at the press, so presses take
        // effect in the order they were made.
        saveBooks(Notebooks.switch(books, id))
        nb = id
        chipState = CopyAge.State.HELD
        readOnlyFor = null
        tree = null
        pulledAt = null
        engine.execute {
            // A newer press has its own turn behind this one.
            if (nb != id) return@execute
            if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            if (!copyFile(id).exists()) { runOnUiThread { firstRun() }; return@execute }
            openNotebook()
            if (nb != id) return@execute
            val n = book(id)
            val synced = CopyAge.shortAge(pulledAt, java.time.Instant.now(), java.time.ZoneId.systemDefault())
            runOnUiThread {
                showFoot(views.snackbar(Notebooks.openedTitle(n), Notebooks.openedLine(n.home, synced), null), hideAfterMs = 4_000)
            }
        }
    }

    // M7, on the UI thread: notebook `id` drawn from what its last publish
    // left (MidSync.Reader), with no call into libburl. `readOnly` is the
    // label of the notebook whose sync holds the engine, while this one is
    // not open in it yet.
    private fun showFromPages(id: String, reader: MidSync.Reader, readOnly: String?) {
        saveBooks(Notebooks.switch(books, id))
        nb = id
        chipState = CopyAge.State.HELD
        readOnlyFor = readOnly
        tree = Drawer.parse(reader.tree)
        pulledAt = CopyAge.parseHeld(reader.held)
        ReaderMemory.page = reader.page; ReaderMemory.tree = tree; ReaderMemory.pulledAt = pulledAt
        showNotebook()
        load(reader.page)
        val n = book(id)
        val synced = CopyAge.shortAge(pulledAt, java.time.Instant.now(), java.time.ZoneId.systemDefault())
        showFoot(views.snackbar(Notebooks.openedTitle(n), Notebooks.openedLine(n.home, synced), null), hideAfterMs = 4_000)
    }

    // m2: every notebook on this phone, read on the engine thread.
    // M7 (REVIEW 1908 item 4): drawn at once on the UI thread, from each
    // notebook's last known waiting count. It used to read every count on
    // the engine thread first, so it waited behind a running sync (9 s
    // behind a 252 MB one on the S24, NOTE 1907). The counts are then read
    // afresh on the engine thread, kept, and the list drawn again if one
    // changed while it is still the screen showing.
    private fun showNotebooks(then: ((FrameLayout) -> Unit)? = null) {
        closeDrawer()
        val frame = drawNotebooks(books.ids.associateWith { cachedWaiting(it) })
        then?.invoke(frame)
        countOpen(books.ids, ++openCounts)
        engine.execute {
            val before = books.ids.associateWith { cachedWaiting(it) }
            val now = books.ids.associateWith { refreshWaiting(it) }
            if (now != before && then == null) runOnUiThread { if (listFrame === frame) drawNotebooks(now) }
        }
    }

    // DROID-BADGE: each card's open questions and conflicts, read one
    // notebook at a time so a tap's work gets in between. The last numbers
    // read are on the card meanwhile. The open notebook's are the bar's own.
    // `counting` ends an older walk when the list is shown again.
    private var openCounts = 0

    private fun cachedCount(id: String, key: String): Int =
        getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).getInt(key, 0)

    private fun countOpen(ids: List<String>, counting: Int) {
        val id = ids.firstOrNull() ?: return
        engine.execute {
            val file = copyFile(id)
            val own = tree?.takeIf { id == nb }
            val open = own?.open
                ?: if (file.exists()) SyncOutcome.count(Engine.openQuestions(file.path)).coerceAtLeast(0) else 0
            val owed = own?.conflicts
                ?: if (file.exists()) SyncOutcome.count(Engine.conflictsAt(file.path)).coerceAtLeast(0) else 0
            runOnUiThread {
                if (counting != openCounts || id !in books.ids) return@runOnUiThread
                getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).edit()
                    .putInt("openQuestions", open).putInt("openConflicts", owed).apply()
                multi.paintOpen(id, open)
                multi.paintConflicts(id, owed)
                if (root.getChildAt(0) === listFrame) countOpen(ids.drop(1), counting)
            }
        }
    }

    private fun drawNotebooks(waiting: Map<String, Pair<Int, Int>>): FrameLayout {
        // A sync started from a chip is the line's running one too, or its
        // card would offer Sync (seen on the S24, run (e)).
        syncingId?.let { if (queue.running == null) queue.add(it) }
        val cards = books.ids.map { id ->
            val (answers, remarks) = waiting[id] ?: (0 to 0)
            MultiScreens.Card(book(id), pairingOf(id), syncedWords(id), answers, id == nb, remarks,
                sync = queue.card(id, { book(it).label }, syncProgress()), questions = cachedCount(id, "openQuestions"), conflicts = cachedCount(id, "openConflicts"),
                canceled = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).getBoolean("canceled", false),
                failed = getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).getBoolean("failed", false))
        }
        runningCardWords = null
        val frame = multi.notebooks(cards, back = { showNotebook() },
            onOpen = { id -> switchTo(id) },
            onPair = { id -> if (id == nb) pairScreen(PairFrom.Phone, null) else pairAfterSwitch(id) },
            onCode = { id -> askCode(id) },
            onChange = { id -> askChange(id, fromList = true) },
            onRemove = { id -> askRemove(id) },
            onAdd = { startAdd() },
            phone = phoneRow(),
            onQuestions = { id -> pressPill(id, conflicts = false) },
            onConflicts = { id -> pressPill(id, conflicts = true) },
            syncs = MultiScreens.Syncs(onSync = { id -> requestSync(id) }, onStop = { requestCancelPull() },
                onCancel = { id -> cancelQueued(id) }, onSyncAll = { syncAll() }, running = { runningCardWords = it }))
        listFrame = frame
        carryFoot(frame)
        showScreen(frame) { showNotebook() }
        return frame
    }

    // A notebook's answers and remarks waiting to go home, as last read:
    // kept in its prefs so the Notebooks list can draw without the engine.
    private fun cachedWaiting(id: String): Pair<Int, Int> =
        getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).let { it.getInt("waiting", 0) to it.getInt("remarksWaiting", 0) }

    // On the engine thread: reads both again (Engine.pending, Engine.remarksWaiting) and keeps them.
    private fun refreshWaiting(id: String): Pair<Int, Int> {
        val file = copyFile(id)
        val n = if (file.exists()) SyncOutcome.count(Engine.pending(file.path)).coerceAtLeast(0) else 0
        val r = if (file.exists()) SyncOutcome.count(Engine.remarksWaiting(file.path)).coerceAtLeast(0) else 0
        getSharedPreferences(Notebooks.prefsName(id), MODE_PRIVATE).edit().putInt("waiting", n).putInt("remarksWaiting", r).apply()
        return n to r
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
                    Notebooks.Move.STOPPED -> shown.stopped()
                    Notebooks.Move.NO_ANSWER -> shown.noAnswer(null)
                    Notebooks.Move.FAILED -> shown.noAnswer(Notebooks.moveProblem(answer))
                }
            }
        }
    }

    // PHONECODE: home's code on this phone, from the card's menu. The sheet
    // counts down by itself and reads home again when its digits are old;
    // closing it drops whatever answer is still on its way.
    @Volatile private var codeAsk = 0

    private fun askCode(id: String) {
        engine.execute {
            val b = book(id)
            val n = CodeSheet.Notebook(b.label, b.home, b.address)
            runOnUiThread {
                val frame = listFrame ?: return@runOnUiThread
                var host: Sheet? = null
                lateinit var shown: CodeScreen
                shown = CodeScreen(this, screens) { button ->
                    when (button) {
                        CodeSheet.Button.SHOW_AGAIN, CodeSheet.Button.TRY_AGAIN -> fetchCode(id, n, shown, "show", ++codeAsk)
                        else -> { codeAsk++; host?.takeIf { !it.closed }?.close() }
                    }
                }
                listSheet?.takeIf { !it.closed }?.close()
                val opened = Sheet(this, screens, frame, shown.view, halfStop = false) { codeAsk++ }
                host = opened
                listSheet = opened
                fetchCode(id, n, shown, "show", ++codeAsk)
                opened.open()
            }
        }
    }

    private fun fetchCode(id: String, n: CodeSheet.Notebook, shown: CodeScreen, ask: String, seq: Int) {
        if (ask == "show") shown.show(CodeSheet.asking(n))
        engine.execute {
            val key = (loadKey() as? PhoneKey.Loaded.Ok)?.key
            val said = if (key == null) "error:This phone's key could not be read."
                else Engine.code(store, pairDir(id), ask, key, key.publicKey, deviceName())
            val told = EngineJson.code(said)
            runOnUiThread {
                if (seq != codeAsk) return@runOnUiThread
                shown.show(CodeSheet.sheet(n, told))
                told.answer?.takeIf { CodeSheet.ticks(it) }?.let { countCode(id, n, shown, it, 1, seq) }
            }
        }
    }

    private fun countCode(id: String, n: CodeSheet.Notebook, shown: CodeScreen, answer: CodeSheet.Answer, seconds: Int, seq: Int) {
        shown.view.postDelayed({
            if (seq != codeAsk) return@postDelayed
            if (CodeSheet.stale(answer, seconds)) {
                fetchCode(id, n, shown, "read", seq)
            } else {
                shown.show(CodeSheet.shown(n, CodeSheet.after(answer, seconds)))
                countCode(id, n, shown, answer, seconds + 1, seq)
            }
        }, 1_000)
    }

    // m6.
    private fun askRemove(id: String) {
        engine.execute {
            val pending = if (copyFile(id).exists()) SyncOutcome.count(Engine.pending(copyFile(id).path)) else 0
            val kept = if (copyFile(id).exists()) SyncOutcome.count(Engine.keptWaiting(copyFile(id).path)) else 0
            val n = book(id)
            val device = deviceName()
            runOnUiThread {
                val frame = listFrame ?: return@runOnUiThread
                listSheet?.takeIf { !it.closed }?.close()
                val sheet = Sheet(this, screens, frame, multi.remove(n, pending, kept, device,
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
            val address = book(id).address
            if (wasOpen && opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            nbDir(id).deleteRecursively(); pagesFor(id).parentFile?.deleteRecursively()
            HandedOut.sweep(applicationContext, all = true)
            deleteSharedPreferences(Notebooks.prefsName(id))
            saveBooks(Notebooks.remove(books, id))
            // The last to use an address drops its pin, as Forget does.
            Log.i(TAG, "notebooks: removed $id, left ${books.ids}, pin: ${Engine.releasePin(applicationInfo.dataDir, store, address, notebooksAt())}")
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
        // Read once: a press may change what shows while this runs.
        val id = nb ?: "none"
        val notebook = copyFile(id)
        // The phone names its writes by its model: Android's own
        // hostname is "localhost".
        val opening = Engine.open(notebook.path, Build.MODEL, applicationInfo.dataDir)
        Log.i(TAG, "open ${notebook.path} as ${Build.MODEL}: $opening")
        if (!opening.startsWith("ok:")) { if (nb == id) show(opening); return }
        opened = true
        ReaderMemory.opening = null
        writeGiven(id)
        nowOpen(id)
        readPaired(id) // k1's row reads it
        // A newer press has its own turn behind this one.
        if (nb != id) return
        if (!quiet) publishAndShow()
        // After the pages are written: "Open the note" loads one, and nothing
        // loads over it. A quiet open leaves the screen it is on, so it has no
        // button.
        tellKept(offerNote = !quiet)
    }

    // On the engine thread. Says once what an older app kept in this copy:
    // the answers that wait on their notes, and the words of anything that is
    // not an answer.
    private fun tellKept(offerNote: Boolean) {
        val kept = Engine.kept()
        if (!kept.startsWith("ok:")) { Log.w(TAG, "kept: $kept"); return }
        val (answers, words, notes) = EngineJson.kept(kept.removePrefix("ok:"))
        val notice = ConflictModel.notice(answers, words, notes.map { it.first }) ?: return
        // The open notebook's now, not the one open at the tap.
        val pages = pagesDir
        runOnUiThread {
            val dialog = android.app.AlertDialog.Builder(this).setMessage(notice).setPositiveButton("OK", null)
            // One answer: its note is one tap away.
            if (offerNote && answers == 1) notes.singleOrNull()?.let { (_, page) ->
                dialog.setNeutralButton("Open the note") { _, _ -> web.loadUrl(PageUrl.of(File(pages, page).path)) }
            }
            dialog.show()
        }
    }

    // On the engine thread. Runs after every open and every sync, which
    // replaces the copy, so the age is read again here.
    // `show` false publishes without drawing the notebook (Notebooks stays).
    // No sync holds the engine: the pages of the last publish show at once,
    // and the copy opens behind them. Links, the tree and pictures read files,
    // so they work; what is answered meanwhile is kept (Given); what needs
    // the engine stands in its line behind this open.
    private fun openBehind(id: String, reader: MidSync.Reader) {
        ReaderMemory.opening = id
        remarkNote = null
        showFromPages(id, reader, readOnly = null)
        engine.execute {
            // It opens even when a newer press has come, so whatever was asked
            // of this notebook finds it open.
            if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
            val opening = Engine.open(copyFile(id).path, Build.MODEL, applicationInfo.dataDir)
            Log.i(TAG, "open $id behind its pages: $opening")
            if (!opening.startsWith("ok:")) return@execute behindFailed(id, opening)
            opened = true; openId = id
            readPaired(id)
            writeGiven(id)
            if (nb != id) return@execute doneOpening(id)
            val (index, wrote) = publishChanged(id)
            if (!index.startsWith("ok:")) { doneOpening(id); show(index); return@execute }
            runOnUiThread {
                if (nb != id) return@runOnUiThread
                doneOpening(id)
                if (wrote) reloadWhenIdle(id)
                writeLateGiven(id)
            }
            // A turn of its own: what was asked of the engine meanwhile runs
            // before the tree is read.
            engine.execute { readBehind(id, index) }
        }
    }

    private fun behindFailed(id: String, said: String) {
        doneOpening(id)
        if (nb == id) show(said)
    }

    // On the engine thread, with `id`'s copy open: the pages are published
    // only if the copy changed since they were. The index page or the
    // error, and whether the pages were written.
    private fun publishChanged(id: String): Pair<String, Boolean> {
        val dir = pagesFor(id).also { it.parentFile?.mkdirs() }
        val said = Engine.publishIfChanged(dir.path)
        val wrote = said != "ok:"
        val index = if (wrote) said else "ok:" + File(dir, "index.html").path
        Log.i(TAG, "publish behind $id, wrote=$wrote: ${index.take(120)}")
        return index to wrote
    }

    // On the engine thread: the tree, the age and the open questions of the
    // copy behind the pages at `index`, kept for the next switch.
    private fun readBehind(id: String, index: String) {
        if (!opened || openId != id || nb != id) return
        val held = Engine.held()
        val rows = Engine.tree()
        if (held.startsWith("ok:")) pulledAt = CopyAge.parseHeld(held.removePrefix("ok:"))
        if (rows.startsWith("ok:")) tree = Drawer.parse(rows.removePrefix("ok:"))
        publishPages(id, held, rows) { index }
        ReaderMemory.page = index.removePrefix("ok:"); ReaderMemory.tree = tree; ReaderMemory.pulledAt = pulledAt
    }

    // What was tapped after the open read the list, before the screen knew
    // the copy was open.
    private fun writeLateGiven(id: String) {
        if (given(id).waiting().isEmpty()) return
        engine.execute {
            if (nb != id || !holds(id)) return@execute
            writeGiven(id)
            val (index, _) = publishChanged(id)
            runOnUiThread { reloadWhenIdle(id) }
            if (index.startsWith("ok:")) readBehind(id, index) else show(index)
        }
    }

    // The page showing was published again: draws it at its place, waiting
    // while something is typed.
    private fun reloadWhenIdle(id: String) {
        if (nb != id) return
        val waits = MidSync.reloadWaits(
            sheet = sheet?.closed == false,
            raised = answerStrip?.let { !it.closed && (it.stop == SheetGeometry.Stop.HALF || it.stop == SheetGeometry.Stop.FULL) } == true,
            field = currentFocus is android.widget.EditText,
        )
        if (waits) { root.postDelayed({ reloadWhenIdle(id) }, 500); return }
        val here = android.net.Uri.parse(web.url ?: "").path
        if (here != null && File(here).isFile) { restoreScroll = web.scrollY; web.reload() }
        else ReaderMemory.page?.let { load(it) }
    }

    private fun publishAndShow(show: Boolean = true) {
        val id = openId ?: return
        val held = Engine.held()
        Log.i(TAG, "held: $held")
        pulledAt = if (held.startsWith("ok:")) CopyAge.parseHeld(held.removePrefix("ok:")) else null
        val rows = Engine.tree()
        Log.i(TAG, "tree: ${rows.take(80)}")
        tree = if (rows.startsWith("ok:")) Drawer.parse(rows.removePrefix("ok:")) else null
        val index = publishPages(id, held, rows)
        Log.i(TAG, "publish: $index")
        if (!index.startsWith("ok:")) { show(index); return }
        if (nb != id) return
        ReaderMemory.page = index.removePrefix("ok:"); ReaderMemory.tree = tree; ReaderMemory.pulledAt = pulledAt
        if (show) runOnUiThread { if (nb == id) showNotebook() }
        loadResuming(index.removePrefix("ok:"))
        pendingLink?.let { link -> pendingLink = null; route(link) }
    }

    // On the engine thread: publishes the open copy into notebook `id`'s
    // own pages and, beside them, its reader file (MidSync), so the
    // notebook can be shown later while another one's sync holds the engine.
    // `held` and `rows` are Engine.held and Engine.tree as they answered.
    private fun publishPages(id: String, held: String, rows: String, publish: (String) -> String = Engine::publish): String {
        val dir = pagesFor(id).also { it.parentFile?.mkdirs() }
        val index = publish(dir.path)
        val reader = readerFile(id)
        if (index.startsWith("ok:") && rows.startsWith("ok:")) {
            val tmp = File(reader.path + ".tmp")
            tmp.writeText(MidSync.write(MidSync.Reader(index.removePrefix("ok:"),
                if (held.startsWith("ok:")) held.removePrefix("ok:") else "", rows.removePrefix("ok:"))))
            if (!tmp.renameTo(reader)) Log.w(TAG, "reader: could not write ${reader.path}")
        } else reader.delete()
        if (index.startsWith("ok:") && rows.startsWith("ok:")) writeAsked(id, rows.removePrefix("ok:"))
        return index
    }

    // On the engine thread: where `link` lands in this copy, then that
    // page (android-open-link.svg) or the missing state (android-link-missing.svg).
    private fun route(link: BurlLink, afterSync: Boolean = false) {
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
            // No notebook holds it, and the link names one on this phone:
            // that one says the note is not here, with its Sync.
            // The open one first: a part of the named notebook that is open stays.
            val home = LinkSearch.named(listOfNotNull(nb?.takeIf { it in books.ids }) + books.ids, link.notebook) { notebookOf(it) }
            if (home != null && home != nb) { openLinkIn(home, link); return }
            if (afterSync || !lookFor(link)) runOnUiThread { showMissing(link, afterSync) }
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
            web.loadUrl(PageUrl.of(page))
        }
    }

    // On the engine thread: open notebook `id`, the one that holds the linked
    // note, and land the link there (plan 1507, LINKALL). The link waits in
    // pendingLink, which publishAndShow routes once the copy is drawn, then
    // m5's snackbar says which notebook it opened.
    private fun openLinkIn(id: String, link: BurlLink) {
        // Set on the UI thread, as a press sets it; the open has its own turn.
        runOnUiThread {
            Log.i(TAG, "link ${link.address} is in $id, not in $nb")
            saveBooks(Notebooks.switch(books, id))
            nb = id
            chipState = CopyAge.State.HELD
            readOnlyFor = null
            tree = null
            pulledAt = null
            engine.execute {
                if (nb != id) return@execute
                if (opened) { Log.i(TAG, "close: ${Engine.close()}"); opened = false }
                pendingLink = link
                openNotebook()
                if (nb != id) { pendingLink = null; return@execute }
                val n = book(id)
                val synced = CopyAge.shortAge(pulledAt, java.time.Instant.now(), java.time.ZoneId.systemDefault())
                runOnUiThread {
                    showFoot(views.snackbar(Notebooks.openedTitle(n), Notebooks.openedLine(n.home, synced), null), hideAfterMs = 4_000)
                }
            }
        }
    }

    // "Sync with HOME now" under a link whose note is not here: the sync every
    // other Sync runs, which then lands on the note if it brought it.
    private fun syncFor(link: BurlLink) {
        syncLink.keep(link, nb ?: "none", System.currentTimeMillis())
        // With a sync running, this one, or another this one waits behind, the
        // notebook is where its strip and the notice of the wait are drawn.
        if (syncing) showNotebook()
        if (!(syncing && syncingHere)) startSync()
    }

    // android-link-missing.svg. Back, like its second button, goes to the tree.
    private fun showMissing(link: BurlLink, synced: Boolean = false) {
        val note = prefs.getString("note", null)
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        val (words, ok) = chipWords()
        val toTree = { showNotebook(); openDrawer() }
        val view = links.missing(screens.bar("burl", null, screens.chip(words, ok), onMenu = toTree), link,
            books.ids.size, home,
            onSync = note?.let { { syncFor(link) } },
            onTree = toTree, synced = synced)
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
    private fun openLink(link: BurlLink) = engine.execute { linkOutside = false; routeOrSearch(link) }

    // On the engine thread. A copy is open: route there, and route() looks in
    // the other notebooks when it lacks the note. None is loaded (first run
    // over a missing copy, say), but some may be on the phone: search them
    // all (plan 1507, LINKALL). "No copy yet" is for a phone with none.
    private fun routeOrSearch(link: BurlLink) {
        syncLink.drop()
        if (tree != null) { route(link); return }
        val said = when (val found = LinkSearch.find(books.ids, nb) { id ->
            Engine.holds(copyFile(id).path, link.note).removePrefix("ok:") == "true" }) {
            is LinkSearch.Found.In -> { openLinkIn(found.id, link); null }
            is LinkSearch.Found.Nowhere -> if (lookFor(link)) null
                else LinkWords.MISSING_TITLE + ". " + LinkWords.missingLine(found.notebooks)
            LinkSearch.Found.NoNotebooks -> if (lookFor(link)) null
                else "There is no copy on this phone yet to open it in. Connect to home first."
        }
        if (said != null) runOnUiThread { Toast.makeText(this, said, Toast.LENGTH_LONG).show() }
    }

    private fun samePage(url: String?, page: String?): Boolean {
        if (url == null || page == null) return false
        return PageUrl.path(url) == page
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
        // M8: another notebook syncs; this one takes its place in line.
        if (syncing) { if (!syncingHere) nb?.let { requestSync(it) }; return }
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
    private fun answerSigner(home: String? = pairedHome): Pair<PhoneKey?, String?> {
        if (home == null) return null to null
        val key = (PhoneKey.load(create = false) as? PhoneKey.Loaded.Ok)?.key ?: return null to null
        return key to deviceName()
    }

    // On the engine thread: the pairing kept for notebook `id`, or null.
    private fun keptPairing(id: String): org.json.JSONObject? {
        val answer = Engine.paired(store, pairDir(id))
        return if (answer.startsWith("ok:") && answer.length > 3) org.json.JSONObject(answer.removePrefix("ok:")) else null
    }

    // On the engine thread: the open notebook's pairing, or null; kept for
    // k1, for o6's banner (a v1 pairing), and for o7's names.
    private fun readPaired(id: String = nb ?: "none"): org.json.JSONObject? {
        val json = keptPairing(id)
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

    // Every notebook on this phone and the address it pulls from, as
    // Engine.forget reads them.
    private fun notebooksAt(): String = org.json.JSONArray(books.ids.map { id ->
        org.json.JSONObject().put("dir", nbDir(id).path).put("address", book(id).address)
    }).toString()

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
                    Log.i(TAG, "forget pairing $key: ${Engine.forget(applicationInfo.dataDir, store, j.getString("fingerprint"),
                        if (j.isNull("notebook")) "" else j.getString("notebook"), notebooksAt())}")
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
                                localNetwork.beforeConnect { pairAsk(addr, code, from, loaded.key, name, words) }
                            })) { backFrom(from) }
                    }
                }
            }
        }
    }

    // k3's Pair: meet home, check one of its words (PF10, f3), then send the
    // request and show k4 while home has not answered. The
    // request is not sent before the word matches; the code is.
    private fun pairAsk(addr: String, code: String, from: PairFrom, key: PhoneKey, name: String, myWords: String) {
        busy("Asking home to pair…")
        engine.execute {
            val answer = Engine.pairAsk(baseUrl(addr), code, applicationInfo.dataDir, key, key.publicKey, name)
            Log.i(TAG, "pair ask $addr: ${answer.take(120)}")
            if (!answer.startsWith("ok:")) { runOnUiThread { pairScreen(from, answer.removePrefix("error:")) }; return@execute }
            val asked = KeyWords.asked(answer.removePrefix("ok:"))
            val position = asked.check ?: run { runOnUiThread { pairScreen(from, null) }; return@execute }
            runOnUiThread {
                showScreen(keyScreens.check("Pair with home", asked.home,
                    KeyWords.checkLead(asked.home, baseUrl(addr), asked.fingerprint), position, KeyWords.PAIR_CHECK_NOTE,
                    back = { backFrom(from) },
                    onContinue = { word -> pairSend(addr, word, from, key, name, myWords, asked) })) { backFrom(from) }
            }
        }
    }

    // The check's Continue: the engine compares the word and sends only on
    // a match. Any other word stops here, with nothing sent (Q1, 2558 item 4).
    private fun pairSend(addr: String, word: String, from: PairFrom, key: PhoneKey, name: String, myWords: String,
                         asked: KeyWords.Asked) {
        busy("Asking home to pair…")
        engine.execute {
            val answer = Engine.pairSend(word, key, key.publicKey, name)
            Log.i(TAG, "pair send $addr: ${answer.take(120)}")
            val sent = KeyWords.afterSend(answer)
            if (KeyWords.keepsAddress(sent)) prefs.edit().putString("address", addr).apply()
            val problem = when (sent) {
                KeyWords.Sent.FAILED -> answer.removePrefix("error:")
                KeyWords.Sent.WRONG_WORD -> KeyWords.checkStopped(asked.home, add = false)
                KeyWords.Sent.SENT -> null
            }
            if (problem != null) { runOnUiThread { pairScreen(from, problem) }; return@execute }
            pairStarted = System.currentTimeMillis()
            pairCancelled = false
            runOnUiThread {
                showScreen(keyScreens.waiting(addr, asked.home, asked.words, myWords, onCancel = { cancelPair(from) })) { cancelPair(from) }
                pollPair(addr, from, key, name, asked.home, asked.words)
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
                        KeyWords.Next.NOT_SIGNED -> pairScreen(from, KeyWords.pollRefused(home))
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
        // An outcome notice held for the line keeps its rows when the open
        // notebook's turn comes (device run (g), (b)); anything else goes.
        if (!(footHeld && footView != null && footView === footOutcome)) clearFoot()
        if (!SyncRunner.begin(SyncCtx(tree, note, address(), signed = true, id = nb))) return
        keepAlive(note)
        // Device run (g), (a), ruled by the coordinator: a sync started on
        // Notebooks (Sync all, the card's Sync) stays there, as Stop does
        // (item 2: "you stay where you tapped"). It used to open the
        // notebook's page. Pre-existing on master.
        if (root.getChildAt(0).let { it != null && it === listFrame }) showNotebooks() else showNotebook()
        val name = deviceName()
        SyncRunner.run(engine) {
            syncWaiting = SyncOutcome.count(Engine.pending(copyFile().path)).coerceAtLeast(0)
            syncRemarks = SyncOutcome.count(Engine.remarksWaiting(copyFile().path)).coerceAtLeast(0)
            runOnUiThread { paintSync() }
            loggedAt = 0L
            val answer = Engine.syncSigned(store, pairDir(), note, pullProgress, key, key.publicKey, name)
            Log.i(TAG, "signed sync $note: ${answer.take(160)}")
            answer
        }
    }

    // k8: the banner at the foot, as the unreachable one is drawn.
    private fun showStopped(name: String, pending: Int, sent: Int? = null) {
        val home = CopyAge.homeName(prefs.getString("home", null), address())
        showFoot(views.banner(KeyWords.stoppedTitle(home), KeyWords.stoppedLine(home, pending, address(), SyncWords.reached(home, sent)),
            onAction = { clearFoot(); startSync() },
            onWhy = { openSheet(keyScreens.stoppedHelp(home, name, address())) },
            onClose = { clearFoot() },
            whyLabel = "What does stopped mean? ›"), hideAfterMs = SyncWords.BANNER_HIDE_MS)
    }

    // The page under its chrome (Paul, REVIEW 1908 item 1): the top bar
    // (the button that opens the tree, the notebook's name, the question
    // mark with its count, and the chip that reads the copy's age and syncs
    // when tapped), the sync strip while one runs, the page, and, on a note
    // with open questions, the answers strip at the foot. Nothing floats
    // over the page any more: the pill is gone. The age ticks over while
    // the page shows: "just now" becomes the time.
    private fun showNotebook(strip: View? = null) {
        // The notebook this screen, and any sheet opened on it, belongs to.
        // Drawn again for the same one, an open sheet stands, with what is
        // picked and typed in it.
        val redrawn = screenNb == nb && notebookFrame?.let { it.parent === root } == true
        val standingStrip = answerStrip?.takeIf { redrawn && !it.closed && sheetUp(it) }
        val standingSheet = sheet?.takeIf { redrawn && !it.closed }
        screenNb = nb
        val (words, ok) = if (syncingHere) CopyAge.chip("", pulledAt, CopyAge.State.SYNCING, java.time.Instant.now(),
            java.time.ZoneId.systemDefault()) else chipWords()
        val chip = screens.chip(words, ok).apply { setOnClickListener { startSync() } }
        val tick = object : Runnable {
            override fun run() {
                if (!chip.isAttachedToWindow || syncingHere) return
                val (w, o) = chipWords()
                screens.paintChip(chip, w, o)
                chip.postDelayed(this, 20_000)
            }
        }
        chip.postDelayed(tick, 20_000)
        val bell = views.bell(tree?.open ?: 0) { openBell() }
        bellBox = bell
        val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val conflicts = views.conflictButton(tree?.conflicts ?: 0) { openConflicts() }
        conflictBox = conflicts
        column.addView(views.topBar(prefs.getString("label", null) ?: "burl", bell, chip, onMenu = { pillTap(search = false) }, conflicts = conflicts))
        // LINK-A (o3): the add's pair request, still waiting above the new notebook.
        column.addView(newPairSlot())
        val elsewhere = syncingId?.takeIf { it != nb }
        syncStrip = if (syncing) (if (elsewhere != null) views.strip(action = "Notebooks", onCancel = { showNotebooks() })
            else views.strip(onCancel = { requestCancelPull() })).also { column.addView(it.view) } else null
        stripView = strip
        if (strip != null) column.addView(strip)
        (web.parent as? ViewGroup)?.removeView(web)
        column.addView(web, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        // The room the answers strip takes at the foot, so the page ends
        // above it rather than under it; 0 with no strip.
        stripSpace = View(this).also { column.addView(it, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0)) }
        val frame = FrameLayout(this)
        frame.addView(column, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        notebookFrame = frame
        drawerView = null
        sheet = standingSheet
        answerStrip = standingStrip
        if (standingStrip == null) answerNote = null
        standingStrip?.let { it.moveTo(frame); setStripSpace(it.peekHeight) }
        standingSheet?.moveTo(frame)
        carryFoot(frame)
        // Back goes note -> tree -> out of the app (Paul, 2026-11-19, on
        // note 1564: "Note → tree → exit").
        showScreen(frame) {
            when {
                drawerView != null -> finish()
                PageGone.backReturns(pageUrl, pagesDir, web.canGoBack()) -> web.goBack()
                else -> openDrawer()
            }
        }
        paintCounts()
        if (syncing) frame.post { paintSync() }
        nb?.let { id -> frame.post { tellNotSaved(id) } }
    }

    // The question mark's count (every open question in the copy) and the
    // answers strip (the note showing), from the tree.
    private fun paintCounts() {
        val model = tree
        bellBox?.let { views.paintBell(it, model?.open ?: 0) }
        conflictBox?.let { views.paintConflictButton(it, model?.conflicts ?: 0) }
        paintAnswerStrip(model?.byPage(pageUrl))
    }

    // --- Remarks (slice REMARKS; Paul, REVIEW 1908 items 5-8) ---

    private val remarkScreens by lazy { RemarkScreens(this, screens) }
    // The page's note, its lines and its remarks, as last read.
    private var remarkNote: Long? = null
    private var pageLines: List<RemarkModel.Line> = emptyList()
    private var pageRemarks: List<RemarkModel.Remark> = emptyList()

    // Reads the note's lines and remarks on the engine thread and marks the
    // page's lines (REMARK_JS), once the page has loaded.
    private fun paintRemarks() {
        val of = screenNb ?: return
        val row = tree?.byPage(pageUrl) ?: return
        val page = pageUrl
        engine.execute {
            if (!holds(of)) return@execute
            val l = Engine.lines(row.id)
            val r = Engine.remarks(row.id)
            if (!l.startsWith("ok:") || !r.startsWith("ok:")) { Log.w(TAG, "remarks: ${l.take(80)} ${r.take(80)}"); return@execute }
            val lines = EngineJson.lines(l.removePrefix("ok:"))
            val remarks = EngineJson.remarks(r.removePrefix("ok:"))
            val marks = RemarkModel.marks(lines, remarks)
            val json = org.json.JSONArray(marks.map { org.json.JSONObject().put("l", it.source).put("n", it.count).put("w", it.waiting) }).toString()
            runOnUiThread {
                if (pageUrl != page) return@runOnUiThread
                remarkNote = row.id; pageLines = lines; pageRemarks = remarks
                remarkOf = of
                web.evaluateJavascript(REMARK_JS.replace("MARKS", json), null)
            }
        }
    }

    // A sheet that opens at full height and closes with one drag down (the
    // remark sheets, as REVIEW 1908 item 2 has the answers sheet open).
    private fun openFullSheet(content: View): Sheet? {
        val frame = notebookFrame ?: return null
        sheet?.takeIf { !it.closed }?.close()
        val opened = Sheet(this, screens, frame, content, halfStop = false, startFull = true) { }
        sheet = opened
        opened.open()
        return opened
    }

    // r3: the remarks on the block from source line `first` to `last`, with
    // "Add a remark…", which writes on the block with its first line picked.
    private fun openRemarkList(first: Int, last: Int) {
        val block = RemarkModel.block(pageLines, first, last)
        if (block.isEmpty()) return
        val on = RemarkModel.onLines(pageRemarks, block.map { it.sid })
        openFullSheet(remarkScreens.list(block.joinToString("\n") { it.text }, on, java.time.ZoneId.systemDefault()) { openRemarkWrite(first, last, first) })
    }

    // r2, or r5 for a block of several lines (item 9): write a remark on a
    // line of the block from source line `first` to `last`, the line at
    // `at` picked.
    private fun openRemarkWrite(first: Int, last: Int, at: Int) {
        readOnlyFor?.let { Toast.makeText(this, MidSync.writesWait(it), Toast.LENGTH_LONG).show(); return }
        val note = remarkNote ?: return
        val of = remarkOf ?: return
        val choice = RemarkModel.choice(pageLines, first, last, at)
        if (choice == null) { Toast.makeText(this, "That line cannot take a remark.", Toast.LENGTH_SHORT).show(); return }
        openFullSheet(remarkScreens.write(choice) { line, text -> saveRemark(of, note, line, text) })
    }

    // Writes it on the engine thread, saved at once (PhoneEngine#remark),
    // then shows the page again with its marks.
    private fun saveRemark(of: String, note: Long, on: RemarkModel.Line, text: String) {
        // The sheet stays up with the text, to be saved once its notebook shows.
        if (of != nb) { Toast.makeText(this, "Remark not saved.", Toast.LENGTH_LONG).show(); return }
        engine.execute {
            if (!holds(of)) {
                runOnUiThread { Toast.makeText(this, "Remark not saved.", Toast.LENGTH_LONG).show() }
                return@execute
            }
            val now = Engine.lines(note).takeIf { it.startsWith("ok:") }
                ?.let { EngineJson.lines(it.removePrefix("ok:")) }.orEmpty()
            if (!RemarkModel.asSeen(now, on.sid, on.text)) {
                runOnUiThread { Toast.makeText(this, "Remark not saved: this line has changed.", Toast.LENGTH_LONG).show() }
                return@execute
            }
            val answer = Engine.remark(note, on.sid, text)
            Log.i(TAG, "remark on $note: ${answer.take(80)}")
            runOnUiThread {
                if (!answer.startsWith("ok:")) {
                    Toast.makeText(this, answer.removePrefix("error:"), Toast.LENGTH_LONG).show()
                    return@runOnUiThread
                }
                if (nb != of) return@runOnUiThread
                closeSheet()
                restoreScroll = web.scrollY
                web.reload()
            }
        }
    }

    // Item 6 (Paul: "Keep word selection, and add 'Remark' to the system
    // text menu"): the page's text menu gains Remark, which opens r2 for
    // the line the selection starts in. PageWebView puts Remark in the
    // page's own text menu; other text menus (a sheet's box) are left as
    // they are.
    private fun remarkSelection(mode: android.view.ActionMode) {
        web.evaluateJavascript(SELECTED_LINE_JS) { found ->
            mode.finish()
            val at = RemarkModel.selected(found)
            if (at != null) openRemarkWrite(at.first, at.last, at.at)
            else Toast.makeText(this, "That line cannot take a remark.", Toast.LENGTH_SHORT).show()
        }
    }

    // --- The answers strip (Paul, REVIEW 1908 items 1 and 2) ---

    private var answerStrip: Sheet? = null
    // The notebook on screen (UI thread), and the one its page's remarks were read from.
    private var screenNb: String? = null
    private var remarkOf: String? = null
    private var answerPeek: LinearLayout? = null
    private var answerNote: Long? = null
    // The open strip's steps and its redraw (a field to focus, or null), so a
    // tap on Other in the page can move the sheet (REVIEW 2043 item 1).
    private var answerSteps: AnswerModel.Steps? = null
    private var answerShow: ((Int?) -> Unit)? = null
    // Whether the open strip is the conflicts one (PHONEQUEUE P5), whose
    // peek is ConflictModel.strip's words rather than answerPeek's.
    private var answerConflicts = false
    private var stripSpace: View? = null
    // p9b's grayed strip, while the notebook is read-only.
    private var waitingStrip: View? = null

    // On a note with open questions the answers sheet waits at the foot as
    // a strip; with none, there is no strip. A note that changed gets its
    // own strip, its questions read again.
    private fun paintAnswerStrip(row: TreeModel.Row?) {
        val open = row?.open ?: 0
        // Lines owed a write-conflict answer (PHONEQUEUE P5): their strip,
        // which names the questions too when there are some (7b, B).
        val owed = row?.conflicts ?: 0
        waitingStrip?.let { (it.parent as? ViewGroup)?.removeView(it) }
        waitingStrip = null
        // A sheet that is up on this note stands, whatever the note says now:
        // what it writes is compared with the note then.
        if (aim == null && answerStrip?.let { !it.closed && sheetUp(it) && answerNote == row?.id } == true) {
            if (readOnlyFor == null) stripFromAsked = false else paintGivenStrip()
            return
        }
        // p9b: drawn from its pages while another notebook syncs, the note's
        // questions cannot be read or answered yet. The strip shows grayed
        // and says when; the open behind the sync draws the real one.
        readOnlyFor?.let { label ->
            val of = screenNb
            val saved = row?.takeIf { of != null && (open > 0 || owed > 0) }?.let { askedFor(it.id, of!!) }
            if (row != null && saved != null) {
                if (answerStrip?.takeIf { !it.closed } != null && answerNote == row.id && stripFromAsked) return paintGivenStrip()
                dropAnswerStrip()
                if (owed > 0) loadConflictStrip(row, open, expand = false, from = saved) else loadAnswerStrip(row, open, expand = false, from = saved)
                return
            }
            dropAnswerStrip()
            val frame = notebookFrame
            if (row != null && (open > 0 || owed > 0) && frame != null) {
                val peek = (if (owed > 0) views.conflictPeek(owed, open, row.kept) else views.answerPeek(open)).apply {
                    setBackgroundColor(Palette.BG)
                    getChildAt(0).alpha = 0.45f
                    (getChildAt(1) as android.widget.TextView).apply { text = MidSync.answerAfter(label); setTextColor(Palette.WARN) }
                    setOnClickListener { Toast.makeText(this@MainActivity, MidSync.writesWait(label), Toast.LENGTH_LONG).show() }
                }
                val h = screens.dp(Sheet.PEEK_DP + 28)
                frame.addView(peek, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, h, Gravity.BOTTOM))
                waitingStrip = peek
                setStripSpace(h)
                raiseFoot()
            }
            return
        }
        // Read from what was saved: the open copy draws its own.
        if (stripFromAsked) dropAnswerStrip()
        // A press aimed at this note: its sheet comes up, whatever was there.
        val aimed = aim?.takeIf { row != null && it.sid == row.sid && (open > 0 || owed > 0) }
        if (aimed != null && row != null) {
            aim = null
            dropAnswerStrip()
            if (owed > 0) loadConflictStrip(row, open, expand = true, aimed = aimed) else loadAnswerStrip(row, open, expand = true, aimed = aimed)
            return
        }
        if (row == null) { dropAnswerStrip(); return }
        val current = answerStrip?.takeIf { !it.closed && answerNote == row.id }
        val up = current != null && sheetUp(current)
        val next = ConflictModel.after(if (current == null) null else answerConflicts, up, owed, open)
        when (next) {
            ConflictModel.After.KEEP ->
                answerPeek?.let { if (owed > 0) views.paintConflictPeek(it, owed, open, up, row.kept) else views.paintPeek(it, open, up) }
            ConflictModel.After.DROP -> dropAnswerStrip()
            ConflictModel.After.LOAD_AT_REST, ConflictModel.After.LOAD_UP -> {
                dropAnswerStrip()
                val expand = next == ConflictModel.After.LOAD_UP
                if (owed > 0) loadConflictStrip(row, open, expand) else loadAnswerStrip(row, open, expand)
            }
        }
    }

    // Whether the strip up was read from what the last publish saved.
    private var stripFromAsked = false

    private fun dropAnswerStrip() {
        stripFromAsked = false
        answerStrip?.takeIf { !it.closed }?.close()
        answerStrip = null
        answerNote = null
        answerSteps = null
        answerShow = null
        setStripSpace(0)
    }

    // Whether an answers sheet is up rather than resting as its strip
    // (REVIEW 2055 item 13: only the strip at rest says "drag up").
    private fun sheetUp(sheet: Sheet) = sheet.stop != SheetGeometry.Stop.PEEK && sheet.stop != SheetGeometry.Stop.CLOSED

    private fun setStripSpace(px: Int) {
        stripSpace?.let { v -> v.layoutParams = v.layoutParams.apply { height = px } }
    }

    // Reads the note's questions on the engine thread and puts the strip at
    // the foot, opened at full height when `expand`. The sheet steps
    // through them: "Save, next" writes the picks, redraws the page and the
    // counts, and moves on; Next moves on; Back steps to the one before
    // (REVIEW 2043 item 2, B). Past the last it closes.
    private fun loadAnswerStrip(row: TreeModel.Row, open: Int, expand: Boolean, aimed: Aim? = null, from: Given.Asked? = null) {
        val frame = notebookFrame ?: return
        val of = screenNb ?: return
        reading(from) {
            if (from == null && !holds(of)) return@reading
            val answer = if (from != null) "ok:" + from.questions else Engine.questions(row.id)
            if (!answer.startsWith("ok:")) { runOnUiThread { Toast.makeText(this, answer.removePrefix("error:"), Toast.LENGTH_LONG).show() }; return@reading }
            val asked = EngineJson.questions(answer.removePrefix("ok:"))
            val steps = AnswerModel.Steps(if (from != null) withGiven(row.id, asked) else asked)
            aimed?.takeIf { !it.conflicts }?.let { steps.startAtLine(it.line) }
            if (steps.done) return@reading
            runOnUiThread {
                // The page or the frame moved on while the questions were read.
                if (notebookFrame !== frame || tree?.byPage(pageUrl)?.id != row.id) return@runOnUiThread
                if (answerStrip?.takeIf { !it.closed } != null && answerNote == row.id) return@runOnUiThread
                val peek = views.answerPeek(open)
                var opened: Sheet? = null
                lateinit var show: (Int?) -> Unit
                val onBack = { steps.back(); show(null) }
                val onNext = { writes: List<AnswerModel.Write> ->
                    if (writes.isEmpty()) { steps.next(); show(null) } else saveAnswers(of, row.id, steps, writes) { show(null) }
                }
                show = { focus ->
                    val s = opened
                    if (steps.done) s?.close() else s?.replace(views.answerBody(steps, onBack, onNext, focus, givenWords(row.id, steps.current?.index)))
                }
                val strip = Sheet(this, screens, frame, views.answerBody(steps, onBack, onNext, given = givenWords(row.id, steps.current?.index)),
                    halfStop = false, startFull = expand, peek = peek) {
                    if (answerStrip === opened) { answerStrip = null; answerNote = null; answerSteps = null; answerShow = null; setStripSpace(0) }
                }
                strip.onStop = { views.paintPeek(peek, tree?.row(row.id)?.open ?: open, sheetUp(strip)); paintGivenStrip() }
                opened = strip
                answerStrip = strip
                answerPeek = peek
                answerNote = row.id
                answerConflicts = false
                answerSteps = steps
                answerShow = show
                stripFromAsked = from != null
                strip.open()
                paintGivenStrip()
                setStripSpace(strip.peekHeight)
                sheet?.takeIf { !it.closed }?.raise()
                raiseFoot()
            }
        }
    }

    // A sheet reads from the engine, or, while another notebook's sync holds
    // it, from what was saved: then at once.
    private fun reading(from: Given.Asked?, block: () -> Unit) {
        if (from == null) engine.execute(block) else block()
    }

    // PHONEQUEUE P5 (REVIEW 2055 items 7b and 12; cl-7d-one-strip,
    // cl-6b-phone-sheet): on a note that owes write-conflict answers, the
    // strip names them, and the questions too when there are some. Its
    // sheet steps through the conflicts one line at a time; with questions
    // as well it has two tabs and opens on Conflicts, since they block the
    // note's text. A tab that runs out hands over to the other; past both,
    // the sheet closes.
    private fun loadConflictStrip(row: TreeModel.Row, open: Int, expand: Boolean, aimed: Aim? = null, from: Given.Asked? = null) {
        val frame = notebookFrame ?: return
        val of = screenNb ?: return
        reading(from) {
            if (from == null && !holds(of)) return@reading
            val answer = if (from != null) "ok:" + from.conflicts.ifEmpty { "[]" } else Engine.conflicts(row.id)
            if (!answer.startsWith("ok:")) { runOnUiThread { Toast.makeText(this, answer.removePrefix("error:"), Toast.LENGTH_LONG).show() }; return@reading }
            val lines = EngineJson.conflicts(answer.removePrefix("ok:"))
            val asked = when {
                open == 0 -> null
                from != null -> from.questions.takeIf { it.isNotEmpty() }?.let { "ok:$it" }
                else -> Engine.questions(row.id).takeIf { it.startsWith("ok:") }
            }
            val qsteps = asked?.let { EngineJson.questions(it.removePrefix("ok:")) }
                ?.let { AnswerModel.Steps(if (from != null) withGiven(row.id, it) else it) }?.takeIf { !it.done }
            if (lines.isEmpty() && qsteps == null) return@reading
            runOnUiThread {
                if (notebookFrame !== frame || tree?.byPage(pageUrl)?.id != row.id) return@runOnUiThread
                if (answerStrip?.takeIf { !it.closed } != null && answerNote == row.id) return@runOnUiThread
                val csteps = ConflictModel.Steps(lines)
                if (from != null) givenFor(row.id, true).forEach { csteps.given(it.line, it.version) }
                val both = lines.isNotEmpty() && qsteps != null
                aimed?.let { if (it.conflicts) csteps.startAtLine(it.line) else qsteps?.startAtLine(it.line) }
                // A press on a question comes up past the conflicts.
                var onConflicts = lines.isNotEmpty() && !(aimed?.conflicts == false && qsteps != null)
                val peek = views.conflictPeek(lines.size, if (both) open else 0, csteps.owedKept)
                var opened: Sheet? = null
                lateinit var show: (Int?) -> Unit
                fun questionsOpen(): Int = tree?.row(row.id)?.open ?: open
                fun body(focus: Int?): Sheet.Body {
                    val inner = if (onConflicts) views.conflictBody(csteps, both, { csteps.back(); show(null) }, givenWords(row.id, line = csteps.current?.line)) { v ->
                        if (v == null) { csteps.next(); show(null) } else saveConflict(of, row.id, csteps, v) { show(null) }
                    } else views.answerBody(qsteps!!, { qsteps.back(); show(null) }, { writes ->
                        if (writes.isEmpty()) { qsteps.next(); show(null) } else saveAnswers(of, row.id, qsteps, writes) { show(null) }
                    }, focus, givenWords(row.id, qsteps.current?.index))
                    return if (!both) inner else views.withTabs(views.tabs(csteps.owed, questionsOpen(), onConflicts, csteps.owedKept) { c -> onConflicts = c; show(null) }, inner)
                }
                show = { focus ->
                    // A tab that ran out hands over to the other.
                    if (onConflicts && csteps.done && qsteps?.done == false) onConflicts = false
                    else if (!onConflicts && qsteps?.done != false && !csteps.done) onConflicts = true
                    val s = opened
                    if (csteps.done && qsteps?.done != false) s?.close() else s?.replace(body(focus))
                }
                val strip = Sheet(this, screens, frame, body(null), halfStop = false, startFull = expand, peek = peek) {
                    if (answerStrip === opened) { answerStrip = null; answerNote = null; answerSteps = null; answerShow = null; answerConflicts = false; setStripSpace(0) }
                }
                strip.onStop = {
                    val now = tree?.row(row.id)
                    views.paintConflictPeek(peek, now?.conflicts ?: lines.size, if (both) now?.open ?: open else 0, sheetUp(strip), now?.kept ?: csteps.owedKept)
                    paintGivenStrip()
                }
                opened = strip
                answerStrip = strip
                answerPeek = peek
                answerNote = row.id
                answerConflicts = true
                // A tap on Other in the page opens the questions tab on it.
                answerSteps = qsteps
                answerShow = qsteps?.let { { focus: Int? -> onConflicts = false; show(focus) } }
                stripFromAsked = from != null
                strip.open()
                paintGivenStrip()
                setStripSpace(strip.peekHeight)
                sheet?.takeIf { !it.closed }?.raise()
                raiseFoot()
            }
        }
    }

    // "Resolve ›" on a conflict: the pick goes to the engine (0 keeps
    // mine, N takes version N), signed as an answer is; the page and the
    // counts are drawn again, and the sheet moves on.
    private fun saveConflict(of: String, note: Long, steps: ConflictModel.Steps, version: Int, then: () -> Unit) {
        val c = steps.current ?: return
        val chosen = c.versions.firstOrNull { it.number == version }
        val kept = Given.Entry(Given.Kind.CONFLICT, note, if (of == nb) tree?.row(note)?.title ?: "" else "", ConflictModel.question(c),
            if (chosen == null) ConflictModel.keep(c) else ConflictModel.take(chosen, c.versions.size),
            line = c.line, version = version, text = chosen?.text ?: c.mine)
        val keep = {
            give(listOf(kept), of)
            steps.saved(version)
            steps.next()
            then()
        }
        if (of != nb || readOnlyFor != null || behind()) {
            keep()
            return
        }
        engine.execute {
            if (!holds(of)) { runOnUiThread { keep() }; return@execute }
            val owed = owedOn(note, c.line)
            if (owed != null && !ConflictModel.asSeen(owed, c)) {
                runOnUiThread { notWritten(of, listOf(kept)) }
                return@execute
            }
            val result = answerSigner().let { (k, n) -> Engine.answerConflict(note, c.line, version, k, k?.publicKey, n) }
            Log.i(TAG, "sheet conflict note=$note line=${c.line} version=$version: ${result.take(80)}")
            if (!result.startsWith("ok:")) {
                runOnUiThread { Toast.makeText(this, result.removePrefix("error:"), Toast.LENGTH_LONG).show() }
                return@execute
            }
            val page = result.removePrefix("ok:")
            val rows = Engine.tree()
            if (rows.startsWith("ok:") && nb == of) tree = Drawer.parse(rows.removePrefix("ok:"))
            runOnUiThread {
                if (nb == of) {
                    restoreScroll = web.scrollY
                    web.loadUrl(PageUrl.of(page))
                    paintCounts()
                }
                steps.saved(version)
                steps.next()
                then()
            }
        }
    }

    // On the UI thread: a tap on Other in the page (REVIEW 2043 item 1, A).
    // When the note's strip holds that question and the option is a field,
    // the sheet opens at full height on it, Other picked and its field
    // ready to type into; true then, and nothing goes to the engine.
    private fun openOtherInSheet(note: Long, question: Int, option: Int): Boolean {
        val strip = answerStrip?.takeIf { !it.closed } ?: return false
        val steps = answerSteps ?: return false
        if (answerNote != note || !steps.startAt(question, option)) return false
        answerShow?.invoke(option)
        strip.expand()
        Log.i(TAG, "page Other opens the sheet: note=$note question=$question option=$option")
        return true
    }

    // --- What is given while another notebook syncs (Given; REVIEW 3133) ---

    private fun behind() = MidSync.behind(ReaderMemory.opening, nb)

    private fun doneOpening(id: String) {
        if (ReaderMemory.opening == id) ReaderMemory.opening = null
    }

    // On the engine thread: `id`'s copy is the one open now.
    private fun nowOpen(id: String) {
        openId = id
        doneOpening(id)
    }

    // On the engine thread: whether the copy open is `of`'s. A write made on
    // the screen goes into that copy and no other.
    private fun holds(of: String?) = opened && of != null && openId == of

    private fun given(id: String = nb ?: "none") = Given.Store(File(nbDir(id), "given2"), File(nbDir(id), "given"))

    // What the notebook's notes asked at its last publish, beside the copy:
    // the sheets read it while the engine is another notebook's.
    private fun askedFile(id: String) = File(nbDir(id), "asked")

    private fun askedFor(note: Long, at: String = nb ?: "none"): Given.Asked? =
        Given.readAsked(askedFile(at).takeIf { it.exists() }?.readText()).firstOrNull { it.note == note }

    // On the engine thread, with `id`'s copy open.
    private fun writeAsked(id: String, rows: String) {
        fun said(answer: String) = if (answer.startsWith("ok:")) answer.removePrefix("ok:") else ""
        val list = Drawer.parse(rows).rows.filter { it.open > 0 || it.conflicts > 0 }.map {
            Given.Asked(it.id, if (it.open > 0) said(Engine.questions(it.id)) else "",
                if (it.conflicts > 0) said(Engine.conflicts(it.id)) else "")
        }
        val tmp = File(askedFile(id).path + ".tmp")
        tmp.writeText(Given.writeAsked(list))
        if (!tmp.renameTo(askedFile(id))) Log.w(TAG, "asked: could not write ${askedFile(id).path}")
    }

    // On the engine thread, with `id`'s copy just opened: what was given for
    // it is written before anything else is done with it. The publish first:
    // the engine writes an answer's page, and refuses without one.
    private fun writeGiven(id: String) {
        val store = given(id)
        if (store.waiting().isNotEmpty()) {
            val index = Engine.publishIfChanged(pagesFor(id).also { it.parentFile?.mkdirs() }.path)
            // Its own notebook's: `pairedHome` may still be another's here.
            if (index.startsWith("ok:")) Given.replay(store, apply = { e ->
                val (k, n) = answerSigner(keptPairing(id)?.getString("home"))
                // With a digest the engine compares inside the write. Without
                // one the entry's words are compared here, and numbers alone
                // are not written.
                val words = e.words.ifEmpty { null }
                val said = if (words == null && numbersOnly(e)) "error:"
                else if ((words == null || e.kind == Given.Kind.CONFLICT) && !keptAsSeen(e)) "error:$CHANGED"
                else when (e.kind) {
                    Given.Kind.TAP -> Engine.answer(e.note, e.question, e.option, e.want, k, k?.publicKey, n, words)
                    Given.Kind.FILL -> Engine.answerText(e.note, e.question, e.option, e.text, k, k?.publicKey, n, words)
                    Given.Kind.CONFLICT -> Engine.answerConflict(e.note, e.line, e.version, k, k?.publicKey, n)
                }
                Log.i(TAG, "given ${e.kind} note=${e.note}: ${said.take(80)}")
                said
            }, shows = { e ->
                val lines = Engine.lines(e.note)
                Given.shows(e, if (lines.startsWith("ok:")) EngineJson.lines(lines.removePrefix("ok:")).firstOrNull { it.sid == e.line }?.text else null)
            })
            else Log.w(TAG, "given: not written, ${index.take(120)}")
        }
        if (store.all().any { it.refused != null }) runOnUiThread { tellNotSaved(id) }
    }

    // On the engine thread: the conflict owed on `line` of `note`, or null.
    private fun owedOn(note: Long, line: String): ConflictModel.Line? =
        Engine.conflicts(note).takeIf { it.startsWith("ok:") }
            ?.let { EngineJson.conflicts(it.removePrefix("ok:")) }?.firstOrNull { it.line == line }

    // A tap kept with no words of its question, only its numbers.
    private fun numbersOnly(e: Given.Entry) =
        e.kind == Given.Kind.TAP && e.asked == "Question ${e.question + 1}" && e.answer == "Option ${e.option + 1}"

    // On the engine thread: whether a kept answer's words are still the
    // note's.
    private fun keptAsSeen(e: Given.Entry): Boolean {
        if (e.kind == Given.Kind.CONFLICT) return owedOn(e.note, e.line)?.let { ConflictModel.asKept(it, e.version, e.text) } != false
        val now = Engine.everyQuestion(e.note).takeIf { it.startsWith("ok:") }
            ?.let { EngineJson.questions(it.removePrefix("ok:")) }.orEmpty()
        val words = if (e.kind == Given.Kind.TAP) mapOf(e.option to e.answer.removePrefix("Unticked: ")) else emptyMap()
        return AnswerModel.asSeen(now, e.question, e.asked, words)
    }

    // On the UI thread: a sheet's write that was not made, the note's words
    // being other than the sheet showed. It goes to the not-saved screen.
    private fun notWritten(of: String, kept: List<Given.Entry>, reason: String = CHANGED) {
        val store = given(of)
        kept.forEach { store.add(it.copy(refused = reason)) }
        if (of != nb) return
        dropAnswerStrip()
        paintCounts()
        tellNotSaved(of)
    }

    // On the UI thread: keeps what was just given and shows it as given.
    private fun give(entries: List<Given.Entry>, at: String = nb ?: "none") {
        val store = given(at)
        entries.forEach(store::add)
        if (at != nb) return
        paintGivenPage()
        paintGivenStrip()
    }

    private fun givenFor(note: Long, conflicts: Boolean): List<Given.Entry> =
        given().waiting().filter { it.note == note && (it.kind == Given.Kind.CONFLICT) == conflicts }

    // The words under a question or a conflict already given, or null.
    private fun givenWords(note: Long, question: Int? = null, line: String? = null): String? {
        val label = readOnlyFor ?: return null
        val any = if (line != null) givenFor(note, true).any { it.line == line }
        else givenFor(note, false).any { it.question == question }
        return if (any) Given.under(label) else null
    }

    // The saved questions, showing what has been given since.
    private fun withGiven(note: Long, list: List<AnswerModel.Open>): List<AnswerModel.Open> {
        val entries = givenFor(note, false)
        return list.map { q ->
            AnswerModel.settle(q, entries.filter { it.question == q.index && it.option < q.choices.size }.map {
                if (it.kind == Given.Kind.FILL) AnswerModel.Write.Fill(it.option, it.text) else AnswerModel.Write.Tap(it.option, it.want)
            })
        }
    }

    private fun entryFor(note: Long, q: AnswerModel.Open, w: AnswerModel.Write): Given.Entry {
        val title = tree?.row(note)?.title ?: ""
        val asked = AnswerModel.title(q.title)
        return when (w) {
            is AnswerModel.Write.Tap -> Given.Entry(Given.Kind.TAP, note, title, asked,
                (if (w.want) "" else "Unticked: ") + q.choices[w.option].text, question = q.index, option = w.option, want = w.want, words = q.words)
            is AnswerModel.Write.Fill -> Given.Entry(Given.Kind.FILL, note, title, asked, w.text,
                question = q.index, option = w.option, text = w.text, words = q.words)
        }
    }

    // A tap as it is kept: `words` is the digest the page sent with it. The
    // question's words come from what the last publish saved, and only when
    // they are the ones the page showed.
    private fun tapEntry(at: String, note: Long, question: Int, option: Int, want: Boolean, words: String): Given.Entry {
        // The tree's titles are the showing notebook's.
        val title = if (at == nb) tree?.row(note)?.title ?: "" else ""
        val q = askedFor(note, at)?.questions?.takeIf { it.isNotEmpty() }
            ?.let { saved -> EngineJson.questions(saved).firstOrNull { it.index == question && it.words == words } }
        return if (words.isNotEmpty() && q?.choices?.getOrNull(option)?.field == false)
            entryFor(note, q, AnswerModel.Write.Tap(option, want)).copy(title = title)
        else Given.Entry(Given.Kind.TAP, note, title, "Question ${question + 1}", "Option ${option + 1}",
            question = question, option = option, want = want, words = words)
    }

    // On the UI thread: a tap on a box in a page drawn while another
    // notebook syncs. False when the page's question was not saved.
    private fun giveTap(at: String, note: Long, question: Int, option: Int, want: Boolean, words: String): Boolean {
        if (at == nb && openOtherInSheet(note, question, option)) return true
        val saved = askedFor(note, at)?.questions?.takeIf { it.isNotEmpty() } ?: return false
        val q = EngineJson.questions(saved).firstOrNull { it.index == question } ?: return false
        val choice = q.choices.getOrNull(option) ?: return false
        if (choice.field) return false
        give(listOf(tapEntry(at, note, question, option, want, words)), at)
        return true
    }

    // On the engine thread: a tap whose notebook is not the one open is kept
    // beside its copy, and written when that copy is next opened.
    private fun keepTap(at: String, tap: Given.Entry) = given(at).add(tap)

    private fun keepTap(at: String, note: Long, question: Int, option: Int, want: Boolean, words: String) =
        given(at).add(tapEntry(at, note, question, option, want, words))

    // Marks what was given on the page showing, with the line under each.
    private fun paintGivenPage() {
        // While the notebook opens behind its pages the boxes are marked with no words under them.
        val label = readOnlyFor
        if (label == null && !behind()) return
        val row = tree?.byPage(pageUrl) ?: return
        val marks = org.json.JSONArray()
        for (e in givenFor(row.id, false))
            marks.put(org.json.JSONObject().put("q", e.question).put("o", e.option).put("want", e.want))
        if (marks.length() == 0) return
        web.evaluateJavascript(GIVEN_JS.replace("WORDS", org.json.JSONObject.quote(label?.let { Given.under(it) } ?: "")).replace("MARKS", marks.toString()), null)
    }

    // The strip's two sides, counting what was given on its note.
    private fun paintGivenStrip() {
        val label = readOnlyFor ?: return
        val peek = answerPeek ?: return
        val row = answerNote?.let { tree?.row(it) } ?: return
        val conflicts = row.conflicts > 0
        val given = givenFor(row.id, conflicts).map { if (conflicts) it.line else it.question.toString() }.distinct().size
        if (given == 0) return
        val all = if (conflicts) row.conflicts else row.open
        (peek.getChildAt(0) as android.widget.TextView).text = Given.foot((all - given).coerceAtLeast(0), given, conflicts)
        (peek.getChildAt(1) as android.widget.TextView).apply { text = Given.after(label); setTextColor(Palette.WARN) }
    }

    // Said once in this Activity for each; only Discard drops the words.
    private val toldNotSaved = mutableSetOf<Given.Entry>()

    private fun tellNotSaved(id: String) {
        if (id != nb || notebookFrame == null) return
        val e = given(id).all().firstOrNull { it.refused != null && it !in toldNotSaved } ?: return
        val body = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(screens.dp(20), 0, screens.dp(20), screens.dp(24)) }
        fun line(words: String, size: Float, color: Int = Palette.INK, bold: Boolean = false) =
            body.addView(screens.text(words, size, color, bold = bold), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = screens.dp(10) })
        line(Given.NOT_SAVED, 18f, bold = true)
        line(listOf(book(id).label, e.title).filter { it.isNotEmpty() }.joinToString(" - "), 13f, Palette.MUTED)
        line(e.asked, 15f, bold = true)
        line(Given.YOU_ANSWERED, 12f, Palette.MUTED)
        line(e.answer, 15f)
        e.refused?.takeIf { it.isNotEmpty() }?.let { line(it, 12f, Palette.WARN) }
        fun button(words: String, primary: Boolean, press: () -> Unit) =
            body.addView(screens.text(words, 15f, if (primary) android.graphics.Color.WHITE else Palette.INK, bold = true, gravity = Gravity.CENTER).apply {
                background = if (primary) screens.rounded(Palette.ACCENT, 22f) else screens.rounded(Palette.BG, 22f, Palette.RULE)
                setOnClickListener { press() }
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, screens.dp(44)).apply { topMargin = screens.dp(10) })
        button(Given.OPEN_NOTE, true) {
            closeSheet()
            tree?.row(e.note)?.let { web.loadUrl(PageUrl.of(File(pagesDir, it.page).path)) }
        }
        button(Given.COPY, false) {
            (getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager)
                .setPrimaryClip(android.content.ClipData.newPlainText("burl", e.answer))
        }
        button(Given.DISCARD, false) { given(id).remove(e); closeSheet(); tellNotSaved(id) }
        toldNotSaved += e
        openFullSheet(body)
    }

    // --- The foot: the snackbar or the banner, above the answers strip ---

    private fun footParams() = FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        Gravity.BOTTOM).apply {
        setMargins(screens.dp(12), 0, screens.dp(12), screens.dp(12) + (answerStrip?.takeIf { !it.closed }?.peekHeight
            ?: waitingStrip?.layoutParams?.height ?: 0))
    }

    // A strip that opens after the foot was shown would cover it (seen on
    // the S24, run (e): "Synced Trips" hidden under Watering plan's answers
    // strip). The foot moves up above the strip and in front of it.
    private fun raiseFoot() {
        footView?.let { it.layoutParams = footParams(); it.bringToFront(); it.translationZ = screens.dp(12).toFloat() }
    }

    // The frame on screen, Notebooks or the notebook: a foot shown from
    // Notebooks (Sync all, a queued sync, a notebook that waits) went to the
    // notebook's frame, off screen (seen on the S24, run (e)).
    private fun shownFrame(): FrameLayout? =
        (root.getChildAt(0) as? FrameLayout)?.takeIf { it === listFrame || it === notebookFrame } ?: notebookFrame

    private fun showFoot(view: View, hideAfterMs: Long, frame: FrameLayout? = shownFrame()) {
        clearFoot()
        footView = view
        // Above a sheet's panel, whose elevation would draw it over the foot.
        view.translationZ = screens.dp(12).toFloat()
        frame?.addView(view, footParams())
        if (hideAfterMs > 0) view.postDelayed({ if (footView === view) clearFoot() }, hideAfterMs)
    }

    private fun clearFoot() {
        footView?.let { (it.parent as? ViewGroup)?.removeView(it) }
        footView = null
    }

    // Phone outcomes review (plan 1507, items 1 and 4): the outcomes the
    // foot holds now. One sync's outcome shows as its own notice, `alone`,
    // as before. When another sync ends while an outcome notice is still
    // there, the foot becomes one summary of every outcome since, instead
    // of the later notice replacing the earlier (seen in run (f): Trips's
    // cancel gone 1.2 s later under "Synced Recipes").
    private val footRows = mutableListOf<OutcomeSummary.Row>()
    private var footOutcome: View? = null
    // The outcome notice is held while syncs in the line are still to run
    // (OutcomeSummary.lineBusy; device run (g), G3).
    private var footHeld = false

    private fun showOutcome(row: OutcomeSummary.Row, alone: View, hideAfterMs: Long, frame: FrameLayout? = shownFrame()) {
        if (footView == null || footView !== footOutcome) footRows.clear()
        footRows += row
        val rows = OutcomeSummary.ordered(footRows)
        val view = if (rows.size == 1) alone else views.summary(OutcomeSummary.title(rows), rows,
            onHistory = { clearFoot(); openHistory(rows.first().notebookId) }, onClose = { clearFoot() })
        footHeld = OutcomeSummary.lineBusy(row.notebookId, queue.running, queue.waitingIds())
        showFoot(view, OutcomeSummary.hideAfter(rows.size, footHeld, hideAfterMs, SyncWords.BANNER_HIDE_MS), frame)
        footOutcome = view
    }

    // A screen redrawn while the foot shows takes the foot with it; it was
    // left on the old frame, off screen (device run (g), G1: "Trips sync
    // canceled" unseen while Recipes, next in line, synced).
    private fun carryFoot(frame: FrameLayout) {
        footView?.let { (it.parent as? ViewGroup)?.removeView(it); frame.addView(it, footParams()) }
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
    // `id` is another notebook's when the outcome summary's "Sync history ›"
    // names one first (phone outcomes review, plan 1507): its own log.
    private var historyFrame: FrameLayout? = null
    private fun openHistory(id: String? = nb) {
        val other = id?.takeIf { it != nb }
        val home = other?.let { book(it).home } ?: CopyAge.homeName(prefs.getString("home", null), address())
        val label = other?.let { book(it).label } ?: prefs.getString("label", null) ?: "burl"
        val frame = FrameLayout(this)
        frame.addView(synclogs.history(SyncLog.read(other?.let { logFile(it) } ?: logFile()), label, home, System.currentTimeMillis(),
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

    // The bar a sync ended with, and that sync's time: opening its details,
    // by the bar's "See what" or any other way, closes the bar.
    private var entryNotice: Pair<Long, View>? = null

    // The entry written at `at`: the sheet over the notebook, as the
    // snackbar's "See what" and the result notification open it.
    private fun openEntry(at: Long) {
        val e = SyncLog.find(logFile(), at) ?: return
        val frame = notebookFrame ?: return
        showEntrySheet(frame, e)
        entryNotice?.let { (of, bar) -> if (of == at && footView === bar) clearFoot() }
    }

    // The conflict list behind the bar's button (conflict-list-a.svg).
    private fun openConflicts() {
        engine.execute {
            val answer = Engine.conflictList()
            Log.i(TAG, "conflicts: ${answer.take(80)}")
            if (!answer.startsWith("ok:")) { runOnUiThread { Toast.makeText(this, answer.removePrefix("error:"), Toast.LENGTH_LONG).show() }; return@execute }
            val noted = EngineJson.conflictList(answer.removePrefix("ok:"))
            runOnUiThread { openSheet(views.conflictListBody(noted) { sid, line -> openAimed(sid, line, conflicts = true) }) }
        }
    }

    // A list's row, or the one thing a pill counted: land on its line with
    // the sheet up on it.
    private fun openAimed(sid: String, line: String, conflicts: Boolean) {
        closeSheet()
        aim = Aim(sid, line, conflicts)
        openLink(BurlLink(sid, line))
    }

    // A card's pill: that notebook, then its one question or conflict, or
    // the list of them. While a sync holds the engine it opens the notebook
    // only, as the card does.
    private fun pressPill(id: String, conflicts: Boolean) {
        val busy = syncingId != null
        switchTo(id)
        if (busy) return
        engine.execute {
            if (nb != id || !opened) return@execute
            val answer = if (conflicts) Engine.conflictList() else Engine.bell()
            if (!answer.startsWith("ok:")) return@execute
            val json = answer.removePrefix("ok:")
            val items = if (conflicts) EngineJson.conflictList(json).flatMap { n -> n.lines.map { n.sid to it.line } }
                else EngineJson.bell(json).flatMap { n -> n.questions.map { n.sid to it.line } }
            runOnUiThread {
                val one = items.singleOrNull()
                if (one != null) openAimed(one.first, one.second, conflicts)
                else if (items.isNotEmpty()) { if (conflicts) openConflicts() else openBell() }
            }
        }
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
                openSheet(views.bellBody(asked) { sid, line -> openAimed(sid, line, conflicts = false) })
            }
        }
    }

    // On the engine thread: the sheet's writes for the question showing, in
    // order. A refusal stops there and says why, and the sheet stays on the
    // question; otherwise the page and the counts are redrawn and `then`
    // runs with the sheet moved on.
    private fun saveAnswers(of: String, note: Long, steps: AnswerModel.Steps, writes: List<AnswerModel.Write>, then: () -> Unit) {
        val q = steps.current ?: return
        // The tree's titles are the showing notebook's.
        val kept = writes.map { entryFor(note, q, it) }.map { if (of == nb) it else it.copy(title = "") }
        if (q.words.isEmpty()) {
            notWritten(of, kept, "")
            return
        }
        val keep = {
            give(kept, of)
            steps.saved(writes)
            steps.next()
            then()
        }
        if (of != nb || readOnlyFor != null || behind()) {
            keep()
            return
        }
        engine.execute {
            if (!holds(of)) { runOnUiThread { keep() }; return@execute }
            val now = Engine.everyQuestion(note).takeIf { it.startsWith("ok:") }
                ?.let { EngineJson.questions(it.removePrefix("ok:")) }.orEmpty()
            if (!AnswerModel.asSeen(now, q.index, q.title, AnswerModel.words(q), q.choices.size)) {
                runOnUiThread { notWritten(of, kept) }
                return@execute
            }
            var page: String? = null
            for (w in writes) {
                val result = when (w) {
                    is AnswerModel.Write.Tap -> answerSigner().let { (k, n) -> Engine.answer(note, q.index, w.option, w.want, k, k?.publicKey, n, q.words.ifEmpty { null }) }
                    is AnswerModel.Write.Fill -> answerSigner().let { (k, n) -> Engine.answerText(note, q.index, w.option, w.text, k, k?.publicKey, n, q.words.ifEmpty { null }) }
                }
                Log.i(TAG, "sheet answer note=$note question=${q.index} $w: ${result.take(80)}")
                if (!result.startsWith("ok:")) {
                    runOnUiThread { Toast.makeText(this, result.removePrefix("error:"), Toast.LENGTH_LONG).show() }
                    return@execute
                }
                page = result.removePrefix("ok:")
            }
            val rows = Engine.tree()
            if (rows.startsWith("ok:") && nb == of) tree = Drawer.parse(rows.removePrefix("ok:"))
            runOnUiThread {
                if (nb == of) {
                    page?.let { restoreScroll = web.scrollY; web.loadUrl(PageUrl.of(it)) }
                    paintCounts()
                }
                // Held as written, so Back shows it (REVIEW 2043 item 3).
                steps.saved(writes)
                steps.next()
                then()
            }
        }
    }

    // android-tree.svg, over the page. `focusSearch` opens it with its
    // search box focused and the keyboard up.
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
            onOpen = { row -> closeDrawer(); web.loadUrl(PageUrl.of(File(pagesDir, row.page).path)) },
            onOpenLink = { link -> closeDrawer(); openLink(link) },
            onClose = { closeDrawer() },
            focusSearch = focusSearch,
            history = HistoryRow(SyncLog.last(SyncLog.read(logFile()))) { closeDrawer(); openHistory() },
            count = Notebooks.headCount(books),
            onNotebooks = { showNotebooks() })
        frame.addView(view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        drawerView = view
    }

    // The top bar's tree button (REVIEW 1908 item 1; once the pill's Tree):
    // open the drawer, or close it when it is open (Gestures.pillTap).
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
        // Plan 247 slice B2: leaving the screen is an idle point, so the copies
        // due and the open one are compacted. A rotation stops this Activity
        // too, and the next one's first draw would wait behind the compaction.
        if (!isChangingConfigurations) {
            compactEach(compaction.leaving(syncing = SyncRunner.running || queue.running != null, open = nb))
        }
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

    // A tapped file attached to a note (HandedOut.kt).
    private fun openAttached(url: String) {
        val dir = pagesDir
        HandedOut.open(this, root, url, dir, stillHere = { pagesDir == dir }) { showPictures(listOf(Pictures.Picture(false, it)), 0) }
    }

    private fun showPictures(items: List<Pictures.Picture>, index: Int) {
        val viewer = pictureViewer?.takeIf { pictureDir == pagesDir }
            ?: PictureViewer(this, pagesDir) { }.also { pictureViewer = it; pictureDir = pagesDir }
        viewer.show(root, items, index)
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
    private fun answer(generation: Int, note: Long, question: Int, option: Int, want: Boolean, words: String,
                       seen: Given.Entry? = null) {
        val of = openId
        val result = answerSigner().let { (k, n) -> Engine.answer(note, question, option, want, k, k?.publicKey, n, words) }
        Log.i(TAG, "answer note=$note question=$question option=$option want=$want: $result")
        if (result.startsWith("ok:")) runOnUiThread {
            // Another notebook may show by now: its page stays.
            if (of != null && nb != of) return@runOnUiThread
            restoreScroll = web.scrollY
            web.loadUrl(PageUrl.of(result.removePrefix("ok:")))
        }
        else {
            // Nothing reloads, so this page may answer again.
            taps.release(generation)
            val said = result.removePrefix("error:")
            val lost = if (said == CHANGED && of != null) seen ?: tapEntry(of, note, question, option, want, words) else null
            runOnUiThread {
                if (lost != null) notWritten(of!!, listOf(lost))
                else Toast.makeText(this, AnswerModel.pageRefusal(said), Toast.LENGTH_LONG).show()
            }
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
        ReaderMemory.page?.let { loadResuming(it) }
        // A sync that ended between the check and the attach left its outcome.
        engine.execute { SyncRunner.takePending()?.let { syncDone(it) } }
    }

    private fun load(path: String) = runOnUiThread { web.loadUrl(PageUrl.of(path)) }

    // Loads the notebook's index page or, the first time after a new
    // Activity, the note and scroll the one before it saved (ROTATEROOT).
    // publishAndShow runs after every sync too, so the saved place is
    // used once.
    private fun loadResuming(index: String) {
        val saved = resumeAt
        resumeAt = null
        val (saidPage, saidScroll) = ReadingPlace.resume(saved, nb, pagesDir, index) { File(it).isFile }
        val page = PageGone.instead(saidPage, pagesDir, prefs.getString(PageGone.KEY, null))
        val scroll = if (page == saidPage) saidScroll else -1
        if (saved != null) Log.i(TAG, "resume: ${saved.page} at ${saved.scroll} -> $page at $scroll")
        runOnUiThread {
            if (scroll >= 0) restoreScroll = scroll
            web.loadUrl(PageUrl.of(page))
        }
    }

    // ROTATEROOT: the note showing and its scroll, for the Activity that
    // replaces this one. Rotation keeps this one (the manifest's
    // configChanges); a dark-mode switch, a font-size change, or the system
    // ending the app in the background does not.
    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (!::web.isInitialized) return
        ReadingPlace.save(nb, pageUrl, pagesDir, web.scrollY)?.let {
            outState.putString(ReadingPlace.NOTEBOOK, it.notebook)
            outState.putString(ReadingPlace.PAGE, it.page)
            outState.putInt(ReadingPlace.SCROLL, it.scroll)
        }
    }

    private fun show(message: String) = runOnUiThread {
        Log.w(TAG, message)
        showNotebook()
        web.loadDataWithBaseURL(null, "<html><body><p>" + android.text.Html.escapeHtml(message) + "</p></body></html>",
            "text/html", "utf-8", null)
    }

    // Called by the page's script on WebView's own thread; hands the tap to
    // the engine thread and returns at once. It refuses unless the page
    // showing is one of the exported pages, so a page that got in by
    // some other road still cannot answer.
    //
    // **This check is not enough on its own, and it relies on the pages.**
    // Chromium does not promise onPageStarted reaches us before a new
    // document's first script runs, so for a moment pageUrl can still name
    // the last local page (burl-support2's second look, 2026-11-19). That is
    // safe because the view opens the exported pages and .txt files and
    // nothing else (NAV-POLICY), and no exported page leads elsewhere:
    // publish never passes cmark UNSAFE, so raw HTML, iframes and
    // javascript:/data:/file: links are stripped; a todo.txt word becomes a
    // link only for https?://; and every other href is one burl writes to its
    // own pages and files. A change that lets raw HTML or an arbitrary href into
    // a page must add a defence here first.
    inner class Bridge {
        @JavascriptInterface
        fun answer(generation: Int, note: String, question: Int, option: Int, want: Boolean, words: String) {
            // The notebook tapped in, read once: a press may follow before the
            // write has its turn.
            val at = nb ?: return
            val page = pageUrl
            if (!LinkPolicy.isPage(page, pagesFor(at).path)) { // BRIDGE-GUARD
                Log.w(TAG, "bridge refused: $page is not the published notebook")
                return
            }
            val id = note.toLongOrNull() ?: return
            // A page with no digest of its question's words: nothing is written,
            // and nothing says the note changed.
            if (words.isEmpty()) {
                runOnUiThread { notWritten(at, listOf(tapEntry(at, id, question, option, want, words)), "") }
                return
            }
            // Opening behind its pages: kept, or, for a box the last publish
            // did not save, written when the open's turn has passed.
            if (behind()) {
                runOnUiThread {
                    if (!giveTap(at, id, question, option, want, words) && taps.admit(generation))
                        engine.execute {
                            if (holds(at)) {
                                // A newer press may have left this open with nothing published.
                                publishChanged(at)
                                answer(generation, id, question, option, want, words)
                            } else { keepTap(at, id, question, option, want, words); taps.release(generation) }
                        }
                }
                return
            }
            // M7: drawn from its pages while another notebook syncs; the
            // copy is not open, so the answer waits (MidSync).
            readOnlyFor?.let { label ->
                runOnUiThread {
                    if (!giveTap(at, id, question, option, want, words)) Toast.makeText(this@MainActivity, MidSync.writesWait(label), Toast.LENGTH_LONG).show()
                }
                return
            }
            if (!taps.admit(generation)) { // TAP-GATE
                Log.w(TAG, "tap dropped: page $generation already answered or replaced (note=$id option=$option want=$want)")
                return
            }
            // A tap on Other opens the sheet on its question instead (REVIEW
            // 2043 item 1, A); the sheet's state is the UI thread's, so the
            // choice is made there and only an answer goes on to the engine.
            runOnUiThread {
                if (openOtherInSheet(id, question, option)) taps.release(generation)
                else {
                    // Taken now, at the tap.
                    val seen = tapEntry(at, id, question, option, want, words)
                    engine.execute {
                        if (holds(at)) this@MainActivity.answer(generation, id, question, option, want, words, seen)
                        else { keepTap(at, seen); taps.release(generation) }
                    }
                }
            }
        }

        // A tap on a remark mark (REMARK_JS): `first` and `last` are its
        // block's source lines. The same guard as an answer's, since it
        // opens a sheet.
        @JavascriptInterface
        fun remarks(first: Int, last: Int) {
            val page = pageUrl
            if (!LinkPolicy.isPage(page, pagesDir)) { // BRIDGE-GUARD
                Log.w(TAG, "bridge refused: $page is not the published notebook")
                return
            }
            runOnUiThread { openRemarkList(first, last) }
        }

        // A tap on a picture or a diagram in the page (Pictures.CLICK_JS):
        // `index` is the tapped one in `raw`, the page's pictures. The same
        // guard as an answer's, since it opens a screen over the notebook.
        @JavascriptInterface
        fun pictures(index: Int, raw: String) {
            val page = pageUrl
            if (!LinkPolicy.isPage(page, pagesDir)) { // BRIDGE-GUARD
                Log.w(TAG, "bridge refused: $page is not the published notebook")
                return
            }
            val opened = Pictures.parse(raw, pagesDir, index)
            if (opened.index < 0) return
            runOnUiThread { showPictures(opened.items, opened.index) }
        }
    }
}

// SLEEP-1: what a sync was asked to do and what the screen was before it,
// carried through SyncRunner so the Activity attached at its end can finish
// it, whichever Activity that is.
// `id` is the notebook syncing (M7): the one showing can change while it runs.
internal class SyncCtx(val treeBefore: TreeModel?, val note: String, val addr: String, val signed: Boolean, val id: String?)

// What the last Activity left for the next one: the page it showed, the
// tree and the copy's age, and whether libburl has the notebook open. One per
// process, like `EngineThread`.
internal object ReaderMemory {
    @Volatile var page: String? = null
    @Volatile var tree: TreeModel? = null
    @Volatile var pulledAt: java.time.Instant? = null
    @Volatile var engineOpen = false
    // M7: the label of the notebook whose sync holds the engine while the
    // one showing was drawn from its pages; null when writes can go through.
    @Volatile var readOnlyFor: String? = null
    // The notebook shown from its pages while it opens behind them.
    @Volatile var opening: String? = null
    // M8: the syncs asked for, one running and the rest in line.
    val queue = SyncQueue()
    // Plan 247 slice B2: the notebooks whose copies a sync grew, waiting for
    // an idle point to be compacted.
    val compaction = CompactionDue()
}
