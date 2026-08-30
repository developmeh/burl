"""burl as a Hermes memory provider.

burl (a tree/outline personal knowledge base with a hand-written MCP
server) becomes the agent's cross-session context memory:

- ``system_prompt_block``  — a compact digest of the burl tree top
- ``prefetch``             — search the db, inject the best hits
- ``sync_turn``            — append notable turns to a per-session log note
- ``on_pre_compress``      — archive the transcript before it is discarded
  (fail-closed checkpoint, API version 2)
- ``on_session_end``       — close the session log with an end marker
- ``on_memory_write``      — mirror built-in MEMORY.md/USER.md writes
- native tools             — burl_memory_search / burl_memory_store so the
  agent can use its memory without knowing raw MCP tool names

Config lives in ``$HERMES_HOME/burl-memory.json``:
  {"db_path": "/path/to/notes.burl", "command": "burl-mcp"}

Requires an existing .burl database (create one with ``burl-backend create
PATH`` or by opening burl itself).
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import re
import threading
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, List, Optional

from agent.memory_provider import RecallStatus

try:
    from agent.memory_provider import MemoryProvider
except ImportError:  # pragma: no cover - allows standalone linting
    MemoryProvider = object  # type: ignore[assignment,misc]

from .burl_client import BurlClient, BurlMcpError

logger = logging.getLogger(__name__)

CONFIG_FILENAME = "burl-memory.json"
DEFAULT_COMMAND = "burl-mcp"
PRE_COMPRESS_API_VERSION = 2

# sync_turn / on_memory_write are queued and drained on a background thread
# so the turn loop never blocks on a burl write.
_QUEUE_DRAIN_DELAY_S = 0.5
_MAX_ARCHIVE_CHARS = 200_000
_PREFETCH_MAX_HITS = 3
_PREFETCH_MAX_CHARS = 4_000

# One-hop [[wiki link]] expansion in prefetch. Hub notes (per-project,
# per-topic) point at the notes that matter; expanding them means a
# prefetch that lands on a hub carries its neighbourhood with it.
_LINK_EXPANSION_MAX_LINKS = 6
_LINK_SUMMARY_MAX_CHARS = 240
_LINK_EXPANSION_MAX_CHARS = 1_200

_TOOLS_PROMPT = (
    "## burl memory\n"
    "Your cross-session memory lives in a burl knowledge tree. "
    "Use burl_memory_search(query) to recall, and "
    "burl_memory_store(title, body, parent) to deliberately save durable "
    "facts, decisions, or procedures. Session logs and pre-compression "
    "archives are written automatically under the Sessions branch.\n\n"
    "Link your memories: when a note you store relates to a note that "
    "already exists (a project hub, a topic, a prior decision), mention "
    "it as a [[Wiki Link]] in the body — [[beamlet]], not 'beamlet'. "
    "Linked notes are pulled into context automatically when a future "
    "session's search lands on the note you wrote, so a link is what "
    "makes two memories findable together. Before filing a fact under "
    "Inbox, check the tree above for a matching hub and file or link "
    "there instead."
)


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _today() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%d")


class _WriteQueue:
    """Serializes best-effort background writes; drops on failure."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._items: list[tuple] = []
        self._thread: threading.Thread | None = None

    def enqueue(self, fn, *args) -> None:
        with self._lock:
            self._items.append((fn, args))
            if self._thread is None or not self._thread.is_alive():
                self._thread = threading.Thread(
                    target=self._drain, name="burl-memory-writes", daemon=True
                )
                self._thread.start()

    def flush(self, timeout: float = 10.0) -> None:
        thread = self._thread
        if thread is not None and thread.is_alive():
            thread.join(timeout=timeout)

    def _drain(self) -> None:
        while True:
            with self._lock:
                if not self._items:
                    return
                fn, args = self._items.pop(0)
            time.sleep(_QUEUE_DRAIN_DELAY_S)
            try:
                fn(*args)
            except Exception as exc:  # best-effort by contract
                logger.debug("burl-memory write failed: %s", exc)


