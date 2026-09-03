<!--
Archived handoff entry. It was written on the `adr-0023-shaders-local`
branch on 2026-08-24, when that branch merged a master that had moved 237
commits under it; master retired the handoff log on 2026-08-30 and this
entry was never on master, so it is filed here rather than lost. The
standing-facts half lives in [HANDOFF.md](../../HANDOFF.md).

Two numbers in it have since moved and the text is left as written,
because an archive that is edited is not one. The migration step it calls
`#to_v12` is `#to_v13` as of 2026-09-02 -- master shipped ADR-0022's
`dictionary` at 12 while the branch sat, which is the same collision this
entry describes, one lineage later. And the sentinel it says was moved
from 12 to 13 moved again, to 14, for the same reason.
-->

# Handoff — 2026-08-24 (the shader branch comes home, as a merge)

**`adr-0023-shaders-local` is merged into a `master` that had moved 237
commits under it.** One merge commit on the branch, not a rebase, and not
pushed: a human wants to read it before it lands. `backup-shaders-pre-rebase`
tags the pre-merge tip `23e9768` if any of this needs undoing.

Every entry below this one that talks about "the shader merge" as future
work — the `user_version` table, "Two things this leaves for the shader
merge", "the shader work is not here and that is on purpose" — is now
history. They were true when written. What follows is what actually
happened when the two lineages met.

## Why a merge and not the rebase that was asked for

107 of the 135 conflicts are binary goldens. A 42-commit rebase would
have resolved those up to 42 times, and every intermediate commit would
have carried goldens recorded against a lineage that never shipped —
against this repo's own rule that a golden is recorded where it ships and
cannot be copied between lineages. The merge resolves each one once,
takes master's side for all 107, and re-records at the end.

## The migration is the part that was redesigned, not resolved

`Migrate` could not take either side. The branch was `CURRENT_VERSION = 7`
with `if version < 7 && to_v7(conn)`; master is at 11 with every guard a
bare probe, because ADR-0025/#162 ruled that `version < N && !probe`
short-circuits on the number and skips in silence. Those are not two
spellings of one thing — under the branch's guard, a `.burl` any recent
master has opened reads 11, fails `11 < 7`, and ends the migration with
no `shaders` table, no error and no log line. That is #160's failure
landing on the lineage whose stamp is the reason #160 exists.

So the step is **`#to_v12`, guarded by `table?(conn, "shaders")` and
nothing else.** The renumbering is bookkeeping; the reguarding is the
fix. 7 is *not* reclaimed — it is stamped into the two live personal
databases the table further down this file measured, and reusing it would
make two schemas `PRAGMA user_version` cannot tell apart.

`migrate_spec.cr` proves the direction that matters with two new
examples: a file wounded to drop `shaders` and stamped **11** still grows
the table (the realistic case — 11 is what master read all through #195),
and one stamped **13** does too and keeps 13 (the strict case, and the
file the *next* branch cut from here produces).

One knock-on worth knowing: master's #160/#162/#195 examples used **12**
as their "above every number this tree knows about" sentinel, and 12 is
now `CURRENT_VERSION`. They were moved to 13. No step reads the number,
so this changes nothing about what runs; it restores what the examples
were asserting.

## What had to be composed rather than picked

- **`app_manifest.cr`.** The branch moved region emission into
  `app_regions.cr` (#140, ADR-0024 §1); master kept it inline and added
  four more regions (`settings_panel`, `theme_editor`, `conflict_panel`,
  `merge_editor_panel`) plus the `Mode::Tasks` guard on `empty_state`.
  The manifest now calls `frame_regions`, and those five master changes
  moved into `layout_regions` beside `shader_offer`. Both the `shaders`
  object and #205's `settings` object are emitted.
- **`rules.cr` / `settings-open.rules`.** #205's seven `setting` lines
  and the branch's two `settings_shaders`/`settings_shader_button` lines
  both survive; the rule checker carries both getter sets.
- **`app_actions.cr`.** The branch still had `build_actions` inline in
  `app.cr`; master had extracted it. The inline copy was dropped and its
  nine shader/icon-picker entries ported into the extracted table.
  `"save-copy"` was **not** ported — #196 folded it into `"save-as"` on
  purpose.
- **`app_settings.cr`.** The shader-trust row is `SETTINGS_ROW_SHADERS = 7`,
  not 6: #164 slotted the theme picker in at row 2 while this branch sat.
  `SETTINGS_FORM_ROWS` is 8.
- **The context menu has six verbs now.** `Icon...` (#130) and
  `Copy reference` (#154) both landed in it, from opposite branches, and
  both placement arguments still hold.

## One resolution that supersedes a shipped fix, deliberately

`App#handle_tree_click`'s toggle boundary. #208 widened
`TreeHit.marker_column_width` to 26px at depth 0, measured column by
column off a real frame to sit "two pixels short of the label". With
ADR-0023 §4's icon gutter the label starts at **45**, so that number now
stops halfway through the icon cell — right about the old layout, wrong
about this one, and wrong silently. The hit test uses `#title_pen_x`
instead, which is the expression the draw pass itself uses and therefore
cannot drift.

`tree_hit.cr` and `tree_hit_spec.cr` are kept, with a comment saying
their caller moved and why. **They are now dead code**, and whether they
should stay is a decision for whoever next touches #208 rather than
something a merge should make for them.

## ADR-0023 and ADR-0024 still read "Proposed — nothing is built"

Their own Status sections say so, and `checks.burl-adr-status` compares
the table against the file, so `docs/adr/README.md` says Proposed too.
It is false — §1's table, §2's cache, §4's picker, §5's trust and 0024
§1's region namespace are all in this tree. Moving an ADR to Accepted is
a judgement about whether the decision held, so it was left for the
author with a paragraph under the table saying exactly that.

