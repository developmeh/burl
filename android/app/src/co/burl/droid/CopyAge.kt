package co.burl.droid

import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// Plan 1507, SLICE DROID-SCREENS: the words the chip and the drawer's
// header say about the copy the phone holds. The frames draw them:
// "nixos · 14:22" (android-note.svg), "nixos · just now" (android-sync-done),
// "Nixos Dev Box · no answer" (REVIEW 1628 b2, in place of
// android-unreachable's "offline · 14:22"), "syncing…" (android-sync-running),
// and "Copy from nixos, pulled today 14:22" (android-tree). Pure, so the
// JVM test runs it without a phone.
//
// `pulledAt` is when home made the fork the copy is (Engine.held, read off
// the copy's own row), so the age is the copy's and not the app's memory.
object CopyAge {
    // NO_ANSWER and NOT_SENT are FIX B2's (REVIEW 1628): the chip keeps
    // what the closed banner said until a sync gets through.
    enum class State { HELD, NO_ANSWER, NOT_SENT, CANCELED, STOPPED, SYNCING }

    // How recent a pull still reads "just now".
    val JUST_NOW: Duration = Duration.ofMinutes(1)

    private val CLOCK = DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)
    private val DAY = DateTimeFormatter.ofPattern("MMM d", Locale.ENGLISH)
    private val WEEKDAY = DateTimeFormatter.ofPattern("EEE", Locale.ENGLISH)

    // The chip's words, and whether it reads as connected (the green
    // chip) or not (the grey one).
    fun chip(home: String, pulledAt: Instant?, state: State, now: Instant, zone: ZoneId): Pair<String, Boolean> =
        when (state) {
            State.SYNCING -> "syncing…" to true
            State.NO_ANSWER -> "$home · no answer" to false
            State.NOT_SENT -> "$home · not sent" to false
            State.CANCELED -> "$home · canceled" to false
            State.STOPPED -> "$home · stopped" to false
            State.HELD -> if (pulledAt == null) "no copy" to false
                          else "$home · ${shortAge(pulledAt, now, zone)}" to true
        }

    // The chip's age (Paul, 2026-11-19, on note 1564: "Relative day"):
    // "just now", "14:22" today, "yesterday 14:22", the weekday within a
    // week ("Mon 14:22"), then the date ("Nov 12").
    fun shortAge(pulledAt: Instant?, now: Instant, zone: ZoneId): String {
        if (pulledAt == null) return "never"
        if (Duration.between(pulledAt, now) in Duration.ZERO..JUST_NOW) return "just now"
        val at = pulledAt.atZone(zone)
        val today = now.atZone(zone).toLocalDate()
        val day = at.toLocalDate()
        return when {
            day == today -> CLOCK.format(at)
            day == today.minusDays(1) -> "yesterday ${CLOCK.format(at)}"
            day.isAfter(today.minusDays(7)) && day.isBefore(today) -> "${WEEKDAY.format(at)} ${CLOCK.format(at)}"
            else -> DAY.format(at)
        }
    }

    // The drawer's header line: "Copy from nixos, pulled today 14:22", with
    // the same relative day as the chip.
    fun header(home: String, pulledAt: Instant?, now: Instant, zone: ZoneId): String {
        if (pulledAt == null) return "Not pulled from home"
        val at = pulledAt.atZone(zone)
        val today = now.atZone(zone).toLocalDate()
        val day = at.toLocalDate()
        val words = when {
            day == today -> "today"
            day == today.minusDays(1) -> "yesterday"
            day.isAfter(today.minusDays(7)) && day.isBefore(today) -> WEEKDAY.format(at)
            else -> DAY.format(at)
        }
        return "Copy from $home, pulled $words ${CLOCK.format(at)}"
    }

    // android-link-missing.svg's sentence: "Your copy was pulled today at
    // 14:22.", with the same relative day as the chip and the header.
    fun sentence(pulledAt: Instant?, now: Instant, zone: ZoneId): String {
        if (pulledAt == null) return "Your copy was not pulled from home."
        val at = pulledAt.atZone(zone)
        val today = now.atZone(zone).toLocalDate()
        val day = at.toLocalDate()
        val words = when {
            day == today -> "today"
            day == today.minusDays(1) -> "yesterday"
            day.isAfter(today.minusDays(7)) && day.isBefore(today) -> "on ${WEEKDAY.format(at)}"
            else -> "on ${DAY.format(at)}"
        }
        return "Your copy was pulled $words at ${CLOCK.format(at)}."
    }

    // Engine.held's answer, "<copy id>\t<RFC 3339>", as the time; null for
    // a copy that is not a fork (an empty answer) or one that will not parse.
    fun parseHeld(value: String): Instant? {
        val at = value.substringAfter('\t', "")
        if (at.isEmpty()) return null
        return try { java.time.OffsetDateTime.parse(at).toInstant() } catch (e: Exception) { null }
    }

    // The name the chip gives home: the one home sent (Paul, 2026-11-19,
    // "Home sends its name"), or the address's host for a home too old to
    // send one.
    fun homeName(sent: String?, address: String): String {
        sent?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
        val bare = address.substringAfter("://").substringBefore('/')
        return bare.substringBeforeLast(':').ifEmpty { "home" }
    }
}
