require "digest/sha256"
require "json"
require "../device_id"
require "../migrate"
require "../wiki_links"
require "../write_transaction"

module Burl
  module Recipe
    # Which todo.txt lines may start their recipe by themselves on this
    # computer (Paul, REVIEW 2894): the ones a person wrote in its window.
    # Any other line that is due waits for a press.
    #
    # A line's record is its id and what it asks for: the recipes it links,
    # by note id, its `due:` and its `rec:` (`Parts`). A line whose parts
    # changed any other way than in the window has no record for what it now
    # says, so it waits.
    #
    # The records are rows of `recipe_acceptance`, under `line:<line id>` in
    # place of a note's id. Like an accept, a row belongs to one computer, a
    # copied file carries it, and no merge brings one in. A table of its own
    # would be a new notebook format, which every older burl opens read-only;
    # these rows move to one when the format next changes for another reason.
    class TodoLines
      PREFIX = "line:"

      # The key of the row that says the upgrade pass is done (`.pass!`).
      PASSED = "todo-lines"

      # How a record was made. After a press the next `rec:` line has a
      # record only when it is not due yet, so one press starts one run.
      enum Made
        Typed
        Press
        Upgrade
        Run
      end

      # What a line asks for. `recipes` are the stable ids of the recipe
      # notes it links, in order.
      record Parts, recipes : Array(String), due : String, rec : String? do
        def digest : Bytes
          Digest::SHA256.digest("#{due}\n#{rec}\n#{recipes.join('\n')}")
        end
      end

      # A stored record. `used` is set by the tick that ended the line.
      record Row, digest : Bytes, made : Made, used : Bool

      # Everything is read and written on `notes`' own session, so that inside
      # `Notes#atomically` a record commits with the line it is of.
      def initialize(@notes : Notes, @device_id : String = DeviceId.current)
      end

      # What `text` asks for, or nil for a line that schedules no recipe.
      # Ticked or not makes no difference here.
      def parts(text : String) : Parts?
        due = text.match(TodoSchedule::DUE).try(&.[1]) || return nil
        recipes = WikiLinks.extract(text).compact_map do |ref|
          note = @notes.resolve_ref(ref).try { |id| @notes.find(id) }
          note.stable_id if note && note.format == FORMAT
        end
        return nil if recipes.empty?
        Parts.new(recipes, due, text.match(TodoSchedule::REC).try(&.[0].strip))
      end

      # Whether line `id`, reading `text`, may start its recipe unasked.
      #
      # This is the one place that decides it. A line with no record waits,
      # and so does every line while the upgrade pass has not run or could
      # not (`.pass!`).
      def yours?(id : String?, text : String) : Bool
        row = id.try { |known| stored(known) } || return false
        !row.used && row.digest == parts(text).try(&.digest)
      end

      # Records line `id` as it reads in `text`. Nothing for a line that
      # schedules no recipe.
      def record!(id : String, text : String, made : Made = Made::Typed) : Nil
        asked = parts(text) || return
        WriteTransaction.open(@notes.session) { |conn| TodoLines.put!(conn, @device_id, id, asked, made) }
      end

      # The line was ticked: its record is used up. The row stays, so that a
      # person who unticks the line in the window has it back (`#unticked!`).
      def ticked!(id : String) : Nil
        row = stored(id) || return
        mark!(id, row.made, used: true) unless row.used
      end

      # A person unticked the line in this computer's window. A line that
      # never had a record, or asks for something else now, still waits.
      def unticked!(id : String, text : String) : Nil
        row = stored(id) || return
        mark!(id, row.made, used: false) if row.used && row.digest == parts(text).try(&.digest)
      end

      # A person's edit in this computer's window: `lines` are a todo.txt
      # note's lines as they saved them, `before` the ones their editor held
      # until then. A line someone else changed is in both, so it is no
      # edit of theirs.
      def edited!(before : Array({String, String}), lines : Array({String, String})) : Nil
        was = before.to_h
        lines.each do |id, now|
          next if was[id]? == now
          wrote!(id, was[id]?, now, before)
        end
        kept = lines.map(&.[0]).to_set
        before.each { |id, _| forget!(id) if !kept.includes?(id) && stored(id) && @notes.blocks.find(id).nil? }
      end

      # The person changed line `id` from `was` (nil for a new line) to
      # `now`: ticked it, unticked it, or changed what it asks for. Any other
      # change leaves its record, or its having none, as it was.
      #
      # A line in `before` that waits is not made theirs by being moved or
      # split onto another id: what it asks for is still what someone else
      # wrote. A line of theirs stays theirs when it is moved the same way.
      def wrote!(id : String, was : String?, now : String, before : Array({String, String}) = [] of {String, String}) : Nil
        return ticked!(id) if ticked?(now)
        asked = parts(now) || return
        if was && parts(was).try(&.digest) == asked.digest
          unticked!(id, now) if ticked?(was)
        else
          same = before.select { |_, text| !ticked?(text) && parts(text).try(&.digest) == asked.digest }
          record!(id, now) if same.empty? || same.any? { |other, text| yours?(other, text) }
        end
      end

      # Uses up the record of every line that is ticked, whoever ticked it, so
      # that an untick from anywhere but the window makes the line wait. Each
      # due check calls it. It writes only when there is one to use up.
      def settle! : Nil
        rows = @notes.session.query_all(<<-SQL, @device_id, PREFIX.size, PREFIX, PREFIX.size + 1, as: String)
          SELECT b.stable_id FROM recipe_acceptance a
          JOIN blocks b ON b.stable_id = substr(a.note_stable_id, ?4)
          WHERE a.device = ?1 AND substr(a.note_stable_id, 1, ?2) = ?3
            AND substr(b.text, 1, 2) = 'x ' AND instr(a.reach, '"used"') = 0
          SQL
        rows.each { |id| ticked!(id) }
      end

      private def ticked?(text : String) : Bool
        text.starts_with?("x ")
      end

      def stored(id : String) : Row?
        digest, raw = @notes.session.query_one?(<<-SQL, PREFIX + id, @device_id, as: {Bytes, String?}) || return nil
          SELECT recipe_hash, reach FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?
          SQL
        kept = Hash(String, String).from_json(raw || "{}")
        Row.new(digest, Made.parse(kept["made"]), kept.has_key?("used"))
      rescue JSON::ParseException | TypeCastError | KeyError | ArgumentError
        nil
      end

      private def forget!(id : String) : Nil
        WriteTransaction.open(@notes.session) do |conn|
          conn.exec("DELETE FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?", PREFIX + id, @device_id)
        end
      end

      private def mark!(id : String, made : Made, used : Bool) : Nil
        WriteTransaction.open(@notes.session) do |conn|
          conn.exec("UPDATE recipe_acceptance SET reach = ? WHERE note_stable_id = ? AND device = ?",
            TodoLines.kept(made, used), PREFIX + id, @device_id)
        end
      end

      # Whether the next opening that writes will make the upgrade pass. A
      # reader that does not write counts due lines ahead of it
      # (`TodoSchedule.expected`). The first read answers for a notebook that
      # has had the pass.
      def pass_due? : Bool
        !TodoLines.passed?(@notes.session, @device_id) && TodoLines.accepted_any?(@notes.session, @device_id)
      end

      def self.passed?(db : Merkle::Session, device : String) : Bool
        !db.query_one?("SELECT 1 FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?",
          PASSED, device, as: Int64).nil?
      end

      def self.accepted_any?(db : Merkle::Session, device : String) : Bool
        !db.query_one?("SELECT 1 FROM recipe_acceptance WHERE device = ? AND note_stable_id != ? " \
                       "AND substr(note_stable_id, 1, ?) != ? LIMIT 1",
          device, PASSED, PREFIX.size, PREFIX, as: Int64).nil?
      end

      # The upgrade (Paul, REVIEW 2894, choice B): the lines already in a
      # notebook where this computer has accepted a recipe count as the
      # person's. Called once per opening by `Migrate.run`, inside its
      # transaction, so nothing can bring a line in before it. A notebook
      # with no accept here gets no row at all: its first accept writes the
      # one that says there is nothing to pass (`Acceptance#accept!`).
      #
      # A line that cannot be read is left without a record, and the pass is
      # still done. Any other error leaves the pass for the next opening, does
      # not stop this one, and until then the lines wait.
      def self.pass!(conn : DB::Connection, device : String) : Nil
        return if passed?(conn, device) || !accepted_any?(conn, device)
        conn.exec "SAVEPOINT todo_lines"
        begin
          lines = new(Notes.new(conn, device), device)
          dated(conn).each do |id, text|
            asked = lines.parts(text) rescue nil
            put!(conn, device, id, asked, Made::Upgrade) if asked
          end
          passed!(conn, device)
        rescue
          conn.exec "ROLLBACK TO todo_lines"
        end
        conn.exec "RELEASE todo_lines"
      end

      # The unticked lines with a `due:`, in every todo.txt note.
      private def self.dated(conn : DB::Connection) : Array({String, String})
        rows = conn.query_all(<<-SQL, as: {String, String})
          SELECT b.stable_id, b.text FROM blocks b JOIN notes n ON n.id = b.note_id
          WHERE n.format = 'todotxt' AND instr(b.text, 'due:') > 0
          SQL
        rows.reject { |_, text| text.starts_with?("x ") }
      end

      # Says the pass is done, in the caller's transaction.
      def self.passed!(conn : DB::Connection, device : String) : Nil
        conn.exec("INSERT OR IGNORE INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach) " \
                  "VALUES (?, ?, x'', '{}')", PASSED, device)
      end

      protected def self.put!(conn : DB::Connection, device : String, id : String, asked : Parts, made : Made) : Nil
        conn.exec(<<-SQL, PREFIX + id, device, asked.digest, kept(made, false))
          INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(note_stable_id, device)
            DO UPDATE SET recipe_hash = excluded.recipe_hash,
                          reach = excluded.reach,
                          accepted_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
          SQL
      end

      protected def self.kept(made : Made, used : Bool) : String
        row = {"made" => made.to_s.downcase}
        row["used"] = "yes" if used
        row.to_json
      end
    end
  end

  Migrate.opening = ->Recipe::TodoLines.pass!(DB::Connection, String)
end
