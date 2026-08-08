# 0001. Monorepo layout with a flake-parts nix flake

## Status

Accepted — 2026-08-08

## Context

Burl needs three components with very different toolchains: `db` (Postgres
C sources, patched and built by a shell script — see
[`db/README.md`](../../db/README.md)), `backend` (a service talking to
Postgres), and `ui` (a native desktop app). All three need to be developed
together against a consistent, reproducible toolchain, and none of them is
large or independent enough yet to justify its own repo.

## Decision

One repo, one root `flake.nix`, composed with
[flake-parts](https://github.com/hercules-ci/flake-parts). Each component
owns a `<dir>/flake-module.nix` defining its own `devShells.<name>` and (when
it has one) `packages.<name>`. The root flake just imports the three modules
and unions their devShells into `devShells.default` via `inputsFrom`.

Rejected alternatives:

- **Plain single flake.nix, no flake-parts** — fewer moving parts, but every
  new component means editing one growing `outputs` function instead of
  adding a self-contained module. Rejected because we know at least `ui` and
  `backend` are both about to grow.
- **Separate flake.nix per component** — best isolation, but no single
  `nix develop` / `nix flake check` surface, and cross-component wiring
  (e.g. backend depending on a shared db schema package later) gets harder,
  not easier. Rejected — the components are meant to be developed together.

## Consequences

- Adding a fourth component (e.g. a shared schema/migrations package) means
  adding `<dir>/flake-module.nix` and one line in the root `imports` list.
- `nix flake check` / `nix build .#<pkg>` / `nix develop .#<shell>` work from
  the repo root regardless of which component you're touching.
- Everything must be `git add`-ed before nix will see it (flakes only see
  tracked files) — a recurring surprise when scaffolding new files.
