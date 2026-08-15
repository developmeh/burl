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
- **Close the ticket with a commit trailer.** sourcehut reads four keys
  — `References`, `Implements`, `Fixes`, `Closes` — and the value must be
  the **full ticket URL**. The `#17` shorthand GitHub habits suggest is
  silently ignored, which looks exactly like the feature being broken:

      Implements: https://todo.sr.ht/~ninjapanzer/burl/17

  Name the ticket in the message prose too: the trailer is for the
  tracker, the prose is for whoever reads `git log` without one.

  **The trailer must sit in the same final paragraph as every other
  trailer, with no blank line above it.** Git parses trailers out of the
  *last paragraph* only, so this — which looks perfectly reasonable —
  sends nothing at all:

      Implements: https://todo.sr.ht/~ninjapanzer/burl/23
      <blank line>
      Co-Authored-By: ...

  Two pushes were burned on exactly that before `git log -1
  --format='%(trailers)'` was asked what git actually saw, and the answer
  was the `Co-Authored-By:` line alone. Check with that (or
  `git interpret-trailers --parse`) before concluding the *server* is at
  fault — the whole failure is silent on both sides.

  It fires on **push**, and the pusher needs triage access on the
  tracker. That timing is what makes it fit the worktree/agent workflow
  rather than fight it — an agent commits in its own worktree and never
  pushes, so a trailer an agent writes takes effect only when a merge
  somebody verified actually reaches `master`.

  It also needs the hub.sr.ht **project** at
  <https://sr.ht/~ninjapanzer/burl> to keep grouping the git repo, the
  tracker and the list. That is not decoration: the integration resolves
  a commit against the project its repo belongs to, and before the
  project existed the identical trailer parsed fine and closed nothing
  (see #23's history). If trailers ever stop working, check the project
  before suspecting the syntax.

  `hut todo ticket update-status` stays for what a commit cannot express:
  won't-fix, duplicates, and closing something a *previous* commit
  already landed.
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
