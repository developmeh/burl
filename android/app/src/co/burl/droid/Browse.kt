package co.burl.droid

import android.app.Activity
import android.content.Context
import android.net.nsd.DiscoveryRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.util.Log
import java.net.NetworkInterface
import java.net.SocketException

// Plan 1507, SLICE DROID-MULTI, m3r-add-found (plan 1629 D3, Paul:
// "added mdns"): browses _burl._tcp on the network the phone is on while
// "Add a notebook" shows, and hands each advert it resolves to Found.row.
// The phone had no mDNS before this. Android delivers multicast to an
// app only while it holds a MulticastLock, so one is held for exactly as
// long as the browse runs.
//
// NsdManager resolves one service at a time, so adverts wait in a queue
// and are resolved in turn. `onRows` runs on the UI thread with every row
// found so far, keyed by the advert's instance name.
// With a `subtype` (Found.subtype) only the computers that answer to it are
// listed: plan 187, LINKHOME part 6.
class Browse(private val a: Activity, private val subtype: String? = null,
             private val onRows: (Map<String, Found.Row>) -> Unit) {
    private val nsd = a.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val lock = (a.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
        .createMulticastLock("burl-browse").apply { setReferenceCounted(false) }
    private val rows = linkedMapOf<String, Found.Row>()
    private val waiting = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var running = false

    private val discovery = object : NsdManager.DiscoveryListener {
        override fun onDiscoveryStarted(type: String) { Log.i(TAG, "browse: started $type") }
        override fun onDiscoveryStopped(type: String) { Log.i(TAG, "browse: stopped") }
        override fun onStartDiscoveryFailed(type: String, code: Int) { Log.w(TAG, "browse: start failed $code") }
        override fun onStopDiscoveryFailed(type: String, code: Int) { Log.w(TAG, "browse: stop failed $code") }
        override fun onServiceFound(info: NsdServiceInfo) = a.runOnUiThread {
            if (subtype == null || rows.size + waiting.size < Found.LOOK_KEPT) { waiting.addLast(info); next() }
        }
        override fun onServiceLost(info: NsdServiceInfo) = a.runOnUiThread {
            if (rows.remove(info.serviceName) != null) onRows(LinkedHashMap(rows))
        }
    }

    // False when the browse could not be asked for. A browse by subtype needs
    // a DiscoveryRequest, which this phone's Android may not have: the caller
    // then shows what it shows with no browse.
    fun start(): Boolean {
        if (running) return true
        running = true
        lock.acquire()
        if (subtype == null) {
            nsd.discoverServices(Found.SERVICE, NsdManager.PROTOCOL_DNS_SD, discovery)
            return true
        }
        return try {
            val asked = DiscoveryRequest.Builder(Found.SERVICE).setSubtype(subtype).build()
            nsd.discoverServices(asked, a.mainExecutor, discovery)
            true
        } catch (e: Throwable) { // a missing method is an Error, not an Exception
            Log.w(TAG, "browse: no lookup by subtype here: $e")
            running = false
            lock.release()
            false
        }
    }

    fun stop() {
        if (!running) return
        running = false
        try { nsd.stopServiceDiscovery(discovery) } catch (e: IllegalArgumentException) { Log.w(TAG, "browse: $e") }
        if (lock.isHeld) lock.release()
        waiting.clear()
    }

    // On the UI thread: resolve the next advert waiting, if none is being.
    @Suppress("DEPRECATION") // resolveService: its replacement needs API 34, and it still answers
    private fun next() {
        if (resolving || !running) return
        val info = waiting.removeFirstOrNull() ?: return
        resolving = true
        nsd.resolveService(info, object : NsdManager.ResolveListener {
            override fun onResolveFailed(info: NsdServiceInfo, code: Int) = a.runOnUiThread {
                Log.w(TAG, "browse: could not resolve ${info.serviceName}: $code")
                resolving = false; next()
            }
            override fun onServiceResolved(info: NsdServiceInfo) = a.runOnUiThread {
                resolving = false
                val host = info.host?.hostAddress
                val txt = info.attributes.mapValues { (_, v) -> v?.toString(Charsets.UTF_8) ?: "" }
                // A look for a link's notebook drops an address off this network
                // before there is a row for it.
                val row = host?.takeIf { subtype == null || Found.near(it, subnets()) }
                    ?.let { Found.row(info.serviceName, it, info.port, txt) }
                Log.i(TAG, "browse: ${info.serviceName} at $host:${info.port} -> $row")
                // A look takes only an answer that states a key.
                if (row != null && running && (subtype == null || row.key != null)) {
                    rows[info.serviceName] = row
                    onRows(LinkedHashMap(rows))
                }
                next()
            }
        })
    }

    // The addresses and prefix lengths of every network the phone is on. Read
    // from the interfaces and not from the default network, which is the
    // mobile one on a Wi-Fi with no internet, and which a hotspot is not. A
    // tunnel (point-to-point) is not a network the question went to.
    private fun subnets(): List<Pair<ByteArray, Int>> = try {
        NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
            .filter { it.isUp && !it.isLoopback && !it.isPointToPoint }
            .flatMap { face -> face.interfaceAddresses.map { it.address.address to it.networkPrefixLength.toInt() } }
    } catch (e: SocketException) {
        Log.w(TAG, "browse: cannot read this phone's networks: $e")
        emptyList()
    }

    companion object { const val TAG = "burl-browse" }
}
