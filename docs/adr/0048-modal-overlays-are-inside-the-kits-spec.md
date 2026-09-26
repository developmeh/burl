# 0048. Modal overlays are inside the kit's spec, and each one carries its own placement

## Status

**Proposed — 2026-09-25.** It was written for #571 as the third of its
three ADRs, and measured against master `c43f5ab2`. It depends on
ADR-0046 (a protocol first) and ADR-0047 (a compile-time set, with
geometry computed every frame).

## Context

0004 left open *"whether the modal overlays (context menu, file browser,
settings) are inside the spec or remain escape hatches"*. It noted that
ADR-0018 removed the toolkit two of them used to be drawn by. Today an
overlay is described in **three places**, which nothing but the checks
keeps in agreement. Measured at `c43f5ab2`:

1. **It is drawn** in a fixed order in `App#draw` (`app_draw.cr:315`).
   Floating panels come after all three panes (#474's fix). In-body
   overlays (the link picker, the spell menu, the conflict hover card and
   the line-conflict resolver) come inside the body pane's scissor.
   Popup menus go through `#draw_popup_menu` (`app_draw.cr:1737`).
2. **It is named, for the manifest's `overlay` key**, by
   `#modal_overlay` (`app_draw.cr:1348`), an exhaustive `case @mode`
   with 17 `in` arms and no `else`.
3. **It is declared as a region** in `#layout_regions`
   (`app_regions.cr:117`), under `panel.<mode>` and `panel`
   (ADR-0024 §10).

(2) and (3) must agree, and `ui/region-drawn-check.sh` fails a frame
whose overlay label differs from the panel region it draws: *"names its
overlay ... Two covering panels in one frame, or the wrong one named"*.
That check lists 9 panels by hand. #514 is what the two doors cost when
one was forgotten.

**Placement is not one policy either.** `Overlay::Budget`
(`overlay.cr:89`) places the file menu (`app_file_menu.cr:851`, `:873`)
and settings (`app_settings.cr:951`, `:1039`, `:1180`). The theme editor
is a fixed `THEME_PANEL_Y = 24` (`app_theme_editor.cr:112`, bounds at
`:615`). The context and spell menus clamp by hand against `content_h`
(`app_context_menu.cr:447`, `app_spell_menu.cr:85`). #265 is open on
exactly that split. Five menus (`file_menu`, `context_menu`,
`view_menu`, `section_menu`, `spell_menu`) are overlay labels and NOT
regions (`regions.cr`'s note on the `overlay` key).

## Options

1. **Inside the spec.** An overlay is a kit panel like any other: one
   declaration yields its draw, its region(s), its overlay label and its
   placement. Placement is a method the panel supplies. `Budget#top_for`
   is one implementation, and "the rectangle it has today" is another.
   - *Cost:* every overlay moves into the protocol. The 17 arms of
     `#modal_overlay` and the in-body overlays' scissor membership have
     to be expressible (an overlay says which pane it draws under, if
     any).
   - *Buys:* region, label and draw come from one declaration, so the
     equality region-drawn-check enforces becomes true by construction,
     and its hand list of 9 goes away. #265's split becomes visible as
     named placement policies instead of scattered arithmetic.
   - *Fails:* nothing structural. It is the largest migration of the
     three ADRs, and it is where a golden is most likely to move by
     accident (placement arithmetic).
2. **Escape hatches.** The kit owns the panes and the footer. Overlays
   stay burl code that calls kit hooks to record a region and a label.
   - *Cost:* less to move now.
   - *Buys:* a smaller first slice.
   - *Fails:* the three descriptions stay three, so #514's class of bug
     stays possible and region-drawn-check keeps its hand list. It also
     fails #571's own acceptance criterion: *"the kit can express burl's
     three panes, its footer and its overlays"*.

## Decision

**Option 1: modal overlays are inside the spec, each carrying its own
placement.** The single reason is that #571's acceptance criterion names
the overlays, and one declaration is the only way the region/label
equality stops being a hand-kept pair.

**Placement moves as the rectangle each overlay has today.** A panel
whose bounds are a fixed rectangle keeps that rectangle as its placement
policy. Converting the theme editor or the menus to `Budget` is #265's
change, made separately and measured separately. `Budget#top_for(24, 250)`
is 24 at every window size burl can be, per #265, so it is expected to
move nothing, and that expectation is to be measured, not assumed.

## How it keeps every golden byte-identical

- Each overlay's bounds, draw calls and draw order move unchanged, and
  the in-body overlays stay under the body scissor.
- Per frame, the manifest's `overlay` object and `regions` array must be
  identical before and after, compared over all 506 manifests.
- `diff-pixels.sh` at fuzz 0 against the goldens is the pixel instrument. The harness
  line gates at 1% and cannot witness this.

## What this does not decide

- Whether the five overlay-only menus become regions, which is Decorate
  mode's question: ADR-0024 §10 rules that panels are reached through
  `panels >`.
- #265's placement changes. This ADR makes them possible and does not
  make them.
- The kit's z-order model beyond reproducing today's order.
