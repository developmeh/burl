require "digest/sha256"

module Burl
  # One shader stored in the `.burl` (ADR-0023 §1, ticket #121) — the row
  # struct `note.cr` is to `notes.cr` and `attachment.cr` is to
  # `attachments.cr`, split for the same reason: the shape callers read is
  # a different concern from the queries that produce it.
  #
  # This is GLSL source and nothing else. Compiling it is the UI's job
  # (`LoadShaderFromMemory(nil, source)` against raylib's default vertex
  # shader, with `IsShaderValid` as the gate), and `backend/` deliberately
  # links no GL at all — the same division `Note#format` and
  # `Note#rich_spans` already keep, where the backend stores a value whose
  # meaning belongs to the renderer.
  struct Shader
    # What `notes.icon` names. The primary key of the row; see schema.sql
    # for why a name and not a rowid, and for why nothing enforces that
    # any particular `notes.icon` resolves to one of these.
    getter name : String
    # GLSL, exactly as it was typed. Never rewritten, never prefixed with
    # a `#version` line, never validated here: the only judge of a shader
    # is a real compile on a real driver, and a source this machine
    # rejects still has to round-trip untouched for the machine that
    # wrote it.
    getter source : String
    getter created_at : String
    getter updated_at : String

    def initialize(@name, @source, @created_at, @updated_at)
    end

    # The cache key ADR-0023 §2 calls for: twenty rows wearing one icon
    # compile one program, keyed by *what the source is* rather than by
    # which row it came from or which frame is being drawn.
    #
    # **Derived, not stored** — there is no hash column, and schema.sql
    # argues that at length. The short version: stock `sqlite3` has no
    # `sha256()` and is explicitly expected at the bottom of ADR-0011's
    # recovery ladder, so a stored hash is a second source of truth that
    # a shell `UPDATE` leaves stale, and a stale cache key hands back the
    # *wrong compiled program* rather than merely a slow one.
    #
    # SHA-256 hex, which is the one hash spelling this codebase uses
    # (`Burl::Merkle.hash_of`, `files.content_hash`) — there is no reason
    # for a second convention, and a truncated key would be a collision
    # nobody could debug from a screenshot of a spinning diamond.
    #
    # Recomputed on every call, because a `struct` that memoised would be
    # memoising into a copy. A caller drawing frames must hash once when
    # it loads the row and key its cache on the result — never per frame,
    # and never per visible row.
    def content_hash : String
      Shader.content_hash_of(source)
    end

    # The same key for source a caller is holding without a row — what a
    # shader editor has mid-edit, and what an icon UI has after
    # `LoadShaderFromMemory` returned but before anything was saved. One
    # function so the two can never drift into hashing different bytes.
    def self.content_hash_of(source : String) : String
      Digest::SHA256.hexdigest(source)
    end

    # Reads one row in `shaders`' own column order (`name, source,
    # created_at, updated_at`), which is what every `SELECT` and
    # `RETURNING` in `Burl::Shaders` spells out — the same discipline
    # `Note.from_result_set` keeps against `notes`.
    def self.from_result_set(rs : DB::ResultSet) : Shader
      name = rs.read(String)
      source = rs.read(String)
      created_at = rs.read(String)
      updated_at = rs.read(String)
      Shader.new(
        name: name,
        source: source,
        created_at: created_at,
        updated_at: updated_at,
      )
    end
  end
end
