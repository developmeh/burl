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
      # The longest field read from a row's reason.
      BECAUSE_FIELD = 100

      # A reason as it may be shown: a row may have arrived by sync, so its
      # count of changes and the length of every field are another
      # computer's.
      def self.bounded(said : Seen::Because) : Seen::Because
        listed = said.changes.first(BECAUSE_LISTED).map do |change|
          writer = change.writer.try do |by|
            by.copy_with(client: field(by.client), author: field(by.author), host: field(by.host),
              from: by.from.try { |from| field(from) })
          end
          change.copy_with(note: field(change.note), kind: field(change.kind), writer: writer)
        end
        dropped = said.changes.size - listed.size
        Seen::Because.new(listed, said.more.clamp(0, 1_000_000) + dropped)
      end

      private def self.field(text : String) : String
        text.size > BECAUSE_FIELD ? text[0, BECAUSE_FIELD] : text
      end

      # Takes now as the time `entry` last saw its notes.
      def self.mark!(notes : Notes, entry : Seen::Entry) : Nil
        entry.mark = Attribution.last_write(notes.session)
        entry.syncs = syncs(notes)
        entry.file = notebook_id(notes)
      end

      # The file at `path` as the system tells it from another put in its
      # place, or nil when there is none.
      def self.file_id(path : String) : String?
        return nil unless LibC.stat(path.check_no_null_byte, out stat) == 0
        "#{stat.st_dev}:#{stat.st_ino}"
      end

      private def self.notebook_id(notes : Notes) : String?
        notes.session.query_all("PRAGMA database_list", as: {Int64, String, String?})
          .find { |(_, name, _)| name == "main" }
          .try { |(_, _, file)| file.presence }
          .try { |file| file_id(file) }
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
      # `here` is said only when the write names this computer, the notebook
      # is the same file as when the recipe last looked, nothing was imported
      # since, and a signed write is signed by this computer. A name alone
      # proves nothing: two computers can have one. Anything else under this
      # name is recorded as unsure. A real local write after an import then
      # reads as unsure, which costs a little truth and never vouches wrongly
      # (security-coordinator, 2026-12-24). Do not loosen it: a row that
      # arrived says what the other computer said about itself.
      private def self.writer_of(notes : Notes, stable_id : String, entry : Seen::Entry) : Seen::Writer?
        note_id = notes.resolve_stable_id(stable_id) || return nil
        lines = notes.session.query_all("SELECT stable_id, text, rich_spans FROM blocks WHERE note_id = ?", note_id,
          as: {String, String, String?}).to_h { |(line, text, spans)| {line, Attribution.content_hash(line, text, spans)} }
        rows = notes.session.query_all(<<-SQL, entry.mark, as: {String, Bytes, String, String, String, String, String?})
          SELECT l.line_stable_id, l.content_hash, w.write_id, w.client, w.author, w.host, w.key_fingerprint
          FROM line_attributions l JOIN attribution_writes w USING (write_id)
          WHERE w.rowid > ? ORDER BY l.rowid DESC
          SQL
        row = rows.find { |candidate| lines[candidate[0]]? == candidate[1] } || return nil
        _, _, write_id, client, author, host, signer = row
        from = client == "import" ? Drains.origin_of(notes.session, write_id) : nil
        copy = from.try { |(copy_id, theirs_root)| (copy_id || theirs_root.try(&.hexstring)).try(&.[0, 8]) }
        named = client != "import" && host == Attribution.host
        here = named && same_file?(notes, entry) && syncs(notes) == entry.syncs && signed_here?(notes, signer)
        Seen::Writer.new(client, author, host, here, copy, named && !here)
      end

      private def self.same_file?(notes : Notes, entry : Seen::Entry) : Bool
        was = entry.file
        !was.nil? && was == notebook_id(notes)
      end

      # True of an unsigned write, which says nothing either way. A signed
      # one has to be signed by the key this computer signs this file with.
      private def self.signed_here?(notes : Notes, signer : String?) : Bool
        return true unless signer
        store = Attribution.identity || return false
        path = notes.session.query_all("PRAGMA database_list", as: {Int64, String, String?})
          .find { |(_, name, _)| name == "main" }
          .try { |(_, _, file)| file.presence }
        store.for_file(path).try(&.fingerprint) == signer
      end
    end
  end
end
