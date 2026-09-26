# 0048. Modal overlays are inside the kit's spec, and each one carries its own placement

## Status

**Accepted — 2026-09-25.** Paul ruled all three of #571's ADRs as
proposed on 2026-09-25, recorded by the coordinator on #571's comments.
This one reads there as *"they are inside the spec, and each one carries
its own placement, moved as the rectangle it has today. #265's Budget
conversion stays a separate change"*. It flips in the first commit of
slice 1 of the plan (burl note 191, *PLAN -- the UI-composition kit*).

**Corrected on 2026-09-25**, after the support seat read it against
`2a773a15`; no option's cost, buys or fails moved. It said
`#modal_overlay` has 17 `in` arms (18, one of them the `nil` arm), and
that `Budget#top_for(24, 250)` "is 24 at every window size burl can be"
and was "to be measured" (false with an offer strip or the drawer at
the minimum window, and outside what the corpus can measure).

It was proposed on 2026-09-25 and written for #571 as the third of its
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
   with 18 `in` arms and no `else`: 17 name a panel, and one answers
   `nil` for the remaining 8 modes. That `nil` arm is part of what makes
   the `case` exhaustive, so the kit has to reproduce the "no overlay"
   answer as well as the 17 names.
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
   - *Cost:* every overlay moves into the protocol. The 18 arms of
     `#modal_overlay` (its `nil` arm included) and the in-body overlays' scissor membership have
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
is 24 at every window size burl can be **with no offer strip up and the
search drawer closed**. It is not 24 everywhere: `top_for` reads
`content_h`, so at the 500x300 minimum it is 2 with the guidance offer
strip up (`content_h` 252) and 0 with the search drawer open, and the
theme editor's fixed `{40, 24, 300, 250}` already overflows the content
area there. The render corpus has no frame in that region -- every
scenario renders at 800x450 (`scenarios.tsv:542`) -- so the named
instrument does not measure it. It is #265's to fix, and nothing here
changes it.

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

## Decided in slice 3

**2026-09-26, lane-571, approved by the coordinator the same day.** A
panel is "inside the spec" when one kit declaration yields its name,
placement, regions, overlay label, draw and update, **whether or not
its drawing has moved into the kit's canvas**. This ADR's stated reason
is that "one declaration is the only way the region/overlay-label
equality stops being a hand-kept pair", and a declaration whose draw
delegates to the host's existing drawer meets that reason. Canvas
drawing is a separate goal: it is #571's third acceptance criterion
("burl-ui renders through the kit"), which belongs to the whole plan
and not to slice 3.

So slice 3 declares eleven panels as `HostPanel`s, whose draw and update
call `App`'s existing methods, beside `HelpPanel`, which draws through
the canvas. The eleven are the file browser, icon picker, settings, theme
editor, conflicts, merge editor, line-conflict resolver, serve, merge
preview, import picker and tracing. `App#open_kit_panel` is the one
place a mode maps to its panel, and `#layout_regions`, `#modal_overlay`,
`#draw` and `#update` all read it, so a region without its label (#514)
cannot be written. The line-conflict resolver is plan slice 4's; it is
declared here with its draw site and body scissor unchanged, so that
`region-drawn-check.sh`'s hand list could go. The five popup menus stay
outside, for slice 4.

Moving each `HostPanel`'s drawing into the canvas is one change per
panel, priced when slice 3 closed, and is not this ADR's to require.

## Decided in slice 4

**2026-09-26, lane-571, on slice 3's reading.** The five popup menus
(file, context, view, section, spell) are `HostPanel`s too, declaring no
region (`Panel#region?` false). They were only ever overlay labels, and
`regions.cr` refuses them a region on purpose. So `App#open_kit_panel`
now answers for every mode with an overlay, and `#modal_overlay` is that
one exhaustive map rather than two.

The two in-body cards -- the link picker (#41) and the write-conflict
hover card (#338) -- cover nothing and are never the overlay. So they
are kit `Surface`s (`HostSurface`), handed the body pane they are
clipped to. The hover card declares `body.conflict_hover` and the link
picker declares nothing, as before.

The kit's z-order is still today's order and nothing more, now five
positions: inside the body scissor before the hover card (the spell
menu, which the card can be up beside), inside it after (the
line-conflict resolver), over both panes, after the CONTEXT column (the
section and view menus, #494, #497), and over the footer (the file
browser). Every overlay stays under the body scissor where it was.
