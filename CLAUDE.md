# burl — working notes for Claude

**Read [`HANDOFF.md`](HANDOFF.md) first.** It is the context-recovery
document: what has landed, what was verified live rather than assumed, and
the gotchas that keep biting. If it disagrees with an ADR or the code,
trust the ADR/code.

## Issue tracking

Open work lives on the sr.ht todo tracker `burl`
(<https://todo.sr.ht/~ninjapanzer/burl>), not in a markdown checklist.
Use the `hut` CLI — it is on `PATH` and already authenticated:

    hut todo ticket list -t burl              # what's open
    hut todo ticket show -t burl <id>         # one ticket
    hut todo ticket create -t burl            # stdin: subject line, then Markdown body
    hut todo ticket update-status -t burl <id>

Conventions:

- One ticket per landable unit of work.
- **Close the ticket with a commit trailer, not by hand.** sourcehut
  reads four keys — `References`, `Implements`, `Fixes`, `Closes` — and
  the value must be the **full ticket URL**; a `#17` shorthand is
  silently ignored, which looks exactly like the feature not working:

      Implements: https://todo.sr.ht/~ninjapanzer/burl/17

  It fires on **push**, and the person pushing needs triage access on the
  tracker (for this repo, its owner). That timing is what makes it fit
  the worktree/agent workflow: an agent commits in its own worktree and
  never pushes, so a trailer it writes only takes effect when a verified
  merge actually reaches `master`. Still name the ticket in the message
  prose too — the trailer is for the tracker, the prose is for whoever
  reads `git log` without one.
  `hut todo ticket update-status` stays for the cases a commit cannot
  express: won't-fix, duplicates, and closing something a *previous*
  commit already landed.
- File a ticket for anything found-but-not-fixed rather than leaving it in
  a comment or a handoff paragraph.
- Do **not** file tickets for work that is deliberately out of scope — an
  open ticket claims something is pending. Those stay documented in
  `HANDOFF.md`.

`HANDOFF.md` records what happened and why; the tracker records what is
left; `docs/adr/` records decisions future work has to live with.

## Verifying changes

`crystal spec` runs outside nix in milliseconds for `raylib-widgets/`,
which has no dependencies at all. **`backend/` and `ui/` no longer do**:
both depend on the `cmark` shard, whose `postinstall` git-clones and
cmake-builds cmark-gfm — `cmake` is not on this host and a nix sandbox
could not do it anyway — so a checkout's `lib/cmark/ext/*.a` is missing
and `require "cmark"` fails. Run those two under nix instead
(`nix flake check` covers all three suites), or hand-vendor once with
`shards install --skip-postinstall` plus copying `libcmark-gfm.a` and
`libcmark-gfm-extensions.a` out of `nixpkgs#cmark-gfm` into
`lib/cmark/ext/`.

Anything input-facing needs more than specs. `BURL_UI_SCRIPT` dispatches
straight into `App#build_actions`, never touching raylib's real keyboard/
mouse pipeline, so scripted scenarios are structurally blind to bugs that
only exist there. Use `nix shell nixpkgs#xdotool` against the real binary
on the real display — that pass is what has found the showstoppers.

    crystal spec                  # raylib-widgets/ only, outside nix
    nix build .#burl-ui           # links against raylib/raygui/nuklear
    nix flake check               # all three spec suites + 77 golden renders
