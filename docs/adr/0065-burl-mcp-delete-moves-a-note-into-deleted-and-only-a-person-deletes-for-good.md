# 0065. burl-mcp's delete moves a note into Deleted, and only a person deletes for good

## Status

**Accepted** (2026-12-02, burl-coordinator; plan 285 DELETEGUARD D3). This record decides what `burl_note_delete` and `burl_note_restore` do once a notebook has a Deleted section (plan 285 DELETEGUARD, slice D3). It is for whoever changes an agent-facing delete after it. Code facts were read on lane-history at D2 (`Burl::Deleted`, `backend/src/burl/deleted.cr`).

It amends [ADR-0015](0015-mcp-server-and-two-writer-burl.md)'s delete payload, which an older server still answers.

Paul has ruled the product side in REVIEW 2060: a deleted note goes into a Deleted section whole until it is emptied (Q2), and every delete goes there, drains and imports included (Q3). burl-coordinator has ruled that Delete on a note already in Deleted is permanent and always asks, and so does Empty Deleted. How Deleted marks a note (the archived flag or a new column) is REVIEW 2078 item 1 and does not change anything here: this record reads it through `Deleted.deleted?` and the archived guard only.

## Context and Problem Statement

Before Deleted, `burl_note_delete` removed a note and its subtree from the file and answered with every removed row, body, blocks and styling included. Its description told the agent that "that payload is the only undo -- keep it if there is any doubt", and `burl_note_restore` reinserted the payload by explicit id. An agent that lost the payload, or never kept it, had lost the notes; the person had no way back except history.

With Deleted, the notes stay in the file. Three questions follow for the MCP server:

1. What does `burl_note_delete` do and answer?
2. Can an agent delete for good -- a note already in Deleted, or the whole section?
3. What does `burl_note_restore` take, given that agents and transcripts already hold payloads in the old shape?

## Decision Drivers

- Every delete goes to Deleted (REVIEW 2060 Q3). An agent's delete is the one most likely to be a mistake nobody watched happen.
- A delete for good asks first, and an agent cannot be asked in burl-ui's sense: there is no Enter it presses on a question the person sees.
- An agent that follows the old description, passing the payload straight to `burl_note_restore`, must still get its notes back.
- A payload taken from an older server, whose rows are really gone, must still restore.
- One code path per verb: the MCP tool calls the same `Burl::Deleted` functions burl-ui does.

## Considered Options

- **A. Trash, and refuse anything for good.** `burl_note_delete` calls `Deleted.trash!`. A note in Deleted is archived, so the archived guard already refuses `burl_note_delete` on it, and the section itself is refused by name. `burl_note_restore` takes an `id` and calls `Deleted.restore!`; a payload whose root is still in Deleted is restored the same way; any other payload is reinserted as before.
- **B. Trash, and let a second delete purge.** As burl-ui does, with no question: `burl_note_delete` on a note in Deleted removes it for good.
- **C. Trash, with a `for_good: true` argument** that removes at once, from anywhere.
- **D. Leave the MCP deleting for good.** Deleted is a burl-ui feature only.

## Decision Outcome

Chosen: **A**.

D contradicts REVIEW 2060 Q3. B and C give an agent the one verb the person was promised would always ask, without asking: B by repeating a call (which retries do by accident), C by one argument. A keeps the MCP's existing rule that an agent does not undo what only a person may (it may not un-archive, `refuse_if_archived`), and extends it: an agent puts notes into Deleted and takes them out of it, and only a person empties it.

### What changes

- **`burl_note_delete`** calls `Deleted.trash!`. It answers `deleted` (the number of notes moved, as before), `id`, and `notes` -- the moved rows **without bodies** -- plus `restore`, the arguments that undo it (`{"id": <id>}`). It no longer answers `blocks`: the blocks never left the file.
- **On a note in Deleted**, the existing archived guard refuses it with its usual message. **On the Deleted section itself**, the tool refuses: "Deleted is emptied in burl, not over the MCP". Neither is a new rule in the guard; both are the archived and read-only rules Deleted already inherits.
- **`burl_note_restore`** takes `id` (new) or `notes` (as before).
  - With `id`: `Deleted.restore!`, which puts the note back under its old parent, read from the delete's history point, or at the top if that parent is gone. It answers `restored`, `id`, `parent_id`.
  - With `notes`, when the first row's id is a note at the top of Deleted: the same `Deleted.restore!` on that id. This is the old description's instruction ("pass that array straight to burl_note_restore") still working.
  - With `notes` otherwise: the old reinsert, unchanged, for a payload whose rows are gone.
- **The descriptions and help** (`tools.cr`, `help/search_notebook.cr`, `help/reading_editing.cr`, the server instructions in `protocol.cr`) say a delete moves the note and its subtree into Deleted, that the person empties it, and that `burl_note_restore` with the id undoes it.

### Consequences

- Good: an agent's mistaken delete costs nothing the person cannot see and restore, in burl-ui or by asking the agent.
- Good: the delete answer is small. A large subtree no longer comes back with every body.
- Good: old payloads keep working in both cases: rows in Deleted, and rows really gone.
- Bad: an agent cannot free space or remove something sensitive for good. The person empties Deleted. If agents need a for-good delete later, it is a new tool with its own question to Paul, not an argument on this one.
- Bad: a note an agent deletes keeps counting against the lean tail's row cap (`MAX_NOTES`) until the person empties Deleted.
- Neutral: the ids in an old payload are only trusted as far as "is this id at the top of Deleted"; a payload naming a note that has since moved out of Deleted falls through to the reinsert, which fails on the existing row as it always did.

## Confirmation

- A backend spec per path: delete trashes and answers the undo; delete on a note in Deleted and on the section is refused; restore by `id`; restore by an old-shape payload whose root is in Deleted; restore by a payload whose rows are gone.
- A mutant that makes `burl_note_delete` remove for good again, killed by the trash spec; one that drops the section refusal.
- The MCP tool-list golden and the help goldens move with the new words.
