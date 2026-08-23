# How to rebase a long-lived branch

Written from doing it: `history-153` carried #153 and #149 and sat 121
commits and three releases behind `master`. It is not the mechanical job
`git rebase master` makes it look like, and the parts that hurt are not
the parts git reports as conflicts.

Everything below is a real step from that rebase.

## Before you start

**Make a backup ref.** Not because rebase loses work — because you want
to be able to diff against where you were without reading the reflog
under pressure.

    git branch -f backup/history-153-pre-rebase HEAD

**Find out what you are actually carrying.**

    git log --oneline master..HEAD
    git diff --stat $(git merge-base HEAD master)..HEAD

That second command is the one that sets expectations. It said 142 files
— and 120 of them were golden PNGs, which is a completely different kind
of work from the nine source files above them.

## The conflicts git reports are the easy half

Three source files conflicted. Resolve them the way the codebase already
argues for, not the way that gets the rebase moving:

- A file where **both sides added the same helper** — take the side with
  the better version and delete the other. Ours added `column?` with a
  four-line comment; master's had the same function with twenty lines
  explaining why it is not a rewrite of the older guard. Master's stayed.
- A file where **both sides added a line to a list** (a `require`,
  a menu entry) — keep both. This is the only truly mechanical one.
- A file where **both sides claimed the same number** — see below.

## The four things that were not conflicts

None of these showed up as `<<<<<<<`. All four would have shipped
silently.

### 1. A schema number both lineages had allocated

The branch stamped `user_version = 8`. Master had reached **9** for a
different change. Two schemas, adjacent numbers, no overlap in what they
did — the failure mode is a file stamped 8 by one lineage arriving at
code that thinks 8 means the other thing.

The fix is to take a number above both (10 here) and to stop treating
the number as control flow. Ticket #162 had already removed `version`
from every migration guard in master, so the branch's step converted
from:

    if version < 8 && !column?(conn, "merkle_roots", "kind")

to:

    if !column?(conn, "merkle_roots", "kind")

The `&&` is the bug that ticket exists to remove: the *number* still
decides, so a file arriving stamped higher skips the step in silence.

**Check `docs/adr/README.md` before allocating anything.** It holds
reserved rows for exactly this. Three lineages allocating independently
is the real hazard and that table is the only thing between it and a
fourth collision.

### 2. An ADR number that had been taken while the branch slept

The branch wrote ADR-0025 in August. Master released a different
ADR-0025 the next day, cited from `migrate.cr`. Released and cited beats
unpushed, so the branch renumbers — file, title line, and every citation
across nine source files:

    grep -rn "ADR-0025" --include=*.cr --include=*.md --include=*.sql .

Read the results before running `sed`. Four of them belonged to master's
0025 and had to stay.

### 3. A bug created by two correct changes meeting

This is the one worth the whole document.

Master had moved the merkle tree rebuild to the **end** of the migration
(it must run after every step that adds a hashed column). The branch's
step adds `merkle_roots.kind`, and `Merkle#rebuild!` inserts the live
root — so the step now had to run *before* the rebuild, or the INSERT
would name a column that did not exist.

But `rebuild!` had deliberately **omitted** `kind`, with a comment
explaining that the step ran afterwards and backfilled it. That ordering
no longer existed. Once the step ran first, its backfill never fired for
the rebuild's row, and every migrated file published its live tree as a
`'pin'` instead of `'live'`.

Neither change was wrong. The bug lived in the space between them, it
produced no error, and exactly one thing caught it: a spec comparing a
migrated file's schema against a fresh one's.

**Run the full suite before you believe a rebase.** One failure out of
509 was the whole signal.

### 4. Code that moved under the branch

`Todotxt` went from `ui/` to `backend/`. Four modules moved into
`raylib-widgets`. The palette became runtime methods instead of
constants. None of it touched the merge engine and all of it was in the
rebase — git handled the moves, but only because the branch happened not
to touch those files. Check `git diff --stat` against the moves before
assuming.

## The goldens

All 169 conflicted. Do not try to merge them.

The branch had re-recorded ~120 for its own change; master had since
re-recorded every frame for two unrelated ones; and both sides were
wrong about the value the rebased schema produces. **Take master's
copies wholesale, then re-record:**

    git checkout --ours -- ui/spec/render/golden ui/spec/render/expect
    git add ui/spec/render/golden ui/spec/render/expect

Then fix the `.rules` first, because the harness refuses to record a
golden for a frame that fails its own rules — which is the feature, not
an obstacle. Run the check, read the rule failure, and it tells you the
new value:

    RULE FAIL: footer_file: expected "scenario.burl - 214.1 KB - 6 notes",
                     got "scenario.burl - 242.1 KB - 6 notes"

![The footer, before and after](img/rebase-footer-diff.png)

Then `sed` the rules and re-record everything:

    sed -i 's/214\.1 KB/242.1 KB/g' $(grep -rl "214.1 KB" ui/spec/render/expect/)
    env -u DISPLAY nix run .#update-render-golden

`DISPLAY` must be unset — with it set the run fails with a misleading
"no GLX" error.

### Verify mechanically, not by eye

Two checks, and neither is optional.

**`git status` naming exactly the expected files *is* the test** that
nothing else drifted. 164 goldens and 7 rules changed; anything else in
that list is a real regression wearing a re-record's clothes.

**Then measure where the pixels moved.** A schema-size change should
touch the footer and nothing else:

    magick old.png new.png -compose difference -composite \
      -colorspace gray -threshold 0 -format '%@' info:

162 of the 164 came back `14x10+163+434` — a box around three digits at
the bottom of the frame:

![The diff box, on the frame](img/rebase-diff-box.png)

The two that differed were explainable and had to be explained: one
frame asserts the size *twice* on the same row, so its box spans between
them, and the empty-database frame draws a shorter string.

## Landing it

Put the golden re-record in **the commit that changed the schema**, not
in a trailing commit of its own, so each commit is independently green.
That means an interactive rebase and a stash dance, and it is worth it:

    git stash push -- ui/spec/render
    GIT_SEQUENCE_EDITOR="sed -i '1s/^pick/edit/'" git rebase -i master
    git stash pop && git add ui/spec/render && git commit --amend --no-edit
    git rebase --continue

Check both commits, not just the tip:

    git checkout HEAD~1
    nix build .#checks.x86_64-linux.burl-ui-render --no-link
    nix build .#checks.x86_64-linux.burl-backend-spec --no-link

## Traps that cost real time

- **`nix flake check` exit codes only from a file, never a pipe.**
  Piping into `tail` reports `tail`'s status, and it will happily show 0
  for a run that died.
- **Untracked files are invisible to `nix flake check`** — the flake
  source is git-tracked files only, so a new spec silently does not run
  and the suite reports a healthy pass. `git add` first, then confirm
  the example count moved.
- **Remove local `lib` symlinks before any nix command.** They poison
  the flake's source copy. And check where they point: `ui/lib/burl-backend`
  pointed at the *main* repo's backend, so type-checking a worktree
  through it silently checked the wrong code.
- **`git add -A` will commit those symlinks.** Stage paths, not the
  world.
- **Verify trailers survived**, since the rebase rewrote every commit:

      git log -1 --format='%(trailers)'
