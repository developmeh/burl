import co.burl.droid.LocalNetwork

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. Connect asks for the local-network permission when
// it is not held, and calls home only once the answer is back.
fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    var held = false
    var asks = 0
    var calls = 0
    val gate = LocalNetwork(granted = { held }, ask = { asks++ })

    gate.beforeConnect { calls++ }
    check("Connect asks for the permission when it is not held", asks == 1)
    check("and does not call home before the answer", calls == 0)
    gate.answered()
    check("the answer lets the call go ahead, once", calls == 1)
    gate.answered()
    check("a second answer calls nothing more", calls == 1)

    held = true
    gate.beforeConnect { calls++ }
    check("with the permission held, Connect calls home at once", calls == 2)
    check("and asks nothing", asks == 1)

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all local network checks passed")
}
