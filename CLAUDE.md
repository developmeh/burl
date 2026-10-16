# burl — working notes for Claude

**The SOP lives in this repo's own `burl.burl`, as guidance, not here**
(moved 2026-09-25). Read it through the `burl-burl` MCP server with
`burl_guidance_read` on the note you are working from:

- **Product** (note 174) carries how work gets *decided*: talking to
  Paul, where work comes from, wireframes first, tickets, epics and the
  roadmap. Its children are *Roadmap* (175) and *Discussion* (176).
- **Work** (note 177) carries how work gets *done*: the fleet and its
  roles, the worklist, briefing, verification, goldens, instruments,
  trailers, merging and releases, and the MCP server's rules. Its
  children are *Handoffs* (60),
  *Plans* (62), *Tooling for others* (110) and *Docs* (522, which tracks
  the README, the guide, the man pages and CONTRIBUTING).

The coordinator is the tech lead between the two and reads both. The
full reasoning behind every rule — what this file used to hold, verbatim
— is in *Why -- the product rules, in full* (178) and *Why -- the work
rules, in full* (179). Git history before this commit has the old file.

**If the `burl-burl` MCP server is down, or `burl_guidance_read` does not
come back `complete: true`, stop and say so.** Do not work from memory
of these rules, and do not work without them. The server can be driven
directly instead of waiting on a reconnect:
`nix path-info .#burl-mcp`, then pipe JSON-RPC lines
(`initialize`, then `tools/call`) at `<store-path>/bin/burl-mcp burl.burl`.

**Read [`HANDOFF.md`](HANDOFF.md) too.** It is the standing facts: what
was measured once about this host, nix, raylib, SQLite and Crystal, and
the gotchas that keep biting. Where it disagrees with an ADR or the
code, trust the ADR and the code.

Open work lives in plans under *Work > Plans* (*Active* 275, *Backlog*
276), ranked by the *Roadmap* (175). The sr.ht tracker `burl`
(<https://todo.sr.ht/~ninjapanzer/burl>) holds only tickets opened before
tracking moved into the notebook; no new ones are filed. `hut` is on
`PATH` and authenticated. CONTRIBUTING.md's
[Where work is tracked](CONTRIBUTING.md#where-work-is-tracked) and
[Verifying a change](CONTRIBUTING.md#verifying-a-change) are the command
reference.
