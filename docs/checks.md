# Checks and what they guard

Every check that `just check` runs, with what it protects and what a red
result means. It is for a contributor whose change turned a check red, and
for one adding a check.

## Running one check

`just check` groups its checks into components, such as `ui` and
`repo`, and `just check repo` runs one group. Each component has a
heading and a table further down, from `ui` to `plantuml`.

A red check is named in the output of `just check`. Build it alone, with
its log, while you fix it:

    nix build -L .#checks.x86_64-linux.burl-lint   # a check of any component but plantuml
    nix build -L .#plantumlChecks.plantuml-spec    # a check of the plantuml component
    just check repo                                # every check of one component

Replace `x86_64-linux` with your system on another machine. Nix keeps a
passed check in its store and does not run it again until one of its
inputs changes, so a second build of a green check prints nothing.

## Selftests and controls

`burl-spec-clash` fails when two spec files of one suite define the same
method. `burl-spec-clash-selftest` writes such pairs and fails unless
`burl-spec-clash` reports each one. Without the selftest, a
`burl-spec-clash` that had stopped finding anything would read as green
forever.

Many checks are proven the same way. A check named `-selftest` plants a
fault in what another check reads and fails unless that check reports it.
A row that says "with controls", "with mutants" or "with planted faults"
does it inside the check: a control is an input known to be bad, and a
mutant is a copy of a script with one rule broken. Each must turn the
check red.

A red selftest means the check it tests has gone blind. Fix the check
before trusting any green result from it.

## Adding a check

A new check needs a row in
[`nix/check-components.tsv`](../nix/check-components.tsv), which files it
under a component, and a row in the table under that component's heading
here. `burl-check-components` fails until both exist. It also fails when a
row here names a check the flake no longer has. The same holds for a new
PlantUML check, which is defined under `plantumlChecks`.

## ui

The desktop app, `ui/`, and the performance harness, `perf/`. A scenario
is a scripted state of the app. The render harness starts the real binary
for each scenario, takes one frame, and compares it to the frame recorded
earlier, the scenario's golden. A scenario's `.rules` file states what
must be true of the frame, such as which row is selected.

