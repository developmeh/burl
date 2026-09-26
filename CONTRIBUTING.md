# Contributing to burl

burl lives on [sourcehut](https://sr.ht/~ninjapanzer/burl), not GitHub.
There is no mirror and no pull-request button; contribution here is
email and a mailing list, the way git itself is developed. If that flow
is new to you, [git-send-email.io](https://git-send-email.io) is a
fifteen-minute interactive tutorial and covers everything this document
assumes.

The three addresses that matter:

| What | Where |
|------|-------|
| Source | <https://git.sr.ht/~ninjapanzer/burl> |
| Patches & discussion | [~ninjapanzer/burl-devel@lists.sr.ht](https://lists.sr.ht/~ninjapanzer/burl-devel) |
| Bugs & planned work | <https://todo.sr.ht/~ninjapanzer/burl> |

## Before you write code

Read [`HANDOFF.md`](HANDOFF.md) — it is short, and it is the list of
things that have already cost somebody an afternoon. The README's
[Verifying a change](README.md#verifying-a-change) section explains how
this repo is checked; [`docs/adr/`](docs/adr/) explains why it is shaped
the way it is. If your change contradicts an ADR, the ADR is the thing
to argue with (on the list), not silently route around.

For anything larger than a bugfix, say what you intend on
[burl-devel](https://lists.sr.ht/~ninjapanzer/burl-devel) first, or
check the [tracker](https://todo.sr.ht/~ninjapanzer/burl) for an
existing ticket. Design discussion up front is cheap; a finished patch
built on a rejected premise is not.

## Building and verifying

Nix with flakes is the only supported environment
([README](README.md#quick-start) has the full matrix of dev shells):

    git clone https://git.sr.ht/~ninjapanzer/burl
    cd burl
    nix develop -c just --list    # the runbook
    just check                    # what CI-equivalent green looks like

Run `just check` before sending a patch. It is not a formality — it
enforces traps that pass silently otherwise, the worst being that **nix
builds from git's tracked set**, so a brand-new spec that was never
`git add`ed compiles nowhere and "passes". `just check` refuses on
untracked files for exactly that reason. The other traps (exit codes
read through pipes, golden re-recording, the Xvfb/GLX environment
interaction) are documented in the README and enforced by the same
recipes; trust the recipes over your habits.

`crystal spec` works outside nix only for `raylib-widgets/`. For
`backend/` and `ui/` use `just spec`, which runs them under nix — a
plain checkout is missing the cmark static archives their specs link
against.

## Adding a shard

A new directory with a `shard.yml` in it is not yet part of this repo
as far as the gates are concerned. **Every instrument keeps its own
hand-written list of which shards it looks at, nothing compares those
lists to each other, and nothing compares any of them to what is on
disk.** So a shard is added by putting its name in each of them, and a
list you miss does not fail — it goes quiet, which reads exactly like a
directory with nothing to report.

The measurement below was taken on 2026-09-24 by grepping each shard's
name against every list. Re-run it rather than trusting it; the point of
printing the whole grid instead of a checklist is that you can see which
absences are decisions and which are drift.

| shard | flake | fmt set | fmt cmd | `just` | ameba | lint | arch set | arch find | cov set | cov run | cov floor | docs |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| backend | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| raylib-widgets | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| ui | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — | — | — | ✓ |
| todotxt | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — |
| plantuml | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — | — | — | — |
| burl-otel | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — | — | — | — |
| raylib-compose | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | — | — | — | — |
| pglite-embed | ✓ | — | — | — | — | — | — | — | ✓ | ✓ | ✓ | — |

The `raylib-compose` row was added with the shard (#571, 2026-09-25).
Its fmt and ameba columns were proved by planting a defect, and each
gate named the planted file. Coverage and docs are absent on purpose,
as they are for `burl-otel`: its specs run in `checks.raylib-compose-spec`,
and nothing measures their coverage yet.

Where each column lives:

1. **flake** — an import of the shard's own `flake-module.nix` in
   `flake.nix`.
2. **fmt set** — the fileset in `nix/format/flake-module.nix`.
3. **fmt cmd** — the `crystal tool format --check` argument list in that
   same file. Two places in one file, and they are separate: a fileset
   without an argument ships the source into the sandbox and never looks
   at it.
4. **`just`** — `paths=(…)` in the `format` recipe in `justfile`. This
   is the *fixer*; 2 and 3 are the *detector*. A fixer that skips a
   directory reports "clean after one pass", which is a reassuring
   message rather than an absent one.
5. **ameba** — `Globs` in `.ameba.yml`.
6. **lint** — the fileset in `nix/lint/flake-module.nix`. Adding 5
   without 6 is a **silent no-op**: a glob pointing at a directory the
   sandbox was never given matches nothing and reports success.
7–8. **arch** — **two places, and this said one until it was measured.**
   The fileset in `nix/arch/flake-module.nix`, *and* the `find` at
   `nix/arch/shape-check.sh:56`, which names its five source directories
   one at a time. A shard in one and not the other is silent in both
   directions: absent from the fileset, the `find` matches nothing;
   absent from the `find`, the sandbox carries source that nothing
   walks. (That line's own comment claimed the opposite — "found rather
   than listed" — directly above the list; it is corrected in place.)
   Plus rows in the committed baselines under `nix/arch/store/`, when
   the shard has any violations to record.
9–11. **coverage** — three places in `nix/coverage/flake-module.nix`:
   the fileset, a `measure <shard>` line, and a `floors` entry with a
   percentage and a line count.
12. **docs** — a `cp` and an `<li>` in `nix/docs/flake-module.nix`.
   Note this is the *aggregate site*; a shard may also define its own
   `packages.<shard>-docs` and `checks.<shard>-docs`, and `burl-otel`
   does while being absent from the site.

If anything `require`s the new shard, there are up to four more places,
and which of them apply depends on who requires it rather than on the
shard itself. A leaf shard nobody requires needs none of them:

- the requirer's `shard.yml` (a `path:` dependency);
- `backend/shards.nix` — the vendoring `root`, fileset, `mkdir` and
  `cp`, four lines that travel together;
- `ui/flake-module.nix` — the same four again for a shard `ui/` reaches
  **transitively**, which is how `burl-otel` is reached today;
- `shard.lock`, if the requirer has one.

**Prove each gate saw the shard; do not read the list back.** Plant a
violation the gate exists to catch — an unused variable for ameba, a
misindented line for the formatter — and require the gate to *name your
file*. A gate that stays green over a planted defect has not been
extended, and re-reading the configuration cannot tell you that:
`burl-otel` was added to `.ameba.yml` alone during #563 and the lint
check reported 232 files inspected before and 232 after, 0 failures
both times, with a deliberate `unused = 42` sitting in the tree.

## Sending a patch

Configure once, inside your clone:

    git config sendemail.to "~ninjapanzer/burl-devel@lists.sr.ht"
    git config format.subjectPrefix "PATCH burl"

Then a change is:

    git checkout -b my-fix master
    # hack, commit, `just check`
    git send-email master

Notes on form, none of them exotic:

- One logical change per patch; a series is fine and `git send-email`
  handles it. Use `-v2`, `-v3` for revisions, with a note under the
  `---` line about what changed.
- Commit messages here carry the *why* in prose, and the codebase's
  comment style is unusually discursive — match it. A comment that says
  what the next line does gets dropped in review; a comment that records
  a constraint the code cannot express is the house style.
- If your change addresses a tracker ticket, name it in the commit
  message prose (e.g. "closes the gap #264 describes"). The maintainer
  adds the ticket-closing trailer at merge time — sourcehut's
  integration fires on push to master with the full ticket URL, so a
  bare `#264` in a trailer does nothing and you should not worry about
  the mechanics from your side.
- Expect review as replies on the list. Reply inline, send a v2. This
  is a small project; response times are human-scale.

Bugs go to the [tracker](https://todo.sr.ht/~ninjapanzer/burl), or by
mail to [~ninjapanzer/burl@todo.sr.ht](mailto:~ninjapanzer/burl@todo.sr.ht)
if you would rather not make a sourcehut account.

## What needs doing

The [tracker](https://todo.sr.ht/~ninjapanzer/burl) is the honest
backlog — every open ticket is real, scoped, and unclaimed unless it
says otherwise. Two standing invitations beyond it:

- **A release pipeline.** Every install currently builds from source
  because nothing publishes artifacts; the README says plainly that if
  you want prebuilt binaries, this is the thing to add.
- **Platform reach.** The macOS story works but has rough edges
  (`HANDOFF.md` lists them: attachments shell out to `xdg-open`, config
  lives in XDG rather than `~/Library`). Windows is unexplored.

## Licensing

burl is [MIT licensed](LICENSE). By sending a patch to the list you
agree to license your contribution under the same terms. Work
transcribed from elsewhere needs an entry in
[`THIRD-PARTY-LICENSES.md`](THIRD-PARTY-LICENSES.md) naming where the
license was read and when.
