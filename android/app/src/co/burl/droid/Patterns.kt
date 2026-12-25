package co.burl.droid

// Every regular expression the app compiles, in one place, so the build
// can compile each one with the engine the phone uses (S24 run 1, defect
// D3, on note 1564).
//
// Android's java.util.regex is ICU4C's regex underneath, and ICU refuses
// some patterns the desktop JVM accepts: an unescaped `}` crashed a tap on
// a bell row ("Syntax error in regexp pattern near index 29"), while every
// JVM test of the same code passed. So the build lists `ALL` (test/
// PatternsList.kt) and compiles each pattern with ICU4C's `uregex_open`
// (test/icu_check.c), and a pattern anywhere else in the app fails the
// build (flake-module.nix greps for one). Write `}` and `]` escaped when
// they are literal.
object Patterns {
    // BurlLink: a note or line stable id, and a burl link inside text.
    const val SID = "[0-9a-f]{16,64}"
    const val BURL_LINK = "burl://note/[0-9a-fA-F]+(#[0-9a-fA-F]+)?"

    // Findable (BurlLink.kt): the markdown a line's text is stripped of, to
    // find it on its published page.
    const val HEADING = "^#{1,6}\\s+"
    const val QUOTE = "^>\\s?"
    const val LIST_ITEM = "^([-*+]|\\d+[.)])\\s+(\\[[ xX]]\\s+)?"
    const val QUESTION_MARKER = "\\s*\\{(single|multi)( stale)?\\}\\s*$"
    const val WIKILINK = "\\[\\[([^\\]|]*\\|)?([^\\]]*)]]"
    const val MD_LINK = "\\[([^\\]]*)]\\([^)]*\\)"
    const val EMPHASIS = "[*_`~]"
    const val RULE_OR_TABLE_DELIMITER = "^-{3,}$|^\\|?[-: |]+$"

    // AnswerModel: where an option's cost, buys and fails begin.
    const val DETAIL = "\\s(Cost|Buys|Fails):"

    // DROID-MULTI: a notebook's id, which names its directory (Notebooks),
    // and a router's path in an advert, "/n/<name>/" (Found; plan 1629 D1).
    const val NOTEBOOK_ID = "^nb[0-9]{1,6}$"
    const val ROUTER_PATH = "^/n/[a-z0-9-]{1,63}/$"

    // Found, a look for a link's notebook: the key an answer states, the
    // eight of a link, and an address written as numbers.
    const val STATED_KEY = "v2:[0-9A-Za-z+/=:_-]{1,100}"
    const val LINK_EIGHT = "[0-9a-f]{8}"
    const val NUMERIC_HOST = "[0-9.]+|[0-9A-Fa-f.]*:[0-9A-Fa-f:.]*"

    // Found: what a stated name cannot show (advert.cr's UNSHOWN). Group 1 is
    // one of the three subdivision flags, which keeps its tag characters.
    const val UNSHOWN = "(\\x{1F3F4}\\x{E0067}\\x{E0062}(?:\\x{E0065}\\x{E006E}\\x{E0067}|" +
        "\\x{E0073}\\x{E0063}\\x{E0074}|\\x{E0077}\\x{E006C}\\x{E0073})\\x{E007F})|" +
        "[\\x{2028}\\x{2029}\\x{FFFD}]|(?![\\x{200C}\\x{200D}])\\p{Cf}"

    // SyncOutcome: the clause an engine's sentence has for a sync that sent
    // nothing, as the end of a sentence or as one of its own.
    const val NOT_SENT = ":? nothing was sent( or fetched)?(?=\\.)|(?<=\\.) Nothing was sent( or fetched)?\\."

    // HandOver: the folder a note's attached files are exported to.
    const val FILES_DIR = "[0-9]+-files"

    val ALL = listOf(SID, BURL_LINK, HEADING, QUOTE, LIST_ITEM, QUESTION_MARKER, WIKILINK, MD_LINK,
        EMPHASIS, RULE_OR_TABLE_DELIMITER, DETAIL, NOTEBOOK_ID, ROUTER_PATH, STATED_KEY, LINK_EIGHT,
        NUMERIC_HOST, UNSHOWN, NOT_SENT, FILES_DIR)
}