| Check | Guards | A failure means |
|---|---|---|
| `burl-ui-spec` | The app's logic that needs no display: editing, undo, autosave, layout, markdown, help text. | A spec failed or the spec binary did not compile. |
| `burl-ui-render` | Every render scenario draws through the real binary, matches its golden and passes its `.rules`. Linux only. | A frame changed: `FAIL <name>: N pixel(s) differ from golden`. Either the change is a regression, or the golden needs re-recording. |
| `burl-render-census` | Every scenario name appears on one line of `scenarios.tsv`, every scenario has a non-empty `.rules` file, and no `.rules` file or golden is left without a scenario. | Two lines would render to one golden, a scenario would be compared by pixels alone, or an orphan file would never be compared. |
| `burl-render-harness` | Each refusal of the render harness fires for its own reason: no screenshot, a blank frame, no manifest, no `.rules`, a size mismatch. A selftest, with stub binaries. | The harness would accept a run it should refuse. |
| `burl-diff-pixels-selftest` | The harness's pixel counter: one changed pixel counts as one. | The counter miscounts, so a small regression could read as zero. |
| `burl-golden-compressed` | Every golden PNG under `ui/spec` is stored the way `oxipng -o 4 --strip safe` stores it, fixtures excepted. Its selftest shows the guard red on a raw frame, green on the same frame recompressed with identical pixels, and blind to fixtures. | A golden was recorded or edited without going through `ui/spec/render/golden-compress.sh`, so history keeps the weak compression. Run `bash ui/spec/render/golden-compress.sh compress <the files it names>`. |
| `burl-logged-run` | The wrapper that `just box-goldens` and `just box-render` run the harness in copies its log to the build log while the harness runs, and leaves `$out/log` exactly as the harness wrote it. | A long recording writes nothing until it ends, so burl-route's stall watchdog kills it as a hang. Or `$out/log` changed, which the scripts that read it would misread. |
| `burl-tempdir-check-selftest` | The gate that refuses render output carrying a build's temporary path fires when it should and only then. | That gate went blind or fires on everything. |
| `burl-covered-rule-selftest` | The rule that one region must not be painted over by another catches a frame known to be wrong. | The covered-region rule stopped catching it, or fails a valid frame. |
| `burl-drop-line-rule-selftest` | The drag-target rule for a drop line just past the last drawn row of a scrolled tree. | That arm of the rule regressed. |
| `burl-overlay-rule-selftest` | The rule that an overlay fits inside the content area catches an overlay hanging over the footer. | The overlay rule passes the known-bad frame or fails the corrected one. |
| `burl-selection-rule-selftest` | The rule that exactly one row is selected, including a selection scrolled off screen. | An arm of the selection rule regressed. |
| `burl-region-look-selftest` | The rule that two regions look alike does not pass two blank boxes as a match. | The look rule would accept an empty frame. |
| `burl-region-promises` | The region names the app emits and the list it promises to shaders agree both ways. | A region is emitted but not promised, or promised and never emitted; the log names it and the file. |
| `burl-region-check-selftest` | The two region checks can find a promised region that is not drawn, and the reverse. | A region check stopped detecting, so `burl-region-promises` cannot be trusted. |
| `burl-action-names` | Every action a control or key binding names is one the app defines. | A name is misspelled or its action was removed; clicking that control would raise. |
| `burl-help-keys` | The chords on the `Keys:` line of `burl --help` have rows in the keymap. | `--help` advertises a key that moved or is gone. |
| `burl-merge-input` | The merge editor's Resolution pane stays wired to typed characters, copy, cut and select-all. | One of those wirings was removed or its method renamed. |
| `burl-tree-press` | A press on the tree is dispatched from one place, so a modal overlay keeps swallowing presses on the tree behind it. | A second caller appeared, or the one caller is gone. |
| `burl-gl-primitives` | No raylib line or triangle call is used outside an allowlist. Those draw differently into a texture than into the window. | A new call was added; use an allowlisted primitive, or add the call to the list with its reason. |
| `burl-raygui-state` | Nothing calls `Raygui.disable` or `Raygui.enable`, which the pinned binding maps wrongly. With a selftest fixture. | A call was added; use `set_state`. |
| `burl-unreachable` | No method is unreachable from every binary and every spec without a recorded decision to keep it. | Dead code was added, or a change orphaned a method: `N dead def(s) nobody has ruled on`. |
| `burl-bench-typecheck` | The benchmarks under `ui/bench` still type-check. | A benchmark uses an API that changed. |
| `burl-crash-artifact` | On an unhandled exception the binary writes a crash report and names it on stderr before the stack dump. | The crash handler is not wired. |
| `burl-macos-bundle` | `Info.plist` is well-formed and the `.icns` icon file has a valid header. | The macOS bundle would fail to launch or show a generic icon. |
| `burl-register-desktop` | The Linux launcher's `Exec=` line points at the profile's `bin/`, never a store path. Linux only. | An installed launcher would break at the next upgrade. |
| `burl-install-macos-app` | `nix run .#install-macos-app` copies `burl.app` and `burl router.app` into the directory it is given, `install-router` the router app alone, a second run replaces both and leaves them writable, a foreign `burl router.app` is refused before anything is copied, and Linux is turned away. Run over fake bundles as Darwin through a renamed `uname`. | `nix run .#install-macos-app` leaving out the router app, or copying read-only bundles, or half an install after a refusal. |
| `burl-install-router-linux` | `nix run .#install-router` on Linux writes the router window's desktop entry and burl's icon under the data directory, with `Exec=` at a garbage-collection root and never a store path, and the entry validates. The root-making command is renamed in a copy, and a real-named one that records itself is never called. | A start-menu entry that a garbage collection breaks, or one that points at the package. |
| `burl-desktop-entries` | The package's `burl.desktop` and `burl-router.desktop` are valid and run a bare command name (`Exec=burl %u`, `Exec=burl-router`, TryExec the same) that the package has, never a store path; each names an icon the package ships; the router's is named `burl router` and claims no file type; `apps.burl-router` runs the package's `burl-router`. Linux only. | A menu that keeps launching the old build after a profile upgrade (plan 282, BUG DESKTOPPIN); the router window missing from the launcher, or a launcher that runs nothing. |
| `burl-monitor-clamp` | The first-run window is clamped to the monitor, on several screen sizes under Xvfb. Linux only. | The window can open larger than the screen. |
| `burl-router-render` | The router window draws each scenario of `ui/spec/router-render/` through the real `burl-router` binary and matches its golden, one differing pixel failing it; a control draws the first scenario against the last one's golden and fails if it matches. Linux only. | The router window changed: `FAIL <name>: N pixel(s) differ from the golden`. If the change is meant, record the frames (`run.sh ... record`), look at them beside the frames of REVIEW 1633, and copy them into `ui/spec/router-render/golden/`. |
| `burl-router-presses` | The router window's presses, in the real window on a private Xvfb against a real router: Allow, Reject, Stop, Start and Revoke key (with Cancel, and Stop instead), each judged by what the router then says to a phone's key (`401 unlinked`, `200`, `403 stopped`), with an absence control beside each. Every button is read off the frame the window drew. Linux only. | A press does something other than what the window shows: `FAIL: after Allow: wanted "200" for phone1, got "401 unlinked"`. `nix build .#burl-router-presses-evidence` runs the same pass but exits 0, keeping its log and its `shots/`. |
| `burl-router-presses-selftest` | The same pass against a window whose Allow does nothing must report `FAILURES`, name the phone never accepted, and show the window was driven. Linux only. | The pass stopped noticing a dead Allow: `SELFTEST FAIL: ...` with the mutant run's log. |
| `burl-router-presses-windowdeath` | The same pass with the window killed (SIGKILL) after its first frame must report `FAILURES`, `verdict: died -- killed by signal 9 (KILL)`, the GL driver section, the last 40 lines of the window's log and the last shot, kept in the output. Linux only. | The pass stopped saying why the window died: `SELFTEST FAIL: ...` with the killed run's log. |
| `burl-router-presses-latemap` | The same pass with the window unmapped just before its focus and mapped again 2 s later must still take the focus and draw its list: the focus waits until the window is viewable, as a loaded X server makes it late. Linux only. | The focus raced the map again: `SELFTEST FAIL: ...` with the run's log, which shows `FAIL focus` (BadMatch on X_SetInputFocus). |
| `burl-perf` | The performance harness took every measure it names and kept a frame log. Linux only. | A measure is missing from the summary, so the gate would not judge it. |
| `burl-perf-gate` | No measure is over its budget for this machine in two runs in a row. Linux only. | A real slowdown (`FAIL` rows). A machine with no budgets does not fail this check; `just check` reads its verdict afterwards. |
| `burl-perf-gate-selftest` | The gate's verdicts: PASS, FAIL, FLAKY, WARN, a load skip, no budgets, the re-run. | `perf/gate.sh` gives a wrong verdict on a fixture summary. |
| `burl-perf-ab-selftest` | `perf/ab.sh`, the A/B of the perf harness between two revisions: they take turns, each run is a fresh build with its own stamp, the parts are passed, a busy slot is waited out, a failed build ends it. | An ab.sh that builds one revision twice, reuses a stamp (the store answers and nothing runs), or gives up on a busy slot fails the case that names it. |
| `burl-perf-unjudged-selftest` | `just check`'s reading of the gate's verdict: a machine with no budgets is NOT JUDGED for a contributor and red for a maintainer, and a missing verdict is never a pass. | `perf/unjudged.sh` gives the wrong exit code or line for a stubbed verdict. |
| `burl-perf-complexity-selftest` | The complexity measure stops early when growth is plainly quadratic, and finishes on correct code. | An early stop no longer fires, or fires on every run. |
| `burl-perf-summarize-selftest` | The summary step rejects impossible samples instead of averaging them in. | A negative or absurd timing would reach the gate. |
| `burl-perf-hold-selftest` | The held-key typing step releases its key on every exit path. | A failed run could leave a key held down. |
| `burl-perf-evidence-selftest` | The host-load figure and the slowest-frames list printed beside gate results. | The evidence printed with a verdict is computed wrongly. |
| `burl-perf-window-death-selftest` | `perf/ui.sh frames` against a stub app that kills itself with SIGSEGV on the launch it measures must print a window report: `verdict: died -- killed by signal 11 (SEGV)`, the driver lines and the app's own last words; against an idle live stub it must say `hung`, never `died`. Linux only. | The frames arm stopped saying what became of its window: `FAIL selftest: ...` with both runs' output. |

## backend

The storage engine, the `burl-backend` command and the MCP server,
`backend/`.

| Check | Guards | A failure means |
|---|---|---|
| `burl-backend-spec` | The backend's spec suite. | A spec failed. If the log says the spec binary "is being run from" another directory, nix's build sandbox is off on this machine. |
| `burl-discovery-netns` | Two real `burl-backend serve` processes in private network namespaces find each other, withdraw on exit and report a firewalled port. Linux only. | An arm failed, the number of passing arms is not the count pinned in `backend/flake-module.nix`, or the machine has no unprivileged user namespaces: `REFUSING rather than skipping`. |
| `burl-mcp-openbusy` | `burl-mcp`, started while another process holds the notebook's write lock, waits and answers, or exits 1 with a named reason. Linux only. | The server crashes with a backtrace on a busy notebook: `FAIL <arm>: <reason>`. |
| `burl-mcp-selfupgrade` | A running `burl-mcp` hands its session to a newer installed build: two builds that differ only in their version, swapped by a profile-style symlink on a fixture notebook. The session keeps its pid and every request is answered once. Linux only. | A swap loses or doubles a request, goes down to an older build, or a failed exec stops the server: `FAIL <arm>: <reason>`. |

