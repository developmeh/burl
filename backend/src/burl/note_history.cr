module Burl
  # The history panel's list (plan 285 HV2, REVIEW 2138): a note's
  # `note_log` rows (ADR-0067), newest first, each in the words the
  # panel draws. The words are here rather than in burl-ui so a spec can
  # read them without a window.
  #
  # With `with_children` (the panel's "with the notes under it", on by
  # default), the list is the note's rows and every row of a note under
  # it, plus each `delete` row whose `from_parent` is one of them: a
  # deleted child has left the subtree for Deleted, and that row is how
  # it is found under its old parent (REVIEW 2058).
  module NoteHistory
    record Item,
      entry : NoteLog::Entry,
      # "TODAY", "YESTERDAY", or the date, as "MON 30 NOV" ("MON 30 NOV
      # 2025" in another year), in the zone the list was made for.
      day : String,
      # "10:42".
      time : String,
      # "Welcome edited", "\"Getting started\" deleted".
      title : String,
      # "+1 line", "renamed, was \"Start\"", "version not kept". Empty when
      # there is nothing to add.
      detail : String,
      # The entry carries Roll back: its version is kept and its note is
      # in the tree, outside Deleted.
      roll_back : Bool,
      # The entry carries Restore: a `delete` whose note is still in Deleted.
      restore : Bool

    # How many rows one list reads at most.
    LIMIT = 1000

    def self.list(db : DB::Database | DB::Connection, merkle : Merkle, stable_id : String,
                  with_children : Bool = true, now : Time = Time.utc,
                  location : Time::Location = Time::Location.load_local,
                  limit : Int32 = LIMIT) : Array(Item)
      entries = rows(db, stable_id, with_children, limit)
      reader = Reader.new(db, merkle, stable_id)
      entries.map { |entry| reader.item(entry, now, location) }
    end

    # The rows, newest first.
    private def self.rows(db, stable_id : String, with_children : Bool, limit : Int32) : Array(NoteLog::Entry)
      sql = if with_children
              <<-SQL
                WITH RECURSIVE sub(id, stable_id) AS (
                  SELECT id, stable_id FROM notes WHERE stable_id = :sid
                  UNION ALL
                  SELECT n.id, n.stable_id FROM notes n JOIN sub ON n.parent_id = sub.id)
                SELECT seq, at, note, kind, version, from_parent, from_sort_key, by
                  FROM note_log
                 WHERE note IN (SELECT stable_id FROM sub)
                    OR note = :sid
                    OR (kind = 'delete' AND from_parent IN (SELECT stable_id FROM sub))
                 ORDER BY seq DESC LIMIT :limit
                SQL
            else
              <<-SQL
                SELECT seq, at, note, kind, version, from_parent, from_sort_key, by
                  FROM note_log WHERE note = :sid ORDER BY seq DESC LIMIT :limit
                SQL
            end
      entries = [] of NoteLog::Entry
      db.query(sql, stable_id, limit) do |rs|
        rs.each do
          entries << NoteLog::Entry.new(rs.read(Int64), rs.read(String), rs.read(String), rs.read(String),
            rs.read(Bytes?).try { |b| Merkle.hex(b) }, rs.read(String?), rs.read(String?), rs.read(String?))
        end
      end
      entries
    end

    # Words for one list's entries, with what it looked up kept for the
    # next entry: titles by `stable_id` and note objects by hash.
    private class Reader
      @titles = {} of String => {String, Bool}?
      @objects = {} of String => Merkle::NoteObject?

      def initialize(@db : DB::Database | DB::Connection, @merkle : Merkle, @viewed : String)
      end

      def item(entry : NoteLog::Entry, now : Time, location : Time::Location) : Item
        at = Time.parse_rfc3339(entry.at).in(location)
        live = current(entry.note)
        name = name_of(entry)
        title, detail = words(entry, name, location, now)
        # A repair's row says why, with or without a version: a merge logs
        # it before the tree is hashed.
        if parted = parted_from(entry)
          detail = parted # rule:repairworded
        elsif entry.version.nil? && !entry.kind.in?("delete", "purge")
          detail = "version not kept"
        elsif (by = entry.by) && entry.kind.in?("save", "create", "rename", "move")
          detail = detail.empty? ? "by #{agent(by)}" : "#{detail} -- #{agent(by)}"
        end
        # A move entry has no Roll back, as frame 1 draws it: Roll back sets
        # lines, and a move changed none.
        roll_back = !entry.version.nil? && !entry.kind.in?("delete", "move") && !live.nil? && !live[1]
        restore = entry.kind == "delete" && !live.nil? && live[1]
        Item.new(entry, NoteHistory.day(at, now.in(location)), at.to_s("%H:%M"), title, detail,
          roll_back, restore)
      end

      private def words(entry : NoteLog::Entry, name : String, location : Time::Location, now : Time) : {String, String}
        case entry.kind
        when "save"     then {"#{name} edited", lines(entry)}
        when "create"   then {"#{name} created", ""}
        when "rename"   then {"\"#{title_now(entry)}\"", renamed(entry)}
        when "move"     then moved(entry, name)
        when "delete"   then {"#{name} deleted", "was under #{place(entry.from_parent)}"}
        when "restore"  then {"#{name} restored", ""}
        when "purge"    then {"#{name} deleted for good", ""}
        when "rollback" then {"#{name} rolled back", rolled_back_to(entry, location, now)}
        else                 {name, entry.kind}
        end
      end

      # The note's own title unquoted, another's quoted, as the panel
      # draws them: the title its row's version names, else the one it
      # has now, else the one its newest kept version names.
      private def name_of(entry : NoteLog::Entry) : String
        title = title_now(entry)
        entry.note == @viewed ? title : "\"#{title}\""
      end

      private def title_now(entry : NoteLog::Entry) : String
        entry.version.try { |v| object(v).try(&.title) } ||
          current(entry.note).try(&.[0]) ||
          newest_title(entry.note) || "a note"
      end

      private def renamed(entry : NoteLog::Entry) : String
        before = previous(entry).try { |v| object(v).try(&.title) }
        before ? "renamed, was \"#{before}\"" : "renamed"
      end

      private def moved(entry : NoteLog::Entry, name : String) : {String, String}
        from = entry.from_parent ? place(entry.from_parent) : "the top"
        parent = entry.version.try { |v| object(v).try(&.parent_stable_id) }
        here = entry.note != @viewed && parent == @viewed
        {here ? "#{name} moved here" : "#{name} moved", "from #{from}"}
      end

      # For a `move` row `SortTwins` wrote, what to say; nil for any other.
      # Known by the key the note has now, so a note moved again since says
      # only where it came from.
      private def parted_from(entry : NoteLog::Entry) : String?
        return unless entry.kind == "move"
        from = entry.from_sort_key || return
        key = @db.query_one?(<<-SQL, entry.note, entry.from_parent, as: String) || return
          SELECT n.sort_key FROM notes n LEFT JOIN notes p ON p.id = n.parent_id
           WHERE n.stable_id = ? AND p.stable_id IS ?
          SQL
        return unless SortTwins.repair_of?(from, key, entry.note)
        other = @db.query_one?(<<-SQL, from, entry.note, as: String)
          SELECT o.stable_id FROM notes n JOIN notes o ON o.parent_id IS n.parent_id AND o.sort_key = ?
           WHERE n.stable_id = ?
          SQL
        "had the same place as #{other ? place(other) : "another note"}"
      end

      private def place(stable_id : String?) : String
        return "the top" unless stable_id
        title = current(stable_id).try(&.[0]) || newest_title(stable_id)
        return "a note no longer here" unless title
        stable_id == @viewed ? title : "\"#{title}\""
      end

      # "+2 lines", "-1 line", or "3 lines changed", against the note's
      # newest kept version before this one. Empty with nothing to
      # compare against, such as the first save after the log began.
      private def lines(entry : NoteLog::Entry) : String
        after = entry.version.try { |v| object(v) } || return ""
        before = previous(entry).try { |v| object(v) } || return ""
        delta = after.blocks.size - before.blocks.size
        return "#{delta > 0 ? "+" : "-"}#{count(delta.abs)}" unless delta.zero?
        old = before.blocks.to_set
        "#{count(after.blocks.count { |b| !old.includes?(b) })} changed"
      end

      private def count(n : Int32) : String
        n == 1 ? "1 line" : "#{n} lines"
      end

      # "to 10:31 today", from the target entry's `seq` that a rollback
      # row keeps in `from_sort_key` (ADR-0067).
      private def rolled_back_to(entry : NoteLog::Entry, location : Time::Location, now : Time) : String
        seq = entry.from_sort_key.try(&.to_i64?) || return ""
        at = @db.query_one?("SELECT at FROM note_log WHERE seq = ?", seq, as: String) || return ""
        time = Time.parse_rfc3339(at).in(location)
        on = case NoteHistory.day(time, now.in(location))
             when "TODAY"     then "today"
             when "YESTERDAY" then "yesterday"
             else                  time.to_s(time.year == now.in(location).year ? "on %a %-d %b" : "on %a %-d %b %Y")
             end
        "to #{time.to_s("%H:%M")} #{on}"
      end

      private def agent(by : String) : String
        by.starts_with?("mcp:") ? by[4..] : "an agent"
      end

      # The note's newest kept version older than `entry`.
      private def previous(entry : NoteLog::Entry) : String?
        @db.query_one?(<<-SQL, entry.note, entry.seq, as: Bytes).try { |b| Merkle.hex(b) }
          SELECT version FROM note_log
           WHERE note = ? AND seq < ? AND version IS NOT NULL
           ORDER BY seq DESC LIMIT 1
          SQL
      end

      private def newest_title(stable_id : String) : String?
        @db.query_one?(<<-SQL, stable_id, as: Bytes).try { |b| object(Merkle.hex(b)).try(&.title) }
          SELECT version FROM note_log
           WHERE note = ? AND version IS NOT NULL
           ORDER BY seq DESC LIMIT 1
          SQL
      end

      # The note's title now, and whether it is in Deleted; nil for a
      # note no longer in the file.
      private def current(stable_id : String) : {String, Bool}?
        @titles.fetch(stable_id) do
          @titles[stable_id] = @db.query_one?(
            "SELECT title, deleted FROM notes WHERE stable_id = ?", stable_id,
            as: {String, Int64}).try { |(title, deleted)| {title, deleted != 0} }
        end
      end

      private def object(hash : String) : Merkle::NoteObject?
        @objects.fetch(hash) do
          @objects[hash] = begin
            @merkle.note_object?(hash)
          rescue Merkle::Error
            nil
          end
        end
      end
    end

    # The day heading for `at`, both in the list's zone.
    def self.day(at : Time, now : Time) : String
      date = at.at_beginning_of_day
      today = now.at_beginning_of_day
      return "TODAY" if date == today
      return "YESTERDAY" if date == today.shift(days: -1)
      at.to_s(at.year == now.year ? "%a %-d %b" : "%a %-d %b %Y").upcase
    end
  end
end
