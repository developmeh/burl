# 0062. A sticker is pinned to a spot on a note's page and travels with the file

## Status

**Accepted — 2026-11-27.** What was built is design F, the last amendment at the foot: a sticker is a spot on the note's page, in every format, placed by dragging a tile from the sticker panel, moved by dragging and removed by its x. It merged into master as `bab9a8aad` and ships with notebook format v38. Each later section wins where it disagrees with one above it: the rulings over D1 to D8, design U over the first STAMPS-SCHEMA draft, and design F over design U's anchor to a line. So D2's offset from a line and D3's anchor to a block's stable id are superseded by design F: a sticker is a spot (`x`, `y`) in the note's content space, and no row refers to a block. Picture stickers ship too, as the amendment *a picture is data* at the foot describes. The panel lists six bundled GIFs after the drawn stickers (`StickerPictures`: ship it, side eye, done, coffee, zzz, all fine). Its last tile, "+ picture", opens the file browser to add a person's own PNG, JPEG, BMP or GIF. A GIF over `PictureCaps::MAX_GIF_BYTES` (1 MiB) or `MAX_GIF_FRAMES` (60) is refused. The caption row reads `STAMP_CAPTION_HINT`, "optional, up to 60 letters". `paint_stamp` draws a row that has an `image_hash` as a picture, never as a shader, so a picture sticker draws in a file whose shaders are not enabled (render scenario `stamp-picture-unenabled`).

Drafted by burl-routerpair (Sonnet 5.5, lane-stamps) for burl-coordinator, against master `c44882b2f`, on 2026-11-26, and ruled by Paul the same day and on 2026-11-27. The claims in the sections above the amendments were read off that tree and are cited by file and line; line numbers are facts about one commit, so re-measure one before relying on it.

This record is what [ADR-0024](0024-decoration-binds-a-shader-to-a-named-region.md) §10 D3 asked for: *"A stamp binds to a position a person chose, and its table, its `animation` column and its anchor to a block's stable id belong to its own ADR"* (`docs/adr/0024-decoration-binds-a-shader-to-a-named-region.md:663-668`). It is for whoever builds plan 1857's stamps slice, and it closes #250's AC 6 and AC 7 (<https://todo.sr.ht/~ninjapanzer/burl/250>) when that slice lands. Paul chose stamps first on 2026-11-26 (REVIEW "Decoration review", item 2).

Five decisions below are Paul's, because they change what a person sees or what a copy of their notebook carries: D2 (what a stamp is and where it draws), D4 (what "animates once" means after a reopen), D5 (whether a drain carries stamps), D6 (the format step) and D7 (the length of a once-animation). Each carries its options with cost, what it buys and how it fails, and the one this record would take. D1 and D3 follow from rulings already made and need no answer.

## Context and Problem Statement

#250's AC 6 reads: *"A stamp I place stays with its block when I edit above it, and animates once or keeps animating, as I chose."* AC 7 adds *"the bench number for a perpetually animating stamp is recorded on this ticket."* ADR-0024 left the stamp out of its scope because that document binds a shader to a *region name*, and a stamp is bound to a place a person chose in a note.

What exists to build on, read off master `c44882b2f`:

- **A block has an identity that survives edits above it.** `blocks.stable_id` is a UUIDv7 that "travels with the block" (`backend/db/schema.sql:370-441`). `Blocks#replace_all` (`backend/src/burl/blocks.cr:635`) keeps an unchanged line's id, mints a new id for a changed line, and the editor carries one id per line through typing, splitting and undo (`ui/src/burl_ui/body_blocks.cr`, `raylib-widgets/src/raylib-widgets/text_editor.cr:44-51`). An edit above a block moves its row position and not its id.
- **A table anchored to a block already exists, with the triggers this needs.** `annotations` keys a row by `line_stable_id` (`schema.sql:2006-2019`), follows a re-minted line (`annotations_follow_au`, `:2037`), retires a row when its line is deleted (`annotations_retire_ad`, `:2045`) and revives it when undo puts the line back (`annotations_revive_ai`, `:2053`). [ADR-0052](0052-annotations-are-a-per-note-object-keyed-by-line.md) §3-4 argues why these are triggers on `blocks` and why the table has no foreign key (a note deleted and then undone must bring its rows back). `write_conflicts` anchors the same way (`schema.sql:1637-1650`).
- **Shaders and bindings live outside the merkle tree.** The `bindings` table comment (`schema.sql:975`, its prose from `:855`) rules this out loud: a binding in a drain "would arrive naming code the other side does not have and paint nothing", and a drain that decorated a peer's chrome in silence "would route executable content around" the trust prompt. The `shaders` table is outside the tree for the same reason. A whole-file copy carries both. `grep -n 'shaders\|bindings' backend/src/burl/fork.cr` finds no line, so a fork does not copy them today (read, not run); a theme import (ADR-0024 §5) is the one path that writes them together.
- **A clock seam and a repaint governor exist.** `App#elapsed` (`ui/src/burl_ui/app.cr:641`) is seconds accumulated one frame at a time, and under `BURL_UI_FRAME_TIME` (`app.cr:3025`, `frame_seconds` at `:3030`) a function of the frame count, so a render scenario controls it. #268 removed every other reader of `Raylib.get_time` from the render path, and `app_icon_paint.cr:336` and `app_edge_band.cr:58` both pass `@elapsed` as the `time` uniform. `AnimationGate` (`ui/src/burl_ui/animation_gate.cr:49`) lets something that animates force a repaint at most `fps` times a second (15 by default), only while focused, and stops after 60 seconds without input. Each draw records itself with `record!(shader, region, cpu_ms, animated, rects)` (`:106`), and `animated` is true when the shader declares `time` or `frame` (`ANIMATED_UNIFORMS`, `:76`).
- **The draw seam is one helper per kind.** `paint_edge` (`app_edge_band.cr:41-71`) is the model: refuse when the feature is off, ask the composition view's `muted?`, resolve a trusted shader or draw nothing, begin shader mode, push the uniforms, draw one quad, record. A stamp is the same shape with a rectangle from the body layout instead of a region.
- **The notebook format is 37** (`Migrate::CURRENT_VERSION`, `backend/src/burl/migrate.cr:307`). ADR-0060 (`lane-v38`, parked WIP) carries 37 to 38 for a `picks` table and a listing-index hash, and the coordinator reports v38 now also carries F4b and `recipe_runs`.

What is **not** in the tree: no `stamps` table, no stamp draw, no placement UI, no clock for a once-animation, and no bench arm for a perpetual one. ADR-0024 §8's inline shader token (`:shader:diamond:` in body text) is also unbuilt (`grep -rn ':shader:' ui/src` finds nothing), and is a different thing from a stamp: the token is a character in the body that travels with the text, and a stamp is not in the body at all.

## Decision Drivers

- AC 6: a stamp stays with its block when text above it is edited, and its animation is the one the person chose.
- AC 7: a perpetual stamp has a measured cost, and an undecorated notebook costs nothing extra.
- ADR-0024 D1: nothing decoration-shaped goes in `settings.json`; a decoration lives in the `.burl`.
- Paul's offline rule (Product guidance, *Everyone else is offline*, 2026-10-11): an operation between machines is a record that travels and takes effect whenever it arrives. A stamp must say what each side sees before and after the other half arrives.
- A stamp runs code, so it is behind the same trust gate as every other shader (ADR-0023 §5; `app_shader_authored.cr`).
- The animation clock stays the one `App#elapsed` seam, so a render scenario can photograph a stamp. A second clock is a second thing to forget to pin (`app.cr`, the comment on `FRAME_TIME_OVERRIDE`).

## Decision Outcome

Proposed as recommended below. D1 and D3 need no answer; D2 and D4 to D7 are Paul's.

### D1. The stamp table is one row per stamp, keyed by its own stable id, with no foreign key *(follows ADR-0052 §1 and §4; no answer needed)*

```
CREATE TABLE stamps (
    id             INTEGER PRIMARY KEY,
    stable_id      TEXT NOT NULL UNIQUE,   -- the stamp's own identity
    note_stable_id TEXT NOT NULL,          -- the note, for the per-note read
    block_stable_id TEXT NOT NULL,         -- the anchor (D3)
    shader         TEXT NOT NULL,          -- a shaders.name; no FK, as bindings
    animation      TEXT NOT NULL CHECK (animation IN ('once', 'perpetual')),
    dx_cells       INTEGER NOT NULL DEFAULT 0,   -- placement, see D2
    size_cells     INTEGER NOT NULL DEFAULT 2,
    duration_ms    INTEGER NOT NULL DEFAULT 1200,  -- once only, see D7
    retired_at     TEXT,                   -- local; outside any hash
    created_at     TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    updated_at     TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
) STRICT;
CREATE INDEX stamps_note_idx  ON stamps (note_stable_id);
CREATE INDEX stamps_block_idx ON stamps (block_stable_id);
```

Two stamps on one block are two rows, as two remarks on one line are (`schema.sql:2004-2005`). `shader` has no foreign key for the three reasons `bindings` gives (`schema.sql:894-912`): resolution is a lookup, a deleted shader is undone by writing its source back, and a theme import writes shaders and the things that name them in no fixed order. `note_stable_id` has no foreign key for ADR-0052 §4's reason. The column names `dx_cells`, `size_cells` and `duration_ms` are the proposal's and not final; D2 and D7 decide what they mean.

### D2. A stamp is drawn over the page at a placed offset, and is not part of the body text *(Paul's)*

ADR-0024 §10 D3 says a stamp "binds to a position a person chose". Two readings lead to different work, and both fit the sentence.

**A. Drawn over the line, at an offset a person picks.** The stamp is a square box, `size_cells` line-heights wide, whose top-left is the block's first visual row's left edge plus `dx_cells` cells, drawn *after* the text so it covers the glyphs under it. A shader that draws transparent pixels lets the text show; that is the draw-over rule the frame-effects prototype settled (ADR-0024 D3: "an alpha layer over the content, never a texture fetch through it"). Cost: a stamp can hide text, and a layout that wraps a block differently (a narrower column) puts the same offset over different words. Buys: it is a stamp in the sense a person means, set on top of the writing. Fails when: the line is shorter than `dx_cells`, so the box floats in empty space, which is acceptable and is the one case to draw.

**B. Drawn in the margin beside the block.** `dx_cells` is replaced by a side, left or right, and the stamp sits outside the text column at the block's first row. Cost: it never covers text, and it needs a margin the layout does not reserve today (the body pane has a gutter for marks, `app_body.cr:2270`, and whether it has room for a stamp was not measured). Buys: no layout dependence and no hidden text. Fails: it is a badge and not a stamp, and a person who wanted a shape over a word cannot place one.

**Recommended: A**, because it is what the word and AC 6 describe and because the draw-over rule already exists. Not an inline atom: §8's token changes the body and the wrapping, and a stamp must not (D1 keeps text and stamp in separate tables so a stamp never changes a note's hash).

