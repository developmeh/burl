require "digest/sha256"
require "json"
require "../device_id"
require "../accept_signature"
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
    # would move every render picture by the file size in the footer, so
    # these rows move to one with a format step that moves them anyway.
    class TodoLines
      PREFIX = "line:"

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
      # so a line that was in the notebook before a burl on this computer
      # wrote it waits too.
      def yours?(id : String?, text : String) : Bool
        row = id.try { |known| stored(known) } || return false
        !row.used && row.digest == parts(text).try(&.digest)
      end

      # Records line `id` as it reads in `text`. Nothing for a line that
      # schedules no recipe.
      #
      # The record is signed with this computer's host key (`#put!`). A
      # press that cannot be signed raises `AcceptSignature::NoKey`; any
      # other record that cannot be is not made, and the line waits.
      def record!(id : String, text : String, made : Made = Made::Typed) : Nil
        asked = parts(text) || return
        WriteTransaction.open(@notes.session) { |conn| put!(conn, id, asked, made) }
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
        unsettled.each { |id| ticked!(id) }
      end

      # The ticked lines whose record is not used up yet, by their ids.
      def unsettled : Array(String)
        @notes.session.query_all(<<-SQL, @device_id, PREFIX.size, PREFIX, PREFIX.size + 1, as: String)
          SELECT b.stable_id FROM recipe_acceptance a
          JOIN blocks b ON b.stable_id = substr(a.note_stable_id, ?4)
          WHERE a.device = ?1 AND substr(a.note_stable_id, 1, ?2) = ?3
            AND substr(b.text, 1, 2) = 'x ' AND instr(a.reach, '"used"') = 0
          SQL
      end

      private def ticked?(text : String) : Bool
        text.starts_with?("x ")
      end

      # Line `id`'s record, when this computer's host key signed it as a
      # line's record for this notebook, this line, and exactly what the row
      # holds (`#signed`). Any other row is none: one that came inside a file,
      # one from before format 46, one whose columns were changed since, and
      # a recipe's accept moved under a line's id. This is the one read of a
      # line's record that decides anything.
      def stored(id : String) : Row?
        signed(id).try(&.[0])
      end

      # The record with the time its row was given.
      private def signed(id : String) : {Row, String}?
        session = @notes.session
        found = session.query_one?(<<-SQL, PREFIX + id, @device_id, as: {Bytes, String?, String, Bytes?})
          SELECT recipe_hash, reach, accepted_at, signature FROM recipe_acceptance
           WHERE note_stable_id = ? AND device = ?
          SQL
        digest, raw, at, signature = found || return nil
        claim = claim(session, id, digest, raw || "", at) || return nil
        return nil unless AcceptSignature.signed?(claim, signature)
        kept = Hash(String, String).from_json(raw || "{}")
        {Row.new(digest, Made.parse(kept["made"]), kept.has_key?("used")), at}
      rescue JSON::ParseException | TypeCastError | KeyError | ArgumentError
        nil
      end

      # What a line's record says, as its signature covers it: the line, what
      # it asks for, and how the record was made and whether it is used up,
      # as the row holds them. Its kind is a line's, so it is never a
      # recipe's accept, whatever id its row is put under.
      private def claim(session, id : String, digest : Bytes, kept : String,
                        at : String) : AcceptSignature::Claim?
        notebook = session.query_one?("SELECT id FROM notebook_identity", as: String) || return nil
        AcceptSignature::Claim.new(AcceptSignature::Kind::Line, notebook, id, digest, kept, @device_id, at)
      end

      private def forget!(id : String) : Nil
        WriteTransaction.open(@notes.session) do |conn|
          conn.exec("DELETE FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?", PREFIX + id, @device_id)
        end
      end

      # Marks the record used up, or not, and signs it again under the time
      # it has, with the key this computer already has. With no key by now a
      # record that was to be used up is removed, so the line waits, and one
      # that was to come back stays used up.
      private def mark!(id : String, made : Made, used : Bool) : Nil
        row, at = signed(id) || return
        kept = TodoLines.kept(made, used)
        WriteTransaction.open(@notes.session) do |conn|
          signature = claim(conn, id, row.digest, kept, at).try { |said| AcceptSignature.sign_again(said) }
          if signature
            conn.exec("UPDATE recipe_acceptance SET reach = ?, signature = ? WHERE note_stable_id = ? AND device = ?",
              kept, signature, PREFIX + id, @device_id)
          elsif used
            conn.exec("DELETE FROM recipe_acceptance WHERE note_stable_id = ? AND device = ?", PREFIX + id, @device_id)
          end
        end
      end

      # Writes line `id`'s record, signed. A person's own writing and their
      # press may make this computer's key. A record a run leaves for the
      # next `rec:` line is signed only with the key that is there, since no
      # person is. Only the press says so when there is no key.
      private def put!(conn : DB::Connection, id : String, asked : Parts, made : Made) : Nil
        kept = TodoLines.kept(made, false)
        at = AcceptSignature.now
        said = claim(conn, id, asked.digest, kept, at) || return
        signature = made.run? ? AcceptSignature.sign_again(said) : written(said, made)
        return unless signature
        conn.exec(<<-SQL, PREFIX + id, @device_id, asked.digest, kept, at, signature)
          INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at, signature)
          VALUES (?, ?, ?, ?, ?, ?)
          ON CONFLICT(note_stable_id, device)
            DO UPDATE SET recipe_hash = excluded.recipe_hash,
                          reach = excluded.reach,
                          accepted_at = excluded.accepted_at,
                          signature = excluded.signature
          SQL
      end

      # A person's record, signed. Nil, for anything but a press, when this
      # computer has no key and none can be made.
      private def written(said : AcceptSignature::Claim, made : Made) : Bytes?
        AcceptSignature.sign(said)
      rescue ex : AcceptSignature::NoKey
        raise ex if made.press?
        nil
      end

      protected def self.kept(made : Made, used : Bool) : String
        row = {"made" => made.to_s.downcase}
        row["used"] = "yes" if used
        row.to_json
      end
    end
  end
end