## mod

The Claude Code mod, `claude-mod/`, and the fleet skill, `claude-skill/`.
The skill ships the mod, so a change to the mod rebuilds the checks of both.

| Check | Guards | A failure means |
|---|---|---|
| `claude-mod` | The mod passes Claude Code's own `plugin validate` and `plugin test`. With a control: a mod with a broken contract must fail validation. | The mod or its marketplace entry would not load. |
| `claude-mod-launcher` | The mod's notebook launcher serves a notebook with no `burl-mcp` on `PATH`, and never starts the server on an empty file. | `FAILED claude-mod-launcher: <reason>`. |
| `claude-mod-mcp-mutants` | The mod's MCP classifier (`hooks/mcp.ts`) keeps its guarantees: the mod's own server is never superseded, the newest server per session and notebook is live, versions compare as numbers. Each is removed in turn by a mutant that must be killed. | `bash mod/tests/mcp-mutants.sh` names a mutant that survived. |
| `claude-mod-publish` | `publish_mod` installs only under the data folder and replaces itself atomically. With planted faults: a run killed part-way must leave the previous copy. | An interrupted publish could leave a broken mod. |
| `claude-skill` | The skill package: the archive unpacks, its copy of the mod matches the repo byte for byte, every script parses and passes shellcheck, and no personal path or host is in it. With planted faults for each. | `FAILED claude-skill: <reason>`. |
| `claude-skill-bash32` | The skill's scripts run under bash 3.2 and BSD tools, as on macOS. With planted GNU-only forms that the sweep must find. | A script uses a bash 4 or GNU-only form. |
| `claude-skill-bootstrap` | `bootstrap.sh --install` sets up a project: the starter notebook's guidance, `.mcp.json`, and the mod. It refuses a missing project before writing anything. | `FAILED claude-skill-bootstrap: <reason>`. |
| `claude-skill-fleet-helpers` | The fleet helpers `fleet-pane`, `fleet-mcp`, `fleet-brief`, `fleet-refresh`, `fleet-status`, `zpane` and `fleet-end`, in a stub world with no real zellij, ps or socket tool, under bash and bash 3.2. Each guarantee is a named check, and each is shown by a mutant that removes it and must be killed. | `FAILED <helper>: <guarantee>`, or a mutant that was not killed. |
| `claude-skill-nonix` | `bootstrap.sh` works from a clone on a machine with no nix, and names the right install line per platform. | `FAILED claude-skill-nonix: <reason>`. |
| `claude-skill-publish` | `publish_skill` installs under the data folder, links from `~/.claude/skills`, and leaves a folder or link it did not make untouched. | A publish could overwrite someone's own skill folder. |
| `claude-skill-zsh` | Every command in the skill's README and step pages pastes cleanly into zsh. With planted bad lines that must fail. | A documented command breaks in zsh, on an unmatched glob or a `#` comment. |

## mutation

The mutation-testing runner, `mutation/`. Its
[README](../mutation/README.md) explains the runner and the release gate.

| Check | Guards | A failure means |
|---|---|---|
| `burl-mutation-selftest` | Every refusal of the mutation gate fires and names itself. The sampler draws the same sites for the same seed and gives backend and ui each their share. It then disables each guard in a copy and requires exactly one named case to go red. | A gate guard is broken: `FAIL <label> exited 0; it must refuse`. |
| `burl-mutation-entry-backend` | The file the runner compiles for each `backend/` mutant still type-checks. | Every backend mutant would be scored as failing to compile, and the run would still exit 0. |
| `burl-mutation-entry-ui` | The same for `ui/`. | The same, for UI mutants. Often a non-spec file was added under `ui/spec`. |
| `muta-cr-spec` | muta-cr's suite, the Crystal mutation tool growing in `muta-cr/`, on burl's Crystal, with the real `crystal` and `kcov`. No example may pend, because its integration examples pend when a tool is missing. Linux only. | A muta-cr regression, or `the summary is not all run and all green`: a tool left the check's inputs. |
| `muta-cr-spec-floor` | The same suite on the Crystal nixpkgs ships, the oldest one `muta-cr/shard.yml` claims. Linux only. | muta-cr used something newer than that Crystal: raise the floor in `shard.yml`, or stop using it. |
| `muta-cr-no-burl` | `muta-cr/src` names nothing of burl: no `Burl::` anywhere, comments included, and no `require` that leaves `muta-cr/`. Two planted violations must each be refused by name. | `muta-cr names burl's namespace` or `leaves muta-cr`: the named line ties muta-cr to burl. |
| `muta-cr-sites-parity` | `muta-cr sites` against the bash runner's site finder (`mutation/mask.awk` and `sites.awk`) on each fixture under `muta-cr/spec/fixtures/sites/`. Every row only one of them lists must be in that directory's `awk-parity.tsv`, naming the awk defect it shows, and every listed row must still differ. A row inside a `macro` definition must be explained as `macro body`, and no other row may be. Over `backend/src` and `ui/src` it prints each site the bash runner lists inside a `macro` definition, which muta-cr leaves unlisted, and its last line counts them. | `the differing rows are not the ones listed`: muta-cr's reading of what is code changed, or the awk did. The rows listed only or found only name the fixture line. `is explained as ..., and inside a macro definition`: a row's explanation and where it is disagree. A `tree:` line is not a failure: it names a site no run will mutate. |
| `muta-cr-sites-landed` | `muta-cr sites --check-landed` over every `.cr` file under `backend/src` and `ui/src`: each listed site applies, and its edit lands on its own line. At least 20,000 sites must be listed. | `do not land on their own line`: the named sites would mutate another line than the one they are scored under. `under the floor`: the listing shrank. A parser refusal names the file. |
| `muta-cr-gate-mutants` | Each guard of muta-cr's release gate (the survivors writer, the chain, `ratchet fresh`, `tag`, `audit` and `compare`) is removed in turn, and exactly the gate examples `muta-cr/spec/gate/mutants.tsv` names must go red. Linux only. | `NOT all as named`: a guard nothing watches, an example that watches more than its row says, or a mutant that did not compile. Each `FAIL` line names the arm. |
| `muta-cr-runner-mutants` | The same for `muta-cr run`: each guard of the runner (the private cache, the clean tree, the spec entry, the deadline, the memory cap, the process group, the run outcome, the crash readings and the streaks) is removed in turn, and then each call the run loop makes to one, with the long run's own guards (the run lock, the rows a run resumes from, the chunk and the disk's free space). Exactly the examples `muta-cr/spec/runner/mutants.tsv` and `muta-cr/spec/run/mutants.tsv` name must go red. Linux only. | `NOT all as named`: as for `muta-cr-gate-mutants`. The line before it names the suite, `runner-mutants` or `run-mutants`. |

