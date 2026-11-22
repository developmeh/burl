# 0058. The router window is a second target of the `ui/` shard, built on burl-ui's theme and the two widget shards

## Status

**Accepted — 2026-11-21**, by burl-coordinator (ruled option A; the condition to compile the shared files without `App` is met, see Consequences). Drafted by burl-router (lane-router), for plan 1629's slice ROUTER-4a, against master `bdaf25b8`. It decides how the router window is built, not what it looks like: the frames router-1 to router-7 on REVIEW 1633 are already approved, and no option below changes them except option B, which is why B is the one that would go to Paul.

This record is for whoever builds ROUTER-4a and ROUTER-4b, and for whoever later changes `ui/shard.yml`, the render harness or the theme.

## Context and Problem Statement

Plan 1629 ruled (D2) that one machine runs a headless router service and a small window talks to it over a unix socket. [ADR-0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md) §6, amended 2026-11-21, says the window is a separate program that does not link the serve tree: it lists, attaches, detaches and accepts by asking the service over the socket. ROUTER-4 builds that window. It is a second raylib program, and the question is what it is built from.

What exists today, read off the tree at `bdaf25b8`:

- **One target.** `ui/shard.yml` declares one target, `burl-ui`, from `src/ui.cr` (1613 lines). `ui/flake-module.nix` builds it with `crystal build src/ui.cr -o burl-ui --release` (line 1052). `serve_require_spec.cr` already says that a `require` in the entrypoint "would widen every binary this shard builds", so a second binary was expected, but none exists.
- **Theme and fonts live in `ui/src/burl_ui/`, not in a shard.** `theme.cr` (1052 lines), `palette.cr` (846), `chrome.cr` (108) and `fonts.cr` (391) are the user's chosen palette, the draw roles and the fonts. None of them names `App` in code (the `App::` hits are comments). `fonts.cr` requires `settings.cr` (1832 lines), where the user's palette and font choice are stored, and `bundled.cr`.
- **Two widget shards that name no burl code.** `raylib-widgets` (zero dependencies; buttons, line edit, scrollbar, popup menu, tree view, and others) and `raylib-compose` (the panel, surface and action protocols, ADRs 0046 to 0048, with a raylib adapter as the only file that names raylib). `ui/shard.yml` depends on both by `path:`.
- **A render harness keyed to one binary.** `spec/render/harness.sh` takes `BURL_UI` (one binary) and `SCENARIOS` (one `scenarios.tsv`), and compares each scenario's frame to a golden PNG: 1387 goldens and 1387 `.rules` files exist for `burl-ui`. The region checks (`region-drawn-check.sh`, `region-promise-check.sh`, `action-names-check.sh` and others under `ui/`) read `ui/src/burl_ui/`.
- **The serve tree has a door gate.** `ui/spec/serve_require_spec.cr` fails when any file under `ui/src/**` other than `app_serve.cr` requires `burl-backend/burl/serve` or `totp`. A router window that talks over the socket needs only `burl-backend/burl/router/control` (the client) and `router/settings`, which require `socket`, `json`, `Paths` and `migrate` (the base graph `burl-ui` already links), and none of them requires the serve tree.

The question is what the router window shares with `burl-ui` and what it keeps for itself.

## Decision Drivers

- The frames are approved. The window must look like them, in whichever palette the person has chosen, and must not need a person to choose a palette twice.
- ADR-0034 §6: the window must not link the serve tree, and a spec should say so.
- A second program should not copy 2500 lines of theme that then drift.
- The render harness and the 1387 existing goldens must not be disturbed.
- `ui/` is one package: a break in the window should not break `burl-ui`'s build more than a break in any other file of it would.

## Considered Options

### A. A second target in the `ui/` shard, on burl-ui's theme and the two widget shards

`ui/shard.yml` gains `burl-router: main: src/router.cr`. `src/router.cr` and new files `src/burl_ui/router_*.cr` require `theme`, `palette`, `chrome`, `fonts`, `raylib-widgets` and `raylib-compose`, and name no `App`. The flake builds a second binary beside `burl-ui` in the same package.

- **Cost.** A second `crystal build` in the package's build (the compile of the shared files is paid twice). The render harness runs a second time with its own `BURL_UI` binary and a `scenarios.tsv` for the router window, and its own golden and expect directories, so the harness needs one parameter (which binary and which tsv) it does not have today. The checks that read `ui/src/burl_ui/` (region checks, action names) need to know which files belong to which binary. `fonts.cr` pulls `settings.cr` in, so the window links the UI's settings code, 1832 lines it mostly does not use.
- **Buys.** The window follows the person's palette and font by construction, so it looks like burl-ui and the frames. No copy of the theme. One package, one release, one version. `serve_require_spec.cr` already covers it: the router main file passes while it does not require the serve tree.
- **Fails when.** `theme.cr` or `settings.cr` gains a dependency on `App`: then the router binary drags the whole app in, or breaks. A spec that requires the router's files alone (the way `serve_require_spec.cr` reads source) would catch it; it is part of this option.

