package co.burl.droid

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.WebResourceRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.TextView
import android.widget.Toast

// DROID-IMAGE (plan 1507, note 1673): the full-screen viewer over a note.
// Pictures.kt decides which pictures, which one a swipe means and what the
// page is; this draws it and passes the finger through.
//
// The viewer is a second WebView with no bridge and no script, so nothing it
// shows can answer a question or reach the engine. It loads the picture
// from the published notebook only (Pictures.parse dropped everything else)
// and refuses every navigation. The WebView's own pinch and pan do the
// zooming (its viewport allows up to MAX_ZOOM times fit); this adds a
// double-tap of its own, paging between pictures when the picture is at fit
// size, the close button, and the count.
class PictureViewer(
    private val a: Activity,
    private val pagesDir: String,
    private val onClosed: () -> Unit,
) {
    companion object {
        // The viewport's maximum-scale (Pictures.html), as a multiple of fit.
        const val MAX_ZOOM = 8f
    }

    private var layer: FrameLayout? = null
    private var web: WebView? = null
    private var items: List<Pictures.Picture> = emptyList()
    private var index = 0
    // The scale the WebView settled on once the page laid out: "fit".
    private var fitScale = 0f
    private lateinit var count: TextView
    private lateinit var dots: TextView

    val isOpen: Boolean get() = layer != null

    private fun dp(v: Int): Int = (v * a.resources.displayMetrics.density).toInt()

    @android.annotation.SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
    fun show(host: FrameLayout, pictures: List<Pictures.Picture>, start: Int) {
        if (layer != null || pictures.isEmpty()) return
        items = pictures
        index = start.coerceIn(0, pictures.size - 1)

        val w = WebView(a)
        w.settings.javaScriptEnabled = false
        w.settings.allowFileAccess = true
        w.settings.allowContentAccess = false
        w.settings.blockNetworkLoads = true
        w.settings.setSupportZoom(true)
        w.settings.builtInZoomControls = true
        w.settings.displayZoomControls = false
        w.settings.useWideViewPort = true
        w.settings.loadWithOverviewMode = true
        w.setBackgroundColor(Color.BLACK)
        w.webViewClient = object : WebViewClient() {
            // Nothing a picture's page does leads anywhere.
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean = true
            // The picture's renderer can die as the page's can (PageGone).
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                close()
                Toast.makeText(a, PageGone.WORDS, Toast.LENGTH_LONG).show()
                return true
            }
            override fun onPageFinished(view: WebView, url: String) {
                // After layout, as the page's scroll restore waits for.
                view.postDelayed({ fitScale = view.scale }, 200)
            }
        }
        // The viewer's own double-tap: fit zooms in at the tapped point, and
        // zoomed goes back to fit (S24 run check C: the WebView's did nothing
        // on a full-width picture). Pictures decides the factor and the scroll.
        val doubleTap = android.view.GestureDetector(a, object : android.view.GestureDetector.SimpleOnGestureListener() {
            override fun onDoubleTap(e: MotionEvent): Boolean {
                if (fitScale <= 0f) return true // fit is not known yet
                val scale = w.scale
                val factor = Pictures.doubleTapFactor(scale, fitScale, fitScale * MAX_ZOOM)
                val newScale = scale * factor
                val sx = Pictures.anchoredScroll(e.x, w.scrollX.toFloat(), scale, newScale)
                val sy = Pictures.anchoredScroll(e.y, w.scrollY.toFloat(), scale, newScale)
                val toFit = factor < 1f
                w.zoomBy(factor)
                // After the zoom has settled; back to fit sits at the top left.
                w.postDelayed({ w.scrollTo(if (toFit) 0 else sx.toInt(), if (toFit) 0 else sy.toInt()) }, 350)
                return true
            }
        })
        var downX = 0f; var downY = 0f; var single = true
        w.setOnTouchListener { _, e ->
            doubleTap.onTouchEvent(e)
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downX = e.x; downY = e.y; single = true }
                // A second finger is a pinch: the lift that ends it is not a swipe.
                MotionEvent.ACTION_POINTER_DOWN -> single = false
                MotionEvent.ACTION_UP -> if (single) {
                    // Until fit is known nothing pages: a swipe may be a pan.
                    val zoomed = fitScale <= 0f || Pictures.zoomed(w.scale, fitScale)
                    val delta = Pictures.swipe(e.x - downX, e.y - downY, zoomed, 120 * a.resources.displayMetrics.density)
                    if (delta != 0) go(delta)
                }
            }
            false // the WebView still pinches, pans and double-taps
        }

        val l = FrameLayout(a)
        l.setBackgroundColor(Color.BLACK)
        l.isClickable = true // nothing under the viewer sees a touch
        l.addView(w, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        val close = pill("✕", 22f)
        close.contentDescription = "Close"
        close.setOnClickListener { close() }
        l.addView(close, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.TOP or Gravity.START).apply { setMargins(dp(16), dp(16), 0, 0) })

        count = pill("", 15f)
        count.setPadding(dp(14), 0, dp(14), 0)
        l.addView(count, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(40), Gravity.TOP or Gravity.END).apply { setMargins(0, dp(20), dp(16), 0) })

        dots = TextView(a)
        dots.setTextColor(Color.WHITE)
        dots.textSize = 14f
        l.addView(dots, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { setMargins(0, 0, 0, dp(24)) })

        layer = l
        web = w
        host.addView(l, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        load()
    }

    private fun pill(text: String, size: Float): TextView = TextView(a).apply {
        this.text = text
        textSize = size
        setTextColor(Color.WHITE)
        gravity = Gravity.CENTER
        background = GradientDrawable().apply { setColor(0xCC222222.toInt()); cornerRadius = dp(24).toFloat() }
    }

    private fun go(delta: Int) {
        val next = Pictures.step(index, items.size, delta)
        if (next == index) return
        index = next
        load()
    }

    private fun load() {
        fitScale = 0f
        count.text = Pictures.count(index, items.size)
        count.visibility = if (items.size > 1) View.VISIBLE else View.GONE
        dots.text = Pictures.dots(index, items.size)
        web?.loadDataWithBaseURL(PageUrl.of("$pagesDir/"), Pictures.html(items[index], pagesDir), "text/html", "utf-8", null)
    }

    fun close() {
        val l = layer ?: return
        (l.parent as? ViewGroup)?.removeView(l)
        web?.destroy()
        web = null
        layer = null
        onClosed()
    }
}
