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
    # a card draws it, so a wall clock would change every golden). Left
    # nil, it is `.next_at`: never earlier than a remark already on the
    # line. `author` is a person's device id unless the caller names
    # another. burl-mcp names its agent (`burl_annotation_add`, slice 5).
    #
    # **An archived note refuses**, as every other write to one does: a
    # remark changes the note's hash, and archived is the flag that says a
    # note is not written to. Not ruled for annotations specifically --
    # chosen as the closed default.
    def annotate(note_id : Int64, line_stable_id : String, text : String,
                 author : String = DeviceId.current, at : String? = nil) : Annotation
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
        at ||= Annotations.next_at(conn, line_stable_id)
        row = Annotation.new(Annotations.new_stable_id, note_sid, line_stable_id, author,
          at, line_text, text, nil)
        insert(conn, row)
        @merkle.touch!(note_id)
        row
      end
    end

    # One note's remarks, in reading order: live ones by their line's
    # position, then retired ones; each run by `at`, then by `stable_id`.
    # A tie on `at` sorts on `stable_id` because every copy holds the same
    # one, so copies that meet read a tie alike. The local rowid would
    # not: a drain inserts the other copy's remarks after this copy's
    # own, so two copies would show a tie in opposite orders. `#next_at`
    # makes such ties likely, since two slow clocks answering one remark
    # both stamp its `at` + 1 ms (annotations_reply_order_spec). It is
    # also the merkle tree's `(at, stable_id)` order, which a revert
    # re-inserts by (checkout.cr's revert pass). A removed remark is left
    # out unless asked (ADR-0052 decision 12): every count the UI draws
    # reads through here.
    def of(note_id : Int64, include_removed : Bool = false) : Array(Annotation)
      note_sid = @db.query_one?("SELECT stable_id FROM notes WHERE id = :id", note_id, as: String)
      return [] of Annotation unless note_sid
      of_note(note_sid, include_removed)
    end

    def of_note(note_stable_id : String, include_removed : Bool = false) : Array(Annotation)
      read(<<-SQL, note_stable_id)
        SELECT #{annotation_columns} FROM annotations a
        LEFT JOIN blocks b ON b.stable_id = a.line_stable_id AND a.retired_at IS NULL
        WHERE a.note_stable_id = :sid #{removed_clause(include_removed)}
        ORDER BY a.retired_at IS NOT NULL, b.ordinal, a.at, a.stable_id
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
        SELECT #{annotation_columns} FROM annotations a
        LEFT JOIN notes n ON n.stable_id = a.note_stable_id
        LEFT JOIN blocks b ON b.stable_id = a.line_stable_id AND a.retired_at IS NULL
        WHERE 1 = 1 #{removed_clause(include_removed)}
        ORDER BY n.id IS NULL, n.id, a.retired_at IS NOT NULL, b.ordinal, a.at, a.stable_id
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

    # Writes `row` on `conn` exactly as it is, retirement included: a
    # fork copies home's remarks verbatim (plan 2184 RECORDS-5, ADR-0069 R1).
    def self.copy_in!(conn : DB::Connection, row : Annotation) : Nil
      conn.exec(<<-SQL, row.stable_id, row.note_stable_id, row.line_stable_id, row.author, row.at, row.line_text, row.text, row.retired_at, row.removed? ? 1 : 0, row.removed_seq, row.removed_at)
        INSERT INTO annotations (stable_id, note_stable_id, line_stable_id, author, at, line_text, text, retired_at, removed, removed_seq, removed_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        SQL
    end

    # Every row of note `note_sid` on `session` in table order, or only
    # the ones not removed.
    def self.rows_of_note(session : DB::Database | DB::Connection, note_sid : String,
                          live_only : Bool = false) : Array(Annotation)
      rows_where(session, "WHERE note_stable_id = ?#{live_only ? " AND removed = 0" : ""}", note_sid)
    end

    # Every row on `schema` of `conn`'s file, in table order.
    def self.rows_on(conn : DB::Connection, schema : String = "main") : Array(Annotation)
      rows = [] of Annotation
      conn.query("SELECT #{COLUMNS} FROM #{Sql.quote_identifier(schema)}.annotations") { |rs| rs.each { rows << read_row(rs) } }
      rows
    end

    # The rows written after row `id`, oldest first: a phone's remarks
    # not yet sent home (`PhoneEngine.unsent_remarks`).
    def self.rows_after(session : DB::Database | DB::Connection, id : Int64) : Array(Annotation)
      rows_where(session, "WHERE id > ? ORDER BY id", id)
    end

    # The rows `author` wrote, oldest first.
    def self.rows_by(session : DB::Database | DB::Connection, author : String) : Array(Annotation)
      rows_where(session, "WHERE author = ? ORDER BY id", author)
    end

    # The newest row's id, 0 with none.
    def self.last_id(session : DB::Database | DB::Connection) : Int64
      session.query_one("SELECT coalesce(max(id), 0) FROM annotations", as: Int64)
    end

    # Every retired row's stable id and when it retired, by stable id.
    def self.retired(session : DB::Database | DB::Connection) : Array({String, String})
      session.query_all("SELECT stable_id, retired_at FROM annotations WHERE retired_at IS NOT NULL ORDER BY stable_id",
        as: {String, String})
    end

    # Marks remark `stable_id` retired at `at`, as the side it came from
    # holds it (`SyncExchange.copy_rows!`).
    def self.retire!(conn : DB::Connection, stable_id : String, at : String) : Nil
      conn.exec "UPDATE annotations SET retired_at = ? WHERE stable_id = ?", at, stable_id
    end

    # The id of the note remark `stable_id` is on, or nil for no such
    # remark or note.
    def self.note_id_of(session : DB::Database | DB::Connection, stable_id : String) : Int64?
      session.query_one?("SELECT n.id FROM annotations a JOIN notes n ON n.stable_id = a.note_stable_id " \
                         "WHERE a.stable_id = ?", stable_id, as: Int64)
    end

    # Deletes every row of note `note_sid`, removed or not: a revert, the
    # one place a remark row is deleted (`Checkout`).
    def self.drop_note!(conn : DB::Connection, note_sid : String) : Nil
      conn.exec "DELETE FROM annotations WHERE note_stable_id = ?", note_sid
    end

    private def self.rows_where(session : DB::Database | DB::Connection, where : String, arg : String | Int64) : Array(Annotation)
      rows = [] of Annotation
      session.query("SELECT #{COLUMNS} FROM annotations #{where}", arg) { |rs| rs.each { rows << read_row(rs) } }
      rows
    end

    def self.new_stable_id : String
      UUID.v7.hexstring
    end

    # The `strftime` every timestamp column in this schema defaults to,
    # taken in Crystal so the value is in hand before the insert.
    def self.now : String
      stamp(Time.utc)
    end

    # The `at` a new remark on `line_stable_id` gets: now, or 1 ms after
    # the latest remark already on that line if that is later (plan 185
    # slice 5, ruled 2026-11-16). A line's remarks are read in `at` order,
    # and a reply must read after the remarks its writer saw, even when
    # this machine's clock runs behind the one that wrote them.
    #
    # Every remark on the line counts, removed ones included, because the
    # writer saw those too. The latest is taken over parsed times, not the
    # strings: a drained `at` in a shape this build does not parse is
    # skipped alone, and cannot hide the rest of the line.
    #
    # The cost, accepted (coordinator, 2026-11-16): a remark stamped by a
    # clock running far AHEAD drags every later remark on its line after
    # it, at +1 ms, +2 ms and on. The order stays right, but those
    # remarks' times read wrong, for good, since `at` is hashed content.
    # Capping the clamp was declined, because a reply would then sort
    # above the far-ahead remark it answers. Ordering by what each writer
    # saw would need the `re` field Paul dropped on 2026-10-04.
    def self.next_at(conn : DB::Connection, line_stable_id : String) : String
      now = Time.utc
      stamps = conn.query_all("SELECT at FROM annotations WHERE line_stable_id = :line",
        line_stable_id, as: String)
      after = stamps.compact_map { |at| parse_at(at) }.max?.try(&.+(1.millisecond))
      stamp(after && after > now ? after : now)
    end

    # A stored `at`, or nil when it is not a time this schema wrote. A
    # foreign stamp cannot be ordered against, so the clamp ignores it
    # rather than refusing the remark.
    private def self.parse_at(at : String) : Time?
      Time.parse_iso8601(at)
    rescue Time::Format::Error
      nil
    end

    private def self.stamp(time : Time) : String
      time.to_s("%Y-%m-%dT%H:%M:%S.%LZ")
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

    private def annotation_columns : String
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
