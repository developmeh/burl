# Step 0: install what the fleet needs

**Skip this step if** `scripts/bootstrap.sh --check` prints `all present`
and the project has a notebook and an MCP server (run it with
`--project <dir>` to check those too). Then go to step 1.

## What the fleet needs

| Piece | Why | Installed by |
|---|---|---|
| nix with flakes | builds burl, and runs each project's check | you: <https://nixos.org/download> |
| Claude Code | every session | you: <https://docs.claude.com/en/docs/claude-code> |
| zellij 0.45 or later | one pane per session; `--tab-id` and `--no-focus` launches | bootstrap (nix profile) |
| jq, sqlite3 | the scripts read JSON and notebook copies | bootstrap (nix profile) |
| burl-mcp, burl-backend, burl-ui | the notebook: its MCP server, its CLI, and the app the owner reads it in | bootstrap, from `BURL_FLAKE` |
| the fleet scripts | build and heavy-job slots, disk watch, pane typing, launch and end | bootstrap, into `~/.claude` |
| the burl mod | binds a session to its TODO note; the status line, `/burl-work`, `/burl-fleet`. Its launcher needs `bash`, `awk`, `head`, `od`, `tr` (every Linux and macOS has them) | bootstrap, into `~/.local/share/burl/claude-mod`, through `publish_mod` when `BURL_FLAKE` is set |
| a notebook | the SOP, plans, reviews, handoffs | bootstrap `--project`, from `assets/starter.burl` |

## Run it

1. Check first. Nothing changes:

   ```
   <skill>/scripts/bootstrap.sh --check --project <your repo>
   ```

2. Install what is missing. `BURL_FLAKE` is the flake that builds burl:
   a `git+https://...` URL for burl's repository, or a local checkout.

   ```
   BURL_FLAKE=<burl flake> BURL_MCP_SERVER=<project>-burl \
     <skill>/scripts/bootstrap.sh --install --project <your repo>
   ```

   It installs into the nix profile and `~/.claude`, installs the mod
   (through burl's `publish_mod`, so a later
   `nix run <burl flake>#publish_mod` can update it), copies the starter
   notebook to `<your repo>/<repo name>.burl` (never
   over an existing file), accepts the notebook's guidance on this
   machine, and registers the MCP server in `<your repo>/.mcp.json`.

3. Run `--check` again and read every line. Commit the notebook and
   `.mcp.json` to the project if the owner wants the fleet's record kept
   with the code.

## What bootstrap will not do

- Install nix or Claude Code. It says how when they are missing.
- Replace a script in `~/.claude` that differs from the skill's copy: it
  keeps yours and names the skill's.
- Touch an existing notebook, or copy anyone's real notebook. A notebook
  holds private notes; the starter is made fresh by
  `scripts/make-starter.sh`.

## Guidance acceptance is per machine

The starter's three guidance texts (Product, Work, Plans) are accepted
for the device that runs bootstrap. On another machine,
`burl_guidance_read` comes back `complete:false` until the owner accepts
them there: in the burl app, or
`burl-backend guidance <file> <note id> accept` for each id in
`assets/starter.burl.guidance-ids`. A session that reads
`complete:false` stops and says so; it never works without the rules.

Next: `steps/01-coordinator.md`.