### B. A new shard, `router-window/`, on the two widget shards only

A separate shard with its own `shard.yml` depending on `raylib-widgets`, `raylib-compose` and `raylib-cr`, and no `burl-ui` code.

- **Cost.** It has no theme, no palette and no fonts, so either a small palette of its own is written or the 2500 lines are copied. A copy drifts the first time a palette is added to `burl-ui`; a small palette means the window does not take the person's chosen palette or fonts. The harness needs the same second-binary parameter as A, and its own checks.
- **Buys.** A hard boundary: it cannot link `burl-ui` code, `settings.cr` or the serve tree, and it builds and tests alone like `raylib-widgets` does.
- **Fails when.** A person with a non-default palette opens the router window and sees another look. **This changes what the window looks like against router-1 to router-7**, so it is a product question and would go to Paul.

### C. A mode of burl-ui, not a second program

`burl-ui --router`, or a panel in the main window, drawn through `App`.

- **Cost.** `burl-ui` already requires the serve tree through `app_serve.cr`, so the router window would run in a binary that links it. That makes ADR-0034 §6's amendment false for the window, and a router window that has to start the whole notebook app, with its migration checks and its handoff logic, to show a list.
- **Buys.** No new target and no harness change: the theme, the harness and the goldens are the ones that exist.
- **Fails when.** Always, against the amendment as written: it would have to be re-amended to say the window links the serve tree.

## Decision Outcome

**Chosen option: A.** The reason that settles it: only A and C keep the window in the person's own palette and fonts with no copy of the theme, and C is ruled out by ADR-0034 §6. B keeps a cleaner boundary and is the better answer if the router window ever ships on its own, but today it either copies 2500 lines or looks different, and the second of those is a change to approved frames.

What ROUTER-4a builds from this:

1. `ui/shard.yml` gets the target `burl-router` (`src/router.cr`). `src/router.cr` requires `burl-backend/burl` (the base graph `burl-ui` already links, which the theme and settings files need), the theme, palette, chrome and fonts files and the two widget shards, plus `burl-backend/burl/router/control` and `router/settings` for the socket client. It requires neither `app.cr` nor `burl-backend/burl/serve` nor `totp`.
2. A spec beside `serve_require_spec.cr` reads the source of `src/router.cr` and every `src/burl_ui/router_*.cr` and fails when one of them reaches `app*.cr`, the serve tree or `totp`.
3. `harness.sh` takes the binary and the scenarios file from the environment as it does now; the flake gets a second render check, `burl-router-render`, with its own `scenarios.tsv`, golden and expect directories under `ui/spec/render/router/`. The existing 1387 goldens are not touched, and a golden of the first slice's list view is recorded from the same renderer (software GL on Xvfb) as the others.
4. The checks that scan `ui/src/burl_ui/` are told which files are the router's, so a name promised by one binary is not read as unpromised by the other.

## Consequences

- The package builds two binaries. `burl-router` shares compiled files with `burl-ui`, so a change to the theme can fail either; the render checks for both run for it.
- Frames router-1 to router-7 stay the reference. ROUTER-4a draws router-1 (nothing attached), router-3 (the list) and router-6 (service down), and ROUTER-4b the attach and detach flows (router-2, router-5), each with a render scenario.
- A later move to option B stays open: the files the router needs are named by the spec in item 2, so it is a list of what to extract.
- Not decided here: how the window finds the service when it is not running and whether it can start it ("Start the service now", router-6); that is ROUTER-4b's, and it runs the same `burl-backend router` command the unit runs ([ADR-0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md) §6, amended).
- Verified, 2026-11-21: `theme.cr`, `palette.cr`, `chrome.cr`, `fonts.cr` and `settings.cr` compile into a program with no `App`. `ui/src/router.cr` requires them with `raylib-widgets/button`, `raylib-compose`, `burl-backend/burl` and `router/control`, and `nix build .#burl-ui` on the desk built it as the package's second binary (`crystal build src/router.cr -o burl-router --release`, exit 0, log `r4a-compile4.log`). Three things that went wrong first and are not in the claim: `raylib-widgets` has no top-level file (require a part, such as `raylib-widgets/button`), the router files alone leave `Identity` undefined (the base graph `burl-backend/burl` is needed, as `burl-ui` has), and two raylib calls were misspelled in the skeleton. Nothing yet shows the window drawing: that is the render scenarios of ROUTER-4a.
