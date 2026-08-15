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
- **Close the ticket in the same step that lands it.** Today that means
  `hut todo ticket update-status` right after the push, and it is a
  manual second step — if a session ends between the push and the close,
  a merged fix sits under an open ticket. Name the ticket number in the
  commit message regardless.

  Commit trailers are the intended replacement and **do not work yet**
  (ticket #23). sourcehut reads four keys — `References`, `Implements`,
  `Fixes`, `Closes` — with the **full ticket URL** as the value (a `#17`
  shorthand is silently ignored, which looks exactly like the feature
  being broken):

      Implements: https://todo.sr.ht/~ninjapanzer/burl/17

  Tried and measured, not assumed: a commit carrying that trailer was
  pushed to `master` and #23 stayed open. The missing piece is a
  **hub.sr.ht project** grouping this repo with the tracker —
  `https://sr.ht/~ninjapanzer/burl` is a 404 today while
  `~ninjapanzer/Kwike` is a real project, and the integration is a
  hub.sr.ht feature that resolves a commit against the project its repo
  belongs to. `hut` has no hub API, so that grouping has to be created in
  the web UI; once it exists, re-test before trusting it.

  Worth keeping in mind for when it does work: it fires on **push**, and
  the pusher needs triage access. That timing suits the worktree/agent
  workflow — an agent commits in its own worktree and never pushes, so a
  trailer it writes takes effect only when a verified merge reaches
  `master`.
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
