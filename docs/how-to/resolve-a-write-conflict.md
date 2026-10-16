# How to resolve a write conflict

What it means when a mark appears in the gutter beside a line you're
editing, and how to answer it. Ticket #338.

## This is not the same "conflict" as reintegration

burl has two conflict queues, and they answer to different words in the
footer on purpose:

|  | reintegration conflicts | write conflicts |
|---|---|---|
| footer field | `N conflicts` | `N marked lines` |
| when it arrives | draining a copy you published elsewhere ([Reintegrate a copy](reintegrate-a-copy.md)) | another writer — `burl-mcp`, a peer over the LAN, a second burl — changes a line while you have it open |
| where you answer it | a modal reached from the system menu, one row at a time | a mark in the gutter of the note itself |
| how many sides | three: base, mine, theirs | two or more incoming versions, plus yours |

If a page uses the word "conflict" for both without saying which, it will
confuse you faster than either feature does on its own. This page is
about the second kind.

## What it is for

burl can have more than one writer on the same `.burl` at once: an
assistant through `burl-mcp`, a peer over the LAN, a second burl-ui — all
while you have the file open in front of you. Before #338, if one of
them changed a line you were also editing, burl kept **both** versions,
one after the other, silently. You'd find a doubled line later with no
idea why.

## What happens now

Your note keeps **your** version of the line — nothing of yours is ever
replaced automatically. A mark appears in the gutter beside it, and the
footer's `N marked lines` field goes up by one. Nothing has been decided
yet.

- **Hover the mark** to see both versions — yours and the one that
  arrived — without committing to anything.
- **Click the mark** to open a resolver anchored to that single line,
  rather than a dialog over the whole note.
- If more than one writer touched the same line before you got to it,
  the incoming versions are **numbered**, oldest first. Answering the
  line retires all of them at once — they were never separate decisions.
- The mark **stays until you answer it**. It survives closing and
  reopening the note, and closing and reopening burl.

In a markdown note the gutter is always there, 16 pixels wide, so every
line has room for a mark. In a todo.txt note it is there while *What changed*
is on; in any other format it appears only when a line is marked.

## Answering one

The resolver lists your version as row `0 mine` and each incoming version
below it, numbered, each labeled `sent` or `saved`. Click a row, or press
its digit, to choose it. `Esc` leaves the mark where it is.

Choosing `0 mine` writes nothing — your text stands, and the incoming
versions are discarded from burl's conflict table. Choosing a numbered
row writes that incoming text over your line.

The one thing worth knowing before you pick: **the incoming version
lives only in burl's conflict table.** Your text is safe in the note
either way, but if you choose `0 mine`, the other writer's version isn't filed
anywhere for later — it's gone, on the reasoning that the writer who sent
it still has its own copy. Deciding between two versions is deciding
which one to keep track of.

## Driving it without the UI

Nothing over MCP resolves one. Two things read one.

The first is the response to the write that caused it: `burl_note_set_body`
with a `base` hash three-way merges against whatever landed since, and if
that merge collides, `merge.awaiting_resolution` comes back true with
`merge.conflicts` saying how many lines were queued.

That signal is **ephemeral**, which is what made it insufficient on its
own (#365). It reaches exactly one session — the one that caused the
collision — and the marks in your gutter outlive it by days. A later
assistant that never saw it has every reason to write the note again,
which is precisely how the decision gets taken away from you.

So the second is `burl_write_conflict_list`, a read-only listing of the
queue itself: every unresolved line with base, mine (what the note holds
now) and theirs (the version that was never applied), the note and block
it's anchored to, `number` and `of_line` placing each version in its
line's list, and `origin` saying whether that version was *sent* by a
writer holding the note or was already *saved* in the file. `count` is
rows and `lines` is decisions — a line carrying three versions is one
mark in your gutter.

It is the **other** listing from `burl_conflict_list`, which reads the
reintegration queue a drain leaves behind (see
[Reintegrate a copy](reintegrate-a-copy.md#from-an-assistant)) and
answers `count: 0` about this one, correctly and unhelpfully. That
confusion is what #365 was filed off.

Neither tool can answer a conflict, for the same reason the resolver
above binds neither answer to `Enter`: both discard something somebody
wrote. The decision stays with whoever is looking at the note.
