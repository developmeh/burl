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
