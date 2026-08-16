# 0013. GL vendor path on non-NixOS, and headless render verification

## Status

Accepted — 2026-08-08.

## Context

[0003](0003-ui-crystal-raylib.md) chose raylib, which means the UI needs a
real OpenGL context. Since the D0 spike, every attempt to actually *run*
the UI in the development sandbox failed at `Raylib.init_window` with:

```
GLFW: Error: 65543 Description: GLX: No GLXFBConfigs returned
```

This was diagnosed as the machine having no GPU access — `/dev/dri/card0`
and `renderD128` are owned by the `video`/`render` groups and the user is
in neither — and recorded that way in `HANDOFF.md`, as a host permission
problem out of scope to fix. The consequence recorded alongside it was
that D2's tree view had been built and unit-tested but **never once seen
rendering**, and that nothing about the UI should be trusted visually
until someone ran it on a real machine.

That diagnosis was wrong, and the cost of it being wrong was an entire UI
track with no visual verification at all.

Two facts settle it:

1. `/dev/dri/card0` and `/dev/dri/renderD128` both carry a POSIX ACL
   entry (`user:<user>:rw-`) granting this user direct access. Group
   membership was never the gate; `getfacl` shows the access that `ls -l`
   does not.
2. On the very same display, the host's own `/usr/bin/glxinfo` reports a
   hardware-accelerated context (Intel Xe, OpenGL 4.6, direct rendering).
   Only *nix-built* binaries see no framebuffer configs.

The real cause is a nix-on-non-NixOS packaging issue. raylib does not link
mesa; on Linux it links libglvnd's `libGL`, which then **dlopens** a
vendor library (`libGLX_mesa.so.0`) at runtime. nixpkgs patches libglvnd
to search `/run/opengl-driver/lib` for that vendor — a path NixOS creates
and no other distribution has. On Ubuntu, nothing is found, mesa is never
loaded at all, GLX enumerates zero framebuffer configs, and raylib
reports the message above.

The failure mode is maximally misleading: it names the framebuffer, which
is a GPU-shaped noun, and it appears identically on a machine with a
perfectly good GPU and on one with none.

## Decision

**Put a GL vendor library on the loader path, per platform, in one
place.** `ui/gl.nix` computes it and both the devShell and the
`packages.burl-ui` wrapper consume it:

- `/run/opengl-driver/lib` first, so on NixOS the system's real driver
  still wins — including proprietary nvidia, which the fallback cannot
  drive.
- nixpkgs' own `mesa` second, as the portable fallback for every other
  Linux. It reaches Intel/AMD hardware through the kernel DRM ABI, which
  is stable across versions, and degrades to llvmpipe software rendering
  where there is no usable GPU.
- Empty on darwin. macOS raylib gets its context from Cocoa/NSOpenGL:
  there is no glvnd, no GLX, and no driver search path to correct.

`wrapProgram --prefix` rather than `--set`, so a user's own
`LD_LIBRARY_PATH` and a NixOS system driver both stay ahead of our
fallback.

**And build a render test harness, rather than promising to look at it by
hand later.** The UI track has D3 (tree editing) and D4 (a text editor
pane) ahead of it — both far more visual than D2 — so the useful artefact
is a harness future widgets plug into, not a one-off smoke test.

`ui.cr` gains two hooks: `BURL_UI_SCREENSHOT` (render N frames, write a
PNG, exit) and `BURL_UI_SCRIPT` (replay a comma-separated action list
first, so a scenario can reach a specific view without a live user).

The actions are dispatched from a single table that the **keyboard
bindings also dispatch through**. This is the design point of the whole
harness: a test that drove the widget through a private back door would
verify a code path no user ever takes. Binding a key and making that
behaviour testable are the same act.

Around that:

- `ui/spec/render/scenarios.tsv` — one line per scenario, `name` and
  script. Fourteen today: tree navigation (D2), editing — create,
  delete, indent, undo, rename (D3) — and the body editor pane, opened
  from two different selections and closed again (D4).
- `ui/spec/render/golden/*.png` — committed reference images.
- `ui/spec/render/harness.sh` — renders each scenario, checks it, and
  writes actual and diff images for anything that fails.

### Three layers, because none subsumes the others

Golden images alone answer "did it change", never "is it right", and
they break wholesale on any rasterisation drift. So verification is
layered:

