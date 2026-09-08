# burl — the worklog

**This file is the list.** What gets worked on and what gets delegated
comes from here, in this order. Nothing is scheduled from a
conversation, a handoff note, or a scan of the tracker.

`CLAUDE.md` is how to work. This is what to work on.

## Rules

- **A line is a ticket number and one imperative.** No reasoning, no
  history, no links to notes. The *why* lives on the sr.ht ticket; this
  file holds the number that points at it.
- **Anything asked for in conversation gets a line here before it gets
  an agent.** This is the rule the 2026-09-07 audit exists for: seven of
  nine tickets closed that day had no line, and every one that came from
  a direct request was among them. An ask that is not on this list is
  competing against 150 tickets with no entry in the race.
- **Both records are written.** A new item gets an sr.ht ticket and a
  line here. The ticket carries the argument; the line carries the
  priority.
- **A subtask closes when the work is committed** — the agent's own act,
  before anything merges. **A parent closes on merge**, through the
  commit trailer, and the line is struck here at the same time.
- **Priorities are A / B / C and they are the running order.** A is
  what a free session picks up. Re-rank rather than argue in the line.
- **Owner is a session name or blank.** Blank means unclaimed.

## A — next

- [ ] `#446` Make checkpoint tiering run; 37 MB reclaimable, the gate reads false
- [ ] `#406` Build the passphrase-keyed encrypted channel; folds in #421 and #435
- [ ] `#455` Wire typed input into the three-way merge's Resolution pane
- [ ] `#387` Decide and build the v2 repair, items 2 and 3
- [ ] `#392` Stop compact! losing reclaim across drains; do #446 first
- [ ] `#417` Derive @body_base from the rows flush_body! wrote
- [ ] `#457` Say which note a marked line is in; the footer names a count, not a place
- [ ] `#459` Rewrite #25, #26, #27, #31, #119 against the search design and the shipped lenses
- [ ] `-` Answer note 79's five remaining Merkle questions — needs Paul
- [ ] `-` Answer note 83's UI review, 33 entries — needs Paul
- [ ] `-` Answer note 81's search build order, then schedule it
- [ ] `#323` EPIC: LAN self-serve — phase 2 shape and mobile toolchain undecided
- [ ] `#334` EPIC: a repeatable perf suite
- [ ] `#69` EPIC: three-way block merge and conflict resolver

## B

