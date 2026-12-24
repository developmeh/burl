require "../attribution"
require "../drains"
require "../notes"
require "./trigger_seen"

module Burl
  module Recipe
    # Why a triggered run started (condition c of note 2976): which notes
    # changed, how, and whose write burl holds for it. A writer is named only
    # when the text moved, from a line written since the recipe last saw the
    # note. A rename, a move, the Archive and a removal record no writer, and
    # none is guessed: a wrong name is worse than none.
    module Trigger
      # How many changes a row lists; the rest are counted.
      BECAUSE_LISTED = 5

      # Takes now as the time `entry` last saw its notes.
      def self.mark!(notes : Notes, entry : Seen::Entry) : Nil
        entry.mark = Attribution.last_write(notes.session)
        entry.syncs = syncs(notes)
      end

      # What `found`, as `.changes` read it, says about `entry`'s notes, read
      # before it is taken as seen.
      def self.because(notes : Notes, entry : Seen::Entry, found : Hash(String, Seen::Child?)) : Seen::Because
        listed = found.first(BECAUSE_LISTED).map do |(stable_id, now)|
          was = entry.children[stable_id]?
          kind = if now.nil?
                   "removed"
                 elsif was.nil?
                   "added"
                 else
                   was.body == now.body ? "name or place" : "text"
                 end
          writer = writer_of(notes, stable_id, entry) if kind == "added" || kind == "text"
          Seen::Change.new(stable_id, kind, writer)
        end
        Seen::Because.new(listed, found.size - listed.size)
      end

      private def self.syncs(notes : Notes) : Int64
        notes.session.query_one("SELECT count(*) FROM imports", as: Int64)
      end

      # The writer of the line of the note that arrived last since `entry`'s
      # mark, or nil when no line has one.
      #
      # `here` is said only when the write names this computer and nothing was
      # imported since the recipe last looked; anything else is recorded as
      # claimed. A real local write after an import then reads as claimed,
      # which costs a little truth and never vouches wrongly
      # (security-coordinator, 2026-12-24). Do not loosen it: a row that
      # arrived says what the other computer said about itself.
      private def self.writer_of(notes : Notes, stable_id : String, entry : Seen::Entry) : Seen::Writer?
        note_id = notes.resolve_stable_id(stable_id) || return nil
        lines = notes.session.query_all("SELECT stable_id, text, rich_spans FROM blocks WHERE note_id = ?", note_id,
          as: {String, String, String?}).to_h { |(line, text, spans)| {line, Attribution.content_hash(line, text, spans)} }
        rows = notes.session.query_all(<<-SQL, entry.mark, as: {String, Bytes, String, String, String, String})
          SELECT l.line_stable_id, l.content_hash, w.write_id, w.client, w.author, w.host
          FROM line_attributions l JOIN attribution_writes w USING (write_id)
          WHERE w.rowid > ? ORDER BY l.rowid DESC
          SQL
        row = rows.find { |candidate| lines[candidate[0]]? == candidate[1] } || return nil
        _, _, write_id, client, author, host = row
        from = client == "import" ? Drains.origin_of(notes.session, write_id) : nil
        copy = from.try { |(copy_id, theirs_root)| (copy_id || theirs_root.try(&.hexstring)).try(&.[0, 8]) }
        here = client != "import" && host == Attribution.host && syncs(notes) == entry.syncs
        Seen::Writer.new(client, author, host, here, copy)
      end
    end
  end
end
