# docs/diagrams

The merge-engine diagrams the README embeds: draw.io sources and the
SVGs exported from them, in pairs.

| pair | shows |
|------|-------|
| `tree.{drawio,svg}` | the content-addressed tree — the three object kinds, what each hash covers, and what is deliberately left out |
| `merge-reduction.{drawio,svg}` | how a drain descends only where hashes differ, and the three merge tiers |
| `conflict-resolution.{drawio,svg}` | the `merge_conflicts` queue, the three reachable sides, and the editable three-way resolver |
| `base-selection.{drawio,svg}` | how a drain picks its base, the two gates a stamp must pass, and why the fork pin advances to theirs' drained root |

**The `.drawio` file is the one you edit** — in the draw.io desktop
app, the VS Code extension, or [app.diagrams.net](https://app.diagrams.net).
The SVG is derived output; regenerate it with

    just diagrams

which also strips the ~35KB-per-label PNG fallbacks drawio embeds
(browsers render the real text via foreignObject) and fails loudly if
that strip stops working. The reasoning lives above the recipe in the
root `justfile`. Committing the pair together is what keeps the README
matching the source somebody will later reopen.

These SVGs are **plain exports, not draw.io's single-file "editable
SVG"** — they carry no `content=` attribute, so opening one in draw.io
gets you an image, not the diagram. That is deliberate: with the
`.drawio` committed beside it, the source of truth is unambiguous in
git, and no optimizer or renderer can silently strip an embedded copy
the README depends on. It does mean the two can drift, and `manifest.tsv`
next to them is what closes that: a sha256 of both sides of every pair,
rewritten by `just diagrams` and verified — no drawio, no display
needed — by `just diagrams-check` and by `checks.burl-diagrams-manifest`
in `nix flake check`. Editing a `.drawio` without re-running
`just diagrams` now fails a build instead of waiting to be noticed
([#228](https://todo.sr.ht/~ninjapanzer/burl/228)).

Screenshots do **not** belong here, and hand-drawn diagrams do not
belong in `docs/how-to/img/` — that directory is owned by `just shots`
and holds only regenerated screenshots.
