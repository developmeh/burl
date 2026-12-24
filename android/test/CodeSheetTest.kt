import co.burl.droid.CodeSheet
import co.burl.droid.CodeSheet.Answer
import co.burl.droid.CodeSheet.Button
import co.burl.droid.CodeSheet.No
import co.burl.droid.CodeSheet.Notebook

// Run by the APK's build (android/flake-module.nix): a failure stops the APK
// from being built. What the Show a code sheet says (PHONECODE; frames on
// REVIEW 2026-12-22).
fun main() {
    var failures = 0
    fun check(what: String, got: Any?, want: Any?) {
        if (got != want) { failures++; println("FAIL: $what: got <$got>, want <$want>") } else println("ok: $what")
    }

    val at = Notebook("Recipes", "nixos", "http://192.168.1.44:7374/n/recipes/")
    fun boxes(sheet: CodeSheet.Sheet) = sheet.boxes.map { it.title to it.lines }

    val asking = CodeSheet.asking(at)
    check("the title", asking.title to asking.sub, "Code for Recipes" to "on nixos")
    check("asking", boxes(asking), listOf("Asking nixos for a code..." to listOf("192.168.1.44:7374")))
    check("asking can be canceled", asking.buttons, listOf(Button.CANCEL))

    val router = CodeSheet.shown(at, Answer("482913", 21, 278, browserWaits = true, pairing = true, ended = null))
    check("the digits in two halves", router.digits, "482 913")
    check("how long they last", router.timing, "changes in 21 s, shows 4 min 38 s more")
    check("the address to type", router.address, "192.168.1.44:7374/n/recipes")
    check("what the code does alone, and what waits", boxes(router), listOf(
        "With this code alone" to listOf("burl on another computer copies the notebook."),
        "Somebody at nixos must press Allow" to listOf("to pair a phone or a computer", "to read it in a browser"),
    ))
    check("Done closes it", router.buttons, listOf(Button.DONE))

    val open = CodeSheet.shown(at, Answer("482913", 21, 60, browserWaits = false, pairing = false, ended = null))
    check("a browser that needs no Allow, and no pairing", boxes(open), listOf(
        "With this code alone" to listOf("burl on another computer copies the notebook.", "A browser reads it."),
    ))
    check("a whole minute", open.timing, "changes in 21 s, shows 1 min more")

    fun none(ended: String?) = CodeSheet.shown(at, Answer(null, null, null, browserWaits = true, pairing = true, ended = ended))
    check("over", boxes(none("expired")), listOf("No code showing" to listOf("Stopped after 5 minutes.")))
    check("hidden", boxes(none("hidden")), listOf("No code showing" to listOf("Hidden on nixos.")))
    check("the ten are used up", boxes(none("limit")),
        listOf("No code showing" to listOf("Phones have shown 10 codes in the last 24 hours. Show one on nixos.")))
    check("and only Done", none("limit").buttons, listOf(Button.DONE))
    check("it can be shown again", none("expired").buttons, listOf(Button.DONE, Button.SHOW_AGAIN))
    check("no digits with none", none("hidden").digits, null)

    fun no(why: No, said: String = "", waited: Int = 5) = CodeSheet.failed(at, why, said, waited)
    check("out of reach", boxes(no(No.NO_ANSWER)),
        listOf("No answer from nixos" to listOf("It did not answer at 192.168.1.44:7374 in 5 seconds.")))
    check("refused at once", boxes(no(No.NO_ANSWER, waited = 0)),
        listOf("No answer from nixos" to listOf("It did not answer at 192.168.1.44:7374.")))
    check("gone silent", boxes(no(No.NO_ANSWER, waited = 30)),
        listOf("No answer from nixos" to listOf("It did not answer at 192.168.1.44:7374 in 30 seconds.")))
    check("not signed", boxes(no(No.NOT_SIGNED)),
        listOf("nixos has not signed its key" to listOf("Sign its key on nixos, then try again.")))
    check("too old", boxes(no(No.TOO_OLD)),
        listOf("nixos runs an older burl" to listOf("Update burl on nixos, then try again.")))
    check("stopped", boxes(no(No.STOPPED)),
        listOf("nixos stopped this phone" to listOf("Press Start beside this phone on nixos, then ask again.")))
    check("the pairing is gone", boxes(no(No.UNPAIRED)), listOf("Not paired for Recipes on nixos" to
        listOf("It serves another notebook there now, or this pairing was removed there.")))
    check("a web server", boxes(CodeSheet.failed(Notebook("Recipes", "nixos", "https://burl.example.com/n/recipes"), No.WEB_SERVER, "", 0)),
        listOf("No code through a web server" to
            listOf("The web server at burl.example.com could read it. Show the code on nixos instead.")))
    check("not served", boxes(no(No.NOT_SERVED)), listOf("nixos no longer serves this notebook" to emptyList<String>()))
    check("anything else is home's sentence", boxes(no(No.OTHER, "the notebook was replaced on disk")),
        listOf("No code" to listOf("the notebook was replaced on disk")))
    for (why in listOf(No.NO_ANSWER, No.NOT_SIGNED, No.TOO_OLD, No.OTHER))
        check("$why can be tried again", no(why).buttons, listOf(Button.CLOSE, Button.TRY_AGAIN))
    for (why in listOf(No.STOPPED, No.UNPAIRED, No.WEB_SERVER, No.NOT_SERVED))
        check("$why closes", no(why).buttons, listOf(Button.CLOSE))

    val given = Answer("482913", 7, 120, browserWaits = true, pairing = true, ended = null)
    check("the count runs down between answers", CodeSheet.after(given, 3).let { it.changesIn to it.showsFor }, 4 to 117)
    check("and not below nothing", CodeSheet.after(given, 200).let { it.changesIn to it.showsFor }, 0 to 0)
    check("home is left alone while the digits hold", CodeSheet.stale(given, 6), false)
    check("and read once they change", CodeSheet.stale(given, 7), true)
    check("and once the code stops showing", CodeSheet.stale(given.copy(changesIn = 25, showsFor = 4), 4), true)
    check("and every ten seconds, for a Hide at home", CodeSheet.stale(given.copy(changesIn = 25), 10), true)
    check("only a showing code counts down", CodeSheet.ticks(given) to CodeSheet.ticks(given.copy(code = null)), true to false)

    if (failures > 0) kotlin.system.exitProcess(1)
}
