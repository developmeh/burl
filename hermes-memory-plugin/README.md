# burl-memory

[burl](https://sr.ht/~ninjapanzer/burl) — a tree/outline personal knowledge
base — as Hermes' cross-session context memory provider.

## What it does

| Hook | Behavior |
|---|---|
| `system_prompt_block` | Compact digest of the burl tree's top two levels |
| `prefetch` | Full-text search before each turn; top 3 hits injected |
| `sync_turn` | Appends notable turns to a per-session log note (background queue) |
| `on_pre_compress` | **Fail-closed checkpoint**: archives the full transcript before compression discards it (API v2) |
| `on_session_end` | Closes the session log with an end marker |
| `on_memory_write` | Mirrors built-in MEMORY.md/USER.md writes into an Inbox note |
| tools | `burl_memory_search` / `burl_memory_store` |

The provider talks to `burl-mcp` (the same binary the existing `burl` MCP
server uses) over its stdio JSON-RPC interface, one subprocess per session.

## Setup

```bash
# 1. Point it at a database (must exist first)
burl-backend create ~/notes.burl        # or use an existing .burl file
hermes config set memory.provider burl

# 2. Or run the wizard (prompts for the db path)
hermes memory setup
```

Config: `$HERMES_HOME/burl-memory.json`

```json
{"db_path": "/home/paulscoder/notes.burl", "command": "burl-mcp"}
```

`db_path` is the only required field; `command` defaults to `burl-mcp` on
PATH. The tree structure (`Memory` → `Sessions` / `Inbox` branches) is
created on first use.

## Tree layout

```
Memory/              ← digest injected into the system prompt
├── Sessions/        ← automatic per-session logs + pre-compress archives
│   ├── Session 2026-08-30 — 1a2b3c…
│   └── pre-compress:a1b2c3d4e5f6… (2026-08-30)
└── Inbox/           ← mirrored built-in memory writes + agent-stored notes
```

## Notes

- Writes to burl go through a background queue — the turn loop never
  blocks, and failed writes are logged, not raised (best-effort by
  contract), except `on_pre_compress`, which raises on failure so
  compression blocks until the archive is durable.
- Pre-compression archives are keyed by transcript content hash, so a
  retried compression never duplicates an archive.
- The burl MCP server (`mcp_servers.burl` in config.yaml) and this provider
  are independent clients of the same database file — no conflict, but use
  the provider's tools for memory-shaped work so the model doesn't have to
  know raw MCP tool names.
