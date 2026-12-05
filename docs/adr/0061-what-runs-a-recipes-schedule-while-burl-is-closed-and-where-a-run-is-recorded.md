# 0061. What runs a recipe's schedule while burl is closed, and where a run is recorded

## Status

**Accepted — 2026-11-26.** Drafted by burl-recipes for plan 430, slice 6, against master `9ce485697`. Paul answered all five questions of the review in note 430 (*Slice 6 review for Paul (2026-11-26)*), each with the recommended option: (1) burl-ui runs due recipes on open and each minute, plus the `recipes run-due` verb, with timer units a later slice; (2) two machines that ran the same occurrence keep both rows, and the occurrence is done when any row exists, so the AC's "one run" reads "one occurrence"; (3) `recipe_runs` rides F4b's v38, which ships once when slice 6 and F4b are both merged, the release note leading with the format change; (4) the schedule states and the `Skip if missed` line are built as drawn; (5) the lint mark is built as drawn. Nothing in it is built.

**Renumbered 2026-11-26.** The review under plan 430 and the first commits called this ADR-0060. The parked branch lane-v38 already holds `0060-format-v38-a-picks-table-...` (unmerged, parked by Paul), so on burl-coordinator's word this record is 0061 and that one keeps 0060.

This record is for whoever builds slice 6 and for whoever later adds a second kind of scheduled work, such as plan 430's create and remove triggers.

## Context and Problem Statement

A recipe can carry a schedule line, and `backend/src/burl/recipe/schedule.cr` already lints all three spellings: `When a day starts`, `When every weekday at 07:00` and `When cron "0 7 * * 1-5"`. Its own comment says what is missing: *"Nothing runs a schedule yet (slice 6)"* (`schedule.cr:17`). Four things are missing, and the first is this record's subject.

1. **Nothing runs a schedule while burl is closed, and nothing runs one at all.** A recipe runs only when a person presses *run* in burl-ui. The runner keeps its state in memory: *"The run lives in memory and is gone when the app quits; persisting runs is slice 6's"* (`recipe/run.cr:24-26`, ruled D2 on 2026-11-18).
2. **A run has no identity that outlives the process.** Plan 430's *Desync* section ruled the identity: (recipe stable id, scheduled date), never wall-clock time, so two copies that ran the same occurrence produce the same identity and merge.
3. **Acceptance is per machine and stays so.** `recipe_acceptance` is keyed by (recipe stable id, device) (`backend/db/schema.sql:1897`), and the device id is machine state read from the machine's own config, not from the file (`backend/src/burl/device_id.cr`). A recipe never runs on a machine that has not accepted it (Paul, 2026-10-11).
4. **Paul's rule for everything between machines:** assume everyone else is offline. An operation involving another party is a record that travels inside the `.burl` and takes effect whenever it arrives, in any order, with nothing depending on wall clocks agreeing (Product guidance, *Everyone else is offline*).

Paul has already ruled how a missed occurrence is handled: D, *"Run once, late, with a per-recipe skip-if-missed opt-out"*, and E, a todo.txt line linking an unaccepted recipe gets *"a lint mark on the todo line saying it isn't accepted"*. Both are plan 430 rulings from 2026-10-15; this record takes them as given.

So the question for this record: **which process notices that an occurrence is due, runs it, and writes the record, on a machine where burl-ui is not open?**

## What exists today

Read off the tree at `9ce485697`. These are the long-running or schedulable things burl already has.