## coverage

How much of the code the spec suites run.

| Check | Guards | A failure means |
|---|---|---|
| `burl-coverage` | The spec suites it runs (todotxt, backend, raylib-widgets, pglite-embed) each stay above a percentage floor and a covered-line floor under `kcov`. Linux only. | `below floor`: tests were deleted, or code was added with none. A failing spec, or a suite that prints no summary line, also turns it red, so read that suite's own check first. |
| `burl-coverage-selftest` | `burl-coverage` turns red for a failing or erroring example and for a suite that prints no summary line, when a child outlives the suite and kcov exits with the child's status. Linux only. | A line `FAIL <case>`: a suite that did not pass would leave `burl-coverage` green, or a passing one red. |

## dist

What a release ships: the Linux tarball, `install.sh`, and the macOS app.

| Check | Guards | A failure means |
|---|---|---|
| `burl-dist-linux` | The Linux tarball builds and is portable: nothing in it needs a newer glibc than 2.39, a `/nix/store` path, or a file outside the tree. x86_64 Linux only. | The release cannot be built: `gate: REFUSED -- N problem(s)`. |
| `burl-dist-linux-programs` | The Linux tarball holds all four programs (`burl-ui`, `burl-mcp`, `burl-backend` and the router window `burl-router`), each with a launcher in `bin/` and a binary on the host's loader, and both windows' launchers stop a Wayland-only session before opening one. x86_64 Linux only. | `programs: the tarball has no launcher bin/burl-router` or `libexec/burl/burl-router`: the program was left out of the tree's loop in `nix/dist/flake-module.nix`; or `did not stop a Wayland-only session`: `launcher.sh` only makes the display checks for `burl-ui`. |
| `burl-dist-gate-control` | The portability gate can still refuse: known-bad inputs must each be refused by name. | The gate would pass a tarball that does not run elsewhere. |
| `burl-install-manifest` | An install or upgrade that dies part-way can still be uninstalled and run again, and leaves nothing behind. | An `install.sh` regression; the log names the step. |
| `burl-install-nix` | `install.sh` when it finds Nix: the menu, the cache lines it prints and never writes, the nix profile install, and an uninstall that removes the profile entry and names the lines to delete. Run against stubbed `nix`, `sudo`, `systemctl` and `nixos-rebuild`, each shown to fire where it should and stay silent where it must. | A path of the Nix offer changed; the log names the case. |
| `burl-package-overlap` | The burl package (`packages.default`) holds `burl`, `burl-ui`, `burl-router`, `burl-register-desktop` and `burl-backend`, and a home-manager `home.packages` list of `default`, `burl-mcp` and `burl-backend` builds as one profile with no collision, its `burl-backend` running. With a control: a `burl-backend` that differs must collide. x86_64 Linux only. | `the burl package has no bin/<name>`: a program was dropped from `ui/flake-module.nix`; a buildEnv collision: `bin/burl-backend` in the burl package is no longer the same file as `packages.burl-backend`. A red control means the check can no longer see a collision. |
| `burl-release-version-selftest` | `just release` and `nix/dist/release-version.sh` (plan 282, DEVVERSION), on throwaway repositories with the release's gates stubbed: a `-dev` VERSION is released in a commit of its own that the tag names and master then reads the next `-dev`; a hand-bumped VERSION is tagged as it stands; a gate that refuses after the release commit drops it again, leaving master as it was; a dirty tree, a stale version and a VERSION naming another release are refused with nothing committed; and the drop refuses when HEAD moved past the release commit, when that commit changed more than VERSION, or when the tree holds other work. With two controls: `undo` without its guards and the recipe without its EXIT trap must each fail exactly the examples that guard them. x86_64 Linux only. | `FAIL  <example>`: the recipe or release-version.sh changed what a release does to VERSION or to master; `the unguarded control lacks ...` or `the no-trap control lacks ...`: the selftest can no longer see that protection go. |
| `burl-release-cache-selftest` | What a release pushes to burl.cachix.org for x86_64-linux (plan 282, LINUXCACHE), with no network: `nix/dist/release-cache.installables` names the tag build's two paths and the Linux Nix packages (`default`, `burl-mcp`) and nothing else; `just release` and `.builds/release.yml`'s cache step both take their paths from `nix/dist/release-cache.sh` and name no installable of their own; the script builds one path per installable and refuses, by name, one that builds two or none; and `just release` on a throwaway repository, with nix, cachix and curl stubbed, pushes and reads back all four, and does not tag when one does not read back. With a control: the list without `default` must fail the examples that name it. x86_64 Linux only. | `FAIL  <example>`: a push lost one of the four, or kept a list of its own; `the no-default control lacks ...`: the selftest can no longer see the Linux packages dropped. |
| `burl-version-stamp` | The version split (plan 282, DEVVERSION): `packages.burl-ui`, `burl-backend` and `burl-mcp` are VERSION, plus `+<commit>` (`+dirty` from a tree with uncommitted changes) when VERSION ends in `-dev`; the `legacyPackages.plain-burl-*` builds the checks run are VERSION as written, and their `--version` says so. It reads the stamped versions as strings and never builds a stamped binary. x86_64 Linux only. | `packages.<name> is version ...`: `burlStamp` in `flake.nix` changed shape, or a package stopped taking it; `legacyPackages.plain-<name> is version ...`: a check build now carries the commit and will rebuild on every commit; `--version says ...`: `BURL_VERSION` no longer reaches the binary. |
| `burl-install-purge` | `install.sh --purge` never deletes a notebook, under any spelling of its name, and deletes everything else. | Purge deleted a notebook or kept something it should remove. |
| `burl-mac-dist-selftest` | `just mac-dist` refuses what it should: a builder that is not trusted, a ref that is not one commit, a dirty HEAD, a bad checksum, a binary of the wrong architecture. It prints an upload line only for an annotated release tag that is on origin. `all` builds arm64 then x86_64 of one commit and prints one line for all four files, or none when either build fails. Tested with a stub `nix` and a throwaway repository, no Mac. With a control: a copy with no refusals must pass the happy-path examples and fail the refusal ones. | A `mac-dist` regression; the log names the example. A red control means the selftest can no longer tell a script that guards from one that does not. |
| `burl-cache-darwin-selftest` | `just release`'s darwin push (`nix/dist/cache-darwin.sh`) builds what a Nix user on a Mac substitutes through the Mac builder, copies it with `--no-check-sigs` into a private store, pushes it from there and reads each narinfo back; a Mac that does not answer prints "darwin: NOT pushed" and does not fail the release; any failure after it answered does. Tested with the commands renamed in a copy of the script (`nixX`, `cachixX`, `curlX`) so nothing can reach the real cachix. Four mutants, each killed by a named example: a Mac that fails the release, a copy without `--no-check-sigs`, cachix run over the real store, narinfos not read back. | A change to `cache-darwin.sh`; the log names the example. A mutant that passes means the example no longer tells the script that guards from the one that does not. |
| `burl-release-growth-selftest` | The counts `just release` prints after the tag (`nix/dist/release-growth.pl`, plan 3239): error handling, `App`'s methods and state, how much state its functions reach, and functions with an exact twin, at the new tag beside the one before. Tested on a small throwaway tree where each count goes up and back down, and the script writes nothing. Five mutants, each blinding one count, must each be killed by a named example. The counts are of the text, not a parse, and never stop a release. | A change to `release-growth.pl`; the log names the example. A surviving mutant means an example no longer tests its count. |
| `burl-release-models-selftest` | `just release`'s models gate (`nix/dist/release-models.sh`): the notes must carry a MODELS THAT BUILT THIS RELEASE block equal to one made from the rows `docs/release/models.tsv` gained since the previous tag. It refuses a ledger without its header line, no new rows, a model missing from CONTRIBUTING's "Models that built burl" table, and notes whose block is missing or differs. Tested on throwaway repositories. Five mutants, each removing one refusal, must each be killed by a named example. | A change to `release-models.sh`; the log names the example. A surviving mutant means an example no longer tests its refusal. |
| `burl-macos-relocate` | The scripts that make the macOS app relocatable, tested on Linux against synthetic Mach-O files with planted faults. | A relocation or gate regression. A green result is not evidence the app runs on a Mac. |
| `burl-recipes-unit` | home-manager's `services.burl-recipes` (`nix/recipes-unit/home-module.nix`) evaluates to the recipe timer the CLI installs: the list of notebooks with `~/` expanded and `"set_by": "home-manager"`, a oneshot service that runs the flake's `burl-backend recipes timer run` guarded on that program, with home-manager's XDG folders, and a timer on the 5-minute marks that catches up after sleep. A relative path and macOS each fail their assertion. Evaluation only: it builds no burl-backend. Linux only. | `FAIL <case>: got ..., want ...`: the module no longer declares what the CLI installs, or an assertion was lost. |
| `burl-router-mac-agent` | The macOS router's "Start at login" script writes two well-formed launchd agents (the service, restarting only after a crash; the menu item, in the login session), asks launchctl to boot out a stale one and bootstrap each, leaves nothing behind when launchctl refuses, refuses an app without its helper, and escapes a path with `& < >`, tested on Linux against a stub `launchctl` and a fake HOME. | A change to the agents' keys, to what is asked of launchctl, or to what is left behind. A green result is not evidence launchd loads them: that is ROUTER-9e, on the Mac. |
| `burl-mime-claims` | burl's MIME type claims `*.burl` and no other SQLite file. With a control: the old rule must be seen claiming `other.db`. | `FAIL: burl claims <file>`: a file manager would open another program's database in burl. |
| `burl-android-guards` | The phone app's build, run without the Android engine (libburl.so): every JVM test of the app's Kotlin, R8's shrinking with `classes.dex` held under 512000 bytes, what R8 must keep (the WebView bridge's annotation, the engine's JNI methods, the methods libburl calls by name, and each manifest component's constructor), the launcher icon, and the version, package and label read back from the built APK. x86_64 Linux only. With four planted faults, its `faults` attributes, each shown to fail it: a dex over the limit, a dropped keep rule, a failing test and a wrong versionCode. | The log names the guard: `FAIL:` and a check name for a JVM test; `classes.dex is N bytes, over the 512000`: something pulled kotlin-stdlib back in; `R8 dropped X`: add a keep rule to `android/app/proguard-rules.pro`, or the phone crashes at run time; `the APK says versionCode=...`: the APK's version no longer follows VERSION. |
| `burl-android-engine` | The phone's engine, `libburl.so`, builds: the backend cross-compiled for Android with `-Dwithout_mt`, linked with every C library static. The Kotlin guards above build the APK without it, so a backend change the phone's Crystal build cannot compile (a stdlib type that `-Dwithout_mt` leaves out, say) passed every other check. x86_64 Linux only. It is `packages.burl-android-engine`, not a copy. | The Crystal error is in the log, with the file and line. The usual cause is a constant or method that does not exist under `-Dwithout_mt`: guard it with `flag?(:without_mt)`, as `Serve::Host::KeepAlive` does. |
| `burl-versym-guard` | No shipped binary nears the ELF limit on symbol version definitions, at most 30000. Linux only. | A binary would fail at load with a garbled `undefined symbol` error. |

