# burl — notes for coding agents

This file points at the rules. The rules themselves live in this repo's
own `burl.burl`, as guidance, so they are written once.

## Read the rules first

Read them through the `burl-burl` MCP server with `burl_guidance_read`
on these notes:

- **Product** (note 174): how work gets decided.
- **Work** (note 177): how work gets done, including the fleet and its
  roles, briefing, verification, trailers, merging and releases.

If the server is down, or the read does not come back `complete: true`,
stop and say so. Do not work from memory of the rules.

With no MCP client attached, drive the server directly. Run
`nix path-info .#burl-mcp`, then pipe JSON-RPC lines (`initialize`, then
`tools/call`) at `<store-path>/bin/burl-mcp burl.burl`. [`CLAUDE.md`](CLAUDE.md)
has the same recipe.

## Where the work lives

Work lives in plans under *Work > Plans* in `burl.burl`: *Active* (note
275) and *Backlog* (note 276). The *Roadmap* (note 175) ranks them.

The old worklist, *Open* (note 61), is archived. Do not revive it.

Do not file new sr.ht tickets. The tracker at
<https://todo.sr.ht/~ninjapanzer/burl> holds history and older work.

## Other files

- [`HANDOFF.md`](HANDOFF.md): standing facts about this host and its
  tools, and the gotchas that keep biting.
- [`CONTRIBUTING.md`](CONTRIBUTING.md): how to build and verify a change.
