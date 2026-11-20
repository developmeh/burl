import co.burl.droid.TapGate

// Run by the APK's build (android/flake-module.nix): a failure stops the
// APK from being built. One answer per page, and only from the page
// showing (TapGate's comment says why).
fun main() {
    var failures = 0
    fun check(what: String, ok: Boolean) {
        if (!ok) { failures++; println("FAIL: $what") } else println("ok: $what")
    }

    val gate = TapGate()
    val first = gate.newPage()
    check("a tap on the page showing answers", gate.admit(first))
    check("a second call from the same page does not", !gate.admit(first))

    val second = gate.newPage()
    check("a call from the page that was replaced does not", !gate.admit(first))
    check("a tap on the new page answers", gate.admit(second))

    val third = gate.newPage()
    check("a refused answer, released, lets the next tap on that page answer",
        gate.admit(third).also { gate.release(third) } && gate.admit(third))
    val fourth = gate.newPage()
    gate.release(third)
    check("releasing a replaced page's answer does not open the new page twice",
        gate.admit(fourth) && !gate.admit(fourth))

    val fifth = gate.newPage()
    check("a generation never issued does not answer", !gate.admit(fifth + 1))

    if (failures > 0) {
        println("$failures check(s) failed")
        kotlin.system.exitProcess(1)
    }
    println("all tap gate checks passed")
}