## repo

Rules about the source tree itself, and the build tooling under `nix/`.
"The build box" is a remote builder the maintainers send heavy builds to,
and "the desktop builder" is a second one. Their checks run on any
machine, because every outside service is stubbed.

| Check | Guards | A failure means |
|---|---|---|
| `burl-format` | Crystal source is laid out as `crystal tool format` lays it out. | A file would be reformatted. Run `just format`, which repeats the formatter until nothing changes. |
| `burl-lint` | No `ameba` finding in the source trees. One finding fails it. | Fix the finding, or add an exemption with its reason to `.ameba.yml`. |
| `burl-shape` | No new source file over 500 non-comment lines, and no new branching method over 60 lines. Files already over are listed in a baseline. | `a source file is under 500 non-comment lines -- N NEW violation(s)`. Split the file or the method. |
| `burl-layering` | The layering rules, such as: the backend never requires the UI or raylib. Existing violations are listed in a baseline. | `N NEW violation(s)` under the rule's name. |
| `burl-seams` | No new field of the app's main object is written from more than one file. Each `class App` says which part of App it belongs to, and a part's state is named only in that part's files. | A change added shared mutable state between two UI files, left a `class App` without its `@[Part(...)]` line, or used a part's state from outside it. The message names the file and line, and what to do. |
| `burl-spec-clash` | No two spec files of one suite define the same method. In the shared spec binary the last one loaded would win. | Move the helper both files use into one file, or rename one. |
| `burl-spec-clash-selftest` | `burl-spec-clash` follows Crystal's rules for when two definitions are the same method. | `burl-spec-clash` would miss a clash or report a false one. |
| `burl-arch-selftest` | The layering, seam, shape and unreachable rules each find a planted violation and stay silent on a clean fixture. | One of those checks went blind. |
| `burl-paired-lists` | Every hand-kept list of shards, in the flake, the justfile and `.ameba.yml`, matches the shard directories on disk. | A new shard is missing from a list, so a recipe or check would skip it. |
| `burl-man-verbs` | `burl-backend(1)` and the `burl-backend` CLI name the same verbs, and each verb the same options. | The log names the verb or option that is in the code and not on the page, or on the page and not in the code. |
| `burl-check-components` | Every flake check is in one component of `nix/check-components.tsv` and has one row on this page, under that component. | The log names the check and what is missing. |
| `burl-check-counts` | The counts table `just check` prints at the end names any check whose log is empty or has no count, and marks the total incomplete. | A check that printed nothing could be folded into a green total. |
| `burl-check-commit` | `just check` names the tree it verified and where each count came from, and `just check-commit` checks the commit, not the working tree, and leaves no worktree behind. | The log names the case, such as a verdict that does not say `dirty` or a worktree left after Ctrl-C. |
| `burl-perf-quiet` | `just check` builds the perf checks first with the builder to themselves (`burl-route quiet`), prints the gate's verdict with the window's start load, and a FAIL there stays red whatever the unquiet build after it does. | A recipe that builds the perf checks beside everything else, lets an unquiet pass clear a quiet FAIL, or prints the verdict without its load fails the case that names it. |
| `burl-tmp-sweep` | `just tmp-sweep` lists a day-old temp dir no process holds and a Crystal cache whose worktree is gone, and deletes nothing; `just worktree-remove` removes a worktree with its cache. | The log names the case, such as a held dir listed or a cache left after its worktree went. |
| `burl-spec-cap` | A spec process that grows past its memory cap, or starts no new example for its time cap, is stopped and named ("stopped by the cap"), and the shards beside it finish (`mkSpecCheck { capMB, capQuiet }`, nix/spec-cap-watch.sh); a Crystal compiler an example runs is not counted. To raise a cap for a suite, change `capMB` or `capQuiet` on its `mkSpecCheck`, or `env { mb = ...; quiet = ...; }` of nix/spec-cap.nix, or `SPEC_CAP_MB` and `SPEC_CAP_QUIET_S` on the render harness in ui/flake-module.nix; raise memory to about three times the measured healthy peak. | A stopped spec says `spec-cap: stopped by the cap: memory 4100 MB, limit 4096 MB; running: <file:line> # <example>`, or `no example finished in 600 s, limit 600 s` (a render scenario: `still running after`), and it is not a crash. In the selftest log, the case is named. |
| `burl-spec-shards` | A sharded spec check (`mkSpecCheck { shards = N; }`, nix/spec-shards.sh) passes only a whole, green suite: a failing example, a shard that dropped examples or died before its summary each fail it, the failing examples are named in its last block, and the shards run at once with their own HOME and TMPDIR. | The log names the case, such as a dropped example that passed or a failing example missing from the last block. |
| `burl-devshell-crystal-cache` | Every dev shell with Crystal in it sets the per-worktree `CRYSTAL_CACHE_DIR` that `just` exports, so a `crystal spec` typed by hand shares `just spec`'s cache; the hook leaves a value already set alone. | The log names the shell without the hook, or the case whose value differs from the justfile's. |
| `burl-adr-status` | The status column of `docs/adr/README.md` agrees with each ADR's own Status section. | `MISMATCH`, `MISSING` or `DUP`, with the file. |
| `burl-handoff-order` | Entries in `HANDOFF.md` and `docs/handoff/` are newest first, each with a valid date. | `OUT OF ORDER <file>:<line>`. |
| `burl-diagrams-manifest` | Each committed diagram SVG was exported from its current `.drawio` source. | `STALE <name>`: run `just diagrams`. |
| `burl-docs` | `crystal docs` builds the API site for the backend, the UI, raylib-widgets and todotxt. It reads Crystal source only. | A compile error that `crystal docs` meets and the specs do not. |
| `burl-docs-markup` | No raw HTML in a doc comment reaches the generated API pages, where a word like `<current>` would vanish. | Put the markup in backticks or an indented code block. |
| `burl-route` | `burl-route` and `burl-boxd`, the Go programs that route builds to a builder, compile and pass `go test`. Linux only. | A compile or test failure under `nix/builders`. |
| `burl-route-mutants` | Every rule in those two programs is held by a test: each one-line mutant in `mutants.txt` must turn a test red, and unmutated controls must stay green. Linux only. | `FAIL: X is not red`: a rule was added or changed with no test that notices. |
| `burl-route-parity` | `burl-route` makes the same routing and refusal decisions as the shell wrapper it replaced. Linux only. | `burl-route run differs from the wrapper`. |
| `burl-route-wake-parity` | `burl-route wake` sends the same wake-up as the wrapper did, byte for byte. Linux only. | The log names the part that differs. |
| `burl-boxd-parity` | `burl-boxd` behaves byte for byte like the three shell scripts it replaces. Linux only. | `FAIL: <part>`. |
| `burl-buildbox-idle` | The build box powers itself off only after 30 idle minutes, tested with a fake clock. | The box could stop under a running build, or never stop. |
| `burl-buildbox-stat` | The build box's status report, and that it fails when its socket is missing. It reports a GPU only when nvidia-smi gives a reading, and never as zeros. With a mutant. | `FAIL: <case>`, or `FAIL: mutant gpuabsent SURVIVED`. |
| `burl-buildbox-orphans` | `just box` reports a cloud instance its state file does not know about. With mutants of `box.sh` that must each go red. | `FAIL: mutant X SURVIVED`: a rule in `box.sh` has no test. |
| `burl-buildbox-types` | `just box up` validates the instance types it is given. With mutants. | `FAIL: mutant X SURVIVED`, or a validation case failed. |
| `burl-buildbox-terminate` | An idle build box is destroyed with its disk, not stopped: the launch template terminates on a shutdown from inside, `up` replaces a gone box, `status` says the box ended itself, and `down` terminates a box the state does not name. With mutants. | `FAIL: mutant X SURVIVED`, or a case failed (`FAIL: launch template`, `FAIL: AC7 ...`). |
| `burl-buildbox-kwike` | The event daemon the build box runs still builds from its pinned source. | The pinned source no longer builds. |
| `burl-buildbox-kwike-trust` | `box.sh` trusts the build box's TLS certificate only when the cloud console shows the same one. Linux only. | A stranger's certificate would be trusted, or the box's refused. |
| `burl-buildbox-stream` | The reader of the build box's event stream keeps its place across restarts and gives up on a dead link after 60 seconds. Linux only. | `FAIL: <case>`. |
| `burl-buildbox-userdata` | The build box's first-boot data stays under the cloud's size limit and evaluates to a working system. With mutants. x86_64 Linux only. | The next `just box up` would fail at boot. |
| `burl-buildbox-boxd-path` | The store path the build box fetches at boot is the current `burl-route` build. x86_64 Linux only. | A change under `nix/builders` moved it: run `just boxd-path` and commit the file. |
| `burl-fleetwatch` | The status line that shows the build box picks the running box over a stopped one. With mutants. | `FAIL: mutant X SURVIVED`, or the line's output changed. |
| `burl-deskbox` | The desktop builder's script: when it accepts a build, asks first, or counts as idle. | `FAIL: <case>`. |
| `burl-deskbox-install` | The desktop builder's installer changes one key and its uninstall restores every file byte for byte. With mutants of the installer. | `FAIL: mutant X SURVIVED`, or an install case failed. |
| `burl-box-spec-narrowing` | `just box-spec FILE` runs exactly that file's examples, and a broken sibling file does not hide them. | The narrowed run covers more or less than the file named. |
| `burl-box-spec-tree` | `just box-spec TREE FILE` accepts a commit, a worktree or another clone as the tree. | `not ok` lines name the case. |
| `burl-box-run-route` | `just box-judge`, `just box-control` and `just box-spec` build where the router sends a box build, the desktop or the AWS box, and refuse only when it sends it nowhere. | A script that gates on `~/.ssh/buildbox.addr` again refuses the desktop arms. |
| `burl-box-list-src` | `just box-judge` and `just box-oracle-cmp` refuse a list entry outside the source directory. | An entry such as `../x.puml` would be read from outside the tree. |
| `burl-box-needs` | `just box-goldens` and `just box-render` ask the router for a builder that carries `burl-render-exact`. | A script that stops setting `BURL_NEEDS` reads `needs=` in the case that names it. |
| `burl-box-store` | `just box-goldens` and `just box-render` build and read their result while the desktop is reserved and the router pins the box's store. | A script that drops `--eval-store auto`, or reads its result only from the local store, fails the reserved arm. |
| `burl-box-mutant` | `just box-mutant` gives every check a verdict and stops a build that hangs or goes silent, on the desk-pinned route too, where no client setting reaches the daemon. | A box-mutant that builds once (a second check left with no verdict), drops the timeout around the client, or drops the silence watch fails the case that names it. |

