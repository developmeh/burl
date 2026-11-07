require "./device_id"
require "./merkle"
require "./write_transaction"

module Burl
  # Remarks written against one line of a note (ADR-0052, plan 185).
  #
  # A remark is anchored to a line's `stable_id`, never to an offset, and
  # what keeps that anchor right is not this class: `schema.sql`'s three
  # triggers on `blocks` follow a re-minted line, retire a deleted one and
  # revive one that comes back, for every writer of that table. This class
  # writes remarks and reads them; it has no sweep to forget.
  #
  # Every field but `retired_at` is immutable once written -- no slice of
  # plan 185 has an edit verb -- which is what lets a drain merge remarks
  # without a conflict kind (ADR-0052 decision 6).
  class Annotations
    class Error < Exception; end

    record Annotation,
      stable_id : String,
      note_stable_id : String,
      line_stable_id : String,
      author : String,
      at : String,
      line_text : String,
      text : String,
      retired_at : String?,
      # ADR-0052's amendment (2026-10-07): the removal state, which travels.
      # `removed_seq` counts this remark's acts, so from burl's verbs an
      # odd count is removed; `removed` is stored rather than derived so a
      # drain's tie rule has something to decide for a forged object.
      removed : Bool = false,
      removed_seq : Int64 = 0_i64,
      removed_at : String? = nil do
      def retired? : Bool
        !retired_at.nil?
      end

      def removed? : Bool
        removed
      end
    end

    COLUMNS = "stable_id, note_stable_id, line_stable_id, author, at, line_text, text, retired_at, " \
              "removed, removed_seq, removed_at"

    def initialize(@db : Merkle::Session, merkle : Merkle? = nil)
      @merkle = merkle || Merkle.new(@db)
    end

    # Write a remark against `line_stable_id`, which must be a line of
    # `note_id` now. Returns the remark as stored.
    #
    # **The snapshot is read here, under the write lock, from `blocks`**
    # (ADR-0052 decision 5): the text the anchor named at the moment the
    # remark was written, which a caller-supplied string could disagree
    # with. A caller holding unsaved edits to that line flushes first.
    #
    # `at` is a parameter so a render scenario can pin it (plan 185 S2c:
    # a card draws it, so a wall clock would change every golden).
    # `author` is a parameter so a spec can name one; nothing on the MCP
    # passes one, because there is no write tool (Paul, 2026-10-04).
    #
    # **An archived note refuses**, as every other write to one does: a
    # remark changes the note's hash, and archived is the flag that says a
    # note is not written to. Not ruled for annotations specifically --
    # chosen as the closed default.
    def annotate(note_id : Int64, line_stable_id : String, text : String,
                 author : String = DeviceId.current, at : String = Annotations.now) : Annotation
      raise Error.new("an annotation needs text") if text.strip.empty?
      in_one_window do |conn|
        note_sid, archived = conn.query_one?(
          "SELECT stable_id, archived FROM notes WHERE id = :id", note_id,
          as: {String, Bool}) || raise Error.new("no note #{note_id}")
        raise Error.new("note #{note_id} is archived") if archived
        line_text = conn.query_one?(
          "SELECT text FROM blocks WHERE stable_id = :sid AND note_id = :id",
          line_stable_id, note_id, as: String) ||
                    raise Error.new("line #{line_stable_id} is not a line of note #{note_id}")
        row = Annotation.new(Annotations.new_stable_id, note_sid, line_stable_id, author,
          at, line_text, text, nil)
        insert(conn, row)
        @merkle.touch!(note_id)
        row
      end
    end

    # One note's remarks, in reading order: live ones by their line's
    # position, then retired ones; each run by `at`, then by the row's
    # `id`. `at` is to the millisecond, so two remarks made in one
    # millisecond tie on it, and `id` keeps them in the order this copy
    # wrote them; `stable_id` would not, being random past its
    # millisecond (UUID v7). A revert re-inserts a note's rows in the
    # merkle tree's `(at, stable_id)` order (checkout.cr's revert pass),
    # so after one a tie reads in that order. A drain writes the other
    # copy's new remarks after this copy's own, and a fork copies rows
    # with no ORDER BY, so two copies can order a tie differently (plan
    # 281 backlog). A removed remark is left out unless asked (ADR-0052
    # decision 12): every count the UI draws reads through here.
    def of(note_id : Int64, include_removed : Bool = false) : Array(Annotation)
      note_sid = @db.query_one?("SELECT stable_id FROM notes WHERE id = :id", note_id, as: String)
      return [] of Annotation unless note_sid
      of_note(note_sid, include_removed)
    end

    def of_note(note_stable_id : String, include_removed : Bool = false) : Array(Annotation)
      read(<<-SQL, note_stable_id)
        SELECT #{qualified} FROM annotations a
        LEFT JOIN blocks b ON b.stable_id = a.line_stable_id AND a.retired_at IS NULL
        WHERE a.note_stable_id = :sid #{removed_clause(include_removed)}
        ORDER BY a.retired_at IS NOT NULL, b.ordinal, a.at, a.id
        SQL
    end

    # How many lines in the whole file carry at least one live remark:
    # the footer's "N remarked lines" (plan 185 S2a). Lines, not
    # remarks, on `WriteConflicts.pending_count`'s reasoning for its
    # `COUNT(DISTINCT block)`: three remarks on one line are one mark.
    # A retired remark has no line to mark, so it is not counted, and a
    # removed one is not a remark any more.
    def remarked_line_count : Int32
      @db.query_one(<<-SQL, as: Int64).to_i32
        SELECT COUNT(*) FROM (
          SELECT DISTINCT note_stable_id, line_stable_id FROM annotations
          WHERE retired_at IS NULL AND removed = 0)
        SQL
    end

    # Every remark in the file, in reading order: by note (tree order is
    # the caller's business; this is by note rowid), then as `#of`.
    def all(include_removed : Bool = false) : Array(Annotation)
      read(<<-SQL)
        SELECT #{qualified} FROM annotations a
        LEFT JOIN notes n ON n.stable_id = a.note_stable_id
        LEFT JOIN blocks b ON b.stable_id = a.line_stable_id AND a.retired_at IS NULL
        WHERE 1 = 1 #{removed_clause(include_removed)}
        ORDER BY n.id IS NULL, n.id, a.retired_at IS NOT NULL, b.ordinal, a.at, a.id
        SQL
    end

    # Remove a remark (ADR-0052 decision 11). It travels: the act is the
    # remark's next `removed_seq`, inside its hash, and a drain keeps the
    # higher count. Removing a removed remark does nothing and does not
    # count, which keeps an odd count meaning removed. A retired orphan
    # may be removed (frame O1): retirement is the file's fact, removal
    # the person's. Refused where `#annotate` refuses.
    def remove(stable_id : String, at : String = Annotations.now) : Annotation
      act(stable_id, true, at)
    end

    # Undo a removal: the same act the other way, and the next count.
    def restore(stable_id : String, at : String = Annotations.now) : Annotation
      act(stable_id, false, at)
    end

    private def act(stable_id : String, removed : Bool, at : String) : Annotation
      in_one_window do |conn|
        row = conn.query_one?("SELECT #{COLUMNS} FROM annotations WHERE stable_id = :sid", stable_id) do |rs|
          Annotations.read_row(rs)
        end || raise Error.new("no annotation #{stable_id}")
        note_id, archived = conn.query_one?(
          "SELECT id, archived FROM notes WHERE stable_id = :sid", row.note_stable_id,
          as: {Int64, Bool}) || raise Error.new("annotation #{stable_id}'s note is gone")
        raise Error.new("note #{note_id} is archived") if archived
        next row if row.removed? == removed
        seq = row.removed_seq + 1
        conn.exec("UPDATE annotations SET removed = :removed, removed_seq = :seq, removed_at = :at " \
                  "WHERE stable_id = :sid", removed ? 1 : 0, seq, at, stable_id)
        @merkle.touch!(note_id)
        row.copy_with(removed: removed, removed_seq: seq, removed_at: at)
      end
    end

    # Write `row` as it is, except `retired_at`, which is this file's own
    # fact: an existing row keeps the one it has, and a new row is retired
    # now if its line is not here. The one insert path, so a drained or
    # restored remark is retired by the same rule the triggers apply.
    #
    # Upsert on `stable_id`. On conflict the anchor moves and the removal
    # state is the caller's -- a drain hands the merged state (ADR-0052
    # decision 10), a revert the target's. Every other column is immutable
    # (decision 6), so a caller handing a different `text` for a known id
    # is a bug upstream, refused there.
    def self.write(conn : DB::Connection, row : Annotation) : Nil
      conn.exec(<<-SQL, row.stable_id, row.note_stable_id, row.line_stable_id, row.author, row.at, row.line_text, row.text, row.removed? ? 1 : 0, row.removed_seq, row.removed_at)
        INSERT INTO annotations (stable_id, note_stable_id, line_stable_id, author, at, line_text, text, retired_at,
                                 removed, removed_seq, removed_at)
        VALUES (:sid, :note, :line, :author, :at, :line_text, :text,
                CASE WHEN EXISTS (SELECT 1 FROM blocks WHERE stable_id = :line) THEN NULL
                     ELSE strftime('%Y-%m-%dT%H:%M:%fZ', 'now') END,
                :removed, :seq, :removed_at)
        ON CONFLICT (stable_id) DO UPDATE SET
          line_stable_id = excluded.line_stable_id,
          retired_at = CASE
            WHEN EXISTS (SELECT 1 FROM blocks WHERE stable_id = excluded.line_stable_id) THEN NULL
            ELSE COALESCE(annotations.retired_at, excluded.retired_at) END,
          removed = excluded.removed,
          removed_seq = excluded.removed_seq,
          removed_at = excluded.removed_at
        SQL
    end

    def self.new_stable_id : String
      UUID.v7.hexstring
    end

    # The `strftime` every timestamp column in this schema defaults to,
    # taken in Crystal so the value is in hand before the insert.
    def self.now : String
      Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%LZ")
    end

    def self.read_row(rs : DB::ResultSet) : Annotation
      Annotation.new(rs.read(String), rs.read(String), rs.read(String), rs.read(String),
        rs.read(String), rs.read(String), rs.read(String), rs.read(String?),
        rs.read(Int64) == 1, rs.read(Int64), rs.read(String?))
    end

    # `AND a.removed = 0` unless the caller asked for removed remarks too.
    private def removed_clause(include_removed : Bool) : String
      include_removed ? "" : "AND a.removed = 0"
    end

    private def insert(conn : DB::Connection, row : Annotation) : Nil
      Annotations.write(conn, row)
    end

    private def qualified : String
      COLUMNS.split(", ").map { |c| "a.#{c}" }.join(", ")
    end

    private def read(sql : String, *args) : Array(Annotation)
      rows = [] of Annotation
      @db.query(sql, *args) { |rs| rs.each { rows << Annotations.read_row(rs) } }
      rows
    end

    # `Guidance#in_one_window`, for its reason: the row and its rehash
    # commit together, so a failed `touch!` leaves no remark the tree does
    # not hash.
    private def in_one_window(&)
      WriteTransaction.open(@db) do |conn|
        session = @db
        @db = conn
        begin
          @merkle.on_connection(conn) { yield conn }
        ensure
          @db = session
        end
      end
    end
  end
end