1. **A render manifest.** `BURL_UI_MANIFEST` makes `ui.cr` emit, for the
   captured frame, every row's text, depth, marker and selection state
   plus the exact rectangles it drew into. This is the scene graph a
   vision model would otherwise have to *infer* from pixels; we own the
   renderer, so it is emitted as ground truth instead. Geometry comes
   from raylib's own `MeasureText`, not a reimplementation of the layout,
   so the manifest cannot disagree with the pixels about where things
   are.
2. **Per-scenario expectations** — `ui/spec/render/expect/*.rules`, a
   line-based DSL (`rows 6`, `selected 2`, `row 2 marker v`) asserted
   against the manifest. Composing a new rule is editing a text file.
3. **Region rules** — `ui/spec/render/rules.cr` takes each rectangle the
   manifest declares and asserts properties of the pixels inside it.

Layer 3 is why this isn't just goldens with extra steps. A manifest
records *intent*: it will happily report `drew "Welcome" at (10,10)`
while the screen shows nothing there — text in the background colour, a
row clipped by its panel, something drawn over it, a font that failed to
rasterise. Those are display failures no structural check can see.
Asserting pixel *properties* over manifest-declared regions catches them
while surviving the font or mesa bump that would invalidate every golden.

The invariants run on every scenario without being restated: each row has
visible ink against its own background (the selected row is checked
against the highlight colour, not the panel colour), no row is a solid
block, every row is inside the tree panel, rows are drawn top to bottom
in index order, exactly one row is selected and its band really is
painted the highlight colour, the pane divider is drawn, the body pane
has real content whenever the editor is open, and nothing is drawn
outside the **declared regions**.

That last one generalises what began as a single panel. The manifest
declares which rectangles the frame was allowed to draw into — `tree`,
`divider`, and `body` when the editor is open — and the rule tests
against their union. A new pane that forgets to declare itself fails,
which is the intended pressure: regions are a claim about the layout,
and the pixels are what audit the claim.

`rules.cr` shares nothing with the UI — no raylib, no raylib-cr
vendoring, no GPU, no display. It inspects a frame from the outside, and
building it as a separate package is what stops it acquiring a dependency
on the code it judges.

Three entry points share it: `checks.burl-ui-render` (hermetic, Linux,
under `nix flake check`), `nix run .#verify-render` (any platform, real
display, auto-Xvfb on Linux when `DISPLAY` is unset — the only way to
cover darwin), and `nix run .#update-render-golden` (re-record).

Goldens are regenerated by an explicit command and reviewed by a human
before being committed. An unreviewed golden asserts only that the
renderer agrees with itself; the scenarios file says so where whoever
adds the next one will read it.

Getting the headless check working needed **two different driver lookups**
satisfied, which is why it looked impossible at first:

| Who | Variable | Dlopens | Symptom when unset |
|-----|----------|---------|--------------------|
| Client (`burl-ui`) | `LD_LIBRARY_PATH` | `libGLX_mesa.so.0` | `GLX: No GLXFBConfigs returned` |
| Server (`Xvfb`) | `LIBGL_DRIVERS_PATH` | `swrast_dri.so` | `GLX: GLX extension not found` |

The second is the nastier one: Xvfb starts successfully and simply does
not advertise the GLX extension, logging nothing about it even at default
verbosity. Its compiled-in DRI path points inside its own store output,
where no drivers live. Xvfb also needs `+iglx`; having no DRI, indirect
GLX is the only path it can offer, and Xorg has defaulted it off since
1.17.

## Consequences

- The UI has been **seen rendering**, on hardware and under llvmpipe. The
  D2 tree view draws its seeded notes at correct depths, with expand
  markers on parents only and the selection highlight on the current row.
  `HANDOFF.md`'s "no actual window was ever visually verified" no longer
  holds, and its "no GPU in this sandbox" gotcha is deleted rather than
  softened, because it is not true.