## shards

The smaller Crystal libraries, called shards: `todotxt/`, `burl-md/`,
`burl-otel/`, `raylib-widgets/`, `raylib-compose/`, `pglite-embed/` and
`codeql-cr/`.

| Check | Guards | A failure means |
|---|---|---|
| `todotxt-spec` | The todo.txt parser's specs. | A spec failed. |
| `todotxt-conformance` | Every spec example `todotxt/CONFORMANCE.md` cites exists. | An example was renamed or deleted and the table still cites it. |
| `todotxt-doc-examples` | Every `# =>` example in the shard's doc comments compiles and gives the value it shows. | A doc comment is now false, or the matcher skipped some examples. |
| `burl-md-spec` | The markdown extensions' specs. | A spec failed. |
| `burl-mount` | `burl-mount` builds, answers `--version` and `--help`, and refuses, before mounting, a folder that is not empty or is a link, a missing notebook and a notebook of another format, which it leaves byte for byte. No mount is made: the sandbox has no `/dev/fuse`. Linux only. | `FAIL <arm>: <reason>`. |
| `burl-mount-unit` | `programs.burl-mount`, the NixOS module and the home-manager one (`burl-mount/nixos-module.nix`, `burl-mount/home-module.nix`): off by default; enabled, the flake's `burl-mount` or a given package is installed, NixOS also gets `programs.fuse.enable`, and macOS fails an assertion. Evaluation only: nothing is built or mounted. Linux only. | `FAIL <case>: got ..., want ...` |
| `burl-mount-wire` | The sizes, offsets and numbers of the FUSE structs in `burl-mount/src/burl_mount/wire.cr` are those of the kernel header of the flake's pin. Linux only. | A diff of the two listings: the line marked `<` is the header's. |
| `burl-mount-spec` | The specs of `burl-mount`. Linux only. | A spec failed. |
| `burl-recipe-spec` | The recipe language's specs, built without SQLite or the backend. | A spec failed, or the library needs a dependency it must not have. |
| `burl-otel-spec` | The OpenTelemetry exporter's specs, and that they ran. | A spec failed, or the run reported no examples. |
| `burl-otel-docs` | `crystal docs` builds for the exporter. | A semantic error the specs did not compile far enough to meet. |
| `raylib-widgets-spec` | The widget library's specs. | A spec failed. |
| `raylib-compose-spec` | The compose protocol's specs. Its raylib adapter is compiled only by the app. | A spec failed. |
| `pglite-embed-spec` | The PGlite spike's file system, tar writer and file format specs. | A spec failed. |
| `codeql-cr-spec` | The CodeQL extractor's specs, on burl's Crystal: TRAP writing, the call walker, the tables generated from the compiler's node classes, the AST walker, the control walker, and the TRAP of every fixture and demo file against its copy in `codeql-cr/spec/golden/`. No example may pend. | A spec failed. A golden that differs is a change to what the extractor writes: rerun with `CODEQL_CR_RECORD=1` only if the change was meant. |
| `codeql-cr-dbscheme` | `codeql-cr/ql/lib/crystal.dbscheme` is what `codeql-cr-extractor dbscheme` prints, byte for byte, and `codeql-cr/ql/lib/Ast.qll` is what `codeql-cr-extractor qll` prints. The tables the extractor writes, read off its TRAP for the fixtures and demo files, agree with the dbscheme by name, by column count and by what each column holds, and every declared table is written. With six planted faults. It does not compile `Ast.qll`, which takes the CodeQL CLI: `just codeql-ast-query` does. | `is not what codeql-cr-extractor dbscheme prints` or `qll prints`: run `just codeql-cr-generate`. `nothing writes it`: add a fixture that has the node or field. `has no table` or `declares N`: change the extractor, then generate. |
| `codeql-cr-ast-control` | Every node of every file under `backend/src`, and of Crystal's standard library, is in the extractor's TRAP with one location row, and per class the nodes are as many, and at the same places, as a second walker counts: the compiler's own `Crystal::Visitor`. Prints the count of each class. With five planted faults. | `the control walker saw N nodes, and the extractor wrote M`: the generated walk and the compiler's visitor differ on the named class in the named file. `did not parse`: the extractor's parser setup refuses a file the compiler takes. |
| `codeql-cr-demo-app` | The toy app in `codeql-cr/demo/app` builds, each planted bug can be exploited, and each safe variant takes the same input as data. A program that does nothing must fail the same assertions. | The demo's claims no longer hold: `codeql-cr/demo/app-check.sh` names the behavior. |
| `codeql-cr-dist` | `codeql-cr/dist/README.md`, which someone with no checkout follows, has a row for every query `packages.codeql-cr-dist` holds and for no other, and every path it names is in that pack. Five planted faults must each be refused by name. It runs none of the README's commands. Linux only. | `readme-check: ...` names the query or the path: a query was added, taken out or renamed without its row, or the README names something the pack lacks. `just codeql-dist-try` runs the README's commands with the CodeQL CLI. |
| `codeql-cr-no-burl` | `codeql-cr/src` names nothing of burl: no `Burl::`, comments included, and no `require` that leaves `codeql-cr/`. Two planted violations must each be refused by name. | `codeql-cr names burl's namespace` or `leaves codeql-cr`: the named line ties the extractor to burl. |
| `codeql-cr-sarif` | The SARIF path agrees with itself across the alert queries, their suite, `codeql-cr/dist/analyze.sh` and `.github/workflows/codeql-cr.yml`: each `.ql` under `codeql-cr/ql/src/security/code-scanning/` is `@kind problem` with an `@id`, a severity, a numeric security severity and the tag `security`; `measured.qls` lists exactly those ids, and `code-scanning.qls`, the suite CI runs, lists only ids of them with no known-false row in their family in `codeql-cr/truth/cases.tsv`, or none; `analyze.sh` names the category `codeql-cr/<tree>`; and the workflow uploads the file `analyze.sh` writes, sets no category of its own, uploads nothing on a pull request, pins every action by commit sha, holds `security-events: write` on the job only, checks the CodeQL CLI zip's sha256 at the version nixpkgs has, and lets no pull request write to Cachix. Twenty planted faults (`codeql-cr/dist/sarif-plants.sh`) must each be refused by name. Then `codeql-cr/dist/analyze-check.sh` runs `analyze.sh` as the workflow calls it, with a stand-in for the CLI that writes a SARIF of 0 and then 2 results, and both runs must finish and print their count. It uses no CodeQL CLI; `just codeql-sarif` and the workflow run the queries. | `sarif-check: ...` names what drifted: a problem query lost its metadata, the suite and the queries disagree, the workflow uploads a file `analyze.sh` does not write, or the workflow lost a pin, a permission rule, the CLI's checksum or the pull-request guard. `the planted ... was not refused`: the check went blind to that fault. `analyze-check: with N result(s) in the SARIF, analyze.sh exited ...`: the script fails after the CLI has written its SARIF, as it would in CI. |

