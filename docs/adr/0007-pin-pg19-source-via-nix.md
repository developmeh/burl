# 0007. Pin the PG19 source via nix `fetchgit`, not a git submodule

## Status

Accepted — 2026-08-08

## Context

`db/setup.sh` used to `git clone --filter=blob:none --branch REL_19_BETA2
--single-branch` PostgreSQL straight from GitHub on first run, into the
gitignored `db/build/`. That works, but a branch/tag name is a movable
pointer — nothing pins it to a specific commit — and the fetch happens
outside nix entirely, so it isn't cached or reproducible the way the rest
of the flake is.

The obvious alternative, a git submodule pointing at the Postgres repo, was
considered and rejected: it would make burl's own `git clone` pull in (or
silently not pull in) the entire Postgres tree as part of *this* repo's
history, and submodules aren't fetched by nix flakes without extra
`?submodules=1` configuration burl doesn't otherwise need.

## Decision

`db/flake-module.nix` exposes `packages.pg19-src`, a `pkgs.fetchgit` pinned
to the exact commit `REL_19_BETA2` resolved to at the time
(`7873db5369b967dd53984df34fd800003410d04f`), with `leaveDotGit = true`
since `setup.sh` runs `git apply --3way` and `git checkout` against it.
`setup.sh` now runs `nix build .#pg19-src` and copies the result into
`build/postgres` instead of cloning it itself.

## Consequences / things found and fixed this session

- **Reproducible, nix-cached fetch.** The source is now content-addressed
  by `fetchgit`'s output hash; re-running `setup.sh` on a machine that's
  already built `pg19-src` needs no network access at all.
- **`nix` is now a hard dependency of `db/setup.sh`**, not just a nicety —
  added to its dependency check and to `db/README.md`'s `Requires` line.
- **Gotcha found and fixed:** `fetchgit` strips `.git/index` (it's not
  reproducible — it holds stat/mtime cache), so the copied tree had a real
  `.git` history but an *empty* index. `git apply --3way` failed on every
  file with "does not exist in index" until `setup.sh` runs `git reset -q`
  right after the copy, to rebuild the index from `HEAD`.
- **Gotcha found and fixed:** the initial copy used
  `cp -r --no-preserve=mode,ownership` (to work around the nix store's
  read-only files) but that also stripped the executable bit from
  `configure`, which then failed to apply with "does not match index".
  Fixed by dropping `--no-preserve=mode` — the trailing `chmod -R u+w`
  already makes the tree writable without needing it.
- `setup.sh`'s tcop-file restore steps (`git checkout ... -- <file>`) now
  target `HEAD` instead of `$TAG`, since the copied tree has no
  `REL_19_BETA2` ref locally (only the commit, checked out standalone) —
  `HEAD` is simpler and was always what was meant.
- Verified end to end this session: `--patch-only` applies cleanly, a full
  `server`-mode build succeeds (`postgres (PostgreSQL) 19beta2`), and
  `--demo` reproduces the documented SQL/PGQ findings.