- **burl-ui** is alive while a person has it open. It never listens on a port by default (ADR-0034 §6, line 448 of that file).
- **burl-mcp** is alive while an agent session holds it open, and is the second writer of the same file (ADR-0015, *Two writers, one file*, line 142 of that file). It saves after every mutating tool call.
- **`burl-backend serve`** (`backend/src/burl/cli.cr:460`) is typed by a person, or started from burl-ui's Serve panel by a click (ADR-0034 §6, amended 2026-09-06).
- **The router** (`backend/src/burl/router/`) is a headless service that serves every attached notebook all the time. On NixOS and Linux it is a home-manager systemd user unit (`nix/router-unit/home-module.nix`), and on macOS two launchd user agents that `nix/dist/macos/router-agent.sh` writes. It runs as the user who owns the notebooks, and `Router::Hosts#serve` opens each attached notebook with `Database.open` (`router/hosts.cr:71`). It is one thread: a compaction freezes everything it serves (`home-module.nix`, the *Compaction* paragraph), which is why it builds a served fork in a child process (`router/hosts.cr:106`, `fork_exe`).
- **An operating-system timer** has precedent in this repo, as a comment rather than a feature: the router unit's file shows a `systemd.user.timers` entry that runs `burl-backend router compact` nightly with `Persistent = true` (`nix/router-unit/home-module.nix:60-72`).

Everything that writes to the file already takes the cross-process `flock` of ADR-0015, so a second process writing is a solved problem and not a new one.

## Decision Drivers

- **Offline, not online.** A run is a record that travels with the file. What each copy shows before and after the other copy's half arrives must be written down, and the two halves must converge by set union, with no clock ordering them.
- **Nothing listens, or runs by itself, by default** (ADR-0034 §6's spirit, and plan 430's per-machine acceptance). A recipe writes to a person's notes, so whatever runs it must be a thing the person turned on.
- **One engine, several callers.** Paul's ruling on 2026-10-15: *"bash is a tool to orchestrate the shell and burl is our shell"*, so MCP and the UI are two callers of one inventory. A scheduler is a third caller of the runner, not a second runner.
- **The nix and macOS builds stay the same shape.** Nothing may need a new per-OS service just to ship slice 6's meaning.
- **A recipe's date is its scheduled date, not the day it actually ran.** That is already built (`_run_today`, plan 430 backlog (r)), so a late run fills the day it was due.

## Considered Options

### A. Only while burl-ui is open, with catch-up when it opens

burl-ui looks for due occurrences when it opens and on a once-a-minute tick, and runs them through the runner that exists.

- **Cost:** a due-check in burl-ui's frame loop and nothing else. No new process, no new surface.
- **Buys:** works on every machine that has burl-ui, on every OS, with no setup. It is Paul's ruling D exactly: a morning recipe that nobody was awake for runs at 09:12 when burl opens.
- **Fails:** a laptop that is shut at 07:00 and opened at 09:12 runs everything late; a machine on which burl-ui is never opened never runs anything. A recipe like *Archive yesterday's inbox* is fine late. A recipe that only means something at its time is wrong late, which is what the `skip if missed` opt-out is for.

### B. burl-mcp

burl-mcp checks for due occurrences when it starts and after each tool call.

- **Cost:** a due-check in the second writer.
- **Buys:** none that A lacks.
- **Fails:** burl-mcp is alive only while an agent session is. It is not a person, and a recipe that writes into the person's notebook because an agent connected is a surprise. Rejected.

### C. The router

The router, where it is installed and the notebook is attached, runs due occurrences.

- **Cost:** the router, which serves and syncs, becomes a notebook writer that runs the person's recipes. Because it is one thread, a run has to go to a child process, as a fork does. That is a new child-process path in the router.
- **Buys:** always on where it is installed, on both Linux (systemd) and macOS (launchd), with the unit files that already exist. It already runs as the notebook's owner, and its device id is the machine's.
- **Fails:** it only exists on machines that opted into the router for phone sync, which is a different decision from "run my recipes", and it joins two jobs in one service. A recipe that goes wrong then runs inside the thing the phone syncs through.

### D. An operating-system timer calling a one-shot verb

A new verb, `burl-backend recipes run-due PATH`, finds the due occurrences in one notebook, runs them and exits. A systemd user timer (`Persistent=true` gives catch-up) or a launchd agent (`StartCalendarInterval`) calls it every few minutes.

