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

**If you only want a green run, skip to [the runbook](#the-runbook-is-a-justfile-199)
at the end of this section and type `just check`.** Everything before it
is the reasoning, which is worth reading and which you should no longer
have to have read.

`crystal spec` runs outside nix in milliseconds for `raylib-widgets/`,
which has no dependencies at all. **`backend/` and `ui/` no longer do**:
both depend on the `cmark` shard, whose `postinstall` git-clones and
cmake-builds cmark-gfm — `cmake` is not on this host and a nix sandbox
could not do it anyway — so a checkout's `lib/cmark/ext/*.a` is missing
and `require "cmark"` fails. Run those two under nix instead
(`nix flake check` covers all four spec suites, plus the render harness,
the generated docs and the macOS bundle), or hand-vendor once with
`shards install --skip-postinstall` plus copying `libcmark-gfm.a` and
`libcmark-gfm-extensions.a` out of `nixpkgs#cmark-gfm` into
`lib/cmark/ext/`. `just spec` does the `nix develop` half of that for
you and refuses with those instructions when the archives are missing,
which is the failure you would otherwise meet as a linker error.

The bare commands underneath the recipes, for when you want one of them
on its own:

    crystal spec                  # raylib-widgets/ only, outside nix
    nix build .#burl-ui           # links against raylib/raygui
    nix flake check               # everything; `just check` adds the gates

Anything input-facing needs more than specs. `BURL_UI_SCRIPT` dispatches
straight into `App#build_actions`, never touching raylib's real keyboard/
mouse pipeline, so scripted scenarios are structurally blind to bugs that
only exist there. Use `nix shell nixpkgs#xdotool` against the real binary
on the real display — that pass is what has found the showstoppers.

## The runbook is a justfile (#199)

Everything above is still true and still worth reading — it is *why*, and
a recipe cannot carry why. What it should no longer be is something you
have to have read to get a green run. `./justfile` encodes the same
paragraphs as gates that fail:

    nix develop -c just --list           # the default dev shell carries `just` now
    nix shell nixpkgs#just -c just check # or don't take the shell at all

    just check      # refuse on untracked files, then flake check, then print the counts
    just spec       # the local Crystal loop -- one shard or all three
    just ui         # nix build .#burl-ui --out-link result-ui
    just render     # verify the render goldens here; never writes them
    just goldens    # re-record them (destructive), then say what moved
    just play       # seed the playground pair, diverged and not yet drained
    just shots      # regenerate docs/how-to/img/

The traps each one closes, all of which are documented in this file or in
`HANDOFF.md` and all of which were hit anyway:

- **`git add` before `nix flake check`.** Nix builds this flake from
  git's tracked set, so a new spec or a new golden is invisible to the
  sandbox and the check passes without ever reading it. Modifications to
  a *tracked* file are picked up from the working tree, which is what
  makes this feel like it works. `just check` refuses and prints the
  list rather than staging for you: it cannot tell your new spec from
  your scratch file, and the index is yours.
- **A stripped environment for anything that starts an Xvfb.** The trap
  as recorded in `HANDOFF.md`, and in #199 with `LD_LIBRARY_PATH` added:
  either of those inherited into `nix run .#update-render-golden`
  makes it die claiming `Xvfb came up without the GLX extension`, which
  is not the real problem. **That no longer reproduces** — both render
  apps were run here from inside `nix develop` with `DISPLAY=:0`,
  `XAUTHORITY` and that shell's `LD_LIBRARY_PATH` all set, and both
  started their own Xvfb and rendered. e79b224 is why: it took the Xvfb
  out of `if [ -z "$DISPLAY" ]` and moved it to `-displayfd`, retiring
  the workaround without retiring the note. `just goldens`, `just render`
  and `just shots` strip the environment anyway, for reasons the
  justfile states next to the strip rather than as an incantation.
- **`.rules` before goldens, and no pipe.** The harness refuses to record
  a golden for a frame its rules already reject, which is right. It does
  **not** do so "while still exiting 0" as `HANDOFF.md` and #199 both
  record: it counts the refusal and exits 1, and has since it was
  written. What exits 0 is `nix run .#update-render-golden | tail` —
  `tail`'s status — which produces the identical symptom, so the two
  documented traps have been sharing one sighting. `just goldens` pipes
  nothing and reprints the refusals underneath everything else.
- **Nix's exit code off a file, never off a pipe.** `nix flake check |
  tail` reports `tail`'s status. Every recipe here redirects and reads
  `$?`.
- **Counts printed, never remembered.** A commit in this repo carries
  example counts its own run never printed, because the derivations were
  cached and nix said nothing. `just check` reads them back out of each
  check's own build log with `nix log`, which works on a cached
  derivation and costs nothing. `--rebuild` is the wrong tool for this:
  it pays a full rebuild of every check to re-derive what `nix log`
  already holds, and it asks whether the outputs are bit-reproducible —
  which `checks.burl-ui-render`, alone among the seven in having real
  files in `$out`, can answer `no` on a run where every scenario passed.
- **The playground pair, always re-seeded.** `just shots` rebuilds it
  every time (seventeen seconds) rather than reusing what is there,
  because the state the screenshots need is *diverged and not yet
  drained*, and a drained pair still opens, still renders, and is
  silently the wrong picture.

One gap the recipes surface that nothing else does: `render-rules` reads
an expectations file only `if File.exists?`, so a scenario with no
`.rules` at all is checked against the built-in invariants and reports
`ok` forever. `just render` and `just goldens` run a cross-check first
that names them (17 of the current 170, deliberately), and hard-fails on
a `.rules` or a golden with no scenario behind it.

## The MCP server

`burl-mcp` (ADR-0015) gives an assistant real tools against a `.burl` —
and it is meant to be used *while burl has the same file open*, which is
the whole point and also the hard part. `nix build .#burl-mcp`, then
point an MCP client at `<store-path>/bin/burl-mcp /path/to/notes.burl`.
The database is chosen in the client's config; there is deliberately no
tool that opens another file. `burl_database_create` *makes* one and
never binds to it — the rule the tool surface actually defends is
**reach, not authorship**: nothing changes which database the other
tools act on. ADR-0015's 2026-08-22 amendment states the three
properties that keep that a distinction rather than a dodge, and
`mcp_spec.cr` asserts it rather than trusting it.

Three rules for anyone editing it:

- **stdout belongs to the protocol.** One compact JSON object per line,
  and nothing else may ever be written there — a single stray `puts`
  silently corrupts the session. Logging goes to stderr, which the spec
  blesses and clients do not read as failure. The *newline* half of that
  rule already shipped a bug once: a response containing a raw newline
  makes the client hang with no error on either side (see HANDOFF).
  Check with `printf ... | result/bin/burl-mcp db.burl | wc -l` — one
  line per request, always.
- **Never drop `wal_autocheckpoint=0` or the `flock` from
  `Database`.** They are what stop two writers' saves from truncating
  each other's committed pages, and with one writer removing them
  changes nothing observable. `backend/spec/concurrency_spec.cr` is the
  guard.
- **Reintegration is read-only here (#149).** `burl_merge_report` and
  `burl_conflict_list` say what a drain *would* do and what a past drain
  left queued; nothing in the table drains a copy or resolves a
  conflict, though `Import.apply!` and `Conflicts.resolve!` are both one
  method call away. Both answers to a conflict discard something
  somebody wrote — which is why burl's own resolver binds neither to
  `Enter` — so that decision stays with the person at the screen.
  `mcp_spec.cr` asserts no tool name matches `resolve|import|drain`, so
  adding one has to be a decision rather than a drift.

Driving it by hand is the fastest way to check a change, and needs no
client:

    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
      '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | result/bin/burl-mcp notes.burl
