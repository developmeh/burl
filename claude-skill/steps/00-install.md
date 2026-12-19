# Step 0: install what the fleet needs

**Skip this step if** `scripts/bootstrap.sh --check` prints `all present`
and the project has a notebook and an MCP server (run it with
`--project <dir>` to check those too). Then go to step 1.

## What the fleet needs

These are the pieces the fleet runs on, and what each is for. nix is not
one of them: with nix, bootstrap installs zellij, jq, sqlite and burl
itself; without it, you install them with the lines in the next section.

| Piece | Why |
|---|---|
| Claude Code | every session |
| git | worktrees, branches and merges |
| zellij 0.45 or later | one pane per session; `--tab-id` and `--no-focus` launches |
| jq, sqlite3 | the scripts read JSON and notebook copies |
| flock | the build and heavy-job slots; Linux has it, macOS does not |
| burl-mcp, burl-backend | the notebook's MCP server and its command line |
| bash, awk, head, od, tr | the scripts and the mod's launcher; every Linux and macOS has them, and the scripts run on macOS's bash 3.2 |

Bootstrap installs the rest itself: the fleet scripts into `~/.claude`,
the burl mod, and with `--project`, the notebook.

## How to install each piece

`scripts/bootstrap.sh --check` prints the line for each missing piece on
the platform it runs on. They are:

| Piece | macOS (Homebrew) | Debian, Ubuntu | Fedora | Arch |
|---|---|---|---|---|
| Claude Code | `brew install --cask claude-code` | `curl -fsSL https://claude.ai/install.sh \| bash` | the same | the same |
| git | `xcode-select --install` (unverified) | `sudo apt install git` | `sudo dnf install git` | `sudo pacman -S git` |
| zellij | `brew install zellij` | not packaged: see below | not packaged: see below | `sudo pacman -S zellij` |
| jq | `brew install jq` | `sudo apt install jq` | `sudo dnf install jq` | `sudo pacman -S jq` |
| sqlite3 | comes with macOS | `sudo apt install sqlite3` | `sudo dnf install sqlite` | `sudo pacman -S sqlite` |
| flock | `brew install flock` (not yet tried on a Mac) | `sudo apt install util-linux` (unverified) | `sudo dnf install util-linux` (unverified) | `sudo pacman -S util-linux` (unverified) |
| burl | the release zip, below | `curl -fsSL https://git.sr.ht/~ninjapanzer/burl/blob/master/install.sh \| sh` | the same | the same |

Debian, Ubuntu and Fedora have no zellij package, so take zellij's own
release build (`aarch64` in place of `x86_64` on an ARM machine):

    mkdir -p ~/.local/bin && curl -fsSL https://github.com/zellij-org/zellij/releases/latest/download/zellij-x86_64-unknown-linux-musl.tar.gz | tar -xz -C ~/.local/bin

On macOS, burl comes as `burl-<version>-macos-arm64.zip`, attached to
each release at <https://git.sr.ht/~ninjapanzer/burl/refs>. Move
`burl.app` to Applications, then put `burl-mcp` and `burl-backend` on
PATH with:

    /Applications/burl.app/Contents/MacOS/install-cli

burl's releases are built for x86_64 Linux and ARM Macs only. On ARM
Linux or an Intel Mac, install burl with nix:

    nix profile install 'git+https://git.sr.ht/~ninjapanzer/burl#burl-mcp' 'git+https://git.sr.ht/~ninjapanzer/burl#burl-backend'

`brew install flock` installs discoteq's flock 0.4.0. Built on Linux, it
locks the way the slot scripts need; it has not been run on a Mac.

With nix and flakes, set `BURL_FLAKE` to burl's flake and bootstrap
installs zellij, jq, sqlite and burl itself:

    export BURL_FLAKE='git+https://git.sr.ht/~ninjapanzer/burl'

## Run it

1. Check first. Nothing changes:

   ```
   <skill>/scripts/bootstrap.sh --check --project <your repo>
   ```

2. Install what is missing:

   ```
   BURL_MCP_SERVER=<project>-burl <skill>/scripts/bootstrap.sh --install --project <your repo>
   ```

   It installs nothing while any piece above is missing. Otherwise it
   installs the fleet scripts into `~/.claude` and the mod into
   `~/.local/share/burl/claude-mod`, or
   `~/Library/Application Support/burl/claude-mod` on macOS. With nix and
   `BURL_FLAKE`, the mod goes in through burl's `publish_mod`, so a later
   `nix run '<burl flake>#publish_mod'` can update it. Then it puts the
   starter notebook at `<your repo>/<repo name>.burl` (never over an
   existing file), says that its guidance waits for you to accept it in
   burl, and
   registers the MCP server in `<your repo>/.mcp.json`.

   Run from a clone of burl's repository, it takes the mod from the
   clone's `claude-mod/` and builds the starter with `make-starter.sh` and
   your installed burl. `--install-skill` in place of `--install` also
   installs the skill itself, as the README describes.

3. Run `--check` again and read every line. Commit the notebook and
   `.mcp.json` to the project if the owner wants the fleet's record kept
   with the code.

## What bootstrap will not do

- Run a package manager other than nix, or install nix or Claude Code.
  It prints the line instead.
- Replace a script in `~/.claude` that differs from the skill's copy: it
  keeps yours and says so.
- Touch an existing notebook, or copy anyone's real notebook. A notebook
  holds private notes; the starter is made fresh by
  `scripts/make-starter.sh`.

## On macOS

The scripts run on macOS's own bash 3.2 and BSD tools, with two
exceptions. `fleet-end.sh` reads a session's pane from `/proc`, which
macOS lacks, so it refuses there: end the session and close its pane by
hand. `burl-diskwatch.sh` cannot see which session owns a temp folder,
for the same reason, and lists every folder as `-`.

## Guidance acceptance is per machine

Bootstrap accepts no guidance: only a person does. Until the owner
accepts the starter's three guidance texts (Product, Work, Plans) on a
machine, `burl_guidance_read` comes back `complete:false` there. Open
the notebook in burl and press Accept guidance on each of the three
notes, or at a terminal, with identity on, run
`burl-backend guidance <file> <note id> accept` for each id in
`assets/starter.burl.guidance-ids` and type the word it asks for. A
session that reads `complete:false` stops and says so; it never works
without the rules.

Next: `steps/01-coordinator.md`.
