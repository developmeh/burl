# Architecture decision records

The Status column below is a hand-written copy of each ADR's own
`## Status` section, and `status-check.sh` is what keeps the two from
drifting apart: it fails naming any ADR whose file and table row
disagree, and any ADR file the table doesn't link exactly once. Nothing
enforced that agreement before #234 — 0026 and 0027 were both found
reading Proposed here days after their own files said Accepted (#227),
purely by accident of a neighbouring ticket being open. A status column
is exactly the thing a reader trusts *instead of* opening the file, so a
wrong one is worse than none. Run the check with `just adr-check`, or it
runs on its own in `nix flake check` as `checks.burl-adr-status`; either
way it is plain text parsing, no display and no network needed.

| ADR | Title | Status |
|-----|-------|--------|
| [0001](0001-monorepo-nix-flake-parts.md) | Monorepo layout with a flake-parts nix flake | Accepted |
| [0002](0002-crystal-for-backend-and-ui.md) | Crystal for both backend and UI | Accepted |
| [0003](0003-ui-crystal-raylib.md) | Native desktop UI: Crystal + raylib-cr | Accepted |
| [0004](0004-postgres-as-the-storage-engine.md) | PostgreSQL as the storage engine | Superseded by 0011 |
| [0005](0005-embedding-postgres.md) | Embedding Postgres: an app-managed server | Superseded by 0009/0010/0011 — kept as historical record |
| [0006](0006-graph-traversal.md) | Graph traversal: recursive CTEs, not SQL/PGQ | Accepted — reaffirmed for SQLite by 0011 |
| [0007](0007-pin-pg19-source-via-nix.md) | Pin the PG19 source via nix `fetchgit`, not a git submodule | Accepted (`db/` research track) |
| [0008](0008-ship-on-postgresql-18.md) | Ship on PostgreSQL 18 (latest stable), not 19 | Superseded by 0009 (and 0009 in turn by 0011) |
| [0009](0009-wasm-embedded-postgres.md) | WASM-hosted PGlite for genuinely embedded Postgres | Superseded by 0011 — kept as research record |
| [0010](0010-single-portable-file.md) | One database is one portable file | Superseded by 0011 — goal carried forward, mechanism changed |
| [0011](0011-sqlite-lean-tail-polyglot.md) | SQLite + lean-tail ZIP polyglot as storage engine and file format | Accepted |
| [0012](0012-single-process-data-library.md) | Backend/UI process boundary: one process, data layer as a library | Accepted |
| [0013](0013-gl-vendor-path-and-headless-render-verification.md) | GL vendor path on non-NixOS, and headless render verification | **Accepted** |
| [0014](0014-reclaiming-space-with-a-measured-vacuum.md) | Reclaiming freed space with a measured full VACUUM | **Accepted** |
| [0015](0015-mcp-server-and-two-writer-burl.md) | An MCP server, and a `.burl` two processes may write | **Accepted** |
| [0016](0016-sync-stable-ids-and-content-blocks.md) | Sync: content-addressed blocks and stable ids, not operational transformation | **Accepted** — built: stable ids, blocks-as-truth, the object store and the Merkle tree, three-way merge and the conflict queue, reintegration from a published copy. #542 was its fifth serialisation (`burl-note-v5`/`burl-tree-v3`): an object hash never appears in an object body, it is an edge, and every hash column is a 32-byte BLOB. #538 is the sixth (`burl-note-v6`), adding a note's archived state -- decided by a fixture rather than by principle, since with the flag outside the hash a drained note arrives inside the Archive section and still editable. #525 is the seventh (`burl-note-v7`), adding a `+`/`-` marker saying whether the note carries a guidance object, whose hash is then the note's first edge -- an object of its own kind whose members are ordinary `block` objects, so guidance merges line by line through the same three-way code rather than a scalar's last-writer-wins. The cell said "nothing implemented yet" until 2026-09-14, which `status-check.sh` cannot catch — it compares the keyword, and both places were wrong together |
| [0017](0017-atomic-publication-not-an-atomic-save.md) | An atomic publication, because `#save` cannot be one | **Accepted** |
| [0018](0018-remove-nuklear-two-toolkits-not-three.md) | Remove Nuklear: two toolkits, not three | **Accepted** — done (#70/#71/#72) |
| [0019](0019-a-window-layer-inside-one-window.md) | A window layer, inside the one window burl is allowed | **Rejected** — the OS opens the file instead (#87/#93) |
| [0020](0020-rich-text-is-an-input-mode.md) | Rich text is an input mode, not only an operation on a selection | **Proposed** — one of five units built (#99); #98, #100, #101, #102 open, and the mode itself is #100/#102 |
| [0021](0021-the-save-lock-moves-off-the-burl.md) | The save lock moves off the `.burl` | **Accepted** — amends 0015 (#110) |
| [0022](0022-spellcheck-is-a-layer-over-the-buffer.md) | Spellcheck is a layer over the buffer, not a token kind | **Accepted** — four of five built (#116 open) |
| [0023](0023-icons-are-shaders-the-burl-carries.md) | Icons are shaders the `.burl` carries, and the default is not one | **Accepted** — eleven units built (#120–#125, #128–#130, #132/#134), and the feature ships **dormant**: nothing runs, nothing asks to be trusted |
| [0024](0024-decoration-binds-a-shader-to-a-named-region.md) | Decoration binds a shader to a named region | **Accepted** — 2026-09-25, before the model is built: decoration is a binding from a region name to a shader, stored in the `.burl` only; Decorate mode is entered from a menu item, outlines the hovered region, and picks with an 8px padded minimum target; all fifteen panels are renamed `panel.<name>` before any binding; an edge band may be wider than its line and paints between a pane's fill and its text. §1's namespace (#140) landed; the rest is #250 |
| [0025](0025-migration-steps-are-guarded-by-the-schema.md) | A migration step is guarded by the schema, not by the version number | **Accepted** — generalises #160 (#162) |
| [0026](0026-merkle-roots-are-named-roots-with-lifecycles.md) | `merkle_roots` rows are named roots with lifecycles | **Accepted** — retention (#153) and reintegration (#149) both shipped against it; renumbered off 0025, which master took first |
| [0027](0027-the-resolver-becomes-an-editable-three-way-diff.md) | The conflict resolver becomes an editable three-way diff | **Accepted** — shipped (#215), born under 0028's engine rather than migrated to it |
| [0028](0028-clay-lays-out-every-surface-and-the-goldens-are-re-recorded.md) | Clay lays out every surface, and the goldens are re-recorded on purpose | **Accepted** — overrides #193's recommendation, amends 0018 (#206) |
| [0029](0029-a-texture-is-the-first-thing-burl-has-to-give-back.md) | A texture is the first thing burl has to give back | **Accepted** — inherits 0019's resource rules, which outlived 0019 itself (#87) |
| [0030](0030-links-mint-identity-content-mints-notes.md) | Links mint identity; content mints notes | **Accepted** — resolves Q13 of the memory-store round; nothing built yet |
| [0031](0031-burl-retains-a-creation-date-on-every-task-it-writes.md) | burl retains a creation date on every task it writes | **Accepted** — burl policy on top of a format that makes it optional (#287, #288); implemented by #289 |
| [0032](0032-indentation-is-the-nesting-and-burl-reports-it.md) | Indentation is the nesting, and burl reports it rather than enforcing it | **Accepted** — inherits 0016's derived-never-stored rule (#291), with the MCP surface in #300 |
| [0033](0033-a-view-is-a-rendering-and-ike-is-the-quadrant.md) | A view is a rendering, and `ike:` is the quadrant | **Accepted** — "I Like Ike": the Eisenhower matrix over a todo.txt note (#325), stored in `notes.view` by `#to_v14`; amended 2026-09-04 (#332) with part 8, which fixes the cross to the pane and scrolls the four cells, and again 2026-09-06 (#374), where a calendar over `due:` became the third value of the same column and moved view selection into the right-click menu |
| [0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md) | A `.burl` serves a snapshot over the LAN, and relatedness is a shared root | **Accepted** — burl's first network surface (#323). Phase 1 built: a `serve` verb, a `fetch` verb, RFC 6238 codes and `#publish_snapshot_to`; phases 2 and 3 described and not built. Over the network the answer to "which side is this" is `Import.discover_base`'s shared root, never an `is_copy` a file claims about itself |
| [0035](0035-activities-are-broadcast-and-repaint-is-a-reaction.md) | Activities are broadcast; repaint is a declarative reaction | **Accepted** — subsystems publish what *happened* (`selection.changed`, `note.written`, `shader.animating`) and know nothing about rendering; a separate policy declares which activities imply a redraw, for how long, and whether they also hold `ACTIVE_FPS`. Buys one vocabulary for API and user activity, compaction of a frame's events into one draw, and event-to-draw latency as free telemetry (#334). `FLOOR_SECONDS` stays: a broadcast nobody wrote costs half a second, not a region that never repaints |
| [0036](0036-a-local-socket-announces-a-write.md) | A local socket announces a write; the database stays the truth | **Accepted** — burl-ui listens on a unix socket whose path is a *hash* of the database's absolute path (`sun_path` is 104 bytes on macOS, so the path cannot embed one); burl-mcp connects and announces because stdio transport gives it no lifetime to listen. The announcement is **advisory** — it says "look again", never carries content, so the socket can never become a write path. `detect_external_change!` stays and merely becomes rare, because `sqlite3`, an editor and `rsync` speak no protocol. Supplies the cross-process half ADR-0035 is honest about lacking, and the channel #338 needs |
| [0037](0037-a-stripped-export-keeps-the-handle-and-leaves-the-bytes.md) | A stripped export keeps the handle and leaves the bytes, and absence is a named state | **Accepted** — an export that leaves attachment bytes behind (#333): `Burl::Strip`, `Database#publish_stripped_snapshot_to`, a `snapshot` verb. `sqlar` has no content hash, so tier 1 is *promoted* to a `files` row with no chunks and the handle is minted by hashing on the way out; absence is `Attachment::Presence`, answered in SQL and never by a failed read. Stripping moves no merkle hash, so a light copy still shares every root with its source. Re-hydration described and not built |
| [0038](0038-re-hydration-is-a-fetch-by-content-hash.md) | Re-hydration is a fetch by content hash, and the digest is the whole of the trust | **Accepted** — the way back from 0037 (#337): `GET /file/<sha256>` as a fourth route, `Serve::Blobs` keeping the tier-1 hash index in the *process* because `sqlar` has none and 0034 §3 forbids writing one, and `Attachments#fill!` refusing anything that does not hash to the handle **before** it opens a write window. Answers 0037 §8's two open questions: `role` is not re-hydration's to decide because it writes no `note_files` row, and the bytes land in tier 2 because a light copy cannot know which tier they left. Needs no shared root — the hash is the whole authorisation — and a spec drives a pinned, proven host that answers with the wrong bytes |
| [0039](0039-a-parser-refuses-rather-than-guesses.md) | A parser refuses rather than guesses, and never discards a line | **Accepted** — every line maps to one element including unrecognised ones, an unknown line keeps its position and bytes, the parser can be asked whether it understood everything, and an unmatched format falls back to *plain* rather than markdown. Learned at cost three times — #321's todo.txt bodies highlighted as code, todo.txt's `parse_line(s).to_line == s`, #339's `Unsupported` and `renderable?`. Accepted on #530, where a **fifth** grammar it never enumerated promised the property in a comment and regenerated the body instead, silently dropping any clause this build could not spell. Now carries the **shape test** — is the parse result the same shape as the input? same shape and writing is *carrying*, so the rule is free; a different shape and writing is *regeneration*, so the rule is a design constraint on the parse result — plus the first audit of all four named grammars, and the note that markdown satisfies only the half a display tokeniser can. A subset that renders something *wrong* is worse than one that refuses |
| [0040](0040-a-pinned-setting-is-document-data-and-a-field-of-the-root.md) | A pinned setting is document data, and it is a field of the forest root | **Proposed** — #49 slice 1, nothing built: a pin is an authored statement about the file where a view is state of the session (ratified by Paul 2026-09-08), so per-key last-writer-wins is available and a settings conflict never reaches the resolver; `file_settings` hashes only key+value, the settings hash is a *field* of `burl-tree-v2` rather than a child so the note walkers need no edit, the secret side has no table in the file at all, fonts record a name by default and embed on opt-in (slice 2), the peer set waits for #39. Corrects 0016's claim that a root-tag bump fires the rehash on its own |
| [0041](0041-an-aggregate-is-addressed-by-a-reference-never-by-a-row.md) | An aggregate is addressed by a reference, never by a row | **Proposed** — #495/#442 inside #490: the task list and search results are a `VirtualNote`, a rendering of a result reached through a session-only `Reference` and never a `notes` row, so it has no id, never syncs and no tree verb can reach it (#180's identity objections dissolved, note 81 §4); the main pane draws it as a third state beside a selected note and nothing, declared as `body.results`; the three lenses apply because its source is a todo.txt document; it takes the tick and the quadrant drag through a text-verified `{note_id, line, text}` address and `Burl::TaskWrite`'s read-verify-merge; a smart view (#500) persists the `Source`, never the note |
| [0042](0042-an-attachment-is-hashed-by-its-name-and-its-bytes.md) | An attachment is hashed by its name and its bytes, never by its row | **Accepted** — #60: a note's `stable_id` supplies the note half of an attachment's identity, so the rowid never enters the hash; three counted lists -- tier one contributes `filename` (unique per note by CHECK constraint), `mime_type` and a hash of its bytes, tier two contributes `files.content_hash`, `role` and `mime`, tier three (`shortcuts`) contributes `filename` **alone**, because a path is about the machine rather than the notebook (Paul's rule: outside storage matches in name only, internal-referencing must match the thing -- not expressible in the schema today, so recorded rather than built); `sz`/`mtime`/`created_at` excluded as observed (0040 §1) and `mode` excluded on measurement -- 144 rows across 84 files, one value, no INSERT sets it; #39's dissolution unblocked the identity question; tier one's hash is a new `sqlar.content_hash` column (schema v20, eager backfill) because computing it on demand is a 32 MiB decompress per edit and hashing the compressed bytes is the `mode` false-conflict again; **the cost is `burl-note-v4` plus a v20 schema step, so a one-time rehash and a one-time 45 MB backfill on first open**, as v2 to v3 did |
| [0043](0043-a-mutation-run-covers-both-suites-whole-and-is-budgeted-by-when.md) | A mutation run covers both suites whole, and is budgeted by *when* rather than by *what* | **Proposed** — #532, design pass only: Paul ruled *"just do both checks full we will be judicious about when we run them"*, so cost is controlled by scheduling rather than by carve-outs or mutant caps; population is **lines the spec binary links** with `app_*.cr` out of scope because no spec binary links it (measured twice independently — `ui/spec/spec_helper.cr` never requires `app.cr`, and zero `ui/spec` files reach `App`), and the denominator is printed and labelled rather than left as *lines*; named survivors over an attempted denominator, never a score; every mutant carries the evidence its edit landed, because a mutation that did not apply and a guard that did not fire produce identical output; **the ceiling is measured rather than assumed** — a mutant is killed by a neighbouring example, so the gate reports a line covered and says nothing about an example weaker than its own name (#531, two runs, one mutation); the oracle compares failing example *identities* against a baseline rather than counting failures, because the local `ui` suite is red by construction (`help_text_spec.cr:23` wants a file only the nix buildPhase generates); ordering is available where narrowing is not, so the name-affine spec file runs first and only survivors pay the whole suite -- **but its COST is conditional on three preconditions nobody had enumerated** (a mapping exists, it is right, the spec compiles alone), each a term in the FLOOR rather than the slope, all three found by execution rather than reading, and the enumeration is not closed; fan-out is bounded by the I/O bottleneck #379 measured (19:17 → 4:05 on `TMPDIR`-to-tmpfs, at 361 examples where the suite is now 1704) rather than by cores; **amended 2026-09-14** -- the population is the compiler's require closure, not a path glob, so ten further files nothing links (the two backend entry points and eight `ui/src`, 802 lines) leave the denominator, and the backend suite figure of 490 s was stale by 1.68x against 292 s measured at 1704 examples |
| [0044](0044-a-span-carries-measurements-and-never-content.md) | A span carries measurements and never content, and burl exports it through its own shard | **Proposed** — #563's instrumentation half, asked for by Paul. Spans at named method boundaries in `burl-ui`, `burl-mcp` and the CLI carry the connection state thirteen reproduction arms could not name: `data_version`, page and freelist counts, schema cookie, WAL size, handle age, inode. **A span never carries note text, titles, queries, link targets, tool arguments or a raw `exception.message`**; the path is a hash unless `BURL_TRACE_PATHS=1`. The endpoint and CA file are per machine in `settings.json` and deliberately not pinnable — 0040 §1's boundary clause, applied. Exported by `burl-otel/`, a zero-dependency shard in this repo, because both Crystal OTel shards failed an audit on custom-CA support, stdout writes, blocking the caller's fiber, unbounded queues and timeouts |
| [0045](0045-guidance-is-one-markdown-document.md) | Guidance is one markdown document, stored as the lines it already is | **Accepted** — #525 follow-on, Paul 2026-09-24 ("essentially its a markdown editor in the guidance"): storage, hashing and acceptance are unchanged, because the store already holds blank lines and only the UI normalised them; **no tag bump** (`burl-guidance-v1` stays); existing line-rules are not migrated -- the box renders hard line breaks, so nothing is rewritten or un-accepted; the UI keeps blank lines and leading whitespace and trims only trailing blank lines; links stay inert text; the read-only box stays muted grey (weight, slant, layout), editing uses the note editor's colours; written on leave and on Ctrl+S, and the crash report now holds the guidance buffer |
| [0046](0046-the-composition-kit-spec-is-a-crystal-protocol-first.md) | The composition kit's spec is a Crystal protocol first, and data later if at all | **Accepted** (Paul, 2026-09-25) -- #571's first ADR, before any engine: a data spec must re-derive every integer rectangle the goldens were recorded from, a protocol carries them verbatim (the #152 and ThinLines discipline); data stays the destination, not the first step |
| [0047](0047-the-kits-composition-is-fixed-at-compile-time.md) | The kit's composition is fixed at compile time, and its geometry is computed every frame | **Accepted** (Paul, 2026-09-25) -- #571's second: the set of surfaces stays an exhaustive compile-time dispatch over `App::Mode`, which region-drawn-check relies on for its own blind spot; geometry is recomputed each frame from state, as today; runtime composition is deferred to 0046's data layer |
| [0048](0048-modal-overlays-are-inside-the-kits-spec.md) | Modal overlays are inside the kit's spec, and each one carries its own placement | **Accepted** (Paul, 2026-09-25) -- #571's third: one declaration yields an overlay's draw, region and overlay label, so the equality region-drawn-check enforces holds by construction; placement moves as the rectangle each overlay has today, and #265's Budget changes stay separate |

**0023 is Accepted and ships dormant. 0024 was Accepted on 2026-09-25
with one section built; the rest is #250.** Both files opened "Nothing is built" for a fortnight
while eleven units of 0023 and one of 0024 were in the tree, and
`checks.burl-adr-status` was green throughout — because it asks whether
this column agrees with the file, the two agreed, and both were wrong
together. That is the one failure a two-place consistency check cannot
see. Green here means *consistent*, not *true*, and nothing in this
repository checks the second thing; a Status section is read by people
and is only as honest as the person who last edited it.

0023's own Status section carries what dormant means and what to
re-check before switching it on. 0024's records the decoration model as decided on 2026-09-25, and that
little of it is built: §1's region namespace landed as a plain refactor,
and the layer it decorates, 0023, is still switched off.

Design documents that elaborate on these decisions live in
[`../design/`](../design/); the note/link/attachment schema itself is
[`0002`](../design/0002-schema.md).

## Where the storage decision landed

0004 → 0005 → 0008 → 0009 → 0010 → 0011 is one argument, not six. Postgres
was chosen (0004); Postgres has no in-process mode, so a bundled server was
the plan (0005); the version pin moved from 19 to 18 when 19 bought nothing
(0008); then hosting ElectricSQL's WASM build turned out to make in-process
Postgres real after all (0009), which in turn made one-database-one-file
possible (0010) — the myBase property burl exists to reproduce. Then, the
same day, finishing 0009's execution work (not abandoning it — B4a's dynamic
linker got built, and Postgres genuinely ran) surfaced the actual verdict:
the wasmer host-call boundary makes Postgres's own setup SQL take 10+
minutes where native Postgres or browser PGlite take seconds, confirmed
structural (not Crystal codegen) by an `-O2` build. That is what moved
storage to SQLite (0011) — a real engine survey, not a change of heart, and
one that kept 0010's *goal* (one portable file) while changing the
mechanism (a SQLite database with a derived ZIP tail, not a datadir
snapshot) and 0006's traversal approach (recursive CTEs) unchanged in
spirit.

0005 and 0009 are kept as historical/research record, not as a live
fallback — 0011 is where the project actually landed. Their
[Progress](0009-wasm-embedded-postgres.md#progress) sections and
`HANDOFF.md`'s WASM session log are the detailed evidence trail: B4a
(the Emscripten dynamic linker) finished, `dict_snowball.so` and
`plpgsql.so` both load, four real C-heap leaks got fixed along the way, and
none of that work is wasted even though the ADR it served isn't the
shipping decision — `pglite-embed/` stays in the tree, specs green,
demoted out of the critical path alongside `db/`.

0011 also settled the backend/UI process boundary that every ADR since 0005
had been carrying forward as unresolved: with the database a linked C
library, a separate service had nothing left recommending it. 0012 records
that — one process, the data layer as a Crystal library `ui/` depends on
via a local `path:` shard dependency, no wire protocol.

## Decisions still unrecorded

- **Crystal shard vendoring under nix** — still no *established* nixpkgs
  convention, but `pglite-embed/flake-module.nix` has a working pattern
  (`fetchFromGitHub` pinned to the exact commit `shards` resolves to, copied
  into `lib/<name>/` by hand in `buildPhase`) that `backend/flake-module.nix`
  has now adopted for `crystal-sqlite3`/`crystal-db` (0011/0012) too.
  `packages.burl-ui` (raylib-cr) hasn't adopted it yet, and per 0012 it will
  also need to vendor `backend/`'s local `path:` dependency at build time —
  worth resolving together when that package is written.
