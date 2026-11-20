package co.burl.droid

// One answer per page, and only from the page showing (plan 1507,
// DROID-PULL, the coordinator's ask after the S24 run of 2026-11-19).
//
// On the S24 a fast pair of taps logged three answer calls. The middle one
// came 1.85 s after the first tap with no tap behind it, on the page the
// first answer had just reloaded: it read Yes as chosen and asked to clear
// it. Three later runs of the same taps did not repeat it, so its source is
// not known. This gate does not depend on knowing it:
//
// - Every page load gets a new generation, and the page's script carries
//   the generation it was injected with. A call from a page that has since
//   been replaced, or from a second copy of the script on one page, carries
//   an old number and is dropped.
// - A page admits one answer. Every answer reloads the page, so a second
//   call from the same page is never a second tap the person meant.
// - A refused answer does not reload the page, so it hands the page's one
//   answer back (`release`), and the next tap is admitted.
//
// The script's own half (TAP_JS) answers only a click that a pointerdown on
// the same option, on this page, began.
class TapGate {
    private var current = 0
    private var used = false

    // A page finished loading: its script is injected with this number.
    @Synchronized fun newPage(): Int {
        current += 1
        used = false
        return current
    }

    // A tap from the page injected with `generation`: true if it may answer.
    @Synchronized fun admit(generation: Int): Boolean {
        if (generation != current || used) return false
        used = true
        return true
    }

    // The answer `generation` was admitted for was refused and the page is
    // unchanged: the next tap on it may answer.
    @Synchronized fun release(generation: Int) {
        if (generation == current) used = false
    }
}
