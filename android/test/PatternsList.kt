import co.burl.droid.Patterns

// Prints every pattern the app compiles, one per line, for test/icu_check.c
// to compile with ICU4C, the phone's own regex engine (Patterns.kt says
// why). Each also compiles here, on the JVM, so a pattern that neither
// engine takes fails here first.
fun main() {
    for (p in Patterns.ALL) {
        require('\n' !in p) { "a pattern holds a newline: $p" }
        Regex(p)
        println(p)
    }
}
