package co.burl.droid

// Asks for Android's local-network permission before the first call home
// (plan 1507, DROID-LANNET).
//
// Android 17 blocks an app's connections to addresses on the local network
// unless it holds android.permission.ACCESS_LOCAL_NETWORK, a runtime
// permission. Measured on Paul's S24 (Android 17, targetSdk 37) on
// 2026-11-19: on home Wi-Fi the app got no answer from 192.168.1.42:7373,
// while the same request from `adb shell` reached it, and the same request
// run as the app's own user timed out. Over the VPN the address is not
// local, so DROID-PULL's VPN run (AC 3) worked without it.
//
// Every call home (the picker's list, a pull, a sync) starts from the
// connect screen's button, so the button runs through `beforeConnect`.
// When the permission is missing, the system asks once, and the call goes
// ahead once the person has answered, whichever way: a refusal still
// leaves the VPN route, where the permission does not apply.
//
// No Android types, so test/LocalNetworkTest.kt runs it on the JVM.
class LocalNetwork(private val granted: () -> Boolean, private val ask: () -> Unit) {
    private var waiting: (() -> Unit)? = null

    // Runs `call` now if the permission is held; otherwise asks for it and
    // runs `call` when the answer comes back (`answered`).
    fun beforeConnect(call: () -> Unit) {
        if (granted()) {
            call()
            return
        }
        waiting = call
        ask()
    }

    // The system's answer to the request arrived: run the call it held up.
    fun answered() {
        val call = waiting
        waiting = null
        call?.invoke()
    }

    companion object {
        // Not a constant in the SDK this app compiles against.
        const val PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
        const val REQUEST = 17
    }
}
