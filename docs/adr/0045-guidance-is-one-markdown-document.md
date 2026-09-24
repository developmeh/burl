# 0045. Guidance is one markdown document, stored as the lines it already is

## Status

Accepted — 2026-09-24, on merge to master.

It was proposed the same day. The coordinator ruled 1 (the trim), 2, 4 and
the crash-report half of 8 the same day, under Paul's delegation.
Paul ruled 6 himself (wireframe W2, option a) and the write-on-leave
half of 8 (G4). 3, 5 and 7 state what does not change.

## Context

Paul, 2026-09-24: "essentially its a markdown editor in the guidance".
Asked to choose, he picked **guidance is markdown**: one document, blank
lines kept, rendered as markdown in the box, and edited with the full
markdown editor.

Guidance today (#525, ADR-0016's 2026-09-21 amendment) is a list of
`guidance_blocks` rows, one per line. Its members hash as ordinary
`burl-block` objects, and the note names the whole list as one
`burl-guidance-v1` object on its first edge. Acceptance records that
object's hash. The cascade joins each level's accepted text with a blank
line, outermost first.

Measured before writing this rather than assumed:

- **The store already holds any line, blank ones included.**
  `Guidance#set` writes what it is given. `burl_guidance_write` (MCP)
  passes `lines` through verbatim. The ONLY place blank lines are
  dropped and whitespace is stripped is the UI's write
  (`App#write_guidance!`: `.map(&.strip).reject(&.empty?)`).
- **What a model reads is already the markdown source.**
  `#accepted_text` joins the accepted object's block texts with "\n", and
  `Cascade#text` joins levels with "\n\n", which is a markdown paragraph
  break.
- **The crash report does not hold the guidance buffer.**
  `App#crash_context` records `@body_editor.text` only. A crash
  mid-edit loses the typing, and the report says "no note body was
  open".

## Decision

1. **Storage is unchanged: one block per line, blank lines kept.** The UI
   stops stripping and dropping. It trims only trailing blank lines, so
   the hash does not depend on newlines nobody can see. Leading
   whitespace is content in markdown (nested lists, indented code), so it
   is kept.
2. **No tag bump.** The object's serialisation, its members and its
   hashing do not change, so `burl-guidance-v1` stays. The planned
   `burl-guidance-v2` is not needed. If a later change does need one, it
   waits for burl-a1's drop-on-bump fix, as ruled.
3. **Acceptance is unchanged.** It still names the whole object's hash,
   and any edit still un-accepts. A document edit is the same event a
   line edit was.
4. **Existing line-rules are not rewritten.** In CommonMark two adjacent
   lines are ONE paragraph, so old rules would render run together. The
   box renders guidance with **hard line breaks** (every newline is a
   break, GFM's `breaks` option) instead. Old guidance then renders
   exactly as it reads today, nobody's file changes, and nothing is
   un-accepted. The alternative, rewriting every existing guidance into a
   bullet list, re-hashes and un-accepts all of it in every notebook.
5. **The cascade is unchanged.** Levels stay separated by a blank line.
   Per-note marks in the tree are unchanged. The per-line conflict
   refusal at drain (ADR-0016) is unchanged; a blank line is a block like
   any other.
6. **The read-only box stays muted** (Paul, 2026-09-24, wireframe W2
   option a): every run is drawn in the box's grey, and markdown shows
   by weight, slant and layout -- bold, italic, heading weight, list
   markers and indent. The grey is what tells a reader the box is
   instructions for a model and not the note. Editing uses the note
   editor's source colours, because it is the note editor.
7. **Links stay inert.** `[[wiki]]` and `[text](url)` render as text in
   the box and follow nothing: the inversion argument in
   `draw_guidance_section` (a link to a note that may itself be
   unaccepted) is unchanged by markdown.
8. **Saving: written on leave and on Ctrl+S, not autosaved (G4, Paul
   2026-09-24).** The gap that ruling leaves open, the crash report, is
   closed by recording the guidance buffer in `crash_context` while
   `Mode::EditGuidance` is up.

## Consequences

- Rendering the box as markdown and colouring its source are UI work,
  wireframed separately. The editor is already the body editor's
  (61723c9e), so its source colouring is the body's tokenizer with the
  box as the surface.
- A model sees the same bytes it always did. Only the box's drawing and
  the UI's write change.
- MCP writers were already able to write blank lines, so the only
  behaviour that changes for existing notebooks is the UI no longer
  normalising a person's edit.