- [ ] `#100` Add a toggled Button widget to raylib-widgets (ADR-0020)
- [ ] `#101` Fix RichText.apply's stale no-clear comment; decide a real "no colour" sentinel
- [ ] `#102` Sticky formatting: press B with no selection to start a bold run (ADR-0020)
- [ ] `#105` Cut Notes#all's cost (15ms/10k notes) off the autosave-flush and
- [ ] `#107` Stop checks.burl-ui-render's non-determinism (a tempname leaks into a
- [ ] `#119` Cross-tree todo aggregation view (search/complete without drilling into
- [ ] `#139` Derive the drag drop-indicator's x-position from the real pen walk
- [ ] `#171` Dark chrome palette (panels/borders/raygui) so a dark base16 scheme doesn't
- [ ] `#189` Show each File-menu row's keyboard chord next to its label
- [ ] `#201` Generate one reviewable HTML page (before/after/diff) for changed goldens
- [ ] `#202` Build a post-push script confirming sourcehut actually applied every
- [ ] `#233` Find the real cause of import-refusal-wrapped's 11px flake
- [ ] `#241` Make the two-pane ink-ratio golden invariant mode-aware so Mode::Conflicts
- [ ] `#248` Let the file browser's directory path be drawn/asserted once a stable
- [ ] `#251` Give personal-dictionary words plural/possessive endings via
- [ ] `#261` Add a thumbnail-scale setting inside #87's already-fixed bounds
- [ ] `#264` Fix SyntaxHighlighter.fence? to respect CommonMark's 3-space indent limit
- [ ] `#265` Route the context menu, spell menu and file-menu resize through
- [ ] `#266` Explain import-refusal-wrapped's unexplained 67px flake
- [ ] `#267` Extend the footer_save golden rule to the 77 remaining dirty-frame scenarios
- [ ] `#275` Give live-save conflicts a merge_conflicts row and a footer light instead
- [ ] `#276` Rich-span styling is silently dropped on a diverged save; needs a
- [ ] `#27` Split-view edit mode for todo.txt (rendered pane + source pane)
- [ ] `#31` Teach the todo.txt token loop to colour/hit-test multi-word [[links]] like
- [ ] `#324` Idle-frame render-texture compositing
- [ ] `#325` EPIC remainder: sorted-by-priority and grouped todotxt views (matrix view
- [ ] `#353` Pick how to verify the GL allowlist exemption; three options on the ticket
- [ ] `#364` Click a tag, kv pair, or priority in a note's nav view to compose a filter
- [ ] `#365` burl-mcp can queue a write conflict but has no tool that reads one back
- [ ] `#372` just goldens reads a verdict off a pipe, the same shape as #233/#247
- [ ] `#374` EPIC: calendar view over todotxt due: dates, plus the event concept burl
- [ ] `#376` The app's drain says nothing about a reorder it declined
- [ ] `#379` just check leaves the machine 75% idle, so find out what it is actually
- [ ] `#380` Widen write_audit_spec.cr's .watching to the whole suite once every one of
- [ ] `#381` prune_checkpoints! misses same-millisecond rows, and two specs pass only
- [ ] `#382` Eleven examples spend 195 seconds waiting on BUSY_TIMEOUT_MS, 79% of a fast
- [ ] `#383` A press on a stale conflict mark drags the caret, the same hold #98 fixed
- [ ] `#388` Fix #388: Import.read_source is the last place a schema decision reads
- [ ] `#389` The conflict panel's three sides overrun its buttons at the minimum window
- [ ] `#393` LinkPicker.rank calls a title exact with a Unicode downcase, which link
- [ ] `#395` The UI matches link targets with a Unicode case fold, so a working link
- [ ] `#396` burl_task_edit's text can set a priority and the done marker, past the
- [ ] `#397` Prototype LAN discovery for #323 phase 1, and answer how it can be tested
- [ ] `#399` A tier-1 blob is still materialised whole on the serve host
- [ ] `#400` Attachments#fill! takes whole Bytes, so a re-hydrated attachment is still
- [ ] `#401` The conflict panel offers rich_spans as a decision the resolver will not act on
- [ ] `#402` A cycle conflict's mine hash is correct only because SCALAR_FIELDS happens
- [ ] `#405` A read that fails partway through a served body leaves the client hanging
- [ ] `#408` Add a seeded operation-sequence playground scenario over Import/Conflicts
- [ ] `#409` Add kill-and-reopen specs for save, publish and resolve, and aim
- [ ] `#411` Implement Q14 authorship (decided 2026-08-30, note 25): per-call author
- [ ] `#413` Give the five task tools an optional expected-line (raw) argument and
- [ ] `#415` Make Conflicts.resolve!'s open check and its stamp one write window with a
- [ ] `#416` Decide a save-lock location that does not depend on per-process
- [ ] `#419` Extend the Fonts CODEPOINTS list with Latin-1 Supplement and Latin Extended-A
- [ ] `#422` Delete a scenario's previous .png/.json before the render harness invokes
- [ ] `#426` Give row-deleted, renaming and edit-undone rules that name the row
- [ ] `#427` Make just check print the commit and dirty state it verified, and add just
- [ ] `#428` Check in the xdotool pass: a just recipe on a private Xvfb driving the real
- [ ] `#431` Take Database.lock_path_for around Import's at-rest check and File.copy
- [ ] `#432` Validate a source's objects (hash = digest of body, kind = tag, refs
- [ ] `#433` Say before the button that Save-as/serve/snapshot hand over the whole
- [ ] `#438` Fix #438: Checkout.revert! retains before its transaction, so a failed
- [ ] `#439` Fix #439: Migrate.live_tree_current? decides a whole-tree rehash from one
- [ ] `#49` Portable per-file settings in the .burl: font, embedded font files, expected
- [ ] `#60` Hash attachments into the Merkle tree (icon half already landed)
- [ ] `#93` Inline attachment chip in body text, opened via the OS handler
- [ ] `#94` A Platform module for the one xdg-open/config-dir seam
- [ ] `#95` Wire richtext's B button to the bold face that already exists instead of
- [ ] `#97` Give a dangling richtext link a distinct (broken-rule) underline instead of
- [ ] `-` EPIC: notebook decoration (colours/fonts/iconsets/backgrounds/stamps)

## C

- [ ] `#103` MCP tools for attaching/removing files
- [ ] `#104` Investigate "timed save may replace MCP write toggling modes"
- [ ] `#109` curl|sh installer + release pipeline (Linux x86_64 first; macOS blocked on
- [ ] `#111` Handle double-clicked .burl / Dock-drop on macOS
- [ ] `#127` Sync a note's shader, not just its icon name
- [ ] `#131` Renaming a shader must repoint every notes.icon that names it
- [ ] `#135` De-duplicate the shader: icon-prefix constant, copied across ui/ and
- [ ] `#136` Add a delete verb to the icon picker for a shader added by mistake
- [ ] `#137` Add the missing BURL_UI_SHADER_LOG isolation to the render harness
- [ ] `#141` ADR-0024: binding-table schema (shader-to-region) + layered uniform contract
- [ ] `#142` ADR-0024: Decorate mode
- [ ] `#143` ADR-0024: in-app shader editor with a real compile-error log
- [ ] `#144` ADR-0024: distinguish authored vs received shader writes so trust doesn't
- [ ] `#145` ADR-0024: theme export/import, incl. a burl-mcp extraction tool
- [ ] `#146` ADR-0024: bench what decorating chrome actually costs before it's ever a
- [ ] `#147` ADR-0024: decorate a run of text as a rich_spans style, not a region binding
- [ ] `#148` ADR-0024: inline :shader:name: token in prose, atomic to the caret
- [ ] `#186` Make doc-comment HTML sanitization a checkable invariant instead of a
- [ ] `#206` EPIC: Clay becomes burl's layout engine, on every surface, with the goldens
- [ ] `#20` Export a subtree (not whole tree) to HTML from the UI; Markdown export needs
- [ ] `#214` Auto-reformat an appended markdown table row to match column alignment
- [ ] `#237` Make the census check the scenario/golden counts written in prose (README
- [ ] `#238` Add a render scenario asserting Settings#fill_columns' effect on
- [ ] `#244` Inline audio attachments
- [ ] `#245` Inline video attachments
- [ ] `#25` Click a todo.txt checkbox in rendered view to complete it (three hazards
- [ ] `#260` Add an SVG rasteriser dependency before inline SVG images can render
- [ ] `#26` Filtering/saved views for todo.txt labels and tags
- [ ] `#279` Add a comment at migrate.cr step 9 explaining its NOCASE SQL copy is a
- [ ] `#329` Decide whether byte-identical compositing is a property worth keeping now
- [ ] `#354` Show note IDs in burl-ui, toggled by a hotkey and a File-menu entry
- [ ] `#38` EPIC: cloud storage (Drive/Box/rsync) as a sync transport, downstream of #323
- [ ] `#391` README's render-scenario coverage claim is stale
- [ ] `#3` Rich-text toolbar polish (colour picker, clear-formatting, selection
- [ ] `#410` Give history a surface
- [ ] `#414` Assert the two-pending-imports leg of #361: drain two copies from one base
- [ ] `#418` Count and decide the cross-note filename loss on strip
- [ ] `#420` Count shortcuts in the strip report and the export footer with the sentence
- [ ] `#423` Add checks.burl-render-harness: drive harness.sh against stub binaries and
- [ ] `#424` Make the render harness refuse a scenario whose expect/<name>.rules is
- [ ] `#425` Refuse update-render-golden on darwin
- [ ] `#429` Correct HANDOFF/justfile/README where 'rules green, pixels red' is called
- [ ] `#440` Decide #440: no MCP equivalent of burl stats, so an assistant can't see the
- [ ] `#47` Spike SQLite's session extension for changesets/undo
- [ ] `#4` Give the system menu a clickable top-row label, not just F10
- [ ] `#59` Report two confirmed cr-cmark-gfm upstream bugs (finalize-order UAF
- [ ] `#5` A real theme system threading one colour scheme through every draw call
- [ ] `#78` Give the file browser's rows a manifest object so scenarios can assert which
- [ ] `#79` Write the design-doc addendum that #27 and #64 both cite and that doesn't exist
- [ ] `#81` Add Notes#set_icon
- [ ] `#83` Sweep publish_copy_to's leaked temp file on hard-kill
- [ ] `#91` Images inside richtext via a rich_spans image span kind
- [ ] `#96` Add an oblique font face so italic gets more than a colour
- [ ] `-` Assess regional (pixel/byte) attachment annotation effort vs payoff (Q6
- [ ] `-` Paul's ~/Documents/untitled.burl is at user_version 15 while burl.burl is at
- [ ] `-` Work out what burl-testdrive.burl is