- **Cost:** a new CLI verb, plus a unit for each OS, which a person turns on. The unit lists which notebooks to check, as the router's attach list does.
- **Buys:** runs while burl-ui is closed and the screen is locked, with no always-on process, and survives a reboot. The verb is the same function A calls, so both agree on what is due. A timer is an operating-system job that a person can read, stop and see in the journal.
- **Fails:** setup per machine and per OS (Windows has none). Two writers for a moment when burl-ui is also open, which the `flock` serialises and the run's own identity makes harmless.

### E. A new daemon

A burl-specific always-on scheduler process.

- **Cost:** a new service on every OS.
- **Buys:** nothing C and D lack.
- **Fails:** it duplicates the router and the operating system's own scheduler. Rejected.

## Decision Outcome

**Proposed: A now, with D's verb as the one entry point, and D's timer units in a later slice.** The runner gains one function, `Recipe::Schedule.due(notebook, now)`, which returns the occurrences that are due and have no run record. burl-ui calls it when it opens and on a once-a-minute tick (option A). The same function is the body of `burl-backend recipes run-due PATH`, which an operating-system timer can call (option D). The verb ships in slice 6, so a person who wants a closed-app run can write a timer by hand. The home-manager and launchd units are a separate slice, so this slice does not need a per-OS service.

Why this and not C: the router is on only where phone sync was wanted. The router's service on a machine is not evidence the person wants that machine to run recipes unattended.

Why not D's units now: shipping them takes a nix module and a launchd script with their own checks (`nix/router-unit/try-unit.sh` is the precedent), which is a slice of its own. The meaning of slice 6, due detection, run identity and run records, needs none of it.

### How an occurrence is identified

An occurrence is **(recipe stable id, scheduled-for)**, where scheduled-for is the occurrence's local date and time written without a zone, such as `2026-11-26T07:00`. A zone would make two machines disagree about the same morning, and Paul's rule is that nothing depends on clocks agreeing. A machine treats an occurrence as due when its own local clock passes that text. For `When a day starts`, the occurrence is the local date, at `00:00`. For cron, each match is an occurrence.

### Missed occurrences

On opening after a gap, only the **latest** missed occurrence runs, once, late. A week closed is one catch-up run, not seven, which is ruling D's "run once". A recipe with a `Skip if missed` line records the occurrence as skipped instead and does not run it. The line is a proposal in this record: ruling D names the opt-out and not its spelling.

### Where a run is recorded

A run is a row in a new table, `recipe_runs`, in the `.burl` and outside the hash (the same standing as `recipe_acceptance`, `schema.sql:1897`):

