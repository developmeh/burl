# burl

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html) — a
tree/outline-structured personal knowledge base with rich resources (images,
RTF, arbitrary files) attached to nodes, portable storage, and export of the
tree to formatted PDF/HTML. The goal this time is to get the DB design right.

Monorepo, one nix flake:

| Path | What it is | Stack |
|------|-----------|-------|
| `ui/` | Native desktop UI — the thing you install | Crystal + [raylib](https://www.raylib.com/) |
| `backend/` | Storage library over SQLite, plus `burl-mcp` | Crystal |
| `todotxt/` | [todo.txt](https://github.com/todotxt/todo.txt) parser and writer; no dependencies, specs run outside nix, [conformance table](todotxt/CONFORMANCE.md) | Crystal |
| `plantuml/` | [PlantUML](https://plantuml.com/sequence-diagram) sequence-diagram parser; no dependencies, specs run outside nix, [conformance table](plantuml/CONFORMANCE.md) measured against the reference implementation because the format has no spec | Crystal |
| `raylib-widgets/` | Widget toolkit the UI is built from; no dependencies, specs run outside nix | Crystal |
| [`db/`](db/README.md) | PostgreSQL 19 / SQL-PGQ / native-`libpglite` research — demoted, not the shipping path | C (Postgres fork) |
| `pglite-embed/` | Research: genuinely embedded Postgres via PGlite's WASM build — proved out, then superseded on performance | Crystal + [wasmer](https://wasmer.io/) |

`backend/` and `ui/` are working software, not stubs — a tree pane, a
multi-cursor body editor, markdown/rich-text/todo.txt formats, attachments,
wikilinks and export, covered by golden render tests. See
[`HANDOFF.md`](HANDOFF.md) for the standing facts that keep biting, and
[`docs/handoff/`](docs/handoff/) for the archived session log of how
things got here.
Burl's storage engine is **SQLite**,
embedded in-process via `crystal-sqlite3`, with a `.burl` file being a
SQLite database with a derived ZIP "lean tail" appended
([0011](docs/adr/0011-sqlite-lean-tail-polyglot.md)). That decision came
after `pglite-embed/` finished proving out genuinely in-process WASM-hosted
Postgres ([0009](docs/adr/0009-wasm-embedded-postgres.md)) and then hit a
structural performance wall in the wasmer host-call boundary — real,
valuable research, kept in the tree, just not the shipping path. `db/` is a
separate, further-along Postgres research track — a verified rebase of
PGlite's Postgres fork onto 19, its SQL/PGQ findings, and a native-
`libpglite` investigation — kept around as an option, not wired into the
shipping build.

## Where work is tracked

Open work — features, bugs, follow-ups — lives on the sr.ht todo tracker at
[todo.sr.ht/~ninjapanzer/burl](https://todo.sr.ht/~ninjapanzer/burl), driven
with the [`hut`](https://sr.ht/~emersion/hut/) CLI:

    hut todo ticket list -t burl              # what's open
    hut todo ticket show -t burl 3            # one ticket
    hut todo ticket create -t burl            # stdin: subject line, then Markdown body
    hut todo ticket update-status -t burl 3   # resolve / reopen

The split between the three docs, so nothing gets recorded twice:

| Where | What belongs there |
|-------|--------------------|
| the tracker | what is *left to do*, one ticket per landable unit |
| [`HANDOFF.md`](HANDOFF.md) | standing facts — what was measured once, verified facts, gotchas that keep biting |
| [`docs/handoff/`](docs/handoff/) | the archived session log — what *happened* and why, entry by entry |
| [`docs/adr/`](docs/adr/) | decisions with consequences future work has to live with |

Work that is deliberately out of scope stays in `HANDOFF.md`'s archived
log (`docs/handoff/`) rather than
becoming a ticket — an open ticket claims something is pending. Close
tickets as part of the commit that lands them, and reference the ticket
number in the commit message.

## Contributing

burl is [MIT licensed](LICENSE) and developed entirely on sourcehut —
there is no GitHub mirror. Patches go by email to
[~ninjapanzer/burl-devel@lists.sr.ht](https://lists.sr.ht/~ninjapanzer/burl-devel),
bugs to the [tracker](https://todo.sr.ht/~ninjapanzer/burl).
[`CONTRIBUTING.md`](CONTRIBUTING.md) has the setup, the verification
gates a patch is expected to pass, and where to start if the email
workflow is unfamiliar.

## Why decisions were made the way they were

[`docs/adr/`](docs/adr/) holds the architecture decision records — the
monorepo/flake-parts layout, why both backend and UI ended up in Crystal, why
the UI is raylib rather than web-based or Rust-native, the Postgres →
WASM-embedded-Postgres → SQLite storage-engine journey (start at
[0011](docs/adr/0011-sqlite-lean-tail-polyglot.md), the current answer, and
follow its "supersedes" links backward for the full argument), and why graph
traversal uses recursive CTEs instead of SQL/PGQ or a graph-native engine.

[`docs/design/`](docs/design/) holds longer design documents that elaborate on
those decisions — [the UI overview](docs/design/0001-ui-overview.md), which
documents the original myBase interface and translates it into what burl
should build, [UI patterns](docs/design/0003-ui-patterns.md), grounding that
in IA/interaction-design literature with a companion
[HTML mockup](docs/design/mockups.html) drawn only in what raygui can
actually render, and [the schema](docs/design/0002-schema.md). Two
subdirectories there hold PlantUML source that nothing renders:
[`c4/`](docs/design/c4/) for the structural views, and
[`sequences/`](docs/design/sequences/) for who-talks-to-whom over time —
one diagram of a concurrent-write conflict that was actually observed, and
three of the repaint bus and its local socket that are marked PROPOSED
because [0035](docs/adr/0035-activities-are-broadcast-and-repaint-is-a-reaction.md)
and [0036](docs/adr/0036-a-local-socket-announces-a-write.md) are.
That directory's README argues why source-only, and what would change the
answer.

## How reintegration works

A `.burl` leaves the machine it was made on — published as a copy, or
just `cp`'d somewhere — and comes back changed. Draining those changes
back in is the merge engine's job, and these four diagrams are the map
of it. Each is exported from a `.drawio` source sitting next to it in
[`docs/diagrams/`](docs/diagrams/); edit the source and re-export with
`just diagrams` rather than touching the SVG.

Everything merges over a content-addressed tree
([0016](docs/adr/0016-sync-stable-ids-and-content-blocks.md)): notes
and their one-line blocks hash into a merkle forest, with rowids and
timestamps deliberately excluded — so two files whose root hashes match
are known equal after one string comparison, and everything below is
keyed by stable ids rather than by position.

![The content-addressed tree](docs/diagrams/tree.svg)

A drain diffs two such trees and descends **only where hashes differ**
— a subtree whose hash appears on both sides is skipped whole, never
read. What the descent finds is merged in three tiers, and the spine of
the design is that **a conflict never blocks the drain**: where neither
side can win automatically, mine stays in place, theirs is queued, and
the drain completes.

![The merge reduction](docs/diagrams/merge-reduction.svg)

What the drain could not decide lands in the `merge_conflicts` queue
with all three sides of every row still reachable
([0026](docs/adr/0026-merkle-roots-are-named-roots-with-lifecycles.md)),
and the resolver is an editable three-way diff
([0027](docs/adr/0027-the-resolver-becomes-an-editable-three-way-diff.md)).
Neither ready-made answer is bound to Enter — both discard something
somebody wrote — and over MCP reintegration stays read-only.

![Conflict resolution](docs/diagrams/conflict-resolution.svg)

None of that is safe if the drain guesses which snapshot to diff
against, so it never guesses: a stamped copy's first drain starts from
the fork point, later drains from where the last one left off — and a
stamp is a *claim about trees*, checked against the file presenting it
(#224). Bytes that fail that check — a plain `cp` alongside the copy, a
copy of a copy — fall back to the newest tree both files actually name,
rather than being refused.

![Base selection](docs/diagrams/base-selection.svg)

The prose version, with the commands to run:
[Reintegrate a copy](docs/how-to/reintegrate-a-copy.md).

## Installing

The version lives in one place — the root [`VERSION`](VERSION) file, read
by `flake.nix` and threaded into every derivation, and baked into the
binary at compile time, so `burl-ui --version` reports the derivation that
produced it. Releases are tagged `vX.Y.Z` against the commit carrying that
`VERSION`.

**Nix is the only supported install.** There is no `curl | sh` installer and
no prebuilt binary: nothing in this repo publishes release artifacts, so
every install builds from source. That is a deliberate consequence of not
having a release pipeline yet, not a preference — if you want one, that is
the thing to add.

Requires nix with flakes enabled (`experimental-features = nix-command
flakes` in `nix.conf`, or `--extra-experimental-features` per command).

    nix run git+https://git.sr.ht/~ninjapanzer/burl                  # try it
    nix profile install git+https://git.sr.ht/~ninjapanzer/burl      # install it

**If you installed with `nix profile`, run this once** so your desktop
knows what a `.burl` is:

    burl-register-desktop

`nix profile` symlinks the package and runs no activation hooks, so the
type declaration burl ships (`share/mime/packages/burl.xml`) stays a
*source file* — the freedesktop database is compiled out of it by
`update-mime-database`, and nothing runs that. Until it does, a `.burl`
reads as `application/vnd.sqlite3`, exactly as on a machine with burl
not installed at all, and double-clicking one does not open burl
(#520). The script compiles it into `$XDG_DATA_HOME`, then asks your
desktop what a `.burl` is and tells you the answer rather than
reporting success.

Run it by name, from your profile (as above), not by a `/nix/store/...`
path: the launcher it writes points at your profile's `bin/burl`, so it
keeps launching whatever `nix profile upgrade` installed. Run from the
store it registers the file type and refuses the launcher, saying why.

**home-manager users do not need it** — it collects `share/mime` and
compiles the database itself, which is why this was invisible here for
three releases: the machine burl is developed on is the working path.

`packages.default` is `burl-ui`. The other installable of interest is
**`burl-mcp`** ([ADR-0015](docs/adr/0015-mcp-server-and-two-writer-burl.md)) — an MCP server
giving an assistant real tools against a `.burl`, designed to be used while
burl has the same file open:

    nix profile install git+https://git.sr.ht/~ninjapanzer/burl#burl-mcp

Point an MCP client at `burl-mcp /path/to/notes.burl`. The database is
chosen in the client's config; there is deliberately no tool that opens
another file. (`burl_database_create` *makes* one, at a path you name,
and never binds to it — the server keeps serving the database it was
launched with. See
[0015](docs/adr/0015-mcp-server-and-two-writer-burl.md)'s 2026-08-22
amendment for why creating and opening are different questions.)

**This repo checks in no MCP config.** Each person registers `burl-mcp`
with their own client, against the notebook they mean, using the
installed release on `PATH` (a `nix profile install` or home-manager
package built from a release tag). With Claude Code, for your own
notebook:

    claude mcp add burl -s user -- burl-mcp /path/to/your.burl

This repo keeps its own notebook, `burl.burl`, whose worklist and
guidance are read through a **local-scope** server named `burl-burl`.
From the repo root:

    claude mcp add burl-burl -s local -- burl-mcp "$PWD/burl.burl"

To try an MCP tool that is not released yet, build it first and point a
local-scope server at the build:

    nix build .#burl-mcp
    claude mcp add burl-dev -s local -- "$PWD/result/bin/burl-mcp" /path/to/scratch.burl

`result` is a GC root that moves with the next `nix build`, so rebuild
and reconnect (`/mcp`) after changing the server. Do not point a server
at `nix run .#burl-mcp` from a checkout that is changing: `nix run`
builds from whatever the checkout holds, so after any change to the
tree the first connect spends minutes compiling and Claude Code gives
up with `CONNECT_TIMEOUT`. The installed binary answers `initialize` in
about a second.

Reintegration is exposed as **reads only**: `burl_merge_report` says what
draining a published copy would do, `burl_conflict_list` shows the queue
a past drain left, and there is deliberately no tool that performs the
drain or answers a conflict — see
[Reintegrate a copy](docs/how-to/reintegrate-a-copy.md).

The *other* conflict queue — the lines two writers changed at once on
this open file — reads the same way and nothing more:
`burl_write_conflict_list` shows each one with base, mine and theirs,
and no tool here answers one. Without it the only notice of a live write
conflict was a field on the response that caused it, which is gone with
the session that saw it while the mark in the owner's gutter is not
(#365) — see
[Resolve a write conflict](docs/how-to/resolve-a-write-conflict.md).

## Handing a copy to another machine

`burl-backend serve` is burl's only network surface
([ADR-0034](docs/adr/0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md),
#323), and **nothing listens unless you type it**: the desktop app opens
no port and does not contain any of this code, and even the verb binds
`127.0.0.1` until `--bind` names something else.

    burl-backend serve notes.burl --bind=0.0.0.0       # a fingerprint, then a code every 30s
    burl-backend roots http://host:7373 --code=123456  # what trees it names
    burl-backend fetch http://host:7373 mine.burl --code=123456 \
      --fingerprint=SHA256:...                         # the one on the host's screen

An interrupted `fetch` **resumes**: it parks `.mine.burl.part` beside the
destination and continues from there next time, over a Range request.
`--resume=false` throws that away and starts over.

The host prints an **OpenSSH-shaped fingerprint** of a key that lives in
`~/.config/burl/serve_host_key` and outlives the session; the client pins
it in `~/.config/burl/known_hosts`, so a different machine answering on
an address you have used before is refused before anything is downloaded.
`--fingerprint` is what covers the *first* use, which a pin cannot.

What crosses the wire is a **snapshot**, published to a fresh inode the
way `#publish_copy_to` publishes — never the live `.burl`, because a
reader taking thousands of reads of a file being written assembles a
torn copy out of untorn writes
([0017](docs/adr/0017-atomic-publication-not-an-atomic-save.md)). A
**fetch** — everything above, and `related`/`pull` below — writes
nothing at all to the served database.

The copy that arrives is drainable for the same reason any copy is:
**two `.burl` files are reintegrable exactly when their `merkle_roots`
sets intersect, and the newest tree both of them name is the merge
base**. Nothing claims to be home and nothing has to. If the two have
drifted far enough apart that the host has pruned the tree they parted
at, the drain is refused rather than rebased onto a guess — which makes
the checkpoint retention window the thing bounding how long a machine
can be away and still come back.

To reintegrate *from* a host rather than just copy from it:

    burl-backend related notes.burl http://host:7373 --code=123456
    burl-backend pull    notes.burl http://host:7373 theirs.burl --code=123456
    burl-backend merge   notes.burl theirs.burl

`related` asks the host which trees it names and **downloads nothing** —
an unrelated host costs two small requests instead of a snapshot. `pull`
asks the same question first, fetches only if the answer is yes, and then
reports what a merge *would* do. It applies none of it: **no network verb
applies**, so a remote drain needs that third command, which takes a
local file and knows nothing about a host. A conflict it predicts stays
predicted, and one `merge` queues stays unanswered — both answers to a
conflict discard something somebody wrote, which is why burl's resolver
binds `Enter` to neither.

Nothing in the drained `.burl` names the machine it came from, not the
address and not the fingerprint: anything written into a `.burl` is
inherited by every copy of it, so that would be a claim every copy made
about a machine most of them never met. The pin lives in `known_hosts`
instead.

To reintegrate the *other* direction — a device sends its changes
back over the session it already holds, rather than the owner going to
fetch them — `serve` needs a second, explicit opt-in on top of the
code every route above already requires:

    burl-backend serve notes.burl --bind=0.0.0.0 --receive=true

With that flag, `POST /receive` accepts a `.burl` and drains it through
the same engine `merge` uses — `Database#import_from!`, unchanged.
Without it, the route still exists and answers 403; serving read-only
with receiving refused stays a real, reachable configuration and not
something this flag quietly retires. The response reports what the
drain did (an import id, the merged root, how many conflicts queued)
and, deliberately, not which base it used — see
[ADR-0034 §13](docs/adr/0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md#13-a-device-sends-a-burl-back-behind-its-own-opt-in)
for why that field waits on a separate ticket rather than risk naming
the wrong one. A conflict this queues is exactly as unanswered as one
`merge` queues locally: nothing over the wire resolves it, and the
person at this screen still does.

A browser reaches both directions from the same page: sign in at `/`
with the code, and it answers a download link (`GET /burl`, already
reachable by the cookie the code was traded for) beside a form that
posts a `.burl` straight to `POST /receive` — the same size cap and the
same drain, over an ordinary `multipart/form-data` upload rather than a
raw body. That page used to be a read-only copy of every note; it
answers this instead now, on the same reasoning §13 states in full.

Above the download sits *Import into my burl* (#520): following it
opens burl on the device that clicked, which fetches the notebook
itself and asks before merging anything. The link carries a single-use
token minted at the click, spent by that one fetch, and forgotten when
the serve stops — see
[ADR-0034 §14](docs/adr/0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md#14-the-signed-in-page-hands-out-an-import-link-spent-by-one-pull-520).

The bounded claims, because they are the point rather than the small
print: **the channel is not encrypted**, and anyone who can see the
host's screen can fetch the whole database. The fingerprint above stops
an impostor that is not also reading or relaying your traffic — someone
who can do either learns the host key from one honest exchange, and TLS
is the answer to both and is not built. Discovery is not built —
`_burl._tcp` is reserved and the address is typed by hand, which is the
path that keeps working on the guest and enterprise networks where mDNS
is blocked.

## Exporting a copy without the attachment bytes

A `.burl` carries its attachments, which is the point of one portable
file and also how one gets big. `snapshot` writes a whole copy somewhere
else, and `--without-attachments=true` leaves every embedded
attachment's **bytes** behind while keeping its **handle** — the
filename, the mime type, the real size, and a SHA-256 that names the
bytes
([ADR-0037](docs/adr/0037-a-stripped-export-keeps-the-handle-and-leaves-the-bytes.md),
#333):

    burl-backend snapshot notes.burl light.burl --without-attachments=true
    {"source":"notes.burl","snapshot":"light.burl","bytes":230468,
     "attachments":{"attachments":4,"handles":3,"collapsed":0,
                    "bytes_left_behind":43399,"bytes_named":2228000}}

**Nothing is deleted from the source.** This writes a new file — the same
`VACUUM INTO`, hidden temporary and `rename(2)` a published snapshot uses
— and the original is only ever read. The space the dropped bytes free is
reclaimed in the same pass, which is what makes the copy smaller rather
than merely emptier.

An attachment with no bytes is **absent**, which is git-annex's and
git-lfs's word for the same state and is borrowed for the same reason:
the pointer travels, the bytes are fetched on demand, and the digest
verifies the result without trusting its source. burl draws such a row as
`outline.md (1.2 KB absent)`, says so when you click it, draws an inline
image's alt text instead of the picture, and reports
`"presence":"absent"` with the content hash over MCP. It is **light, not
damaged** — and nothing has to read a blob to find that out.

A stripped copy is still **reintegrable**: attachments are outside the
merkle tree, so stripping moves no hash and the light copy names every
root its source names. Take it somewhere, edit it, drain it back.

## Fetching those bytes back

`rehydrate` is the way back
([ADR-0038](docs/adr/0038-re-hydration-is-a-fetch-by-content-hash.md),
#337). A light copy knows every missing attachment's SHA-256, `serve`
answers for one by hash, and the hash is what makes that answer
verifiable — so the host is trusted for **availability and nothing
else**:

    burl-backend absent    light.burl                          # contacts nothing
    burl-backend rehydrate light.burl http://host:7373 --code=123456

`absent` needs no host, no code and no network: what a re-hydration would
cost is knowable from the light copy alone, because the handle is the
half that survived. `rehydrate` asks the host for each of those hashes
and **verifies before anything lands in the database** — bytes that do
not hash to the handle are refused before a write transaction opens, and
the attachment is left exactly as absent as it was. A handle the host
does not have is reported and left alone; ask the next machine.

Three things worth knowing:

- **It is the one network verb that applies**, and that is not a hole in
  the rule above. `pull` stops short of a drain because both answers to a
  conflict discard something somebody wrote. A re-hydration has no two
  answers — the bytes either hash to the handle or they do not — so there
  is nothing to ask a person to choose between, and nothing to overwrite.
- **It needs no shared root.** Relatedness answers "may these be merged",
  which is a question about history; a re-hydration writes none and moves
  no merkle hash, so the light copy is drainable before and after. A
  related host could no more forge a SHA-256 preimage than a stranger.
- **The bytes come back to tier 2** even when they left tier 1. A
  stripped file cannot tell a promoted handle from a native one — that is
  the one-shape property that made absence checkable at all — so the tier
  they left from is not a fact it holds. The content is identical and the
  hash proves it; the original still has the file it always had.

And **nothing is written to the host**: a by-hash fetch is a read, like
the other three routes, and the served `.burl` hashes identically before
and after.

Pin a release rather than tracking `master`:

    nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl?ref=refs/tags/v1.5.0'

**The full `refs/tags/` path is required** — nix's git fetcher prepends
`refs/heads/` to any `ref` that doesn't already start with `refs/`, so
the shorter `?ref=v1.5.0` fails with `couldn't find remote ref
refs/heads/v1.5.0`, having looked for a branch by that name.

**And the quotes are not decoration**: `?` is a glob character, and zsh —
a Mac's default shell — errors on a glob matching nothing, so the
unquoted form dies with `zsh: no matches found:` before nix runs at all.
bash expands nothing here and works either way.

For home-manager, add the flake as an input and take `packages.default`
(it is `burl-ui`, and carries `meta.mainProgram`, so `lib.getExe` works):

    # flake.nix
    inputs.burl.url = "git+https://git.sr.ht/~ninjapanzer/burl?ref=refs/tags/v1.5.0";
    inputs.burl.inputs.nixpkgs.follows = "nixpkgs";

    # home.nix — `burl` passed through as a specialArg / module argument
    home.packages = [ burl.packages.${pkgs.system}.default ];

### macOS

`meta.platforms` claims `aarch64-darwin` (Intel Macs are out — see the
note at the top of `flake.nix`), and on darwin the package builds a real
application bundle: `$out/Applications/burl.app`, with `Contents/Info.plist`,
a 1024px-capable `burl.icns`, and the binary at `Contents/MacOS/burl`.
`$out/bin/burl-ui` and `$out/bin/burl` are symlinks into it, so a terminal
launch is the *same* bundled app — with burl's name and icon in the Dock,
and a window that takes focus on the first click.

Installing it is **two commands**, and the second one is the one people
miss:

    nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl'
    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#install-macos-app'

The quotes are habit rather than necessity *here* — a `#` opens a comment
only at the start of a word, so this pair survives unquoted in both bash
and zsh. They stop being optional the moment you pin a release, for the
`?`-is-a-glob reason above.

The first command installs a working `burl-ui` on your `PATH` and puts
the bundle at `~/.nix-profile/Applications/burl.app` — a profile
symlinks every top-level directory of an output, so it really is there:

    ls ~/.nix-profile/Applications

**But Finder, Spotlight and the Dock do not look in `~/.nix-profile`.**
Nothing appears in Launchpad or in `/Applications`, and an install that
stops after the first command reads as "CLI only" even though the app
was built and is on disk. The second command is what puts it somewhere
macOS looks; it defaults to `/Applications` and takes a destination if
that is not writable or you would rather keep it per-user:

    nix run 'git+https://git.sr.ht/~ninjapanzer/burl#install-macos-app' -- ~/Applications

From a checkout, `.#install-macos-app` is the same thing and needs no
quoting.

It copies rather than symlinks on purpose: macOS reads a bundle as a unit,
so a symlink into `/nix/store` would make the app's identity the store
path and every rebuild would register as a *different* application. The
cost is that upgrading means running `install-macos-app` again.

(If you manage your Mac with nix-darwin or home-manager, both have their
own mechanism for surfacing a profile's applications where Finder can see
them; consult their options rather than this README, which has already
been wrong about this once.)

**UNVERIFIED ON macOS** (#111 under #520): double-clicking a `.burl` in
Finder, dropping one on the Dock icon, and clicking a `burl://` link are
now claimed by the bundle and should reach burl. macOS delivers these to
a bundled app as Apple Events, never as `argv`, and the delegate is
GLFW's inside raylib, which implements no `application:openFiles:` or
`application:openURLs:`; burl now adds both to that delegate at startup
(`ui/src/burl_ui/mac_open.cr`). It was written and cross-compiled on
Linux and has not been run on a Mac. If a double-click opens burl on an
**empty** notebook, the install failed -- burl says so on stderr -- and
`☰ > Open database` or `burl file.burl` still work. What still doesn't
work on macOS is listed in
`HANDOFF.md`'s Platform-reach section (attachments shell out to `xdg-open`, and the config dir is
XDG rather than `~/Library`).

## Quick start

    nix develop                 # everything: db build deps + crystal + shards + raylib + wasmer
    nix develop .#db            # just the PG19/PGlite build toolchain
    nix develop .#backend       # just crystal + shards + postgresql
    nix develop .#ui            # crystal + shards + raylib, linker pointed at nixpkgs raylib
    nix develop .#pglite-embed  # crystal + shards + wasmer + wabt

    nix build .#burl-backend         # the storage library's binary
    nix build .#burl-mcp             # the MCP server (ADR-0015); see burl-mcp above for testing it
    nix run .#pglite-embed-spike     # instantiates the real pglite.wasm — see ADR-0009

    cd db && ./setup.sh --demo   # PG19 + SQL/PGQ demo — see db/README.md

## Verifying a change

The runbook is a `justfile` (#199), because the traps at the bottom of
this section are the kind a paragraph cannot enforce. `just` is in the
default dev shell, and every recipe works without taking that shell:

    nix develop -c just --list           # what there is
    nix shell nixpkgs#just -c just check # or skip the shell entirely

    just check      # refuse on untracked files, flake check, print the counts
    just spec       # the local Crystal loop -- one shard or all three
    just format     # crystal tool format to a fixed point -- twice if it takes twice
    just lint       # ameba, seconds -- `just spec` does not lint at all
    just format-check  # ask whether it is formatted; `just format` fixes
    just ui         # nix build .#burl-ui --out-link result-ui
    just render     # verify the render goldens here; never writes them
    just goldens    # re-record them (destructive), then say what moved
    just play       # seed the playground pair, diverged and not yet drained
    just scenarios  # the named reintegration scenarios, files left behind
    just diagrams   # re-export docs/diagrams/*.svg from their .drawio sources
    just shots      # regenerate docs/how-to/img/

Underneath, for when you want one of them on its own:

    nix flake check             # every suite, the golden renders, the macOS bundle
    nix build .#burl-ui         # links against raylib/raygui

`crystal spec` runs outside nix in milliseconds for `todotxt/`, `plantuml/` and
`raylib-widgets/`, which have no dependencies at all. **`backend/` and
`ui/` no longer do** —
both depend on the `cmark` shard, whose `postinstall` git-clones and
cmake-builds cmark-gfm, so a plain checkout's `lib/cmark/ext/*.a` is
missing and `require "cmark"` fails. Run those two under nix.

The checks are `burl-backend-spec`, `burl-ui-spec`, `raylib-widgets-spec`,
`todotxt-spec`, `todotxt-conformance`, `todotxt-doc-examples`,
`plantuml-spec`, `plantuml-conformance`, `plantuml-doc-examples`,
`plantuml-corpus`, `plantuml-features`,
`pglite-embed-spec`, `burl-ui-render` and `burl-macos-bundle` — the last
one xmllints the bundle's `Info.plist` and asserts the `.icns` container's
header length matches the file, on whatever system runs the check. Both of
those files are only read by macOS and both fail silently there, so
checking them from Linux is the whole point.

Two of them are about the source rather than about behaviour, and they
are the two that fail on things no spec would notice. `burl-format`
(#303) is `crystal tool format --check`, and when it fails it says one
more thing than the formatter does: **run the formatter again** (#310).
`crystal tool format` is not idempotent on crystal 1.19.1 — a
multi-paragraph comment directly above a def-level `rescue` settles on a
layout with two blank lines there, and one pass only ever adds one — so
a tree you have just formatted can still fail this, which reads exactly
like a stale `result` or a version mismatch and is neither.
`just format` runs to that fixed point and refuses if a third pass is
ever needed; the check itself stays a single `--check` on the committed
tree, because one that reformatted in order to decide whether
reformatting was needed could never fail. `burl-lint` (#304) is `ameba`,
and it **fails on a single finding** rather than reporting a count —
which is only possible because the backlog is zero, and it is zero
because every rule that had to be turned off to get there carries the
argument for itself in [`.ameba.yml`](.ameba.yml). Four methods carry an
inline `# ameba:disable Metrics/CyclomaticComplexity` with the reason at
the site. If you are adding a rule or an exemption, that file is where
the reasoning goes; a bare list of disabled rules is one nobody can
re-litigate.

`burl-coverage` (Linux only) runs the four display-free suites under
`kcov` and **fails below a per-suite floor** — a percentage nothing
gates on is decoration, and this repo has found that same mistake three
times already (#205, #290, #194). `ui/` is deliberately not in it: its
specs need the Xvfb-and-GL path #233's flakiness lives on, and it is
tested by 241 render scenarios as well as its examples, which kcov
cannot see. Read the number last, not first — it says which lines ran,
not that anything asserted about them, and
`nix/coverage/flake-module.nix` measures how much a Crystal percentage
can hide.

Three traps worth knowing before you spend an afternoon on one. All three
are what the recipes above exist to enforce; the reasoning behind each is
in `justfile` next to the code that acts on it.

- **`git add` before `nix flake check`.** Nix builds this flake from
  git's tracked set. Edits to a tracked file are picked up from the
  working tree, which is what makes this feel safe — but a brand new
  spec compiles nowhere and a brand new golden is never compared, and
  the check passes anyway. `just check` refuses and prints the list.
- **Read the exit code directly, not through a pipe.** `nix flake check |
  tail; echo $?` reports the exit status of `tail`, so a failing suite
  reads green. Redirect to a file and check `$?`, or read the output
  unpiped. This is also why `nix run .#update-render-golden` has a
  reputation for skipping a scenario "silently while still exiting 0":
  the harness does say so and does exit 1, and the pipe is what eats
  both.
- **Update the `.rules` files before re-recording a golden.** The
  harness refuses to record a golden for a frame whose rules already
  fail, which is correct and is not what you want to discover after
  three minutes of rendering.

A fourth is real but narrower than it has ever been written down, and it
was measured three ways on one machine, changing only the environment:

| `DISPLAY` | `LD_LIBRARY_PATH` | result |
|---|---|---|
| `:0` | host mesa + `/run/opengl-driver/lib` | **fails**, "Xvfb came up without the GLX extension" |
| unset | kept | 172 passed |
| `:0` | unset | 172 passed |

**Neither variable breaks it alone; the two together do** — a live
display *and* a host GL stack on the library path. `e79b224` made the
harness always start its own Xvfb on `-displayfd`, which is why a session
inside a plain `nix develop` finds the old `env -u DISPLAY` workaround
unnecessary and concludes it is retired. It is not; it is conditional,
and the condition is somebody else's shell. The recipes strip
unconditionally, which is the only thing that does not depend on where
you came from.

Anything input-facing needs more than specs. `BURL_UI_SCRIPT` dispatches
straight into `App#build_actions` and never touches raylib's real
keyboard/mouse pipeline, so scripted scenarios are structurally blind to
bugs that only exist there. Drive the real binary on a real display
(`xdotool`) — that pass is what has found the showstoppers.

Set `BURL_UI_SETTINGS` when running the UI from a test or a script:
otherwise it reads and writes the real `~/.config/burl/settings.json`.
Every preference, the rest of `~/.config/burl/`, and the other three
environment overrides are in
[Configure burl](docs/how-to/configure-burl.md).
