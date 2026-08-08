require "./note"

module Burl
  # The traversal/search interface ADR-0006 calls for
  # (`Notes.reachable`, `Notes.backlinks`, ...), over the SQLite dialect
  # verified in `backend/db/queries.sql`. Each method here is a
  # transcription of one query there, kept in the same order and with the
  # same comment-worthy caveats — if `queries.sql` changes, change this to
  # match, not the other way around.
  class Notes
    record SearchHit, id : Int64, title : String, rank : Float64

    def initialize(@db : DB::Database)
    end

    # Every note, in no particular tree order -- callers that need tree
    # structure (e.g. `Burl::UI::TreeView`) group by `parent_id`
    # themselves. Not one of `queries.sql`'s example queries; added for
    # callers that need the whole tree in memory at once (single-user
    # desktop scale makes this the reasonable default, not a query per
    # visible node).
    def all : Array(Note)
      rows("SELECT * FROM notes")
    end

    # Descendants of `id`, within `depth` levels. Tree structure can't
    # cycle by construction (`would_cycle?` below is what enforces that
    # before a move), so `UNION ALL` is safe and faster than the `UNION`
    # the links-graph queries need.
    def subtree(id : Int64, depth : Int32) : Array(Note)
      # :id repeats (first occurrence, then again in the outer WHERE) but
      # SQLite gives repeated named params the same bind slot, and
      # crystal-db binds positionally against that slot count -- so one
      # arg per *distinct* name, in first-occurrence order, not one per
      # occurrence. See the note atop backend/db/queries.sql.
      rows(<<-SQL, id, depth)
        WITH RECURSIVE subtree(id, depth) AS (
            SELECT id, 0 FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id, s.depth + 1
            FROM notes n
            JOIN subtree s ON n.parent_id = s.id
            WHERE s.depth < :depth
        )
        SELECT n.*
        FROM subtree s
        JOIN notes n ON n.id = s.id
        WHERE s.id <> :id
        ORDER BY s.depth, n.sort_key
        SQL
    end

    # Ancestors of `id`, root first (breadcrumbs).
    def ancestors(id : Int64) : Array(Note)
      rows(<<-SQL, id)
        WITH RECURSIVE ancestors(id, parent_id, depth) AS (
            SELECT id, parent_id, 0 FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id, n.parent_id, a.depth + 1
            FROM notes n
            JOIN ancestors a ON n.id = a.parent_id
        )
        SELECT n.*
        FROM ancestors a
        JOIN notes n ON n.id = a.id
        ORDER BY a.depth DESC
        SQL
    end

    # True if moving `id` under `new_parent` would create a cycle (i.e.
    # `new_parent` is `id` itself or one of its own descendants). Call
    # this before `UPDATE notes SET parent_id = new_parent ...` and reject
    # the move if it returns true — not enforced at the schema level, per
    # docs/design/0002-schema.md.
    def would_cycle?(id : Int64, new_parent : Int64) : Bool
      @db.scalar(<<-SQL, id, new_parent).as(Int64) != 0
        WITH RECURSIVE descendants(id) AS (
            SELECT id FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id FROM notes n JOIN descendants d ON n.parent_id = d.id
        )
        SELECT EXISTS (SELECT 1 FROM descendants WHERE id = :new_parent)
        SQL
    end

    # Notes reachable from `id` via `ref` links, within `depth` hops.
    # `UNION` (not `UNION ALL`): the links graph is not a tree and cycles
    # are normal (ADR-0006).
    def reachable(from id : Int64, depth : Int32) : Array(Note)
      rows(<<-SQL, id, depth) # :id repeats -- see subtree's comment above
        WITH RECURSIVE reachable(id, depth) AS (
            SELECT :id, 0
            UNION
            SELECT l.dst_id, r.depth + 1
            FROM reachable r
            JOIN links l ON l.src_id = r.id AND l.kind = 'ref'
            WHERE r.depth < :depth
        )
        SELECT DISTINCT n.*
        FROM reachable r
        JOIN notes n ON n.id = r.id
        WHERE r.id <> :id
        SQL
    end

    # Notes with an explicit `ref` link pointing at `id`.
    def backlinks(id : Int64) : Array(Note)
      rows(<<-SQL, id)
        SELECT n.*
        FROM links l
        JOIN notes n ON n.id = l.src_id
        WHERE l.dst_id = :id AND l.kind = 'ref'
        ORDER BY n.title
        SQL
    end

    # Notes tagged with the tag-note `id` (myBase: click a label, list its
    # contents).
    def tagged_with(id : Int64) : Array(Note)
      rows(<<-SQL, id)
        SELECT n.*
        FROM links l
        JOIN notes n ON n.id = l.src_id
        WHERE l.dst_id = :id AND l.kind = 'tag'
        ORDER BY n.title
        SQL
    end

    # Virtual children of `id` via symlink -- combine with a plain
    # `parent_id = id` query for the real children to get the full
    # rendered child list (docs/design/0002-schema.md).
    def symlink_children(id : Int64) : Array(Note)
      rows(<<-SQL, id)
        SELECT n.*
        FROM links l
        JOIN notes n ON n.id = l.dst_id
        WHERE l.src_id = :id AND l.kind = 'symlink'
        SQL
    end

    # Find-as-you-type, ranked. FTS5's MATCH already parses quoted phrases
    # and its own NOT/AND/OR/NEAR operators; unlike Postgres's
    # websearch_to_tsquery it does not treat a leading "-" as exclusion on
    # its own -- rewrite a leading "-token" to "NOT token" in `query`
    # before calling this if that natural-query UX is wanted
    # (docs/design/0001-ui-overview.md SS3). Lower (more negative) rank is
    # a better match; title is weighted above body via bm25's arguments,
    # mirroring the old setweight('A')/setweight('B').
    def search(query : String, limit : Int32 = 20) : Array(SearchHit)
      hits = [] of SearchHit
      @db.query(<<-SQL, query, limit) do |rs|
        SELECT n.id, n.title, bm25(notes_fts, 2.0, 1.0) AS rank
        FROM notes_fts
        JOIN notes n ON n.id = notes_fts.rowid
        WHERE notes_fts MATCH :query
        ORDER BY rank
        LIMIT :limit
        SQL
        rs.each { hits << SearchHit.new(rs.read(Int64), rs.read(String), rs.read(Float64)) }
      end
      hits
    end

    # Substring search over title/body -- the SQLite analogue of the old
    # `~*` regex flag when the caller wants plain substring matching
    # rather than a real pattern (SQLite's LIKE is ASCII case-insensitive
    # by default).
    def search_like(query : String, limit : Int32 = 20) : Array({Int64, String})
      results = [] of {Int64, String}
      # `\\`, not `\`: Crystal heredocs process escape sequences like a
      # double-quoted string, so a literal `'\'` here gets read as an
      # escaped quote and silently becomes `''` (empty) by the time
      # SQLite sees it -- found by running this, not by reading it (SQLite
      # then rejects `ESCAPE ''` outright, at least, rather than
      # miscompiling silently).
      @db.query(<<-SQL, query, limit) do |rs|
        SELECT id, title
        FROM notes
        WHERE title LIKE '%' || :query || '%' ESCAPE '\\'
           OR body LIKE '%' || :query || '%' ESCAPE '\\'
        ORDER BY title
        LIMIT :limit
        SQL
        rs.each { results << {rs.read(Int64), rs.read(String)} }
      end
      results
    end

    # Real regex search, the direct analogue of Postgres's `~*`.
    # crystal-sqlite3 registers a `regexp` function (backed by Crystal's
    # own `Regex`) on every connection it opens, so `REGEXP` works with no
    # extra setup -- verified against the actual driver.
    def search_regexp(pattern : String, limit : Int32 = 20) : Array({Int64, String})
      results = [] of {Int64, String}
      @db.query(<<-SQL, pattern, limit) do |rs|
        SELECT id, title
        FROM notes
        WHERE title REGEXP :pattern OR body REGEXP :pattern
        ORDER BY title
        LIMIT :limit
        SQL
        rs.each { results << {rs.read(Int64), rs.read(String)} }
      end
      results
    end

    private def rows(sql : String, *args) : Array(Note)
      notes = [] of Note
      @db.query(sql, *args) { |rs| rs.each { notes << Note.from_result_set(rs) } }
      notes
    end
  end
end
