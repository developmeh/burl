require "digest/sha256"
require "./fork"

module Burl
  module Fork
    # Plan 1507, F5-B, option D (note 1652). Paul: "why can't the home and
    # phone just exchange their hash tables". Whether a phone's fork is
    # still what a fresh fork would be, from one digest each side
    # computes: home from its live tables, the phone from its copy. Equal
    # means current, so the phone keeps its copy, and home builds no fork
    # (26–30 s for Plans › Active, measured on 1643) and sends no 88 MB.
    # Nothing is stored: home compares against its live state, so an edit
    # made during an earlier fork build is never missed.
    #
    # The digest is over what a fork carries (`Fork.write!`), measured on
    # 1652 to be comparable term by term:
    # - every note below the forked one, by its `note_hashes` hash, which
    #   a fork carries unchanged (285 of 285 in the Active fork). A note's
    #   hash covers its children's, so this is the whole subtree;
    # - the forked note and each linked note, by their **content**
    #   (`content`): a fork re-parents them, gives a linked note a new
    #   sort key and none of its children, and flattens the forked note's
    #   ancestors' guidance onto it, so their hashes differ while what
    #   they hold does not;
    # - the flattened guidance, by its text (a fork gives its lines new
    #   ids);
    # - the identity and attribution rows a fork copies, row by row.
    #
    # A mismatch only costs a pull, as today, so every doubt reads as
    # changed. One known case always does: a subtree holding a removed
    # remark (home's note hash keeps it as a superseded row, a fork
    # carries only live remarks). That is one note in burl.burl today.
    module Fresh
      # Changes whenever what a digest covers changes, so an old phone and
      # a new home never compare equal by accident.
      TAG = "burl-fork-fresh-v4"

      # The tables `copy_identity` copies whole, and the two it copies only
      # for the fork's lines. `key_revocations` joined at v38 (plan 411,
      # F4b), and `trust_records` at v40 (REVIEW 2187), which is why the tag
      # moved each time; v4 is `shader_writes` (v41, SHADER-TRUST), which
      # `.identity` digests for the file's shaders only. A row is digested by its carried columns
      # (`Migrate.carried_columns`): `line_attributions.arrival` is each
      # file's own numbering, so home's and a fresh fork's differ, and
      # digesting it would read every fork as changed.
      IDENTITY_TABLES = {"identity_keys", "alias_certificates", "cross_signatures", "key_revocations", "trust_records"}

      # Home's digest for a fresh fork of `note_id` with `choices`, or nil
      # when home could not say (guidance it cannot carry, as `Fork.write!`
      # would refuse): nil reads as changed.
      def self.of_home(home : Database, note_id : Int64, choices : Choices = Choices.new) : String?
        selection = Fork.choose(home, note_id, choices)
        guidance = choices.guidance ? flattened(home, note_id) : ""
        return nil unless guidance
        db = home.db
        below = selection.top.reject { |n| n.id == note_id }
        lines = [] of String
        (selection.top + selection.linked).each do |note|
          db.query_all("SELECT stable_id FROM blocks WHERE note_id = :id", note.id, as: String).each { |s| lines << s }
          own = choices.guidance && note.id != note_id
          if own
            db.query_all("SELECT stable_id FROM guidance_blocks WHERE note_id = :id", note.id, as: String).each { |s| lines << s }
          end
        end
        build do |d|
          section(d, "below") do
            below.map { |n| {n.stable_id, below_hash(db, n.id)} }.sort!.each { |(sid, hash)| d.put(sid); d.put(hash) }
          end
          section(d, "top") { content(d, db, note_id, own_guidance: false) }
          section(d, "linked") do
            selection.linked.sort_by(&.stable_id).each { |n| content(d, db, n.id, own_guidance: choices.guidance) }
          end
          section(d, "guidance") { d.put(guidance) }
          notes = (selection.top + selection.linked).map(&.stable_id)
          section(d, "identity") { identity(d, db, lines, notes) }
        end
      end

      # The digest of the fork `copy` is, or nil when it is not a fork this
      # can read (no `fork_of`, or its note missing): nil reads as changed.
      def self.of_copy(copy : Database) : String?
        db = copy.db
        top_sid = db.query_one?("SELECT value FROM file_settings WHERE key = 'fork_of'", as: String)
        return nil unless top_sid
        top_id = db.query_one?("SELECT id FROM notes WHERE stable_id = :sid", top_sid, as: Int64)
        return nil unless top_id
        notes = Notes.new(db)
        below = notes.subtree(top_id, Int32::MAX).reject { |n| n.id == top_id }
        folder = db.query_one?("SELECT id FROM notes WHERE parent_id IS NULL AND title = :t", LINKED_FOLDER, as: Int64)
        linked = folder ? db.query_all("SELECT id, stable_id FROM notes WHERE parent_id = :f", folder, as: {Int64, String}) : [] of {Int64, String}
        guidance = db.query_all("SELECT text FROM guidance_blocks WHERE note_id = :id ORDER BY ordinal", top_id, as: String)
        # The fork's lines, as `copy_identity` read them, less the "Linked
        # from home" folder's own: the fork wrote that note itself, with
        # attribution of its own that home does not hold (`Notes#create`).
        lines = db.query_all(<<-SQL, folder || 0_i64, as: String)
          SELECT stable_id FROM blocks WHERE note_id <> :f
          UNION SELECT stable_id FROM guidance_blocks WHERE note_id <> :f
          SQL
        notes = db.query_all("SELECT stable_id FROM notes WHERE id <> :f", folder || 0_i64, as: String)
        build do |d|
          section(d, "below") do
            below.map { |n| {n.stable_id, below_hash(db, n.id)} }.sort!.each { |(sid, hash)| d.put(sid); d.put(hash) }
          end
          section(d, "top") { content(d, db, top_id, own_guidance: false) }
          section(d, "linked") do
            linked.sort_by { |(_, sid)| sid }.each { |(id, _)| content(d, db, id, own_guidance: true) }
          end
          section(d, "guidance") { d.put(guidance.join('\n')) }
          section(d, "identity") { identity(d, db, lines, notes) }
        end
      end

      # Netstrings into one SHA-256, so no field can run into the next.
      private class Feed
        def initialize(@digest : Digest::SHA256)
        end

        def put(value : String?) : Nil
          if value
            @digest << "#{value.bytesize}:" << value << ","
          else
            @digest << "-,"
          end
        end
      end

      private def self.build(&) : String
        digest = Digest::SHA256.new
        feed = Feed.new(digest)
        feed.put(TAG)
        yield feed
        digest.hexfinal
      end

      private def self.section(d : Feed, name : String, &) : Nil
        d.put("[#{name}")
        yield
        d.put("#{name}]")
      end

      private def self.below_hash(db : DB::Database, note_id : Int64) : String
        bytes = db.query_one?("SELECT hash FROM note_hashes WHERE note_id = :id", note_id, as: Bytes)
        bytes ? bytes.hexstring : "unhashed:#{note_id}" # rule:freshunhashed
      end

      # What `copy_note` and `copy_attachments` copy of one note, without
      # where it sits (parent, sort key, children), which a fork changes
      # for the forked and linked notes.
      private def self.content(d : Feed, db : DB::Database, note_id : Int64, own_guidance : Bool) : Nil
        db.query_one?(<<-SQL, note_id, as: {String, String, String, String?, String?, String?, String?, Int64, Int64}).try do |row|
          SELECT stable_id, title, format, extension, icon, rich_spans, view, archived, deleted FROM notes WHERE id = :id
          SQL
          sid, title, format, extension, icon, spans, view, archived, deleted = row
          {sid, title, format, extension, icon, spans, view, archived.to_s, deleted.to_s}.each { |v| d.put(v) }
          db.query_all("SELECT stable_id, text, rich_spans FROM blocks WHERE note_id = :id ORDER BY ordinal", note_id,
            as: {String, String, String?}).each { |(s, t, r)| d.put(s); d.put(t); d.put(r) }
          if own_guidance
            d.put("guidance")
            db.query_all("SELECT stable_id, text, rich_spans FROM guidance_blocks WHERE note_id = :id ORDER BY ordinal", note_id,
              as: {String, String, String?}).each { |(s, t, r)| d.put(s); d.put(t); d.put(r) }
          end
          d.put("remarks")
          db.query_all(<<-SQL, sid, as: {String, String, String, String, String, String, String?}).each { |r| r.each { |v| d.put(v) } }
            SELECT stable_id, line_stable_id, author, at, line_text, text, retired_at
            FROM annotations WHERE note_stable_id = :sid AND removed = 0 ORDER BY stable_id
            SQL
          d.put("attachments")
          attachments(d, db, note_id)
        end
      end

      # By name, type, size and content: a chunked file's content hash, a
      # small one's stored bytes. Shortcuts and absent files are not
      # carried by a fork, so they are not counted.
      private def self.attachments(d : Feed, db : DB::Database, note_id : Int64) : Nil
        found = Attachments.new(db).list(note_id).reject { |a| a.kind.shortcut? || a.absent? }
        found.sort_by(&.filename).each do |a|
          d.put(a.filename)
          d.put(a.mime)
          d.put(a.size.to_s)
          content = if file_id = a.file_id
                      db.query_one?("SELECT content_hash FROM files WHERE id = :id", file_id, as: String)
                    elsif row_id = a.row_id
                      db.query_one?("SELECT data FROM sqlar WHERE rowid = :r", row_id, as: Bytes?).try { |b| Digest::SHA256.hexdigest(b) }
                    end
          d.put(content)
        end
      end

      # Every row of the identity tables a fork copies whole, the
      # attribution rows for `lines`, and the guidance writers for `notes`,
      # each table's rows in one order both sides agree on (all columns,
      # as text).
      private def self.identity(d : Feed, db : DB::Database, lines : Array(String), notes : Array(String)) : Nil
        IDENTITY_TABLES.each { |table| rows(d, db, table, nil, [] of DB::Any) }
        line_args = [lines.to_json.as(DB::Any)]
        rows(d, db, "line_attributions", "line_stable_id IN (SELECT value FROM json_each(?))", line_args)
        writes = db.query_all(
          "SELECT DISTINCT write_id FROM line_attributions WHERE line_stable_id IN (SELECT value FROM json_each(?))",
          args: line_args, as: String)
        rows(d, db, "attribution_writes", "write_id IN (SELECT value FROM json_each(?))", [writes.to_json.as(DB::Any)])
        rows(d, db, "guidance_writes", "note_stable_id IN (SELECT value FROM json_each(?))", [notes.to_json.as(DB::Any)])
        rows(d, db, "shader_writes", ShaderWrites::HELD, ShaderWrites.held_args(db))
      end

      private def self.rows(d : Feed, db : DB::Database, table : String, where : String?, args : Array(DB::Any)) : Nil
        columns = Migrate.carried_columns(db, table)
        d.put("table #{table}")
        return if columns.empty?
        texts = columns.map { |c| "quote(#{c})" }.join(" || char(31) || ")
        sql = "SELECT #{texts} FROM #{table}#{where ? " WHERE #{where}" : ""} ORDER BY 1"
        db.query_all(sql, args: args, as: String).each { |row| d.put(row) }
      end

      private def self.flattened(home : Database, note_id : Int64) : String?
        cascade = Guidance.new(home.db).cascade(note_id)
        return nil if cascade.blocked
        cascade.text || ""
      end
    end
  end
end
