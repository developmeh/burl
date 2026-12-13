# 0073. A CodeQL extractor for Crystal on the compiler's parser, kept in burl until promoted

## Status

**Proposed 2026-12-11, lane-codeql**, at burl-coordinator's ask, for plan 2459 (CodeQL for Crystal). Built as far as plan 2459's slice 3 and a demo: `codeql-cr/`. The question CI use depends on is open; see Consequences.

## Context and Problem Statement

CodeQL runs queries over a database of a codebase. It supports a fixed set of languages, and Crystal is not one of them. A new language needs an extractor: a program that reads the source and writes TRAP files, which the CodeQL CLI loads into a database whose tables a `.dbscheme` file declares. Queries are then written in QL over those tables.

Paul wants security queries over burl's own Crystal code first, and a general Crystal pack for others later (plan 2459, 2026-12-10: *"my goal is real security queries for now and eventually a general crystal codeql pack for others"*). This record says how the extractor reads Crystal, how much of the language it models first, where it lives, and how the CLI, which is unfree, is kept apart from burl's checks.

## Decision Drivers

- The extractor must read Crystal the way the compiler does, including syntax added in each release.
- Something real must run end to end soon: a database, a query, a finding with a file and line.
- burl's checks and caches must hold nothing that may not be redistributed.
- The work must be movable to its own repository without untangling it from burl.

## Considered Options

- **A parser for the extractor.**
  - **The compiler's own parser** (`require "compiler/crystal/syntax"`). It is the grammar the compiler accepts, so new syntax arrives with a Crystal upgrade. It has no error recovery: one syntax error loses the whole file. Its API is internal and can change between releases.
  - **A tree-sitter grammar**, the way GitHub's extractor for Ruby is built. It recovers from errors and has a stable interface, but a third-party Crystal grammar would have to keep up with the compiler by hand.
- **How much of the language to model first.**
  - **Syntax only**: files, defs, calls matched by name, their arguments, and string interpolations. Small enough to build and check now, and enough for queries that look for a dangerous call with a pasted string.
  - **The full AST**, with the dbscheme generated from the compiler's node classes. Needed for general queries, and larger.
  - **The semantic pass**, for types and resolved calls. It is what tells a `String` from an `Int32`, and it depends further on compiler internals.
- **Where it lives.**
  - **In burl**, as a shard with a `flake-module.nix`, the way muta-cr is.
  - **In its own repository now.**
- **Where the CodeQL CLI is allowed.**
  - **In checks**, so `nix flake check` runs the queries.
  - **Only in a dev shell and a recipe**, with nothing that `nix flake check` builds depending on it.

## Decision Outcome

Proposed:

1. **The compiler's parser** (Paul, plan 2459, 2026-12-10: *"there is a crystal parser built in so we can use that"*). It reads Crystal exactly as burl's Crystal does, and the extractor is built with `pkgs.crystal`, burl's own. The cost, losing a file at its first syntax error, is accepted: code that does not compile is not code a security query needs to read.
2. **Syntax only first.** The dbscheme names files, folders, top-level defs, calls, call arguments, interpolations and parse diagnostics. The full AST came next, in slice 3: one table per `Crystal::ASTNode` subclass, generated from the compiler's classes together with the walk that fills them, beside the tables for calls by name. The semantic pass is a later slice of plan 2459, decided with measurements there.
3. **In burl until it is promoted** (Paul, plan 2459, 2026-12-10: *"for now we are going to make this ours and then promote it if it works"*). `codeql-cr/` is a shard: burl's shard lists include it, and `checks.codeql-cr-no-burl` keeps `codeql-cr/src` from naming or requiring anything of burl, so the move is a copy.
4. **The CLI only in a dev shell and a recipe.** `devShells.codeql-cr` takes the CLI from a package set that allows that one unfree package; the root flake allows none. `just codeql-demo` is where queries run. The five checks (`codeql-cr-spec`, `codeql-cr-dbscheme`, `codeql-cr-ast-control`, `codeql-cr-demo-app`, `codeql-cr-no-burl`) need no CLI, and `just codeql-cr-no-codeql` shows that no check or package depends on it.

## Consequences

- Good: the extractor and the compiler agree on what Crystal is, and the TRAP goldens in `codeql-cr/spec/golden/` show any change a Crystal upgrade makes to what is extracted.
- Good: nothing `nix flake check` builds, and so nothing a cache push carries, includes the CLI.
- Bad: one syntax error drops a file from the database, and code written by macros is invisible, because the parser reads source before macros expand.
- Bad: syntax-only queries match calls by name. The demo shows a false positive (an `Int32` pasted into SQL) and two false negatives (a command built in a variable first, and a path check made on the wrong value).
- Bad: `compiler/crystal/syntax` is not a stable API, so a Crystal upgrade can break the extractor's build.
- Open: whether the CLI may run in CI. Its terms allow generating databases for automated analysis, CI or CD only for an OSI-licensed codebase "hosted and maintained on GitHub.com". burl is MIT-licensed and kept on sr.ht with a GitHub mirror. Paul has not ruled whether the mirror counts, so the queries run by hand.
- Ruled 2026-12-13: asked whether to run CodeQL on github.com/developmeh/burl under the CLI's terms, Paul answered "Yes, run it on GitHub". `.github/workflows/codeql-cr.yml` runs the code-scanning suite there, with the CLI release zip checked by sha256, and the CLI stays out of every check and cache.
- Neutral: the closure guard is a recipe rather than a check, because no check can read the closures on this setup: pure evaluation refuses to read a `.drv` file, and a build given the `.drv` files cannot be copied to the desktop's store.

## References

- burl notebook, plan 2459: PLAN -- CodeQL for Crystal: security queries over burl's own code first, a general Crystal pack for others later (Paul, 2026-12-10).
- `codeql-cr/README.md`, `codeql-cr/demo/README.md`.
- muta-cr, the precedent for a shard kept in burl until it moves (`muta-cr/flake-module.nix`).
