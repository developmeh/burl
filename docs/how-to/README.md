# How-to

Task-shaped documentation: how to *do* a thing, with the screenshots or
commands it actually takes.

The three directories under `docs/` divide by what a reader wants:

- **`how-to/`** (here) — you know what you want to do. These are steps.
- **[`adr/`](../adr/)** — you want to know why something is the way it
  is, and what it would cost to change. Decisions, with their
  alternatives and consequences.
- **[`design/`](../design/)** — you want the shape of a subsystem before
  you touch it.

`HANDOFF.md` in the repo root is none of these: it records what happened
and when, release by release.

| | |
|---|---|
| [Reintegrate a copy](reintegrate-a-copy.md) | Publish a `.burl`, work on it elsewhere, drain it back — and answer what could not be merged (#149) |
| [Resolve a write conflict](resolve-a-write-conflict.md) | The gutter mark a concurrent writer leaves on a line you have open, and how to answer it (#338) |
| [Configure burl](configure-burl.md) | Every preference in `~/.config/burl/settings.json`, the rest of that directory, and the environment overrides that only some of them answer to |
| [Rebase a long-lived branch](rebase-a-long-lived-branch.md) | Bringing a branch across releases: allocated schema and ADR numbers, moved code, and 169 goldens |

## Screenshots

Images in `img/` are produced by the real binary through the same
mechanism the render harness uses — `BURL_UI_SCRIPT` driving
`App#build_actions`, a fixed 800x450 frame, a pinned clock, and its own
Xvfb. That is not decoration: it means a screenshot in a how-to can be
*regenerated* rather than re-staged by hand, and it cannot quietly drift
from a version of the UI nobody is running.

The databases in them regenerate too: `seed_playground.cr` and
`play.cr -- fork` at the repo root build the pair
[Reintegrate a copy](reintegrate-a-copy.md) walks through, and
`regenerate-screenshots.sh` turns that pair back into the images. So a
reader is not looking at a picture of a database they cannot have — they
can open the same file and land on the same frame.

It also means they carry the same caveat every scripted frame does.
`BURL_UI_SCRIPT` dispatches into the action table and never touches
raylib's input pipeline, so these images prove what burl *draws* and say
nothing about whether a key or a click reaches it. That is what the
xdotool pass over the built binary is for, and it is what has found the
showstoppers four releases running.
