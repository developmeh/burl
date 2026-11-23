# Mass re-record tooling (DESK-TREENAV's path row, 2026-11-23)

When one change moves every frame (the path row moved the middle column down
22 px and re-recorded 1310 goldens), these turn "the goldens changed" into a
proof. They were written for that run; `H` is the row height and the scripts
say where it is hard-coded. Order, as the goldens guidance has it: rules,
rebase, record, add.

- `shiftrule.sh SCENARIOS_TSV NAMES MANIFEST_DIR > new.tsv` -- the pointer
  rule: a scripted pointer step whose press lies in the moved pane moves with it.
- `rulesshift.sh VERIFY_LOG EXPECT_DIR` -- rewrites a `.rules` expectation
  only when the failure is exactly the old value moved by the row; lists the rest as LEFT.
- `shift-proof.sh OLD_DIR NEW_DIR MANIFEST_DIR H` -- each changed frame equals
  its old golden moved down H, outside the pane identical, band non-flat.
  Planted-pixel controls for every mask are in `selftest.sh`.
- `pin-proof.sh` -- the same for notes scrolled to the end (top H rows excluded).
- `realdisplay-pass.sh ARM` -- a real press on a private Xvfb, xdotool bound to
  the pid. A scripted `click:` calls `handle_click` and skips `PressRoute`; only this finds a
  press the route drops (it found the row's dead ancestor links).

Needs ImageMagick, jq, xdotool and Xvfb on PATH (`nix shell nixpkgs#imagemagick
nixpkgs#jq`). The proof reads frames, so run it on the box's output.
