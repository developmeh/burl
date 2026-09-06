<!--
Archived session entry for 2026-09-06. The standing-facts half of what
this session measured is in [HANDOFF.md](../../HANDOFF.md) and is the
part a future session needs open; this is the log of what happened,
kept because the *sequence* is the argument and a standing fact cannot
carry it.

Written at master `27185f6`. Ticket numbers and hashes are as of that
commit and are not updated afterwards -- an archive that is edited is
not one.
-->

# Handoff — 2026-09-06 (ten tickets, and five checks that passed for the wrong reason)

**Master went from `aa7bca2` to `27185f6`, 14 unpushed commits became
27 pushed ones, and ten tickets closed:** #337, #342, #343, #346, #347,
#348, #349, #350, #351, #352. Two were filed and one of those closed
the same day (#351); #353 is filed and open.

The session began as a recovery — a previous session had merged
`docs-346` into master, started `just check`, and been interrupted
before it finished — and the recovery is what found everything else.

## The bug that a post-merge check caught and nothing else could have

`3bc1cb3` (#343) changed three drawing files, rewrote
`ui/spec/render/expect/stripped-image-absent.rules` to assert the new
label, and stated in its own message: "It is the only rule and the only
golden that moved: 273/273, one golden rewritten, 0 skipped." The
golden was not in the commit. `git show --stat` lists five files and no
PNG.

So master failed with `stripped-image-absent: 131 pixel(s) differ from
golden (allowed 0)` **and that scenario's 44 rules passing**. That
pairing is the diagnostic and it is now a standing fact: rules red is a
claim about a label and needs somebody to decide whether the label is
right; rules green with pixels red is nobody's decision, because the
source of truth for the text moved and the source of truth for the
frame did not.

Two things about *how* it was found matter more than the fix.

It could only be found on master. #337 and #342/#343 were both based on
`aa7bca2` and each was green alone, because each had the re-recorded
PNG sitting in its own working tree where its own check could see it.
Only a check run after the merge sees a tree with neither.

And it was found twice, independently, minutes apart — by this session
and by a peer session running `just check` on the same master. The
second look happened only because the first result was doubted. Later,
removing worktrees turned up the physical evidence: `burl-342` still
held that PNG as an unstaged modification, byte-identical (sha256
`d65e8b02...`) to the recording made two days later. That says the
render is deterministic across sessions on this host, so re-recording
is never the risky half of the recovery.

## The theme: a claim only one thing asserts goes stale silently

Five instances in one day, in five unrelated places. They are one
finding, and `HANDOFF.md` now records the class rather than the
anecdotes.

| where | how it passed |
| --- | --- |
| #205 (earlier) | `.rules` files asserting nothing, reporting `ok` forever |
| ADR-0020 vs `docs/adr/README.md` | two hand-written copies of one Status, **both false**, so `checks.burl-adr-status` was green |
| #349's allowlist | every pattern anchored on the `Raylib.` receiver, so `include Raylib` plus a bare `draw_line(...)` would pass forever |
| #348's own paragraph count | 22 across six went review -> ticket -> the recipe's comment, never re-derived. It is 26 across seven |
| #352's codepoint spec | asserted that the empty-string degradation contains no un-drawable characters, which is true and proves nothing |

The propagation is the useful part. The ADR-0020 finding came out of
#351. Handing it to #349's author as a question — *what state would
your check pass in that it should not?* — produced the receiver hole
within minutes, on a check that had been written that morning. They
also found their own file header had gone stale about three hours after
they wrote it. Handing the same question onward produced #352's vacuous
spec.

**A cross-check between two hand-written copies of one claim catches
drift and is structurally blind to a claim that was wrong in both.**
`docs/adr/status-check.sh`'s own header already argued this from a
2026-09-03 sighting of ADR-0023/0024, which makes ADR-0020 the second
sighting in four days in one directory rather than a discovery.

## #348 measured smaller than its ticket, then bigger

`git tag -a` defaults to `--cleanup=strip` and deletes every line
beginning with `#`; release notes here open paragraphs with a ticket
number. Measured on git 2.55.0 down three paths: `tag -a -F` loses
them, `--cleanup=verbatim` keeps them, and **`git commit -F` and `-m`
keep them** — those select `--cleanup=whitespace`, and only an
interactively edited message defaults to `strip`. So the ticket's
`core.commentChar` suggestion was dropped: it would have bought a
repo-local setting no clone inherits, to fix something not broken.

`just release <version> <notes-file>` writes the tag with
`--cleanup=verbatim` and then **reads it back and diffs it against the
file**, deleting the tag and failing if they differ. The flag alone
repeats the mistake one layer up. That comparison was byte-exact first
and was wrong — `%(contents)` appends a newline of its own, so it
failed on every tag ever written and reported it as "git changed the
message", an alarm that always fires. It compares with trailing blank
lines stripped and nothing else relaxed.

Then the count itself turned out wrong, in both halves, when an agent
was told to verify the HANDOFF entry rather than transcribe it: **26
openers across seven tags, not 22 across six.** v1.36.0 was tagged
2026-09-05 19:50, six hours before the recipe landed, and was missed.
v1.24.0 and v1.25.0 are clean, because their paragraphs open `ui:` /
`mcp:` / `todo.txt:` rather than with a ticket number. 26 is a lower
bound: an opener whose loss left a capital letter behind cannot be
found by reading for a lowercase first word.

Whether to repair the seven damaged tags is a forced tag push over
published history and remains the owner's call. Nothing was re-tagged.

## Two tickets that were substantially wrong, and said so

Both were written from a read-only review rather than from the code,
and both agents were briefed to contradict the ticket rather than
implement it.

**#347.** Five of its six named backend sites were already windowed by
#322, and its causal story is backwards: `WriteRefused` subclasses
`SQLite3::Exception` deliberately, so a transaction window never
protected an unrescued UI caller. The real defects were the two-write
pairs in `publish_copy_to` and `forget_copy!` — an INSERT/DELETE plus a
separate pin/unpin, each autocommitted, so a refusal between them
strands a fork row with no GC root — plus three `Shaders` writes the
ticket never named. `WriteAudit`, both arms: 7 violations across 5
sites before, 0 after.

**#351.** The todotxt shard was #280 (`d9eea5b`, 2026-09-01), not #175;
#175 moved the parser *into* `backend/src/burl/`, which is what the
comments citing it correctly say. Four of the five path references were
stale, not five — one is correct history. The one non-prose item:
`TORN_READ_FRAMES_BEFORE_NOTICE = 120`, commented "two seconds at
60fps", in the single case where the window is idling at
`DEFAULT_IDLE_FPS = 15`. `Footer::UNREADABLE` was arriving after
**eight** seconds. It is now `TORN_READ_SECONDS_BEFORE_NOTICE = 2.0`
against `app.elapsed`, and two ivars plus a per-frame guard collapse
into `@torn_read_since ||= @elapsed`.

## Coordination, which cost more than any single fix

Four sessions worked this wave. What went wrong, so the next one does
not repeat it:

- **Cross-session dispatch does not survive a restart.** All burl
  sessions restarted mid-wave; briefings sent over the session inbox
  were lost and both dispatched worktrees were still empty. Session
  *names* also churned on every listing for a while, so addressing a
  peer was a race. The durable record is the todotxt note in the repo's
  own `burl.burl` with `owner:` and `wt:` on each line — that is what
  let the wave be rebuilt.
- **`git log` is not worktree state.** Twice this session a peer's
  worktree was read as "empty and clean" when it held untracked drafts.
  Check untracked files, and say "as of when I looked".
- **Do not edit a worktree while its own `just check` runs.** The
  verdict then describes a tree that no longer exists. A peer caught
  this on themselves; it is the same hazard as parallel agents sharing
  a scratch directory, one level up.
- **`pkill -f` / `pgrep -f` in a wave match other agents' prompt text.**
  Two of one peer's checks died with exit 144. The bracket trick does
  not help, because the pattern is in a briefing rather than a command.
  Match `-x` on the process name, or a PID you captured.
- **A killed `just check` usually keeps its verdict.** It prints
  `nix flake check: exit 0` before the counts loop, so a run killed
  afterwards looks unfinished and is not. Read the verdict line.
- **Verify the merge, not just the branch.** This session merged #349
  having checked it on `ec3b9fd` when master had moved to `455bd5e`,
  and pushed before checking the result. It was green, so it cost
  nothing, but it is exactly the failure the repo has had before. Every
  later merge was checked on the combined tree before pushing.

## Inherited open questions, carried forward rather than lost

These were live in the previous session's resume note (deleted with it,
recorded here). #327, #332, #335 and #336 are all closed now, so only
these remain:

- **#323 needs four decisions from the owner, not an agent.** TLS is
  now the only thing between the host fingerprint and a real host
  claim. The UI serve entry contradicts "nothing listens by default",
  which today holds only because burl-ui has no socket at all. mDNS
  needs a *test story* before it needs code — the nix sandbox has only
  `lo`, so a responder is invisible to `just check`. And phase 2's
  shape: is push ever wanted, or is pull-and-merge the whole model?
- **#325's remaining views** — sorted by priority, then grouped by
  `+project` or `@context`.
- **ADR-0035 and ADR-0036 are both Proposed with nothing built.** The
  repaint bus is the answer to animated stamps, since `App#repaint_hint?`
  has no animation path today.
- **Phase 3 needs a mobile toolchain nobody here has.**

## State at the end

`nix flake check` exit 0 — **2851 examples, 0 failures**, 278/278
render scenarios, `burl-lint` 171 inspected, coverage at or above every
floor. Working tree clean, master in sync with origin, and every
worktree removed except the long-lived `burl-shaders`.

`VERSION` is 1.37.0 and master is eight merges past `v1.37.0`. A
release is owed and `just release` now exists to cut it.

Open and unowned: **#341** (the writes still outside a window; several
want an argument rather than a wrapper, `.apply_schema_to` and
`Import.report_on` because each writes to a database no second process
can have opened), **#344** (the body memo key does not name
`@attachments`, so an inline image keeps drawing `absent` after
re-hydration), and **#353** (the GL allowlist's one exemption rests on
a measurement from #329 that nothing repeats — three shapes offered,
and retiring the triangle needs a deliberately-failing fixture or the
allowlist's count arm has nothing behind it).

**#341's count is deliberately not written here.** This entry said
"sixteen" for about an hour, which was #341's number at filing and
stopped being true when #347 closed four of them the same day — a peer
caught it. `write_audit.cr`'s header is the one place that both states
the count and explains what moved it, and it is next to the hook that
measures it. Copying a number out of there is how this file would
acquire the defect its own middle section is about. Read it there.