*What a person sees under A, to be drawn before any code:* the wireframe frames (default note with no stamp; a stamp placed over a line; the same stamp after a line is inserted above it; the same stamp in a narrower column; the placement mode's picker and the footer line) go to Paul first, per the Product rule that UI work starts with frames. They are not drawn here.

### D3. The anchor is the block's stable id, followed, retired and revived by triggers on `blocks` *(follows ADR-0052 §3 and Paul's 2026-10-05 ruling for remarks; no answer needed)*

A stamp stays with its block because its row names `blocks.stable_id` and the draw looks the block up by that id on every frame, never by a line number. Insert, delete or move lines above it and the id is unchanged, so AC 6's "when I edit above it" holds by construction. The three cases that remain are the ones `annotations` already solved, and the triggers are copies of `annotations_follow_au`, `annotations_retire_ad` and `annotations_revive_ai` (`schema.sql:2037-2056`) over `stamps.block_stable_id`:

- **The line is edited.** `Blocks#replace_all` gives a changed line a new identity in the same slot (`blocks.cr:635`; the note on `schema.sql:1641-1644`). The follow trigger moves a live stamp to the new id, so editing the stamped line keeps its stamp. This is a choice and not a given: a person might expect a stamp to go when its text is rewritten completely, and the same rule gives a stamp on a line that was retyped from scratch. Remarks made the same choice (Paul, 2026-10-05) and this record takes it unchanged.
- **The line is deleted.** The retire trigger sets `retired_at`. A retired stamp draws nothing and is a record of the line it was on.
- **Undo puts the line back under its own id.** The revive trigger clears `retired_at`.

`retired_at` is local state outside any hash, as it is for annotations (`schema.sql:1991-1993`), so two copies noticing a deletion at different moments do not conflict over when. Splitting or joining lines through the editor moves ids by the editor's own rules (`body_blocks.cr`), and a stamp follows whichever block keeps the id. That rule is worth one render scenario, since a person pressing Enter in the middle of a stamped line is the commonest way a stamp could look lost.

### D4. "Animates once" means it plays when placed and rests on its last frame afterward *(Paul's)*

AC 6 says a stamp *"animates once or keeps animating, as I chose"* and ADR-0024's Context says those are *"different products rather than different settings"*. What a once-stamp does at a later session is a decision about state that has to live somewhere, so it is asked here.

The clock is `App#elapsed`, which counts seconds in this session from zero (`app.cr:641`). A shader reads `time` as seconds since some start, so a once-stamp needs a start. The start is **never stored**: it is an in-memory `@elapsed` captured when a stamp is placed, or when its row first appears in a session. What differs between the options is what "first appears" does.

**A. Plays at placement only; every later open shows the rest frame.** The start is captured when the person places the stamp, in the placing session. On any other open, and on any other machine, `time` is held at `duration_ms` (the shader's last frame). Cost: a person who wants to see it again must re-place it, and a shader author must write a `time >= duration` rest state (a `uniform` documents it). Buys: no per-device "already played" state anywhere, so nothing to sync, conflict or forget, and a notebook renders the same on every machine. Fails when: a person expects a once-stamp to play for a reader seeing the page for the first time, which this never does.

**B. Plays once per session, when the stamp first scrolls into view.** The start is captured in memory the first time the stamp is drawn in a session. Cost: it replays every launch, so "once" means "once per run", which is not what the word says; a notebook open all day plays each stamp a single time. Buys: a reader sees the animation. Fails when: a person reads "once" as "one time ever".

**C. Plays once ever, recorded per notebook.** A `played_at` column on the row. Cost: it is per-device state in a table that travels, so two copies disagree about whether it has played, and a drain would need a merge rule for it (the problem ADR-0052's removal counter exists for); it is the only option that needs a column the other two do not. Buys: the literal meaning of "once". Fails when: the notebook is opened on a second machine, which plays it again.

**Recommended: A**, for the single reason that it is the only option that stores nothing about one device's history. A perpetual stamp needs none of this: its `time` is `@elapsed` as an edge's is (`app_edge_band.cr:58`).

Whichever is chosen, the animation reports itself to the gate honestly. `AnimationGate#record!` takes `animated` from the shader's declared uniforms (`app_edge_band.cr:68`), which would stay true for a once-stamp resting on its last frame and force repaints for nothing. A once-stamp records `animated = declares_time && !finished`, so the gate's verdict falls to "nothing animates" the frame it finishes and the idle floor resumes. A perpetual stamp is held to `AnimationGate::DEFAULT_FPS`, stops after 60 idle seconds and freezes unfocused, as edges do, with no new rule.

Under a render scenario the start is `@elapsed` at the placement step and `time` follows `BURL_UI_FRAME_TIME`, so a scenario can photograph frame 0, a mid frame and the rest frame; the scenario's `.rules` assert which. A stamp's draw must never read `Raylib.get_time` (`grep -rn 'Raylib\.get_time' ui/src` is the guard named at `app.cr`, comments only).

### D5. A stamp travels with the file and with a fork, and a drain does not carry it *(Paul's)*

A stamp is a record that takes effect when its half arrives, so the offline cases are written out, option by option.

**A. File-local, outside the merkle tree, like `shaders` and `bindings`.** It travels with `cp`, Save As and a snapshot, which copy the whole file. A fork copies it only if `fork.cr` is taught to (it copies neither `shaders` nor `bindings` today, `grep` above), and a drain does not carry it. Offline: a copy made before a stamp was placed has no stamp, and a copy made after has it; two machines that each place a stamp on one note and then drain never exchange them, so each keeps its own. Cost: stamps do not sync between two machines that share a notebook by drain. Buys: no new note format, no hash change for any note, no trust bypass: a stamp cannot arrive naming a shader the receiver does not hold, which is the argument the `bindings` comment makes (`schema.sql:921-934`) and `shaders` makes first. Fails when: a person decorates a notebook on the desktop and expects the phone's copy to show it, since the phone gets the notebook by drain, not by file copy.

**B. A merkle object, as annotations are** (`burl-note-v8`, an `annotations` object of `annotation` members, ADR-0052 §2). It converges between copies. Cost: a note tag bump, a second tag for an older reader (ADR-0052's ruling replaced the single bump with two), the delete guard (ADR-0052 A1: an older build deleted v8 history on a bare open, measured), a removal state with a counter so a deleted stamp is not resurrected by a peer's union (ADR-0052 §8-10), and the verbs and MCP reader. Buys: stamps appear on the phone after a drain. Fails when: the stamp names a shader the other side lacks (shaders are outside the tree), so it arrives and paints nothing until someone moves the shader too, which means B alone does not deliver the buy.

**C. File-local now, with the table shaped so that B can be added.** Same as A, and `stable_id`, `note_stable_id` and `block_stable_id` are the columns B needs. Cost: nothing beyond A. Buys: B stays a later, separate decision with its own ADR, which it would need anyway. Fails: nothing A does not.

**Recommended: C**, because B only pays once shaders travel by drain too, and that is a decision the `bindings` comment already left open ("Joining the tree later is ADR-0040's move again, one more object kind under a root tag bump. Leaving it later is a hash break. The reversible direction is the one taken", `schema.sql:935-940`). Taking B first would be a hash break for a stamp that cannot paint on arrival.

What each side sees under A and C, for the plan's acceptance criteria: before a copy arrives, nothing; after a file copy or Save As, every stamp, whose shaders arrive in the same file and, if the file is untrusted on the new machine, draw undecorated until the person accepts the arrival prompt; after a fork, no stamp until `fork.cr` copies them (the fork's one-line addition is part of the build, and a spec asserts it). A drain between two machines never changes either side's stamps.

### D6. Stamps add a table, so they take a format step; they should not ride v38 *(Paul's, and says so because it touches `migrate.cr` and `schema.sql`)*

A new table needs a `Migrate::CURRENT_VERSION` step (`migrate.cr:307`) and a `PRAGMA user_version` bump at the foot of `schema.sql`, and an older build then opens the file read-only, because any table the build's `schema.sql` does not declare makes every write refuse ([ADR-0025](0025-migration-steps-are-guarded-by-the-schema.md); stated in ADR-0059's Context). That is the ordinary cost of a table.

**A. Ride v38.** One format step for the release: picks, the listing hash, F4b, `recipe_runs` and `stamps`. Buys: one upgrade for a person to take. Cost: stamps are unruled and unbuilt, v38 is in flight with three other lanes, and a migration step shipped in a release cannot be changed afterward, so a stamp table designed in a hurry is permanent. It also adds a fourth lane's schema to a step whose owner (burl-reint) is mid-build on F4b.

**B. Take its own step, 38 to 39 if v38 has shipped, or 37 to 38 behind it.** Cost: a second format step, which Paul has called faff for a one-user project. Buys: the table is designed when the ADR is ruled and the UI is drawn, and nothing in v38's step moves.

**Recommended: B**, because the table's columns (D1) depend on D2 and D7, which are unanswered, and a column set cannot change after it ships. If Paul rules D2, D5 and D7 before v38 ships and the build is done, riding is cheap and should be reconsidered then; the coordinator says before anything touches `migrate.cr` or `schema.sql`.

### D7. A once-animation lasts a fixed time the shader and the stamp agree on *(Paul's; small)*

`duration_ms` is when a once-stamp stops reporting `animated` and holds its rest frame (D4). Two ways to hold it:

**A. A per-stamp column**, set at placement from a default of 1200 ms. Cost: a column and a number a person can set. Buys: one shader can be a short stamp or a long one. Fails when: the shader's own animation is longer than the number, which cuts it off mid-frame with no warning.

**B. A uniform the shader declares** (`uniform float duration;`), pushed from burl's default. Cost: a new documented uniform in ADR-0024 §2's per-kind list for the stamp kind, and a shader with no `duration` uniform gets the default. Buys: the shader author decides how long it runs, since they wrote the curve. Fails when: a second stamp wants a different length, which then needs a second shader.

**Recommended: A with a default of 1200 ms**, because the person who places the stamp is the one who judges its length, and a shader reading `time` clamped to `duration_ms` needs no new uniform. (The 1200 is a guess to be replaced by what the placement UI's frames show; nothing was measured.)

### D8. Cost: stamps get a bench arm, and the perpetual number goes on #250 *(follows AC 7; no answer needed)*

AC 7 asks for the number for a perpetually animating stamp, on #250. The bench (`nix run .#shader-icon-bench`) measures edges and icons; ground and stamps are the two decorations that are not edges, and plan 1857 already holds "a ground arm added when ground exists". A stamp arm records: one stamp, ten stamps, and one stamp per visible block on a long note (the case where programs do not repeat, ADR-0024 §8's #146 note), each as the per-redraw CPU of the draw calls and as the whole-window redraw cost the gate forces (about 52% of a core against 12% idle on llvmpipe in the 2026-11-18 measurement, `animation_gate.cr:11-17`). Every number so far is llvmpipe; Paul's GPU run is plan 1857's open bench item. An undecorated notebook has no `stamps` rows, so the body pane's per-frame lookup is one indexed query (`stamps_note_idx`) that returns nothing, and AC 7's "costs nothing extra" is asserted by a spec that counts the query and by the bench's no-decoration baseline.

## Consequences

- **Good.** AC 6 follows from keying on the block id, with three triggers copied from a pattern already shipped and measured. AC 7 has a defined measurement. A once-stamp under D4 A stores nothing about any device, so nothing about it can desync.
- **Good.** A stamp cannot bypass the trust gate: it is a shader bound by name, resolved the way `bindings` are, drawing nothing in an untrusted file and nothing when the shader is missing.
- **Cost.** Stamps do not sync between two machines that share a notebook by drain (D5 A or C). A person who stamps on one machine sees the stamp on another only after a file copy, and the plan must say so where a person reads it.
- **Cost.** A rewritten line keeps its stamp (D3), because the follow trigger moves it with the re-minted id. That is the remark rule applied unchanged and not a new decision, and a person may find a stamp that outlives its text surprising.
- **Cost.** A format step (D6) makes older burls read-only on a file that carries the table, and the migration is one-way.
- **Risk to check at build time, not assumed away.** The follow trigger fires for every re-mint, and `replace_all` re-mints a changed line on every autosave of an edited line (`counted_work_spec.cr` asserts the counts, per the comment at `blocks.cr:620-634`). A stamped line being typed in must keep its stamp through each autosave; a render scenario that types in a stamped line is part of the slice.

## Alternatives considered

- **A stamp as an inline atom in the body** (ADR-0024 §8's token). Rejected for a stamp: it changes the note's text, so every stamp rehashes its note and travels in prose, and §8 itself notes the layout cost of reserving an advance box. The token stays the answer for "a shader between two words".
- **A stamp as a `rich_spans` run** (ADR-0024 §7). Rejected: a run is a range of characters and is deleted with them, so a stamp on an empty line has nowhere to live, and the run moves with edits inside it rather than with the block.
- **Anchoring by line number or by byte offset.** Rejected for the reason `schema.sql:1637-1639` gives for write conflicts: a number goes stale the moment anything is inserted above it, silently, which is exactly AC 6's failure.
- **Storing the stamp in `settings.json`.** Rejected by ADR-0024 D1.
- **Putting the stamp columns on `blocks`.** Rejected: it would move block hashes and every note's identity for a decoration, and a block can carry two stamps.

## More information

- ADR-0024 §10 D3 (`:663-680`) and its AC list (`:493-523`) are the source of AC 6 and AC 7 and of the clock's shape.
- ADR-0052 is the model for the table, the triggers and, if D5 B is ever taken, the travel.
- `backend/db/schema.sql` `bindings` (`:855-1010`) is the model for "outside the tree, with the file".
- `ui/src/burl_ui/app_edge_band.cr:41-71` is the draw seam a stamp's paint copies; `ui/src/burl_ui/animation_gate.cr:49-125` is the repaint verdict it reports to.
- Plan 1857 (the decoration follow-ups) holds the slice, the review that asked Paul for this and the unit order.

## Rulings, 2026-11-26 (Paul, on plan 1857's "Stamps review for Paul")

Paul answered all five questions on 2026-11-26 (`burl_question_answers`, note 1857). Four of the five are not the option this record recommended. The decisions above are kept as proposed, because what was believed is part of the record; this section wins where it disagrees with them.

| Item | Decision | Chosen over | What it changes above |
|------|----------|-------------|-----------------------|
| 1 (D2) | **A: drawn over the line at a chosen offset.** | B, margin | Nothing; this was the recommendation. Frames for placement are still owed to Paul before any UI code. |
| 2 (D4) | **B: plays once per launch, when it first scrolls into view.** | A (rest frame everywhere), C | D4's start is captured the first time the stamp is drawn in a session, not at placement. |
| 3 (D5) | **B: a drain-carried record, as annotations are.** | C (file-local) | D5 and D1 change most, see below. |
| 4 (D6) | **Ride v38.** | its own step | D6's recommendation is reversed, see below. |
| 5 (D7) | **B: the shader declares a `duration` uniform.** | A (a column) | D1 loses `duration_ms`; D7 and D4 follow. |

### What each ruling does to the design

- **D4 B.** The start is an in-memory `Hash(stamp stable_id, Float64)` of `App#elapsed` values, filled the first time the stamp's block is drawn in a session and never stored, so nothing about one device's history reaches a table. A stamp scrolled away and back in the same session does not replay: "once" means once per launch. A once-stamp reports `animated = declares_time && elapsed - start < duration`, so `AnimationGate` stops forcing repaints when it finishes (D4's second paragraph, unchanged). A reader on any machine sees it play on the first view each launch, which was the point of choosing B. A render scenario pins the start to the frame of the first draw under `BURL_UI_FRAME_TIME`.
- **D7 B.** The stamp kind gains a documented uniform `duration` (seconds), pushed from the shader's own declaration, not from the stamp row. How a shader declares it is open: a `uniform float duration;` whose default value burl reads from the shader source (a pragma-style comment, `// burl: duration 1.2`), or a fixed default of 1.2 s that the shader may override. This record does not choose; the build lane proposes one with the first stamp shader and ADR-0024 §2's per-kind uniform list is amended. A shader with no declaration gets the default. D1's `duration_ms` column is dropped.
- **D1, with D5 B.** The row now has to travel and to be removable without a peer's union bringing it back, so the table takes ADR-0052's shape, not `bindings`': `removed`, `removed_seq` and `removed_at` as on `annotations` (`schema.sql:2006-2019` and ADR-0052 §8-10); the hash covers every column except `id`, `note_stable_id` and `retired_at`; `retired_at` stays local. `dx_cells`, `size_cells` and `animation` stay.
- **D5 B.** A note with stamps serialises under a note tag an older reader cannot read, and names one `'stamps'` object of `'stamp'` members, exactly as `burl-note-v8` does for annotations (ADR-0052 §2 and the coordinator's two-tag ruling), and a note with none keeps its current tag byte for byte, so no unstamped note rehashes. That brings, as ADR-0052 recorded for itself: the delete guard (`object_delete_allowed`, ADR-0052 A1, whose cause was measured on 1.59.0), a removal counter and its merge rule (§10), read-only MCP reading (`burl_annotation_list`'s counterpart; no MCP write, by the standing rule that reintegration and drains stay read-only), and verbs to place and remove. Paul chose it knowing its cost, which the question stated: shaders do not travel by drain, so **a stamp can arrive on a machine that lacks its shader**. It then draws nothing, as a binding to a missing shader does, and nothing here changes the trust gate: a drained stamp never brings code. The offline cases, stated for the acceptance criteria: before a drain, the other machine sees no stamp; after it, a stamp whose shader is present there draws, and one whose shader is not draws nothing and is kept; two machines that each stamp one block keep both; a stamp removed on one machine is removed on the other once the drain carries its removal, whatever the order they meet in; a stamp whose block was deleted elsewhere arrives retired.
- **D6, ride v38.** The `stamps` table, its triggers and (if travel ships in the same step) the new tags ride the 37 to 38 migration with picks, the listing hash, F4b and `recipe_runs`. Paul's own stated cost applies: **once v38 ships, the table's columns cannot change.** So this record's D1 table, as amended above, is the schema to freeze, and the stamps build must reach its migration before v38 is cut, or v38 ships without it and stamps take 38 to 39 after all. That is a sequencing decision between the stamps lane and burl-reint (F4b), and it is the coordinator's. Nothing here touches `migrate.cr` or `schema.sql` until the coordinator says.

### The build is two slices, not one

S1: table, triggers, draw seam, placement and removal UI, the clock and `duration`, bench arm. S2: travel (tags, object, delete guard, removal merge, MCP reader). S1 is the part AC 6 and AC 7 need; S2 is Paul's item 3. S1 can be built and checked without S2, and S2 follows ADR-0052 closely.

## STAMPS-SCHEMA, first draft (design N): SUPERSEDED by the measurement below, kept as the record of what was believed

Paul's item 4 rides this on v38, and Paul's own stated cost is that the columns cannot change once v38 ships. So everything the stamps build will need from the schema is written here first. The migration commit follows burl-reint's `key_revocations` and burl-recipes' `recipe_runs` on the shared `to_v38`; `migrate.cr` and `schema.sql` are not touched until burl-recipes sends its sha. This section supersedes D1's table above, which had `duration_ms` and no removal state.

### The table, its indexes and its three triggers

```sql
CREATE TABLE stamps (
    id              INTEGER PRIMARY KEY,
    stable_id       TEXT NOT NULL UNIQUE,
    note_stable_id  TEXT NOT NULL,
    block_stable_id TEXT NOT NULL,
    shader          TEXT NOT NULL,
    animation       TEXT NOT NULL CHECK (animation IN ('once', 'perpetual')),
    dx_cells        INTEGER NOT NULL DEFAULT 0 CHECK (dx_cells >= 0),
    size_cells      INTEGER NOT NULL DEFAULT 2 CHECK (size_cells >= 1),
    at              TEXT NOT NULL,
    retired_at      TEXT,
    removed         INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0, 1)),
    removed_seq     INTEGER NOT NULL DEFAULT 0 CHECK (removed_seq >= 0),
    removed_at      TEXT
) STRICT;

CREATE INDEX stamps_note_idx ON stamps (note_stable_id);

CREATE INDEX stamps_block_idx ON stamps (block_stable_id);

CREATE TRIGGER stamps_follow_au AFTER UPDATE OF stable_id ON blocks
    BEGIN
        UPDATE stamps SET block_stable_id = NEW.stable_id
        WHERE block_stable_id = OLD.stable_id AND retired_at IS NULL;
    END;

CREATE TRIGGER stamps_retire_ad AFTER DELETE ON blocks
    BEGIN
        UPDATE stamps SET retired_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        WHERE block_stable_id = OLD.stable_id AND retired_at IS NULL;
    END;

CREATE TRIGGER stamps_revive_ai AFTER INSERT ON blocks
    BEGIN
        UPDATE stamps SET retired_at = NULL
        WHERE block_stable_id = NEW.stable_id AND retired_at IS NOT NULL;
    END;
```

The three triggers are `annotations_follow_au`, `annotations_retire_ad` and `annotations_revive_ai` (`backend/db/schema.sql:2037-2056`) with the table and column swapped, and keep the line each is spelled on in `Migrate::ANNOTATION_TRIGGERS` (`migrate.cr`, "spelled as schema.sql spells them, because `migrate_spec` holds a migrated file's `sqlite_schema` against a fresh one's"). The real `schema.sql` carries comments; the DDL above is the statements only.

### Every column against the acceptance criteria that read or write it

A column with no named use is not in the table. `S1` is the local slice (table, draw, placement UI, clock, bench); `S2` is travel.

| Column | Read or written by | Why it is there |
|--------|--------------------|-----------------|
| `id` | the triggers' own updates; `ORDER BY` ties | every row table here has one, as `annotations` does; nothing outside the file reads it |
| `stable_id` | S1 remove/restore verbs, the in-memory once-start map (D4 B); S2 union-by-id in a drain | the stamp's own identity; two stamps on one block are two rows |
| `note_stable_id` | S1 the per-note draw lookup (`stamps_note_idx`); S2 which note's `'stamps'` object holds the row | not a foreign key, ADR-0052 §4 |
| `block_stable_id` | AC 6 (stays with its block when text above is edited); the three triggers | the anchor, D3 |
| `shader` | S1 the draw (resolves in `shaders`, draws nothing when absent or untrusted); S2 hashed, travels as a name | no foreign key, as `bindings.shader` |
| `animation` | AC 6 ("animates once or keeps animating, as I chose"); the once-start rule and `AnimationGate` | `once` or `perpetual` |
| `dx_cells` | item 1 A ("over the line at a chosen offset") | the offset from the left of the block's first visual row |
| `size_cells` | the draw (the quad's side, in line-heights) | the placement UI sets it |
| `at` | S1 draw order among stamps on one block (`ORDER BY at, stable_id`); the MCP read; S2 hashed | minted once at placement; `ADR-0052`'s `at` |
| `retired_at` | S1 draw skips retired; the retire/revive triggers | local, outside the hash |
| `removed`, `removed_seq`, `removed_at` | S1 remove and undo verbs; S2 the drain's higher-counter rule (ADR-0052 §8-10) | a removal must not be resurrected by a peer's union |

No `duration` (item 5 B: the shader declares it), no `author` (no AC reads it, and an author would be a second field to keep equal across copies), no `updated_at` or `created_at` (a stamp is immutable apart from removal: to move or resize one, remove it and place another), no `dy_rows` (see the open questions), no `played_at` (item 2 B stores nothing per device: the once-start is an in-memory map).

### What else the freeze fixes, outside the table

- **`objects.kind` admits `'stamps'` and `'stamp'`.** SQLite cannot widen a CHECK in place, so the step is `#widen_object_kinds`' rebuild (`migrate.cr:2420`), whose argument list becomes `note root block settings guidance annotations annotation stamps stamp`. The rebuild drops the table's triggers and its index, and the function already puts both back (`:2455-2464`). Another v38 step that also rebuilds `objects` must run once, not twice; this is an ordering question for the chain.
- **The delete guard widens, and its text is part of the freeze.** `objects_keep_annotated` (`schema.sql:2063`, `Migrate::OBJECTS_KEEP_ANNOTATED`, `migrate.cr:4503`) gains `'stamps', 'stamp'` in its kind list and the stamped note's tag prefix, and is spelled the same in both files because `to_v27` compares the stored trigger with the constant and replaces it when they differ (ADR-0056 3b). The tag prefix is `'13:burl-note-v12,'` (17 bytes) under the tag decision below. `burl-note-v11` stays unused on purpose: ADR-0056's old-build spec crafts a `-v11` note as its "from the future" sentinel.
- **One new note tag, `burl-note-v12`, not four.** The existing four tags are the combinations of two flags (annotated, named). A third flag would make eight. A note holding any stamp serialises as `burl-note-v12`, whose body carries `annotated` and `named` as two explicit flags after the tag, and names one `'stamps'` object after the guidance and annotations edges; a note with no stamp keeps its tag, byte for byte, so nothing rehashes on the migration, as ADR-0052 and ADR-0056 ruled for theirs. **This is a design the coordinator has to rule**, because ADR-0052's two-tag shape was the coordinator's ruling, not mine.
- **New tags in `Merkle::ALL_TAGS` and `.note_tags`:** `burl-note-v12`, `burl-stamps-v1` and `burl-stamp-v1`, each reached through the readers ADR-0052 §9 listed (a missed reader is a DELETE, `SUPERSEDED_PREDICATE` above all). A stamp object carries `removed`, `removed_seq` and `removed_at` always, because there is no shipped v1 to keep byte-stable, so it needs one tag and not annotations' two. The hash covers every column except `id`, `note_stable_id` and `retired_at`.
- **No `user_version` change of its own.** The migration step is `to_v38`'s, shared.

### What an older build does with a stamped file: one condition, to be measured before the freeze

An older build knows `annotations` but not `stamps`. Two protections are expected to hold, and the build lane measures both with the installed `burl-mcp` on a fixture before the DDL is declared final, as ADR-0052 §9 and ADR-0056 3b did:

1. **Writes refuse on the unknown table.** ADR-0056 recorded 1.73.0 reading a v34 file and refusing writes because of `recipe_acceptance`. The same should hold here for `stamps`. A fixture with stamps, opened bare by the installed v37 build, must come back byte-identical.
2. **The guard holds the history-only case.** A stamp that survives only in history, with no live v12 note, passes an older build's `live_tree_from_the_future?`, and that build then tries to delete it. The widened guard aborts that delete. **Risk written down here because it is the A1 lesson:** a build from NH-1 on compares the stored guard with its own constant and replaces it (`migrate.cr:3849-3860`, "ADR-0056 widened the guard... a stale one is history lost to that build"), so a v37 build opening this file would put back the narrower guard it knows. Whether that happens before or after its own sweep, and whether the unknown-table refusal comes first, is exactly what the fixture decides. If it comes out destructive, the freeze changes, and this record says so rather than shipping it.

### Cost the freeze carries, measured

On `sqlite3` over `backend/db/schema.sql` at `c44882b2f`, the table, two indexes and three triggers above (statements only, no comments) take a fresh file from **102 to 106 pages**. The footer paints the file's size in every frame (`schema.sql`'s own `bindings` comment), so every golden that shows it moves, as it does for every table v38 adds. The real `schema.sql` adds prose, and prose alone can cross a page boundary (the `bindings` comment records that), so the figure is re-measured on the real file before the freeze and the coordinator folds it into v38's one golden re-record.

### Open before freezing (questions to the coordinator)

1. **`dy_rows`?** Item 1 A says "a chosen offset". The sketch moves the stamp along the line only. A person who wants a stamp over the second wrapped row of a long block needs a row offset. Omit it and a stamp always sits on the block's first row; add `dy_rows INTEGER NOT NULL DEFAULT 0 CHECK (dy_rows >= 0)` and frames for it. My recommendation is to omit it, because no frame uses it, and to put the question to Paul with the placement frames. If the frames then need it, the columns are already frozen by v38; so the cheaper-to-be-wrong choice is to add it now, unused.
2. **The note tag design above** (`burl-note-v12` with two flags), which is a ruling.
3. **The `objects` rebuild order** against the other v38 steps.

### Rulings on STAMPS-SCHEMA (burl-coordinator, 2026-11-26)

1. **One new note tag, `burl-note-v12`.** A note holding a stamp serialises as `burl-note-v12`, with `annotated` and `named` as explicit flags in its body; a note with no stamp keeps its tag byte for byte; `burl-note-v11` is skipped because ADR-0056's old-build spec crafts a `-v11` note as its "from the future" sentinel. **Reason:** the existing four note tags are the combinations of two flags, so a third flag as another set of combination tags makes eight (stamped alone, stamped with each of the others, and so on), and each tag is another prefix in `OBJECTS_KEEP_ANNOTATED`, in `Merkle::ALL_TAGS`, in `.note_tags` and in `SUPERSEDED_PREDICATE`, where a missed one is a DELETE (ADR-0052 §9). Combination tags do not scale; flags in one tag do.
2. **`dy_rows` waits for Paul.** "A chosen offset" is his wording and the axis is ambiguous, so it is the first item of the placement-frames review in plan 1857: horizontal only, or also vertical, with a frame of each. Every other column is frozen without it. The freeze of the whole table, `dy_rows` included, is due before v38 is cut, not before.
3. **`widen_object_kinds` runs once in v38.** Read in the tree that exists today: burl-reint's staged `to_v38` (`lane-f4b`, `backend/src/burl/migrate.cr:4224-4228`, staged and not committed) only runs `CREATE TABLE key_revocations`, with its DDL from `IDENTITY_DDL`. burl-recipes' `recipe_runs` is, as the coordinator read it, `CREATE TABLE` plus an `IDENTITY_DDL` entry; **that half is relayed and not read by me**, because no `recipe_runs` DDL is in any tree I can see yet (`lane-recipe6` carries only a comment naming it, `migrate.cr:4346`). Re-checked when this lane rebases onto burl-recipes' sha. Nothing in v38 other than stamps rebuilds `objects`.
4. **The guard-replacement risk is measured before the freeze, on fixtures only.** If an older build narrows the guard and then sweeps a stamped file, it is destructive, and v38 does not ship with stamps until that is fixed.

## STAMPS-SCHEMA, design U: stamps as identity tables a drain unions (RULED by Paul 2026-11-26; DDL frozen when its v38 commit lands)

**Status of this section: ruled.** Paul answered "Stamps review, item 3 follow-up" with U (2026-11-26) and placement item 1 with B, vertical as well as horizontal, so `dy_rows` is in. This DDL is frozen when the v38 commit that adds it is merged; until then it is the proposal that commit implements. Placement item 2 is also ruled: a "+ stamp" button in the note body, not Decorate mode.

### Why the section above is superseded

The first STAMPS-SCHEMA draft (design N: new object kinds `'stamps'` and `'stamp'`, a new note tag, a widened delete guard) was measured against the installed burl 1.78.0, and it **loses data**: a file whose stamps survive only in history is opened, the guard is replaced by 1.78.0's own narrower copy (ADR-0056's compare-and-replace), and the stamp objects are swept (16 objects to 13). Reusing the kinds and tags remarks already use (design R) loses nothing, but 1.78.0 then refuses to open a file holding any stamp. Fixtures and scripts: `/tmp/claude-1000/-home-paulscoder-repos-burl/0bdf535d-d442-4dd9-abcd-2f275fa5d8db/scratchpad/guard` (`mk.sh`, `probe.sh`, `follow-sim.sh`, fixtures `L1`, `L2`, `f-*`). Measured by burl-routerpair, 2026-11-26; these are scratch files that will be deleted, so the numbers are what this record keeps. The rulings above on `burl-note-v12`, the widened guard and the `objects` rebuild fall with design N. The ruling on `dy_rows` (it goes to Paul) stands.

### Design U in one paragraph

A stamp is a row in an identity table, outside every note's hash and outside the merkle objects, so there are no new object kinds, no new note tag and no delete guard to widen. A drain carries it as it carries `recipe_runs`: `Import.apply!` unions identity rows even when no note moved (`backend/src/burl/import.cr:858-868`, read, not run), and `union_identity!` inserts the rows home lacks, keyed by `Migrate::IDENTITY_KEYS` (`backend/src/burl/migrate.cr:4466`, on `lane-recipe6` at `04f00a03f`). Because the union only inserts, a stamp row is **immutable** and everything that changes it is a new row: following an edited line, and removal. An older build sees an unknown table and is read-only on the file, exactly as for any schema bump, and has nothing to sweep or lose (measured, fixture `L1`).

### The DDL, in `IDENTITY_DDL`'s spelling

```sql
CREATE TABLE stamps (
    stable_id       TEXT NOT NULL,
    lineage         TEXT NOT NULL,
    note_stable_id  TEXT NOT NULL,
    block_stable_id TEXT NOT NULL,
    shader          TEXT NOT NULL,
    animation       TEXT NOT NULL CHECK (animation IN ('once', 'perpetual')),
    dx_cells        INTEGER NOT NULL DEFAULT 0 CHECK (dx_cells >= 0),
    dy_rows         INTEGER NOT NULL DEFAULT 0 CHECK (dy_rows >= 0),
    size_cells      INTEGER NOT NULL DEFAULT 2 CHECK (size_cells >= 1),
    at              TEXT NOT NULL,
    PRIMARY KEY (stable_id)
) STRICT;

CREATE TABLE stamp_removals (
    lineage TEXT NOT NULL,
    at      TEXT NOT NULL,
    PRIMARY KEY (lineage)
) STRICT;

CREATE INDEX stamps_note_idx  ON stamps (note_stable_id);
CREATE INDEX stamps_block_idx ON stamps (block_stable_id);
```

`dy_rows` is in the table (Paul, placement item 1: B, horizontal and vertical); a follow copies it with the other placement columns. **`IDENTITY_KEYS` gets** `"stamps" => %w[stable_id]` and `"stamp_removals" => %w[lineage]`. The explicit keys are needed because the default key is every column but `at` and `created_at`, and a follow row that another machine made with a different `stable_id` would then land beside its twin. Both tables are created by `unless table?(conn, "stamps")` and `unless table?(conn, "stamp_removals")` blocks added to `Migrate.to_v38` after `recipe_runs`' (`migrate.cr:4224-4239`), with the DDL in `IDENTITY_DDL`; the indexes are created in the same blocks and spelled as `schema.sql` spells them, because `migrate_spec` holds a migrated file's `sqlite_schema` against a fresh one's. `schema.sql`'s v38 comment gains a paragraph in the same shape as reint's and recipes'. `user_version` is v38's, shared.


### Every column against the criterion that reads it

| Column | Read or written by | Why |
|--------|--------------------|-----|
| `stable_id` | the union key; the once-start map (item 2 B) | one row's identity; a follow row is a new row |
| `lineage` | removal; the draw's one-stamp-per-lineage rule | the stamp as a person knows it, carried unchanged across follows, so one removal hides every row of it |
| `note_stable_id` | the per-note draw lookup (`stamps_note_idx`) | no foreign key, ADR-0052 §4 |
| `block_stable_id` | AC 6 (stays with its block when text above is edited); the follow in `replace_all` | the anchor |
| `shader`, `animation`, `dx_cells`, `dy_rows`, `size_cells` | the draw; items 1 A and 2 B, and placement item 1 B (`dy_rows` is the row offset within the block) | copied unchanged by a follow |
| `at` | draw tie-break; the MCP read | minted when the row is made; excluded from the union key, as `at` is for every identity table |
| `stamp_removals.lineage`, `.at` | the remove verb; the draw | a tombstone, because the union only inserts |

No `retired_at`, `removed`, `removed_seq` or `removed_at`: a stamp whose block row is missing is not drawn and draws again when the block returns, so retired and revived are derived, not stored. No `author`, `duration` (item 5 B) or `played_at` (item 2 B stores nothing per device).

### The drawing rule

On each frame, for the stamps of the visible note: take rows whose `lineage` is not in `stamp_removals` and whose `block_stable_id` is a block of that note; keep, per `lineage`, the row with the greatest `(at, stable_id)`; draw those. The `stable_id` tie-break makes two machines that hold the same union pick the same row. `stamps_note_idx` makes an undecorated note cost one indexed query that returns nothing (AC 7).

### The follow is code in `Blocks#replace_all`, not a trigger (coordinator's ruling, 2026-11-26)

The first U draft wrote the follow as a trigger on `blocks` (`AFTER UPDATE OF stable_id`), which minted the new stamp row's id inside SQLite as `lower(hex(randomblob(16)))`. That is not what the file's other ids are: every stable id in the file is a UUIDv7 from one generator (`Blocks.new_stable_id`, #48's convention, `blocks.cr:683`). So the follow is done in code, in `Blocks#replace_all`, in the same transaction and with the real generator, next to the call that already carries a re-minted line's other marks: `WriteConflicts.retarget!(conn, current[i].stable_id, minted)` (`blocks.cr:686`). A `Stamps.follow!(conn, current[i].stable_id, minted)` call sits beside it; it inserts a new stamp row on `minted` for each live lineage on the old id, with a new UUIDv7 `stable_id`, unless the lineage already has a row on `minted`. ADR-0052 §3 names `replace_all` as the one statement that re-mints a line's id, and `replace_all` is where it happens: the re-mint is `UPDATE blocks SET text = :text, stable_id = :stable_id WHERE id = :id` (`blocks.cr:684`). The editor's own path, `Blocks#reconcile`, keeps every line's id (it hands ids back, `blocks.cr:787-800`) and so never needs the follow; a drain's merge keeps ids too (see below). Removing the trigger also leaves the DDL smaller: no trigger to spell the same in `schema.sql` and in `Migrate`, no second place that says what a follow copies.

**The cost of code over a trigger, and the acceptance criterion that pays it:** a trigger fires for every path that changes a line's id; a call in `replace_all` fires only for `replace_all`. A path that re-minted a line's id without going through `replace_all` would strand its stamps silently, which is the failure AC 6 forbids. **AC (follow completeness):** a spec fails if any code path re-mints a block id without going through `replace_all`. The spec enumerates and does not list by hand: it scans `backend/src/**/*.cr` for every statement that updates `blocks.stable_id` (an `UPDATE blocks SET` whose assignments include `stable_id`, however the columns before it are ordered; note a first scan for `SET stable_id` alone missed `replace_all`'s own `SET text = :text, stable_id = :stable_id`) and asserts that the set of enclosing methods is exactly `{Blocks#replace_all}`. A second half is behavioral: with a stamped line, each public write that can change a line's text (`Notes#set_body`, `#set_body_lines`, `Blocks#replace_all`, `#reconcile`, a drain's `Import.apply!`, a `Checkout`) leaves either the same block id with the stamp live, or a new block id with the stamp live on it. A mutant that removes the `Stamps.follow!` call from `replace_all` must turn the spec red.

### The follow rule, and what was shown about it

Edit then undo, a machine that edits and one that receives, both machines editing one line differently, removal against an edit, and an edit and an undo then a drain, all converge to the same live stamps on both copies in `follow-sim.sh`. That is a SQL simulation of this section's follow rule (written there as a trigger) and view, **not burl's drain code or the code path chosen below**, and the build proves it on burl's own drain with two copies. The one thing the simulation showed that could break it, a merged line given a brand-new id with no trigger firing, does not arise from a drain: `Import#merge_rows` keeps each line's id (`import.cr:3904-3990`) and `rekey_collisions` changes only an order key (`:4256-4270`) (read, not run). A line gets a new id only from a person's own edit (`Blocks#replace_all`, `blocks.cr:635`), where the follow runs (see below). When two machines edit one line differently the existing merge keeps both new lines as separate lines; one stamp lineage then has a row on each, and the drawing rule picks one deterministically.

### What U costs against "drain-carried like remarks" (Paul's item 3 answer)

Stamps are drain-carried, but not in any note's hash, so **a stamp has no history and no revert**: reverting a note to an earlier version neither removes nor restores its stamps, and a checkpoint root does not contain them. Nothing checks a stamp on arrival; it names a shader and carries no code, and the trust gate is unchanged. A follow leaves the old row in the file, hidden, so the table grows with edits to stamped lines. It drops design N's removal counter, delete guard and tag work, which item 3's question listed as cost.

### Older-build behaviour, as measured on 1.78.0

| File | Result |
|------|--------|
| a v38 file with the two tables and no other change (fixture `L1`) | opens, reads work, every write is refused naming the tables ("this file's schema includes 6 objects this build does not recognise"), file byte-identical |
| design N, history-only stamp objects | the guard is replaced and the objects are deleted |
| design R, any live stamp or history-only stamp | refuses to open, exit code 1, file byte-identical |

### Dependency on recipes' work

U needs `IDENTITY_KEYS` (`04f00a03f`, `lane-recipe6`): without a per-table key, a stamp and its follow row would be keyed on every column but `at`, and two machines that each made the same follow with different `stable_id`s would hold two rows for it. It also relies on `import.cr`'s identity union running when no note moved, which was read, not run.

## Amendment, 2026-11-26: a sticker may carry a picture and a caption (Paul: "creep the scope and include this")

Paul widened stamps to **image stickers** (a photo, a meme, a GIF-style animated one: a picture an attachment holds, animated by the sticker's shader) and **caption stickers** (a short line burl draws with its own font, because lettering by math in GLSL is not the plan). The table freezes with v38, so the schema comes first. The texture binding itself is S1d, after v38.

**Two nullable columns on `stamps`**, placed before `at` and carried by a follow like every placement column:

| Column | Read or written by | Why |
|--------|--------------------|-----|
| `image_hash TEXT CHECK (image_hash IS NULL OR length(image_hash) = 64)` | S1d: the draw looks the attachment up by it and binds the bytes as the shader's `texture0`; the placement panel writes it; a follow copies it | the sticker's picture |
| `caption TEXT CHECK (caption IS NULL OR length(caption) BETWEEN 1 AND 60)` | S1d: burl renders it with its own font into a texture; the panel writes it; a follow copies it | the lettering |

**How a sticker references its picture: by content hash, with no foreign key.** The attachment model already keys both tiers by the SHA-256 of the uncompressed bytes (`sqlar.content_hash`, `schema.sql:594`, and `files.content_hash`, UNIQUE, `:638`), and a rename touches neither (ADR-0056's names ride the note's hash, and `sqlar.name` is `notes/<id>/<filename>`). So:

- **A rename cannot break it.** A name or a path would: `sqlar.name` and `filename` change on rename, and ADR-0056 3a rules that a rename changes every holder's hash.
- **A sync cannot break it, only delay it.** The stamps row drains by the identity union and the attachment drains with its note, in either order. A sticker whose picture has not arrived draws without it (and the caption, if any), as a stamp naming a missing shader draws nothing; it appears when the bytes land. Nothing waits on the other half.
- **Two attachments with the same bytes are one picture**, which is the point of a hash.
- **The cost, stated plainly (a product edge for the coordinator):** a sticker keeps the bytes it named. Replacing an attachment with a different file under the same name does not update the sticker, and deleting the attachment blanks it. A sticker is a copy of a picture by identity, not a link to a filename.

**One more object: `sqlar_content_hash_idx ON sqlar (content_hash)`**, in the same v38 step (`STAMPS_INDEXES`, probed by name). `content_hash` is declared behind the `data` blob in `sqlar`, so reading it from the table walks the overflow chain (the cost `sqlar_list_idx`'s comment measures at 44 ms for one 60 MB attachment). Without an index, finding a picture by hash would scan every attachment row's chain. `files.content_hash` already has one. Building it reads every `sqlar` row's `content_hash` once, on the migration of a file with large attachments: a cost of the open that takes v38, not measured here.

**Limits that matter (policy, enforced in S1d, not in the schema):** the picture must be an image burl can decode as a texture (PNG, JPEG, BMP and the first frame of a GIF; a multi-frame GIF does not play its frames, the shader animates the picture instead); a size cap on the stored bytes and on the decoded dimensions (proposed in the stickers review); the caption is one line of 60 characters or fewer. **What an older burl shows:** a v37 burl opens the file read-only and cannot see stamps at all (an unknown table), so it shows neither the sticker nor its caption; the attachment remains an ordinary attachment there.

**Verified in this tree (read, not run, until the box says so):** `database_spec`'s counts move 114 to 115 objects and 112 to 113 pages (stripped 106 to 107, commented minus created still 6), predicted with sqlite3 on `schema.sql`.

## Amendment, 2026-11-26: sticker formats and the order of S1b, S1c and S1d

Paul: *"Is its cheaper stickers can be shaders pngs or gifs"*, and on memes, *"Easy upload is fine"* (slackmoji's terms do not license them, so burl bundles none; a person adds their own through `+ picture`). The coordinator's reading, which this record follows: each shipped sticker is a shader, a PNG or a GIF, whichever is cheaper to make look good.

**Formats.** Face and character stickers are animated images, drawn as SVG frames and rendered to GIF; effect stickers and the animators that move a picture (`pop`, `wobble`, `glow`, `fire`) are shaders. The table of stickers, their formats and their sizes is in plan 1857's *Stamps stickers: formats and order*. Measured on two prototypes (8 frames at 96 by 96): 12.6 and 14.3 KB as GIF, against PNG sprite sheets of 34.0 and 11.7 KB. A GIF has **one-bit transparency**, so its edge over a tinted band is stair-stepped at native size where a PNG's is smooth; bundled stickers are drawn at 96 pixels and shown at about 44, which smooths it, and this is a limit of the format. One decoder serves a bundled GIF and a person's own, and a GIF carries its frame count and delays.

**Bundled files are copied into the note's attachments on placing**, named by `image_hash` (the keep-the-bytes ruling, 1857's stickers review item 4 A), so a bundled sticker is no different from one a person added: it survives a rename and a sync, and costs the note its size (10 to 30 KB) once per distinct sticker. The schema needs nothing more for this.

**Order.**
- **v38:** the schema only (`stamps`, `stamp_removals`, `image_hash`, `caption`, `sqlar_content_hash_idx`). No stamp behavior is needed for it to ship.
- **S1b, S1c (before or beside v38):** the draw, the clock, the placement panel with live tiles, and the shader stickers (the effect and animator shaders). Only shader stickers can ship here.
- **S1d (after v38, with no new format step):** the texture binding (`texture0` from an attachment by `image_hash`, a caption texture), GIF decoding with a frame-delay parser of burl's own (raylib 6.0 discards the delays: `rtextures.c` lines 353 and 393), `+ picture`, and the image sticker set. The face stickers arrive with it. Whether an added GIF animates (1857 item 6) is Paul's to answer and is not assumed here.

## Amendment, 2026-11-26: Paul's answers on the sticker set and on GIFs, and the S1d plan

Paul answered the last two questions of the stickers review: **item 5, all three originals** (bin on fire, all fine, wait) join the first batch, and **item 6 A**, a GIF plays its own frames, up to 60 frames and 256 by 256 pixels a frame, added by the `+ picture` tile. "All fine" carries a caption, so it ships with S1d, as does every image sticker.

**S1d (after v38, no new format step), in build order**, each its own commit: (1) a GIF frame-delay parser of burl's own, reading each frame's Graphic Control Extension (hundredths of a second; 0 and 1 play as 10; any mismatch with raylib's frame count falls back to 10 frames a second), because raylib 6.0 discards the delays; (2) the add (see the coordinator's revised ruling below): a still is decoded, scaled to fit 512 by 512, re-encoded and stored, and a GIF is kept as it is if it is within 1 MiB and 60 frames, each attached to the note and named by its SHA-256 in `image_hash`, with a named footer line for each refusal; (3) resolving a picture by hash through `sqlar_content_hash_idx`, else `files`, with a missing picture drawing the sticker without it; (4) the texture binding: a still is one texture, a GIF is an atlas of its frames (at most 8 by 8 of 256, about 16 MB) bound as `texture0`, with `sprite_frame` and `sprite_grid` uniforms for a bundled `picture` shader that every image sticker shares; (5) the clock for an image sticker, whose duration is the sum of its delays (`once` plays once and rests, `perpetual` loops; the GIF's own loop flag is read and ignored); (6) the caption texture, one line of at most 60 characters in burl's own font on a translucent band, bound as `texture1` (or `texture0` when there is no picture); (7) a texture memory budget with the oldest unreferenced released first; (8) the bundled image sticker set, embedded in the binary and copied into the note's attachments on placing; (9) scenarios and goldens; (10) the bench arm (one, ten and thirty GIFs playing).

**What the schema already gives S1d, and what it does not.** `image_hash` and `caption` are in the frozen table, so none of this changes a column. The GIF caps and the memory budget are policy in code, which can change without a format step; the 1 MiB and 512-pixel limits are Paul's (item 3 A) and the 60-frame and 256-pixel limits are Paul's (item 6 A).

## Coordinator ruling, 2026-11-26 (revised): scale a still on add, a GIF at load (reading item 3's limits in light of "easy upload is fine")

**Revised by the coordinator** (this replaces the same day's first ruling, "the pixel caps apply at load", because the 1 MiB cap would refuse ordinary photos; Paul can overturn it). Item 3 A gave limits of 1 MiB and 512 by 512 pixels for a still and item 6 A gave 60 frames and 256 by 256 pixels a frame for a GIF; Paul has since said *"Easy upload is fine"*, and he chose 1 MiB over 4 MiB explicitly, so the cap stays. Read together:

- **A still (PNG, JPEG, BMP) is scaled on add.** burl decodes the file, scales it to fit 512 by 512 (aspect kept), re-encodes it (PNG if it has transparency, otherwise JPEG at a fixed quality) and stores **that** as the sticker's picture; `image_hash` names the stored copy. A 4 MB phone photo becomes a 512-pixel picture of tens of kilobytes, well under the cap, and the notebook does not carry megabytes for a sticker shown at about 44 pixels. Keep-the-bytes still holds: the sticker keeps the bytes it named, and those are the stored copy's. A still is refused only if it cannot be decoded (`picture not added: <name> could not be read as an image`).
- **A GIF is not re-encoded** (frame timing and palettes make it costly). The file is kept if it is within the stored-size cap and 60 frames, its frames are scaled to 256 by 256 at load into the atlas, and it is refused beyond the cap with a named footer line: `picture not added: <name> is over 1 MiB`, `... has more than 60 frames`.
- **The bundled set is embedded in the binary** (small, cannot go missing, and placing copies it into the note anyway).

**To measure with S1d's bench, not assumed:** the time to decode a large JPEG, scale it and re-encode it on add. The test image is a 12-megapixel JPEG generated for the purpose, and the figure goes on #250 beside the stamp bench. Until it is measured, a person adding a large photo may wait for it, and the add happens on a frame-bounded or background step (S1d decides), never inside a frame that must draw.

**Why this is better than scaling at load**, which the first ruling chose: the photo's bytes never enter the file (plan 247, the size of a notebook, is a standing worry), the 1 MiB cap is never the reason a photo is refused, and the texture is built from a small picture with no decode-and-scale at every launch. **Its cost:** the original is not kept, so a person who adds a photo gets a 512-pixel copy and the full-resolution file stays only wherever they had it.

## Amendment, 2026-11-27: burl's own stickers run before a file is enabled (Paul, stickers item 7 A)

Paul answered the last question of the stickers review: **A, the tiles run burl's own stickers at once**, in a file whose shaders are not enabled. So the stamp panel's grid offers, besides the shaders the file carries, burl's own stickers the file does not carry yet (`StickerShaders::ALL`: party, fire, bin on fire, wait), as **starters** whose tiles run immediately.

**What this does to ADR-0024 section 5's rule, and what it does not.** A program is built without the file's trust in one place only, `App#own_sticker_shader`, and only from `StickerShaders::ALL`, which is compiled into burl: nothing a file holds reaches the driver there, and any name outside that table answers nil. Every shader the file itself holds, a copy of a sticker made by placing one included, still goes through `#icon_shader`'s gate. The exception is for burl's own code, and it is that narrow on purpose.

**Placing a starter** copies it into the file (`install_starter!`, create-only, the same path the bind panel's starters take) and writes the stamp. It grants no trust (Paul, 2026-11-26, item 1's follow-up): a file that was not enabled stays so, the Enable strip shows, and the stamp draws once the person presses Enable shaders. The tile moved and the stamp waits; that is the cost Paul accepted with A.

## Amendment, 2026-11-27: Design F, a sticker is a spot on the note, not a line (Paul: "pin them anywhere", "1 A 2 A")

**Supersedes design U's anchor, in the same unreleased format.** Paul, 2026-11-27: *"I don't wanna release until I can apply stickers. I should be able to pin them anywhere on the view not just a text row. And let work on stickers for all views including recipes."* Asked whether a sticker is stuck to the note or the screen, and whether it keeps its spot or follows the nearest line when the text above it changes, he answered **"1 A 2 A": stuck to the note, scrolling with its content, and it keeps its spot on the page.** A sticker therefore has no block: designs N and U (a sticker follows a line, through `Blocks#replace_all`) are replaced, and everything in them that existed only to follow a line goes: `block_stable_id`, `stamps_block_idx`, `Stamps.follow!`, the follow's call in `replace_all` (`Stamps.retarget_marks!`) and `stamps_follow_complete_spec`. `blocks.cr` returns to master's.

**Why this is allowed to change a v38 table.** v38 is merged and not released, and no real notebook has been migrated (burl.burl, oss, plantuml, sdlc-history and feature-review are all v37; the only v38 files are reint's fixtures, which hold the old shape and are stale for stamps). So `to_v38` changes in place: no v39, no step.

### The spot

A sticker is `x` and `y`: its top-left corner in **the note's content space**, measured from the top-left of the note's content, in **eighths of a cell** (a cell is one `ROW_HEIGHT`, 22 px, as before), so a drop is not snapped to rows. Both are `INTEGER NOT NULL CHECK (>= 0)`. `size_cells`, `shader`, `animation`, `image_hash`, `caption`, `lineage`, `note_stable_id` and `at` are as in design U.

**Why one pair of numbers serves every format.** Every note body, in every format and every view (markdown reading and editor, todo.txt and its list, matrix and calendar views, recipe, richtext, code, plain), is drawn by one function, `draw_body_pane`, with one scroll model (`@body_scroll`, in rows of `ROW_HEIGHT`) under one origin (`body_pane_x`, `body_text_top`). A board, a table and a calendar are sections of that same surface, not other screens. So the content space is the same everywhere: its left is the pane's left edge (not the text column, which differs by format), its top is `body_text_top` at scroll 0 (the text's own top, below the path row and any guidance box, which move the text and the stickers together), and the screen position of a sticker is `body_pane_x + x * cell/8` across and `body_text_top + y * cell/8 - scroll offset * ROW_HEIGHT` down. One draw after the content, inside the body's scissor, draws every format. A recipe's RUN bar and RUN panel are drawn after that and so cover a sticker under them (Paul's item 3, asked).

**What does not move a sticker, because it is not part of its measure:** an edit above it, text reflow, a font-size change (a cell is 22 px whatever the font is), a card inserted in the editor's row slots, a format switch of the note. **What it depends on:** the pane's left edge and `body_text_top`.

### When the window or the text changes (Paul's item 4, asked)

A sticker keeps its spot. Narrower than `x`: it is cut off at the pane's edge and comes back when the pane widens. Text shorter than `y`: the sticker stays reachable, because its draw is clamped to the page's bottom (the larger of the content's height and the visible pane's) so it is never below anything a person can scroll to; the stored `y` is not rewritten. The scroll extent does not grow to cover a sticker.

### Placing, moving, removing

The panel keeps its grid, plays toggle and size; its `along` and `down` steppers go. A sticker is placed by dragging a tile out of the panel and dropping it on the page (Paul's item 1, asked), and an existing one is moved by dragging it and removed by the x on hover (item 2, asked). A move is **a new row for the same lineage** with the new `x`, `y` and a newer `at`, exactly as design U's follow made a row; a removal is the tombstone row it was.

### How it travels in a drain

Unchanged: `stamps` and `stamp_removals` are identity tables (`INSERT OR IGNORE` by `stable_id` and `lineage`), carried by a drain even when no note moved. The drawing rule loses its block test: **per lineage not removed, the newest row (by `at`, then `stable_id`) is the one drawn.** Two machines that move the same sticker leave two rows and every copy draws the same one. No row refers to a block, so nothing a line edit does can orphan a stamp, and `Blocks#replace_all` and the delete guard (ADR-0056) need nothing: the older-build table of design U stands as written, since the kinds and names are the ones it already describes.

### What survives of S1a, S1b and S1c, and S1d

- **S1a:** `Burl::Stamps` keeps place, remove, live, rows, lineage, tombstones and the identity-table drain; it loses the block, `follow!` and its enumerating spec, and gains `move`.
- **S1b:** `StampClock`, the panel's grid, keys and plays toggle, `StampPanelLayout` (less the steppers), the hover and x, and the keymap rows survive; the draw moves from the reading view's line map to the content space (and the editor's draw becomes the same code), the placement gesture is new, and every stamp golden is re-recorded.
- **S1c:** the four stickers, the starters and their trust path survive untouched.
- **S1d:** `GifDelays`, `PictureCaps`, `PictureScale`, `PictureStill`, `PictureBytes` and the `image_hash` and `caption` columns survive untouched.

**Acceptance criteria, as what a person can do.** I drop a sticker on a recipe note, a todo.txt note, a markdown note and a board, anywhere on the page, empty space included; I scroll and it scrolls with the content; I type above it and it does not move; I move it with a drag and remove it with the x; I open the same notebook on another machine and it is where I left it.

## Amendment, 2026-11-27: a picture is data, drawn with the default shader (coordinator's ruling A)

**What changed.** S1d step 4 above says a bundled `picture` shader, shared by every image sticker, samples the frame atlas through `sprite_frame` and `sprite_grid`. It was built differently: a picture sticker is drawn as a textured quad with raylib's default shader, and its frame is chosen by the quad's source rectangle (`PictureAtlas.frame_rect`, `StampClock.frame_for`). No GLSL runs for a picture, from burl or from the file.

**What follows from that, as the coordinator ruled it (2026-11-27, A).** A picture is data, like an image in a note's body. The Enable gate exists for code from a file, and a picture sticker runs none, so it draws in every file whether or not the file's shaders are enabled. This is the reason item 7 A gave burl's own starters. A shader sticker beside it still waits for Enable. Render scenario `stamp-picture-unenabled` asserts both, through the manifest's `stamps` field (`fire waiting, picture drawn`).

**The row decides, not the name (the coordinator's ruling, narrowed the same day).** A picture sticker's row stores the shader name `picture` (`StampPanel::PICTURE`), because `stamps.shader` is NOT NULL. The draw decides by the row before any shader lookup: a row with an `image_hash` is a picture sticker, and its `shader` column is never resolved as a shader name. Only a row without a picture is a shader sticker. The name is **not** reserved in the shader namespace. A person's own shader named `picture` is built, bound to edges and icons, and placed as a shader sticker like any other. A first build reserved it at the compile gate and in the warm-up, and the coordinator ruled that out, because silently refusing someone's shader is worse than the risk it guarded against. Render scenario `stamp-picture-name-reserved` binds a trusted file shader named `picture` to the divider and places a picture sticker. It asserts that the divider draws bent with that shader, that the sticker draws as a picture, and that the sticker path's own asks (`stamp_shader_asks` in the manifest) include `fire`, a shader sticker beside it, and never `picture`. An earlier witness read every name the shader cache held. Its control showed the cache is always empty when the manifest is written, after the window closes, so that witness could not fail.

## Amendment, 2026-11-27: a play-once sticker plays again each time it comes on screen (Paul, amending D4)

D4 ruled that "animates once" means a sticker plays when it is placed and rests on its last frame afterward, and the stamps review's item 2 B kept a sticker that had played as played for the rest of the session. Paul changed that on 2026-11-27, in chat to burl-coordinator: *"I want run once to run again when the page is reopened. so If I add the green check and then navigate away and back it plays once again"*. Asked about scrolling, he answered *"scrolling would reply it when it first enters the screen"*, then *"1 yes play again when scrolling 2 yes"*.

**What it means now.** A play-once sticker (the green check, "done", and the party shader alike) plays once and rests every time it comes on screen: when it is placed, when its note is opened or the file reopened, and each time scrolling brings it back into view after it left. A sticker below the fold plays when it first scrolls in, not when the note opens. While it stays on screen it plays only once. A perpetual sticker is unchanged.

**How, settled from the code by the lane, since nothing on screen looks different.** "On screen" is the test the draw already makes, `App#stamp_on_page?`: any pixel of the sticker's square inside the note's visible page. After each pass that draws the page's stickers, `StampClock#settle!` is handed the lineages that pass showed and forgets the start of any that were shown at the last pass and are not now. The next reading starts that sticker again. A pass happens on every redraw, and nothing leaves the screen without one, so a sticker resting on screen is never restarted by an idle frame. A sticker being dragged counts as on screen, so moving it does not replay it. The start is still keyed by lineage and still never stored, so nothing about one device's viewing reaches the file.

Render scenarios stamp-replay-rested, -revisit, -scrolled-back, -still, -below-fold and -below-fold-unseen assert each case through the manifest's `stamp_plays` field ("picture playing", "picture resting").