class BurlMemoryProvider(MemoryProvider):
    """MemoryProvider backed by a .burl database via burl-mcp."""

    pre_compress_checkpoint_api_version = PRE_COMPRESS_API_VERSION

    def __init__(self) -> None:
        self._client: BurlClient | None = None
        self._config: Dict[str, Any] = {}
        self._hermes_home = ""
        self._session_id = ""
        self._platform = ""
        self._agent_context = "primary"
        self._lock = threading.Lock()
        self._write_queue = _WriteQueue()

        # Resolved tree structure (note ids), refreshed lazily.
        self._sessions_root: Optional[int] = None
        self._inbox_root: Optional[int] = None
        self._session_note: Optional[int] = None
        self._session_note_key: str = ""
        self._last_recall_count = 0

    # -- identity ------------------------------------------------------------

    @property
    def name(self) -> str:
        return "burl"

    def is_available(self) -> bool:
        try:
            cfg = self._load_config()
        except Exception:
            return False
        if not cfg.get("db_path"):
            return False
        return bool(cfg.get("command") or os.environ.get("BURL_MCP_COMMAND") or "burl-mcp")

    def unavailable_reason(self) -> str:
        cfg = {}
        try:
            cfg = self._load_config()
        except Exception:
            pass
        if not cfg.get("db_path"):
            return (
                "no database configured — set db_path in "
                f"$HERMES_HOME/{CONFIG_FILENAME} (create one with "
                "'burl-backend create ~/notes.burl')"
            )
        return ""

    # -- config ---------------------------------------------------------------

    def _config_path(self, hermes_home: str = "") -> Path:
        home = hermes_home or self._hermes_home or os.environ.get("HERMES_HOME", "")
        base = Path(home) if home else Path.home() / ".hermes"
        return base / CONFIG_FILENAME

    def _load_config(self) -> Dict[str, Any]:
        if self._config:
            return self._config
        path = self._config_path()
        if path.is_file():
            try:
                self._config = json.loads(path.read_text(encoding="utf-8"))
            except Exception:
                self._config = {}
        if not self._config.get("command"):
            self._config["command"] = (
                os.environ.get("BURL_MCP_COMMAND") or DEFAULT_COMMAND
            )
        # Sensible default: the database the burl MCP server is wired to.
        if not self._config.get("db_path"):
            self._config["db_path"] = os.environ.get("BURL_MEMORY_DB", "")
        return self._config

    def get_config_schema(self) -> List[Dict[str, Any]]:
        return [
            {
                "key": "db_path",
                "description": "Path to your .burl database file",
                "required": True,
                "default": str(Path.home() / "notes.burl"),
            },
        ]

    def save_config(self, values: Dict[str, Any], hermes_home: str) -> None:
        path = self._config_path(hermes_home)
        existing: Dict[str, Any] = {}
        if path.is_file():
            try:
                existing = json.loads(path.read_text(encoding="utf-8"))
            except Exception:
                existing = {}
        existing.update({k: v for k, v in values.items() if v})
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(existing, indent=2) + "\n", encoding="utf-8")

    # -- lifecycle -------------------------------------------------------------

    def initialize(self, session_id: str, **kwargs) -> None:
        self._hermes_home = str(kwargs.get("hermes_home") or "")
        self._session_id = session_id
        self._platform = str(kwargs.get("platform") or "cli")
        self._agent_context = str(kwargs.get("agent_context") or "primary")
        cfg = self._load_config()
        db_path = cfg.get("db_path") or ""
        if not db_path:
            logger.warning("burl-memory: no db_path configured; provider idle")
            return
        if not Path(db_path).is_file():
            logger.warning("burl-memory: database missing: %s", db_path)
            return
        self._client = BurlClient(
            command=str(cfg.get("command") or DEFAULT_COMMAND),
            args=[str(db_path)],
            db_path=str(db_path),
        )
        # Warm the tree cache; failure keeps the provider alive but passive.
        try:
            self._resolve_structure()
        except Exception as exc:
            logger.warning("burl-memory: structure resolve failed: %s", exc)

    def shutdown(self) -> None:
        self._write_queue.flush()
        if self._client is not None:
            self._client.close()
            self._client = None

    # -- tree structure --------------------------------------------------------

    def _call(self, tool: str, args: Dict[str, Any] | None = None) -> Dict[str, Any]:
        if self._client is None:
            raise BurlMcpError("burl-memory not initialized")
        return self._client.call_tool(tool, args or {})

    def _resolve_structure(self) -> None:
        """Find or create the Sessions / Inbox branches under a Memory root."""
        if self._client is None:
            return
        tree = self._call("burl_tree", {})
        notes = tree.get("notes", [])
        by_title: Dict[str, int] = {}
        for note in notes:
            title = note.get("title") or ""
            if title and title not in by_title:
                by_title[title] = note.get("id")
        memory_id = by_title.get("Memory")
        if memory_id is None:
            created = self._call("burl_note_create", {
                "title": "Memory",
                "body": "Hermes' cross-session context memory.",
            })
            memory_id = created.get("id")
        sessions_id = by_title.get("Sessions")
        if sessions_id is None:
            created = self._call("burl_note_create", {
                "title": "Sessions", "parent_id": memory_id,
                "body": "Automatic per-session logs and pre-compression archives.",
            })
            sessions_id = created.get("id")
        inbox_id = by_title.get("Inbox")
        if inbox_id is None:
            created = self._call("burl_note_create", {
                "title": "Inbox", "parent_id": memory_id,
                "body": "Facts captured by the agent during normal work.",
            })
            inbox_id = created.get("id")
        with self._lock:
            self._sessions_root = sessions_id
            self._inbox_root = inbox_id

    def _ensure_session_note(self) -> Optional[int]:
        """One note per session, keyed by date + short session id."""
        key = f"{_today()}:{self._session_id}"
        with self._lock:
            if self._session_note is not None and self._session_note_key == key:
                return self._session_note
        sessions_root = self._sessions_root
        if sessions_root is None or self._client is None:
            return None
        title = f"Session {_today()} — {self._session_id[:12]}"
        note_id: Optional[int] = None
        tree = self._call("burl_tree", {"id": sessions_root, "depth": 1})
        for note in tree.get("notes", []):
            if note.get("title") == title:
                note_id = note.get("id")
                break
        if note_id is None:
            created = self._call("burl_note_create", {
                "title": title,
                "parent_id": sessions_root,
                "body": f"Platform: {self._platform}\nStarted: {_utc_now_iso()}\n",
            })
            note_id = created.get("id")
        with self._lock:
            self._session_note = note_id
            self._session_note_key = key
        return note_id

    # -- prompt / recall ---------------------------------------------------------

    def system_prompt_block(self) -> str:
        if self._client is None:
            return ""
        try:
            tree = self._call("burl_tree", {"depth": 2})
            notes = tree.get("notes", [])
            count = tree.get("count", len(notes))
            lines: list[str] = []
            roots = [n for n in notes if n.get("parent_id") is None]
            for root in roots[:8]:
                children = [
                    n for n in notes if n.get("parent_id") == root.get("id")
                ]
                child_titles = ", ".join(
                    (n.get("title") or "")[:40] for n in children[:6]
                )
                line = f"- {root.get('title')} ({len(children)} children)"
                if child_titles:
                    line += f": {child_titles}"
                lines.append(line)
            # Hubs worth linking to are only useful to the agent if it can
            # name them exactly -- wiki links resolve by exact title match,
            # so '[[<paraphrase>]]' silently dangles. Known note titles are
            # listed so the agent can copy them verbatim into [[links]].
            known = sorted({(n.get("title") or "").strip() for n in notes
                            if (n.get("title") or "").strip()
                            and not (n.get("title") or "").startswith("Session ")})
            if known:
                lines.append(
                    "Linkable note titles (use verbatim in [[wiki links]]): "
                    + ", ".join(known))
            return (
                f"\n## Memory (burl)\n"
                f"{count} notes in your persistent burl memory tree:\n"
                + "\n".join(lines)
                + "\n\n" + _TOOLS_PROMPT + "\n"
            )
        except Exception as exc:
            logger.debug("burl-memory system_prompt_block failed: %s", exc)
            return ""

    def prefetch(self, query: str, *, session_id: str = "") -> str:
        self._last_recall_count = 0
        if self._client is None or not query or not query.strip():
            return ""
        try:
            result = self._call("burl_search", {"query": query.strip()})
        except Exception as exc:
            logger.debug("burl-memory prefetch search failed: %s", exc)
            return ""
        hits = result.get("results") or []
        if not hits:
            return ""
        # Skip hits that are just this session's own log.
        blocks: list[str] = []
        for hit in hits[:_PREFETCH_MAX_HITS]:
            nid = hit.get("id")
            title = (hit.get("title") or "").strip()
            if not nid or not title or title.startswith("Session "):
                continue
            try:
                note = self._call("burl_note_read", {"id": nid})
            except Exception:
                continue
            body = (note.get("body") or "").strip()
            if not body:
                continue
            if len(body) > _PREFETCH_MAX_CHARS // _PREFETCH_MAX_HITS:
                body = body[: _PREFETCH_MAX_CHARS // _PREFETCH_MAX_HITS] + "…"
            blocks.append(f"### {title}\n{body}")

            # One hop of [[wiki link]] expansion. Hub notes link out to
            # everything relevant for a project/topic; without this the
            # model only sees the link text and must re-search each
            # target by hand. Budget is shared with the hit bodies, so a
            # hub with many links cannot blow up the prompt block.
            blocks.extend(self._expand_links(body))
        if not blocks:
            return ""
        self._last_recall_count = len([b for b in blocks if b.startswith("###")])
        return "## Recalled from burl memory\n" + "\n\n".join(blocks) + "\n"

    @staticmethod
    def _link_targets(body: str) -> List[str]:
        """Titles of [[wiki links]] in a note body, deduped, order kept."""
        seen: List[str] = []
        for match in re.findall(r"\[\[([^\[\]|]+?)\]\]", body):
            target = match.strip()
            if target and target not in seen:
                seen.append(target)
        return seen

    def _expand_links(self, body: str) -> List[str]:
        """One-line summaries of notes linked from `body`, within budget.

        Resolution is by exact title match via burl_search(mode=titles) —
        the same convention burl_memory_store uses for parent lookup —
        so a link to a note that does not exist yet is skipped silently
        rather than guessed at.
        """
        out: List[str] = []
        budget = _LINK_EXPANSION_MAX_CHARS
        for target in self._link_targets(body)[:_LINK_EXPANSION_MAX_LINKS]:
            if budget <= 0:
                break
            try:
                found = self._call("burl_search", {"query": target, "mode": "titles"})
            except Exception:
                continue
            exact = next(
                (h for h in found.get("results", [])
                 if (h.get("title") or "").strip().lower() == target.lower()),
                None,
            )
            if exact is None:
                continue
            try:
                note = self._call("burl_note_read", {"id": exact.get("id")})
            except Exception:
                continue
            linked_body = (note.get("body") or "").strip()
            if not linked_body:
                continue
            summary = " ".join(linked_body.split())[:_LINK_SUMMARY_MAX_CHARS]
            if len(summary) > budget:
                summary = summary[:budget] + "…"
            budget -= len(summary)
            out.append(f"- **[{target}]** {summary}")
        return out

    def recall_status(self) -> Optional[RecallStatus]:
        if self._last_recall_count <= 0:
            return None
        return RecallStatus(provider_label="burl", count=self._last_recall_count,
                            glyph="🌳")

    # -- writes --------------------------------------------------------------------

    def sync_turn(
        self,
        user_content: str,
        assistant_content: str,
        *,
        session_id: str = "",
        messages: Optional[List[Dict[str, Any]]] = None,
    ) -> None:
        if self._client is None or self._agent_context != "primary":
            return
        # Skip trivial acknowledgements — nothing durable in them.
        text = (user_content or "").strip()
        if len(text) < 3 or text.startswith("/"):
            return
        note_id = self._ensure_session_note()
        if note_id is None:
            return
        snippet_u = " ".join((user_content or "").split())[:400]
        snippet_a = " ".join((assistant_content or "").split())[:600]
        entry = f"**User:** {snippet_u}\n**Assistant:** {snippet_a}\n"
        self._write_queue.enqueue(self._append_note, note_id, entry)

    def on_session_end(self, messages: List[Dict[str, Any]]) -> None:
        if self._client is None:
            return
        note_id = None
        try:
            note_id = self._ensure_session_note()
        except Exception as exc:
            logger.debug("burl-memory on_session_end: %s", exc)
        self._write_queue.flush()
        if note_id is not None:
            try:
                self._append_note(
                    note_id, f"_Session ended {_utc_now_iso()}._\n"
                )
            except Exception as exc:
                logger.debug("burl-memory session-end append failed: %s", exc)

    def on_session_switch(
        self,
        new_session_id: str,
        *,
        parent_session_id: str = "",
        reset: bool = False,
        rewound: bool = False,
        **kwargs,
    ) -> None:
        if reset:
            # Genuinely new conversation: stop appending to the old note.
            with self._lock:
                self._session_note = None
                self._session_note_key = ""
        self._session_id = new_session_id

    def on_memory_write(
        self,
        action: str,
        target: str,
        content: str,
        metadata: Optional[Dict[str, Any]] = None,
    ) -> None:
        if self._client is None or action == "remove":
            return
        title = f"Memory mirror: {target}"
        body = f"[{action} → {target}] {_utc_now_iso()}\n\n{content}\n"
        self._write_queue.enqueue(self._append_to_inbox, title, body)

    # -- pre-compression checkpoint (fail-closed, API v2) ----------------------------

    def on_pre_compress(self, messages: List[Dict[str, Any]]) -> str:
        """Archive the transcript durably BEFORE compression discards it.

        Must raise on any failure (fail-closed contract): a partial archive
        is worse than a blocked compression, because the host treats a
        successful return as 'the checkpoint is committed'.
        Idempotent: the archive key is the content hash of the transcript,
        so a retried compression after growth archives overlapping content
        under a new key without duplicating the earlier one.
        """
        if self._client is None:
            raise BurlMcpError("burl-memory not initialized; cannot checkpoint")
        digest = hashlib.sha256(
            json.dumps(messages, sort_keys=True, default=str).encode()
        ).hexdigest()
        key = f"pre-compress:{digest[:16]}"
        existing = self._call("burl_search", {"query": key, "mode": "titles"})
        for hit in existing.get("results", []):
            if (hit.get("title") or "").strip().startswith(key):
                # Already archived; confirm with a short pointer.
                return (
                    f"burl checkpoint committed ({key}); full transcript is "
                    "archived in the burl Sessions branch."
                )
        rendered: list[str] = []
        total = 0
        for msg in messages:
            role = msg.get("role", "?")
            content = msg.get("content")
            if isinstance(content, list):  # tool-call parts
                content = " ".join(
                    str(part.get("text") or part.get("name") or "")
                    for part in content if isinstance(part, dict)
                )
            text = " ".join(str(content or "").split())
            if not text:
                continue
            line = f"**{role}:** {text[:600]}"
            rendered.append(line)
            total += len(line)
            if total > _MAX_ARCHIVE_CHARS:
                rendered.append("_(archive truncated at %d chars)_" % _MAX_ARCHIVE_CHARS)
                break
        title = f"{key} ({_today()})"
        created = self._call("burl_note_create", {
            "title": title,
            "parent_id": self._sessions_root,
            "body": (
                f"Pre-compression archive. {_utc_now_iso()}\n"
                f"Session: {self._session_id}\n"
                f"Messages: {len(messages)}\n\n" + "\n\n".join(rendered) + "\n"
            ),
        })
        if not created.get("id"):
            raise BurlMcpError("burl archive note create returned no id")
        return (
            f"burl checkpoint committed ({key}); full transcript is archived "
            "in the burl Sessions branch."
        )

    # -- tools ---------------------------------------------------------------

    def get_tool_schemas(self) -> List[Dict[str, Any]]:
        return [
            {
                "name": "burl_memory_search",
                "description": (
                    "Search your persistent burl memory (cross-session notes, "
                    "session logs, archives). Returns matching note titles; "
                    "the full text of the most relevant notes is included "
                    "automatically. Use for anything you might have learned, "
                    "decided, or recorded in a previous session."
                ),
                "parameters": {
                    "type": "object",
                    "properties": {
                        "query": {
                            "type": "string",
                            "description": "Search terms",
                        },
                        "mode": {
                            "type": "string",
                            "enum": ["text", "regexp", "titles"],
                            "description": "Search strategy (default text)",
                        },
                    },
                    "required": ["query"],
                },
            },
            {
                "name": "burl_memory_store",
                "description": (
                    "Deliberately save a durable fact, decision, preference, "
                    "or procedure to your persistent burl memory tree. Use "
                    "for knowledge that should survive across sessions. "
                    "Wiki links ([[Title]]) connect notes."
                ),
                "parameters": {
                    "type": "object",
                    "properties": {
                        "title": {
                            "type": "string",
                            "description": "Note title (also what [[wiki links]] match)",
                        },
                        "body": {
                            "type": "string",
                            "description": "Markdown body of the note",
                        },
                        "parent": {
                            "type": "string",
                            "description": (
                                "Title of an existing note to file this under "
                                "(default: the Inbox branch)"
                            ),
                        },
                    },
                    "required": ["title", "body"],
                },
            },
        ]

    def handle_tool_call(self, tool_name: str, args: Dict[str, Any], **kwargs) -> str:
        try:
            if tool_name == "burl_memory_search":
                return json.dumps(self._tool_search(args))
            if tool_name == "burl_memory_store":
                return json.dumps(self._tool_store(args))
            return json.dumps({"error": f"unknown tool {tool_name}"})
        except BurlMcpError as exc:
            return json.dumps({"error": str(exc)})
        except Exception as exc:
            return json.dumps({"error": f"burl-memory error: {exc}"})

    def _tool_search(self, args: Dict[str, Any]) -> Dict[str, Any]:
        query = str(args.get("query") or "").strip()
        if not query:
            return {"error": "query is required"}
        result = self._call("burl_search", {
            "query": query,
            "mode": args.get("mode") or "text",
        })
        hits = result.get("results") or []
        out: list[Dict[str, Any]] = []
        for hit in hits[:8]:
            nid = hit.get("id")
            entry: Dict[str, Any] = {
                "id": nid,
                "title": hit.get("title") or "",
            }
            if len(out) < 3:
                try:
                    note = self._call("burl_note_read", {"id": nid})
                    entry["body"] = (note.get("body") or "")[:1200]
                except Exception:
                    pass
            out.append(entry)
        return {"count": len(out), "results": out}

    def _tool_store(self, args: Dict[str, Any]) -> Dict[str, Any]:
        title = str(args.get("title") or "").strip()
        body = str(args.get("body") or "")
        if not title or not body:
            return {"error": "title and body are required"}
        parent_title = str(args.get("parent") or "").strip()
        parent_id: Optional[int] = None
        if parent_title:
            found = self._call("burl_search", {"query": parent_title, "mode": "titles"})
            for hit in found.get("results", []):
                if (hit.get("title") or "").strip().lower() == parent_title.lower():
                    parent_id = hit.get("id")
                    break
            if parent_id is None:
                return {"error": f"no note titled {parent_title!r} to file under"}
        elif self._inbox_root is not None:
            parent_id = self._inbox_root
        created = self._call("burl_note_create", {
            "title": title,
            "body": body,
            **({"parent_id": parent_id} if parent_id else {}),
        })
        return {"stored": True, "id": created.get("id"), "title": title}

    # -- helpers ------------------------------------------------------------

    def _append_note(self, note_id: int, text: str) -> None:
        self._call("burl_note_append", {"id": note_id, "text": text})

    def _append_to_inbox(self, title: str, body: str) -> None:
        """Append to a titled note under Inbox, creating it if missing."""
        found = self._call("burl_search", {"query": title, "mode": "titles"})
        for hit in found.get("results", []):
            if (hit.get("title") or "").strip() == title:
                self._call("burl_note_append", {"id": hit["id"], "text": "\n\n" + body})
                return
        self._call("burl_note_create", {
            "title": title,
            "parent_id": self._inbox_root,
            "body": body,
        })

    # -- backup ---------------------------------------------------------------

    def backup_paths(self) -> List[str]:
        cfg = {}
        try:
            cfg = self._load_config()
        except Exception:
            pass
        db = cfg.get("db_path")
        return [db] if db else []


def register(ctx) -> None:
    """Entry point called by the memory plugin discovery system."""
    ctx.register_memory_provider(BurlMemoryProvider())