| column | meaning |
|---|---|
| `recipe_stable_id` | the recipe's note |
| `scheduled_for` | the occurrence, as above |
| `device` | the machine that ran it |
| `outcome` | `ran`, `skipped` or `failed` |
| `ran_at` | that machine's clock, for display only; nothing orders by it |
| `recipe_hash` | the text and reach it ran under (`Acceptance`'s fingerprint) |
| `detail` | JSON: what it created and what it found already there; the failed line and its reason |

The primary key is (`recipe_stable_id`, `scheduled_for`, `device`). **Two machines that both ran one occurrence while apart leave two rows, and a drain adds the other's rows to home's by set union.** The occurrence is done when any row exists. Nothing is deleted and nothing is ordered, so the two copies converge in either order. Each copy shows its own run until the other's rows arrive, and then shows both. The steps of a recipe are *ensure*-shaped, so a second run finds the first's work already done and writes nothing new (plan 430, slice 3 AC; the twice-a-day clause that waited on `note.from_template` is unblocked since 1c).

A failed run keeps what it wrote (Paul, 2026-11-18, review 1483 item 11) and is **not retried by itself**, because a retry over a half-done run is a second guess about what the first did.

### The todo.txt form

A todo.txt line `Run [[Tidy the inbox]] due:2026-11-26 rec:1d` uses the same identity: the recipe's stable id and the line's `due:` date. A drain carries `recipe_runs` rows but cannot stop two copies from each writing a next line. That is the duplication risk plan 430's *Desync* section named, and this record does not close it. The slice that builds the todo.txt form decides whether the next line is written only when no line for that (recipe, due) exists, and whether a line-level merge can still produce two.

## Consequences

- **burl-ui gains a due-check** (a minute tick) and the RUN bar gains a status for it: scheduled, ran, ran late, missed. The frames are in the review.
- **A format bump.** `recipe_runs` is a new table, so the notebook format moves. A burl that is older opens the file read-only and says so (ADR-0025, `migrate.cr:305`). Paul parked F4b's v38 until another slice needs a bump (REVIEW 1859, question 5), so slice 6 is that slice and the table can ride v38, or take v39 if F4b ships first.
- **The drain must carry the table.** A drain already reads identity rows (`import.cr:654`, `read_identity` at `:2698`, over `Migrate::IDENTITY_DDL`), and a fork copies them (`fork_fresh.cr:40`). A new table has to be added to that list, or to a sibling one. Read off source and not run: whether a drain whose only difference between two copies is run rows is processed at all, since the hash does not cover them. That is the first thing the slice must measure.
- **A machine that is not turned on runs nothing.** That is the honest price of A, and the reason the timer verb exists.
- **Nothing starts by itself on a machine that did not ask.** burl-ui's tick runs only accepted recipes on the notebook it has open.
- **The calendar stays deferred** (Paul, 2026-10-15). Nothing here reads `rec:` in `app_calendar.cr`.

## Not decided here

- The `Skip if missed` spelling, beyond that it is a line of the recipe.
- The timer units' shape and which notebooks a timer checks.
- Create and remove triggers, which run inside a write and are a different problem from a clock.

## What slice 6 built, and where it differs from the design above

Written 2026-11-26 by burl-recipes at the end of the slice. Each line is a fact of the built code, with its test.

- **The runner** is `Recipe::Schedule.run_due` (the `When` form) and `Recipe::TodoSchedule.run_due!` (the todo.txt form), joined by `TodoSchedule.run_all!`. `burl-backend recipes due PATH` lists and `recipes run-due PATH` runs; burl-ui calls `run_all!` when it opens and once a minute, and not under an open editor or on a notebook it cannot write. Both take `--now=YYYY-MM-DDTHH:MM` (the verbs only), which is a zone-less stamp.
- **Late is five minutes** past the occurrence, not two (burl-coordinator, to match the approved frame `sched-5`, where a second machine's 07:03 run reads "ran"). A late occurrence of a recipe with `Skip if missed` is recorded as skipped; an on-time one runs either way.
- **An occurrence from before this machine accepted the recipe is not due**, so accepting at noon does not run this morning's (`Acceptance#accepted_at`). This is the floor the design left open.
- **The todo.txt form.** An unticked line with `due:` that links a recipe accepted on this machine runs the recipe once for that date and is ticked; a line with `rec:` (`d`, `b`, `w`, `m`, `y`, with `+` counting from the due date and without it from the day done) gets exactly one next line, and none when the note already has a line for that recipe and date. The occurrence is the date, and it shares run identity with a `When` occurrence on that date (`RunLog#recorded_on?`). Two copies that each wrote a next line while apart still merge into two lines: the duplication risk this record named is narrowed to that case and not closed.
- **A drain counts the run rows it carries** (`Import::Report#runs`, `Result#runs_carried`). Measured at master `c44882b2f`: a drain whose only difference was a row in an identity table was processed and carried the row, but said "nothing to do", and a table outside `Migrate::IDENTITY_DDL` was not carried at all. `recipe_runs` is in `IDENTITY_DDL`, keyed by `Migrate::IDENTITY_KEYS` on (recipe, occurrence, device), so a second row for the same key with another `detail` or `ran_at` is the row home already has.
- **A found defect.** The first `recipe_runs` write was `INSERT OR IGNORE`, which also ignores a NOT NULL failure, so a record written with no hash vanished without a word. It is `ON CONFLICT (recipe_stable_id, scheduled_for, device) DO NOTHING` now: only a duplicate key is ignored.
- **A failed run** is recorded with its reason and what it wrote, and the bar reads "failed HH:MM - see history" until its own frame is drawn (item 4 left that for later).
- **Lint mark E** is drawn in a todo.txt note's editing view. The reading view is the structured renderer, which draws no reason rows under a line yet: slice 6b, on Paul's answer ("Editing view now, reading view as its own follow-up slice").
- **Run records and the footer.** v38's new tables grow the scenario notebook, so the footer's file size changes in every render golden; that re-record belongs to the v38 batch and is proven by `ui/spec/render/footer-box-check.sh`.
- **Not built here:** the systemd and launchd timer units (a later slice), and the calendar (deferred, Paul 2026-10-15).

## Amendment, 2026-11-28: the schedule line is `Schedule:` (Paul, plan 430)

The schedule this record runs is written `Schedule: every weekday at 07:00` (or `Schedule: a day starts`, or `Schedule: cron "0 7 * * 1-5"`), no longer `When every weekday at 07:00`. Paul, in chat to burl-coordinator: *"I do like the Schedule: sibling to Recipe: and Description so the parser is Recipe, meta amd indented steps"*, and, on the description, *"lets go with Docs as thats whate have already"*. A recipe's meta lines are `Doc:`, `Schedule:` and `Skip if missed`, under `Recipe:` and before its steps. `When` is kept for a step's condition, which ADR-0064 will define. Plan 430's section "Recipe header and keywords" has the rulings.

Nothing else here changes: an occurrence, its record and `Skip if missed` are as above. No release had run a `When` schedule, so the old line does not keep working for a release. It schedules nothing, and the linter marks it with the line to write in its place (`backend/src/burl/recipe/linter.cr`, `old_schedule`). Schedules live in the note's text, so the file format is unchanged.

## Amendment, 2026-12-05: two copies write one next line (plan 430 backlog)

The duplication risk named under *The todo.txt form*, and left open in *What slice 6 built*, is closed. burl-coordinator ruled it a defect, not a nicety. The next line now has a line id derived from three things: the recipe's stable id, the occurrence's date, and the id of the line that was ticked (`TodoSchedule.next_line_id`). Two copies that each tick the same occurrence while apart write the same line under the same id, so a drain in either direction keeps one line. The id is shaped as the ids burl mints, and its time part is noon UTC on the occurrence's date, so the creation date ADR-0031 reads off a line's id is that date. `backend/spec/recipe_todo_next_line_drain_spec.cr` drains both ways.

## Amendment, 2026-12-05: a run by hand of a scheduled recipe is recorded (plan 430 backlog (h))

Paul answered REVIEW 2195 with A: a scheduled recipe that is not safe to run twice is told from the runs themselves, with no preview ("preview is a tool not a gate"). So a finished run by hand of a recipe with a `Schedule:` line is now a row in `recipe_runs`. Its `scheduled_for` is `hand:<stamp>`, such as `hand:2026-08-21T09:30`, and its outcome is `ran` or `failed`, which the table's check allows. No due-check reads it as an occurrence: `recorded?` matches an exact occurrence and `recorded_on?` a date, and `hand:` is neither. A run's `detail` also lists its changes, as each recipe line and a fingerprint of the change: the note's stable id, the field and the value written. When one machine ran the recipe twice in a day and a later run made a change an earlier one had made, the history panel says the recipe is not safe to run twice. Runs on two machines are never compared, because each copy needed the work. A build from before this lists a run by hand as one more row in the history, under its raw `hand:` stamp. Nothing else in this record changes.