## plantuml

The PlantUML shard, `plantuml/`. "The oracle" is the PlantUML Java jar the
shard is compared against. `nix flake check` leaves these checks out, and
`just check` builds them only when a change touches one of their inputs.

| Check | Guards | A failure means |
|---|---|---|
| `plantuml-spec` | The shard's unit specs and its parser scenarios. | A spec failed; the log is `crystal spec` output. |
| `plantuml-features` | The shape of every `.feature` file: one Feature, a tag line per Scenario, and only steps from the vocabulary in `plantuml/features/README.md`. | A scenario is malformed or uses an undefined step. |
| `plantuml-conformance` | Every citation in `plantuml/CONFORMANCE.md` names a spec example or scenario that exists. | An example was renamed or deleted, or a row claims a behavior and cites nothing. |
| `plantuml-doc-examples` | Every `# =>` example in the shard's doc comments compiles and gives the value it shows. | A doc comment is now false, or the matcher skipped some examples. |
| `plantuml-corpus` | The repo's own sequence diagrams under `docs/design/sequences` still parse with no refused line. | The parser now refuses a line of a real diagram, or a diagram went missing. |
| `plantuml-cli` | The built binary's exit codes and files: 0 for a drawn page, 200 for a refused line, 1 for an unsupported format. | A command-line rule broke. The log ends at the failing command, with no message. |
| `plantuml-pdf` | The binary's PDF: page size, text that reads back, an embedded font, and an error PDF for a refused diagram. | PDF output regressed. The log ends at the failing command. |
| `plantuml-pdf-raster` | The PDF, rasterized, matches the SVG within a fraction of a percent of pixels. With controls: a 1 px shift must fail. | A PDF drawing regressed, or a page reads `BLIND` because the shift passed. |
| `plantuml-png-raster` | The PNG matches the binary's own PDF and a rasterized SVG. With controls: a 1 px shift must fail. | A PNG drawing regressed, or a comparison went blind. |
| `plantuml-oracle` | The committed oracle transcripts and generated tables (font metrics, icons, sprites) still match the pinned jars and fonts. | The shard and the oracle drifted apart, or a committed table is stale; the log is a diff or spec failures. |
| `plantuml-oracle-png` | Pages with combining marks match the oracle's own PNG. With controls: a 1 px shift and a deliberately wrong shard must fail. | The PNG differs from the oracle's, or the page reads `BLIND`. |
| `plantuml-oracle-composite` | Fontconfig still picks the same font faces, the fallback width table is current, and the locale pin holds under a Korean or Japanese locale. | A lock bump moved a font face, the table needs regenerating, or the locale pin broke. |
| `plantuml-oracle-candidate` | The candidate oracle jars are the versions they claim, and comparing two jars can tell them apart. | A wrong jar was pinned, or the jar-against-jar comparison is blind. |
| `plantuml-oracle-selftest` | `plantuml/oracle.sh` stops with nix's own message when the oracle fails to build. | `oracle.sh` hides a build failure behind a later error again. |
| `plantuml-provenance-origin` | The origin column of `provenance.tsv`: a fixture marked as the oracle's is what the jar draws, and one marked as the shard's is not. With controls: it flips one label each way and requires red. | An origin label is wrong. |
| `plantuml-shape` | The shard shapes text as the oracle's JVM does: same glyphs, same positions as HarfBuzz. With a control: shaping with marks off must differ. | Shaping drifted, or the comparison reads `BLIND`. |
| `plantuml-judge` | `judge.sh`, which compares the shard to the oracle page by page, reads an unchanged page as EQ and a page drawn wrong on purpose as DIFF. | The judge is blind or cannot run; the log is a diff against the expected verdicts. |
| `plantuml-judge-controls` | `judge.sh` never reports a broken shard as a clean refusal: stub shards that draw, refuse, crash or cannot start must each get their own verdict. | A crashing shard would be counted as zero pages drawn wrong. |
| `plantuml-judge-selftest` | `judge.sh`'s guards on its own oracle: a jar that draws nothing, or only part of a batch, is an error. | One of those guards regressed. |
| `plantuml-control-selftest` | Every arm of `control.sh`, which compares an old shard to a new one, gives the verdict and exit status it should. | `control.sh` regressed. |
| `plantuml-svgcmp-controls` | The SVG comparer sees links, fonts, paint and geometry: each planted pair must get its named verdict. | The comparer went blind to one kind of difference; the log names the case. |
| `plantuml-box-control` | `just box-control`, which runs `control.sh` in chunks on the build box, gives the same verdicts, tally and exit status as one plain run. | A build-box run would disagree with a local run. |
| `plantuml-heavyslot-pool` | The pool that limits concurrent JVMs runs at most N jobs, exactly N when there is work, and passes each job's exit status through. | The pool hangs, runs unbounded, or loses an exit status. |
