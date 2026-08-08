# 0002. Crystal for both backend and UI

## Status

Accepted — 2026-08-08

## Context

Burl's backend (talks to Postgres) and UI (native desktop app) were
initially going to be picked independently. The first pass landed on Rust
for the backend and a native-desktop UI (Tauri, then egui/iced were
discussed) for the UI — a reasonable but two-toolchain stack. Rust was
picked mainly for its GUI ecosystem maturity (egui/iced/Tauri), not because
the backend specifically demanded it.

The alternative considered was Crystal: Ruby-like syntax, compiled,
statically typed with inference, packaged in nixpkgs (`crystal`, `shards`).
Crystal's blocker had been its GUI story — no mature widget toolkit
comparable to egui/iced. That blocker went away once `raylib-cr` (Crystal
bindings to raylib, see [0003](0003-ui-crystal-raylib.md)) turned up: raylib
is a plain C library with FFI bindings for many languages, so it works from
Crystal just as well as from Rust.

## Decision

Both `backend/` and `ui/` are Crystal. One language, one toolchain
(`crystal` + `shards`), across the whole application layer — `db/` stays
C/shell (it's PGlite's own PostgreSQL fork, not something to rewrite).

## Consequences

- One `crystal`/`shards` devShell serves both `backend` and `ui`; no
  language-boundary serialization needed between them if they ever share
  code (e.g. a model layer).
- Crystal's nix packaging story is less trodden than Rust's (no
  crane/naersk equivalent). `backend/flake-module.nix` currently packages
  it with a plain `crystal build` `stdenvNoCC.mkDerivation` because it has
  zero shard dependencies yet — once real dependencies land, this needs a
  `shard.lock`-based vendoring step (no established nixpkgs convention for
  this the way `buildGoModule`/`cargoLock` exist; will need investigation).
- Backend web framework (Kemal vs Lucky vs Amber vs raw `HTTP::Server`) is
  still unpicked — out of scope for this ADR.