- Hardware and llvmpipe renders of the same state came out **byte
  identical**. Software rendering is therefore a faithful proxy here, and
  golden comparison is deterministic whether or not CI has a GPU — which
  is what makes exact-pixel goldens viable at all rather than forcing a
  fuzzy threshold. The harness still exposes `FUZZ` and
  `MAX_DIFF_PIXELS`, both tight by default, because a nixpkgs mesa or
  font bump is the plausible source of future drift.

  **Corrected 2026-08-16 (ticket #74).** Byte-identical held for the one
  GPU it was measured on and does not generalise. An Intel Xe here
  renders 256 pixels of every frame differently (39 dB PSNR), among them
  the divider line's bottom endpoint at `{381, 429}` — a pixel further
  right, into the `DIVIDER_GAP` that belongs to no declared region — so
  the "nothing is drawn outside the declared regions" rule failed all 91
  scenarios. Because `softwareGlPreamble` started its Xvfb only when
  `DISPLAY` was empty, this hit both `nix run` entry points while the
  hermetic check stayed green, and a hand-recorded golden silently
  depended on which driver answered. The conclusion above survives with
  a different reason: exact-pixel goldens are viable because all three
  entry points now **pin** llvmpipe (the preamble is unconditional on
  Linux), not because hardware agrees with it.
  `BURL_RENDER_HOST_GL=1 nix run .#verify-render` opts back into the
  host's driver, which is how a divergence like this gets noticed rather
  than merely suffered.
- The harness was **verified to fail**, not just to pass, against three
  deliberately introduced regressions:
  - changing the collapsed-row marker from `>` to `+` failed exactly the
    three scenarios that draw a collapsed parent, leaving the other three
    green;
  - drawing row text in the background colour — the case a purely
    structural check cannot see — failed the ink rules, and did so
    precisely: in the collapsed scenario only row 1 failed, because row 0
    is selected and background-coloured text is still ink against the
    highlight band;
  - a stray rectangle outside the panel was reported with its
    coordinates.

  A suite that has never been seen failing is indistinguishable from one
  that cannot.
- **It has already earned its keep on real work.** Merging this with
  D3/D4 turned up three things nothing else had: raylib's
  `draw_line(380, …)` actually rasterises at x=379, so the declared
  divider region has to span both; raygui's rename box paints its own
  focused colour over the selection band, so the highlight invariant
  needs a case for it; and raygui draws that box's text far smaller than
  the surrounding tree rows — a real visual inconsistency, recorded in
  `golden/renaming.png`, that was simply not observable before.
- The rule checker also found a Crystal trap worth carrying forward: a
  local assigned both inside a block and at method level becomes
  method-scoped, and a closure over it reads a different cell than the
  direct assignment writes. A `ratio` reused for rows and for the
  divider made every row's ink rule read `0.0` while its own failure
  message printed the true value. Same family as the `Proc(Nil)`
  segfault in `EditController` — give closured locals distinct names.
- **A model was considered and rejected for this job.** The question was
  whether a learned model could judge whether parts of the frame are
  correct, so rules could be composed over what should be on screen.
  That is the right shape — it is what the manifest plus region rules
  do — but inference is the wrong way to obtain it here. A model trained
  on this renderer's own output learns its bugs as normal; and the
  regressions that matter are tiny and local (the marker change moved 175
  of 360,000 pixels, scoring 39.96 dB PSNR, comfortably inside the band
  conventionally called imperceptible, while an entirely different tree
  state scores 22 dB). Every perceptual or learned metric is designed to
  be invariant to exactly that magnitude of change. Where a model would
  genuinely earn its place is content burl does not render itself —
  attachment thumbnails, arbitrary user markdown — which is a D5+
  question, not this one. OCR remains the honest answer for glyph-level
  font regressions if the ink-ratio rule ever proves too coarse.
- Running the **unwrapped** binary straight out of `crystal build` still
  fails on non-NixOS Linux, because it has no wrapper and no devShell
  environment. That is why the error message in `ui.cr` now names the
  vendor-library cause and prints the current `LD_LIBRARY_PATH`, instead
  of blaming the GPU as it used to.
- Intel Macs are dropped from `systems`. nixpkgs 26.11 removed
  x86_64-darwin outright, and it fails at *eval* time, so leaving it
  listed takes `nix flake show` and `nix flake check` down with it.
  Restoring it means moving the whole flake to the 26.05 darwin branch —
  a real trade, deliberately not made here. Apple Silicon is unaffected.
- **The darwin render path remains unverified.** `packages.aarch64-darwin.burl-ui`
  evaluates, and raylib-cr does declare the right frameworks
  (Cocoa/IOKit/OpenGL/OpenAL) under `flag?(:darwin)`, but nothing here has
  been built or run on a Mac. `apps.verify-render` is the thing to run
  there first. Note also that raylib-cr hardcodes
  `@[Link(ldflags: "-L/opt/homebrew/lib")]`, so a Homebrew-installed
  raylib on the same machine is a plausible source of a wrong-library
  link.
- A general lesson worth keeping: on non-NixOS Linux, "no GPU" from a
  nix-built binary should be checked against a *host* binary doing the
  same thing before it is believed. The two disagreeing is the signature
  of this class of bug, and it will recur for any other nix-packaged
  program here that wants GL, Vulkan or VA-API.
