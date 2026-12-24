package co.burl.droid

// What the Show a code sheet says (PHONECODE): home's answer, or why there is
// none, as a title, boxes and buttons. No Android here, so the build tests it.
object CodeSheet {
    const val ROW = "Show a code"

    data class Notebook(val label: String, val home: String, val address: String)

    // Home's answer to /code.
    data class Answer(
        val code: String?, val changesIn: Int?, val showsFor: Int?,
        val browserWaits: Boolean, val pairing: Boolean, val ended: String?,
    )

    enum class No { NO_ANSWER, NOT_SIGNED, TOO_OLD, STOPPED, UNPAIRED, WEB_SERVER, NOT_SERVED, OTHER }

    enum class Button(val label: String) {
        CANCEL("Cancel"), DONE("Done"), SHOW_AGAIN("Show again"), CLOSE("Close"), TRY_AGAIN("Try again")
    }

    data class Box(val title: String, val lines: List<String>, val warn: Boolean = false)

    data class Sheet(
        val title: String, val sub: String, val boxes: List<Box>, val buttons: List<Button>,
        val digits: String? = null, val timing: String? = null, val address: String? = null,
    )

    private fun sheet(n: Notebook, boxes: List<Box>, buttons: List<Button>) =
        Sheet("Code for ${n.label}", "on ${n.home}", boxes, buttons)

    // The computer and port of an address, without scheme or notebook.
    private fun computer(address: String) = Notebooks.shown(address).substringBefore('/')

    // What the engine says: home's answer, or why there is none.
    data class Told(val answer: Answer? = null, val no: No = No.OTHER, val said: String = "", val waited: Int = 0)

    fun sheet(n: Notebook, told: Told): Sheet = told.answer?.let { shown(n, it) } ?: failed(n, told.no, told.said, told.waited)

    // Seconds home is asked again while a code shows, so a Hide there is seen.
    private const val LOOK_AGAIN = 10

    fun ticks(answer: Answer): Boolean = answer.code != null

    // `answer`, `seconds` after it was given.
    fun after(answer: Answer, seconds: Int): Answer = answer.copy(
        changesIn = answer.changesIn?.let { maxOf(it - seconds, 0) },
        showsFor = answer.showsFor?.let { maxOf(it - seconds, 0) },
    )

    // Whether home is read again: its digits have changed or stopped showing
    // by now, or it has not been asked for a while.
    fun stale(answer: Answer, seconds: Int): Boolean =
        seconds >= LOOK_AGAIN || seconds >= (answer.changesIn ?: LOOK_AGAIN) || seconds >= (answer.showsFor ?: LOOK_AGAIN)

    fun asking(n: Notebook): Sheet =
        sheet(n, listOf(Box("Asking ${n.home} for a code...", listOf(computer(n.address)))), listOf(Button.CANCEL))

    private fun left(seconds: Int): String {
        val minutes = seconds / 60
        val rest = seconds % 60
        return when {
            minutes == 0 -> "$rest s"
            rest == 0 -> "$minutes min"
            else -> "$minutes min $rest s"
        }
    }

    fun shown(n: Notebook, answer: Answer): Sheet {
        val code = answer.code ?: return none(n, answer.ended)
        val alone = listOfNotNull(
            "burl on another computer copies the notebook.",
            "A browser reads it.".takeIf { !answer.browserWaits },
        )
        val waits = listOfNotNull(
            "to pair a phone or a computer".takeIf { answer.pairing },
            "to read it in a browser".takeIf { answer.browserWaits },
        )
        val boxes = listOfNotNull(
            Box("With this code alone", alone),
            Box("Somebody at ${n.home} must press Allow", waits, warn = true).takeIf { waits.isNotEmpty() },
        )
        val shows = answer.showsFor?.let { ", shows ${left(it)} more" } ?: ""
        return sheet(n, boxes, listOf(Button.DONE)).copy(
            digits = code.chunked(3).joinToString(" "),
            timing = "changes in ${answer.changesIn ?: 0} s$shows",
            address = Notebooks.shown(n.address),
        )
    }

    private fun none(n: Notebook, ended: String?): Sheet {
        val why = when (ended) {
            "expired" -> "Stopped after 5 minutes."
            "hidden" -> "Hidden on ${n.home}."
            "limit" -> "Phones have shown 10 codes in the last 24 hours. Show one on ${n.home}."
            else -> null
        }
        val again = if (ended == "limit") listOf(Button.DONE) else listOf(Button.DONE, Button.SHOW_AGAIN)
        return sheet(n, listOf(Box("No code showing", listOfNotNull(why))), again)
    }

    // `waited` is the seconds the engine gave home before it gave up, 0
    // when it gave up at once.
    fun failed(n: Notebook, why: No, said: String, waited: Int): Sheet {
        val (title, line) = when (why) {
            No.NO_ANSWER -> "No answer from ${n.home}" to "It did not answer at ${computer(n.address)}" +
                if (waited > 0) " in $waited seconds." else "."
            No.NOT_SIGNED -> "${n.home} has not signed its key" to "Sign its key on ${n.home}, then try again."
            No.TOO_OLD -> "${n.home} runs an older burl" to "Update burl on ${n.home}, then try again."
            No.STOPPED -> "${n.home} stopped this phone" to "Press Start beside this phone on ${n.home}, then ask again."
            No.UNPAIRED -> "Not paired for ${n.label} on ${n.home}" to Notebooks.ADDRESS_OTHER_WHY
            No.WEB_SERVER -> "No code through a web server" to
                "The web server at ${computer(n.address)} could read it. Show the code on ${n.home} instead."
            No.NOT_SERVED -> "${n.home} no longer serves this notebook" to null
            No.OTHER -> "No code" to said
        }
        val buttons = when (why) {
            No.NO_ANSWER, No.NOT_SIGNED, No.TOO_OLD, No.OTHER -> listOf(Button.CLOSE, Button.TRY_AGAIN)
            else -> listOf(Button.CLOSE)
        }
        return sheet(n, listOf(Box(title, listOfNotNull(line), warn = why != No.NOT_SERVED)), buttons)
    }
}
