require "./fork"

# What a copy takes from home, and when it is read. Every row is read in
# one read transaction on a connection of its own, so the copy holds home
# as it stood at one moment. The transaction ends before anything of the
# copy is written. A file's bytes are read after it, one file at a time,
# by the content hash its row held.
module Burl
  module Fork
    # One embedded file's row.
    record ReadFile, filename : String, mime : String?, hash : String, size : Int64

    # One carried note's rows beside the note itself.
    record ReadNote,
      lines : Array(Blocks::RawLine),
      guidance : Array(Blocks::RawLine),
      remarks : Array(Annotations::Annotation),
      conflicts : Array(WriteConflicts::CarriedRow),
      files : Array(ReadFile)

    # Everything a build takes from home but the files' bytes. `notes` is
    # keyed by home's note id.
    record Rows,
      selection : Selection,
      given : Guidance::Settled,
      notes : Hash(Int64, ReadNote),
      identity : Identity::Rows::Tables,
      notebook_id : String,
      shaders : Array(DecorDrain::Shader),
      bindings : Array(DecorDrain::Binding),
      reaches : Array({String, String})

    # A file's bytes are no longer at home, or are not what its row named.
    private class Changed < Exception
    end

    # How often a build starts over for a file that changed under it.
    ATTEMPTS = 3

    # For specs only: called inside the read transaction, after each
    # note's rows are read, with home's note id. Nil outside specs.
    class_property on_read : Proc(Int64, Nil)? = nil

    # Builds the fork file of `note_id` at `temp` from one reading of
    # home, and answers what was read, the fork's root and its objects.
    private def self.build_current(home : Database, note_id : Int64, temp : String, copy_id : String,
                                   choices : Choices, collect : Bool) : {Rows, String, Array(Merkle::Stored)}
      reader = Database.open_reader(home.path, query_only: true, checkpoint_on_close: false, read_only: true)
      begin
        attempt = 0
        loop do
          rows = reader.snapshot { read_rows(reader, note_id, choices) }
          begin
            root, objects = build(reader, rows, temp, copy_id, choices, collect)
            return {rows, root, objects}
          rescue Changed
            {temp, "#{temp}-wal", "#{temp}-shm"}.each { |path| File.delete?(path) }
            attempt += 1
            if attempt >= ATTEMPTS
              raise Error.new("the notebook's files changed while the copy was built, #{attempt} times over; try again")
            end
          end
        end
      ensure
        reader.close
      end
    end

    # Every row the copy takes. The caller holds the read transaction, and
    # the first query here is what fixes the moment it reads.
    private def self.read_rows(home : Database, note_id : Int64, choices : Choices,
                               deadline : Time::Instant? = nil) : Rows
      selection = choose(home, note_id, choices)
      given = given_guidance(home, note_id, choices)
      from = Attachments.new(home.db)
      line_ids = [] of String
      notes = {} of Int64 => ReadNote
      selection.notes.each do |note|
        own = choices.guidance && note.id != selection.note.id
        lines = Blocks.raw_lines(home.db, note.id)
        guidance = own ? Guidance.raw_lines(home.db, note.id) : [] of Blocks::RawLine
        lines.each { |line| line_ids << line[3] }
        guidance.each { |line| line_ids << line[3] }
        # Every embedded file of every carried note (Paul, F1 review item 3,
        # "Yes, always"). Skipped: a shortcut, which is a path on this
        # machine, and an absent one, whose bytes this notebook does not
        # have either.
        files = from.list(note.id).reject { |a| a.kind.shortcut? || a.absent? }.map do |a|
          ReadFile.new(a.filename, a.mime, SyncExchange.stored_hash(home.db, a), a.size.not_nil!)
        end
        notes[note.id] = ReadNote.new(lines, guidance,
          Annotations.rows_of_note(home.db, note.stable_id, live_only: true),
          WriteConflicts.carried_rows(home.db, note.id), files)
        on_read.try(&.call(note.id))
        # The read transaction gives way before it has used up the wait a
        # save has for readers.
        raise Error.new("reading the notes took too long") if deadline && Time.instant > deadline
      end
      Rows.new(selection, given, notes,
        identity_of(home, line_ids, selection.notes.map(&.stable_id)),
        home.notebook_id, Shaders.rows_on(home.db), Bindings.rows_on(home.db),
        FileSettings.new(home.db, home.merkle).pairs.select { |(key, _)| key.starts_with?(FileSettings::REACH_PREFIX) })
    end

    # Plan 411 ID1-SCHEMA: home's identity rows the fork needs. Every key,
    # alias certificate and cross-signature, so the fork's reader can
    # verify without home. Only the attributions of lines the fork carries
    # under home's ids, and only the writes those name: an attribution
    # names a line, and a left-out line's author is about text the fork
    # does not hold. No root signature: home's roots are not the fork's
    # tree. A fresh fork's digest reads the same selection
    # (`Fresh.identity`), so it covers exactly what this copies.
    private def self.identity_of(home : Database, lines : Array(String), notes : Array(String)) : Identity::Rows::Tables
      chosen = Identity::Rows.for_fork(home.db, lines.to_json, notes.to_json)
      # Who wrote each shader source the fork is given, so a signed sticker
      # draws there without asking (SHADER-TRUST). Every shader home holds
      # is copied, so this picks home's rows for home's shaders.
      chosen << ShaderWrites.for_fork(home.db)
      rows = Identity::Rows::Tables.new
      chosen.each do |(table, where, args)|
        # In the order the rows arrived here, so the fork's reader can tell
        # which arrived last (`Attribution.line_author`). A `WHERE` on the
        # key reads it through its covering index, in key order, otherwise
        # (measured: `SEARCH ... USING COVERING INDEX`).
        rows[table] = Identity::Rows.read(home.db, table, where, args)
      end
      rows
    end

    # The bytes a file row named, wherever home holds them now. Read with
    # no transaction held: a row that changed since has no whole copy left.
    private def self.bytes_of(home : Database, file : ReadFile) : Bytes
      found = begin
        Attachments.local_bytes(home.db, file.hash)
      rescue SQLite3::Exception | DB::Error
        nil
      end
      found || raise Changed.new
    end

    # One note's row, its lines and its live remarks, with every stable id
    # as home has it. A remark somebody removed stays home: it is not
    # shown, and a fork is read by people the remover may not have meant
    # it for. Its unanswered write conflicts come too (plan 2052
    # PHONEQUEUE P1), so a phone answers what home owes; they are outside
    # the Merkle tree (`migrate.cr`, v15). Writes through `conn` directly,
    # as `Checkout` does.
    #
    # The lines land inside the `blocks_deferred` window, and the body is
    # materialized once after them, as `Checkout` and `Import` do.
    # Outside it every block insert re-materializes the whole body and
    # `notes_fts_au` re-indexes it, so a note costs the square of its
    # length: a fork of a home with two 2.65 MB notes ran over 12 minutes,
    # 93% of it here (measured 2026-11-28 with perf on a copy;
    # `fork_materialise_spec.cr`). A fork is every phone's first sync.
    private def self.copy_note(rows : Rows, conn : DB::Connection, note : Note,
                               parent_id : Int64?, sort_key : String) : Int64
      id = Notes.insert_copy!(conn, parent_id, sort_key, note.title, note.icon, note.format, note.extension,
        note.rich_spans, note.view, note.archived?, note.deleted?, note.stable_id)
      read = rows.notes[note.id]

      Blocks.defer!(conn, id)                                       # rule:deferblocks
      read.lines.each { |line| Blocks.insert_raw!(conn, id, line) } # ameba:disable Performance/ExcessiveAllocations
      Blocks.undefer!(conn, id)
      Blocks.new(conn, merkle: Merkle.new(conn)).materialise!(conn, id)

      read.guidance.each { |line| Guidance.insert_raw!(conn, id, line) }
      read.remarks.each { |row| Annotations.copy_in!(conn, row) }
      WriteConflicts.carry_in!(conn, read.conflicts)
      id
    end

    # Each carried note's files added to the fork's copy of the note, so
    # the fork stores each the way any attach would, one file's bytes in
    # memory at a time.
    #
    # Each is written without rehashing the note (`Attachments#insert_unhashed`):
    # the tree is rebuilt once after this (`Merkle#rebuild!` in `.build`),
    # so the hash is the one the finished rows give. An archived note
    # needs nothing lifted, since no `ReadOnly` check runs. One window
    # per note.
    private def self.copy_attachments(home : Database, rows : Rows, fork : Database,
                                      ids : Hash(Int64, Int64)) : Nil
      ids.each do |home_id, fork_id|
        files = rows.notes[home_id].files
        next if files.empty?
        WriteTransaction.open(fork.db) do |conn|
          to = Attachments.new(conn)
          files.each { |file| to.insert_unhashed(conn, fork_id, file.filename, bytes_of(home, file), file.mime, digest: file.hash) }
        end
      end
    end
  end
end
