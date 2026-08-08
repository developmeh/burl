# 0003. Native desktop UI: Crystal + raylib-cr

## Status

Accepted — 2026-08-08

## Context

Burl's UI needs to reproduce and improve on myBase's core feel: a
tree/outline view of notes, rich resources (images, RTF, arbitrary files)
attached to nodes, and export of the tree to formatted PDF/HTML. It's meant
to be a native, portable desktop app (myBase itself ran off a flash drive),
not a web app.

Options discussed, in order:

1. **Tauri** (Rust core + webview frontend) — best rich-content rendering
   (HTML/CSS for RTF-like content, PDF export via the webview), but a
   two-toolchain build (Rust + JS) and doesn't fit an all-Crystal stack.
2. **egui/iced** (pure Rust immediate-mode GUI) — single toolchain, but
   Rust-only, and rich-text/embedded-file rendering is DIY either way.
3. **Raw Vulkan** — considered for performance, but rejected on its own
   terms: a notes UI is trivial rendering load, so raw Vulkan buys no real
   speed over a GPU-backed toolkit, while costing a hand-built text-shaping
   /layout/hit-testing stack. Also has no usable Crystal bindings, so it
   would have forced Rust back in.
4. **raylib**, specifically [`raylib-cr`](https://github.com/sol-vin/raylib-cr)
   — a thin Crystal FFI binding to raylib (a small C graphics/game library).
   Same performance story as Vulkan for this workload (GPU-backed, nowhere
   near taxed by a notes app), and it has a Crystal binding, so it fits the
   all-Crystal decision in [0002](0002-crystal-for-backend-and-ui.md).

## Decision

UI is Crystal + `raylib-cr`, using its `raylib-cr/raygui` companion for
immediate-mode widgets. `ui/shard.yml` depends on `github: sol-vin/raylib-cr`.

Rendering/widget maturity tradeoff accepted: raylib + raygui is far more
bare-bones than egui — no built-in tree/outline widget, so the outline view
and rich-content rendering (RTF, embedded images, PDF/HTML export) are
hand-built. This was accepted deliberately: "simple" was an explicit goal,
and the all-Crystal consistency outweighs egui's widget head start.

## Consequences / things verified this session

- **nixpkgs has `raylib` (6.0)** and it links fine against `raylib-cr` —
  verified end to end: `shards install` pulls `raylib-cr` from GitHub, and
  `crystal build src/ui.cr` succeeds against nixpkgs' raylib.
- **Gotcha found and fixed:** `raylib-cr`'s own install docs assume you run
  its bundled `rsrc/native/*/install.sh`, which fetches prebuilt static
  raylib binaries outside of nix — not reproducible, not what we want.
  `ui/flake-module.nix` instead points the linker at nixpkgs' `raylib` via
  `LIBRARY_PATH` / `C_INCLUDE_PATH`, and skips the shard's install script
  entirely.
- **Gotcha found and fixed:** the `ui` devShell must be `pkgs.mkShell`, not
  `pkgs.mkShellNoCC`. Without a compiler in the shell, `crystal build`
  fell through to the *host* system's `/usr/bin/cc` → `/usr/bin/ld`, which
  linked nixpkgs' raylib (built against a newer glibc) against the host's
  older glibc and failed with `undefined reference to 'fmod@GLIBC_2.38'`
  and similar. Switching to `pkgs.mkShell` (which pulls in a matching
  gcc-wrapper) fixed it. Worth remembering for `backend/` and `db/` too if
  either shell ever loses its explicit compiler package.
- No `packages.burl-ui` yet (only a devShell) — packaging the `raylib-cr`
  shard dependency reproducibly needs the same shard-vendoring answer noted
  in [0002](0002-crystal-for-backend-and-ui.md)'s consequences.
- Running the actual windowed app wasn't verified this session (no
  display in this environment) — only that it compiles and links.
