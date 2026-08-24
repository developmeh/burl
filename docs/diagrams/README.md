# docs/diagrams

The merge-engine diagrams the README embeds: draw.io sources and the
SVGs exported from them, in pairs.

| pair | shows |
|------|-------|
| `tree.{drawio,svg}` | the content-addressed tree — the three object kinds, what each hash covers, and what is deliberately left out |
| `merge-reduction.{drawio,svg}` | how a drain descends only where hashes differ, and the three merge tiers |
| `conflict-resolution.{drawio,svg}` | the `merge_conflicts` queue, the three reachable sides, and the editable three-way resolver |
| `base-selection.{drawio,svg}` | how a drain picks its base, and why the fork pin advances to theirs' drained root |

**The `.drawio` file is the one you edit** — in the draw.io desktop
app, the VS Code extension, or [app.diagrams.net](https://app.diagrams.net).
The SVG is derived output; regenerate it with

    just diagrams

which also strips the ~35KB-per-label PNG fallbacks drawio embeds
(browsers render the real text via foreignObject) and fails loudly if
that strip stops working. The reasoning lives above the recipe in the
root `justfile`. Committing the pair together is what keeps the README
matching the source somebody will later reopen.

Screenshots do **not** belong here, and hand-drawn diagrams do not
belong in `docs/how-to/img/` — that directory is owned by `just shots`
and holds only regenerated screenshots.
