require "./merkle"
require "./write_transaction"

module Burl
  # Stamps (plan 1857, ADR-0062 design F): a shader or a picture pinned to a
  # spot on one note's page.
  #
  # A stamp is not on a line: `x` and `y` are its top-left corner in the
  # note's content space, in eighths of a cell, from the top-left of the
  # note's content, which is the same space in every format because every
  # note body is drawn by one function. Paul, 2026-11-27: it is stuck to the
  # note, scrolls with it, and keeps its spot when the text above changes.
  # Nothing about a line is stored, so nothing an edit does can orphan one.
  #
  # A stamp is a row of two identity tables, outside every note's hash, that
  # a drain unions by `IDENTITY_KEYS` (`stamps` by `stable_id`,
  # `stamp_removals` by `lineage`). The union only inserts, so **a row is
  # immutable** and everything that changes a stamp is a new row:
  #
  # - **Moving.** `#move` adds a row for the same `lineage` with the new
  #   spot and a later `at`. Two machines that move the same stamp leave two
  #   rows, and every copy draws the same one.
  # - **Removal.** `#remove` adds a `stamp_removals` row for the lineage,
  #   which hides every row of the stamp.
  #
  # `#live` is the drawing rule: per lineage not removed, the newest row (by
  # `at`, then `stable_id`).
  class Stamps
    class Error < Exception; end

    ANIMATIONS = {"once", "perpetual"}

    record Stamp,
      stable_id : String,
      lineage : String,
      note_stable_id : String,
      shader : String,
      animation : String,
      x : Int32,
      y : Int32,
      size_cells : Int32,
      image_hash : String?,
      caption : String?,
      at : String

    COLUMNS = "stable_id, lineage, note_stable_id, shader, animation, x, y, size_cells, image_hash, caption, at"

    def initialize(@db : Merkle::Session)
    end

    # Pins a stamp at (`x`, `y`) on `note_id`'s page. Its lineage is its own
    # id. Refuses an archived note, an animation other than once or
    # perpetual, a spot out of range and a malformed hash or caption (the
    # table's own CHECKs say the same).
    def place(note_id : Int64, shader : String, x : Int32, y : Int32,
              animation : String = "once", size_cells : Int32 = 2,
              image_hash : String? = nil, caption : String? = nil, at : String? = nil) : Stamp
      raise Error.new("a stamp's animation is once or perpetual") unless ANIMATIONS.includes?(animation)
      raise Error.new("a stamp needs a shader") if shader.empty?
      raise Error.new("a stamp's spot is not negative") if x < 0 || y < 0
      raise Error.new("a stamp is at least one cell") if size_cells < 1
      if hash = image_hash
        unless hash.size == 64 && hash.each_char.all? { |c| c.ascii_number? || ('a'..'f').includes?(c) }
          raise Error.new("a sticker's picture is named by its 64-character content hash")
        end
      end
      if text = caption
        raise Error.new("a caption is 1 to 60 characters") unless (1..60).includes?(text.size)
      end
      WriteTransaction.open(@db) do |conn|
        note_sid, archived = conn.query_one?(
          "SELECT stable_id, archived FROM notes WHERE id = :id", note_id,
          as: {String, Bool}) || raise Error.new("no note #{note_id}")
        raise Error.new("note #{note_id} is archived") if archived
        id = Blocks.new_stable_id
        row = Stamp.new(id, id, note_sid, shader, animation, x, y, size_cells, image_hash, caption, at || Stamps.now)
        Stamps.insert(conn, row)
        row
      end
    end

    # Moves the stamp `lineage` to (`x`, `y`): a new row with the old row's
    # shader, size, picture and caption and a strictly later `at`, so it is
    # the one drawn even when this machine's clock is behind the machine that
    # wrote the row it replaces. False when there is no such live stamp.
    def move(lineage : String, x : Int32, y : Int32, at : String? = nil) : Bool
      raise Error.new("a stamp's spot is not negative") if x < 0 || y < 0
      WriteTransaction.open(@db) do |conn|
        current = newest(conn, lineage) || return false
        return false if conn.query_one?("SELECT 1 FROM stamp_removals WHERE lineage = :l", lineage, as: Int64)
        Stamps.insert(conn, Stamp.new(Blocks.new_stable_id, lineage, current.note_stable_id, current.shader,
          current.animation, x, y, current.size_cells, current.image_hash, current.caption,
          later_than(current.at, at)))
        true
      end
    end

    # Removes the stamp `lineage` (any of its rows' lineage). False when it
    # was already removed or there is no such stamp.
    def remove(lineage : String, at : String? = nil) : Bool
      WriteTransaction.open(@db) do |conn|
        return false unless conn.query_one?("SELECT 1 FROM stamps WHERE lineage = :l LIMIT 1", lineage, as: Int64)
        conn.exec("INSERT OR IGNORE INTO stamp_removals (lineage, at) VALUES (:l, :at)",
          lineage, at || Stamps.now).rows_affected > 0
      end
    end

    # The stamps a note draws: per lineage not removed, the newest row (by
    # `at`, then `stable_id`, which every copy holds alike); in drawing
    # order, oldest first.
    def live(note_stable_id : String) : Array(Stamp)
      rows = [] of Stamp
      @db.query(<<-SQL, note_stable_id) { |rs| rs.each { rows << Stamps.read_row(rs) } }
        SELECT #{stamp_columns("s")} FROM stamps s
        WHERE s.note_stable_id = :sid
          AND s.lineage NOT IN (SELECT lineage FROM stamp_removals)
          AND NOT EXISTS (
            SELECT 1 FROM stamps t
            WHERE t.lineage = s.lineage
              AND (t.at > s.at OR (t.at = s.at AND t.stable_id > s.stable_id)))
        ORDER BY s.at, s.stable_id
        SQL
      rows
    end

    # Every row of a note's stamps, superseded ones included, for specs and
    # tools; `#live` is what is drawn.
    def rows(note_stable_id : String) : Array(Stamp)
      rows = [] of Stamp
      @db.query("SELECT #{COLUMNS} FROM stamps WHERE note_stable_id = :sid ORDER BY at, stable_id",
        note_stable_id) { |rs| rs.each { rows << Stamps.read_row(rs) } }
      rows
    end

    # Every picture any sticker in the file has used, as content hashes, each
    # once, most recently used first (plan 1857 PICTURE-REOPEN: Paul's
    # answers B, A and newest first). A use is any row: a removed sticker's
    # rows still count, and a move is a newer row. Ties fall to the hash, so
    # every copy lists them alike.
    def pictures_used : Array(String)
      hashes = [] of String
      @db.query(<<-SQL) { |rs| rs.each { hashes << rs.read(String) } }
        SELECT image_hash FROM stamps
        WHERE image_hash IS NOT NULL
        GROUP BY image_hash
        ORDER BY MAX(at) DESC, image_hash
        SQL
      hashes
    end

    def self.insert(conn : DB::Connection, row : Stamp) : Nil
      conn.exec("INSERT INTO stamps (#{COLUMNS}) VALUES (:a, :b, :c, :d, :e, :f, :g, :h, :i, :j, :k)",
        row.stable_id, row.lineage, row.note_stable_id, row.shader, row.animation,
        row.x, row.y, row.size_cells, row.image_hash, row.caption, row.at)
    end

    def self.read_row(rs : DB::ResultSet) : Stamp
      Stamp.new(rs.read(String), rs.read(String), rs.read(String), rs.read(String), rs.read(String),
        rs.read(Int64).to_i32, rs.read(Int64).to_i32, rs.read(Int64).to_i32,
        rs.read(String?), rs.read(String?), rs.read(String))
    end

    # The `at` every timestamp column here uses, taken in Crystal so the
    # value is in hand before the insert.
    def self.now : String
      Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%LZ")
    end

    private def newest(conn : DB::Connection, lineage : String) : Stamp?
      conn.query_one?("SELECT #{COLUMNS} FROM stamps WHERE lineage = :l ORDER BY at DESC, stable_id DESC LIMIT 1",
        lineage) { |rs| Stamps.read_row(rs) }
    end

    # `wanted` (or now) unless that is not after `previous`, in which case a
    # millisecond after `previous`: a move must win over the row it moves.
    private def later_than(previous : String, wanted : String?) : String
      candidate = wanted || Stamps.now
      return candidate if candidate > previous
      (Time.parse_rfc3339(previous) + 1.millisecond).to_utc.to_s("%Y-%m-%dT%H:%M:%S.%LZ")
    end

    private def stamp_columns(alias_name : String) : String
      COLUMNS.split(", ").map { |c| "#{alias_name}.#{c}" }.join(", ")
    end
  end
end
