require "uuid"
require "./database"
require "./notes"
require "./merkle"
require "./edge_lists"
require "./fork_rows"
require "./sort_key"
require "./write_transaction"
require "./device_id"
require "./guidance"
require "./file_settings"
require "./attachments"
require "./import"

module Burl
  # Fork a note: write a new `.burl` holding one note, the notes chosen
  # around it, and nothing else, and record at home that it was written
  # (plan 412, slice F1).
  #
  # ## Why a fresh file and not a trimmed copy
  #
  # Save As and `snapshot` are `VACUUM INTO` copies, so they carry every
  # note home has ever held: the object store keeps old versions, and
  # history roots keep deleted notes reachable. Trimming such a copy
  # would mean finding every table that can hold a left-out note's text
  # and proving each one empty. A fork is instead built from nothing:
  # `Database.create`, then only the carried notes' rows, written with
  # their stable ids. A left-out note cannot be in the file because no
  # code path here writes it.
  #
  # ## The base home keeps
  #
  # Home pins the fork's own tree, as the fork wrote it, under
  # `fork:<copy_id>`. Draining the fork against that base diffs only the
  # notes the fork carried. Against home's whole tree instead, every
  # note the fork left out would read as deleted by the fork and be
  # deleted at home. `fork_base_spec.cr` runs both.
  module Fork
    # The folder that holds notes carried only because they are linked.
    # Only the fork has it. Paul's ruling on REVIEW 924, item 2.
    LINKED_FOLDER = "Linked from home"

    # `home_ids`, the fork's file setting naming each carried note's id at
    # home, is a JSON object from stable id to home id: `{"01a1f1b5…":
    # 1564}`. Copy-local (`FileSettings::COPY_LOCAL_KEYS`): it describes
    # this file and never drains home. The key is spelt as a literal at
    # its `set!` on purpose: file_settings_spec finds every key this file
    # sets by scanning for `.set!("…")`, and a constant would hide it.
    #
    # The home id of every note a fork of `selection` carries, by stable id.
    def self.home_ids_json(selection : Selection) : String
      JSON.build do |json|
        json.object do
          (selection.top + selection.linked).each { |note| json.field note.stable_id, note.id }
        end
      end
    end

    # A file's home ids, read back: `home_ids` parsed, or empty when the
    # file is not a fork (home itself, or a Save As of home, whose ids are
    # home's already) or the value does not parse.
    def self.home_ids(db : Database) : Hash(String, Int64)
      raw = FileSettings.new(db.db, db.merkle).get("home_ids") || return {} of String => Int64
      parsed = JSON.parse(raw).as_h? || return {} of String => Int64
      parsed.compact_map { |sid, id| id.as_i64?.try { |i| {sid, i} } }.to_h
    rescue JSON::ParseException
      {} of String => Int64
    end

    class Error < Exception
    end

    # The Fork dialog's boxes. The defaults are how the dialog starts
    # (REVIEW 924, items 1 and 3). `depth` is how many levels of children
    # come, when `children` does; the dialog always takes every level,
    # and the CLI's `--depth` sets it.
    record Choices,
      children : Bool = true,
      links_out : Bool = true,
      backlinks : Bool = false,
      guidance : Bool = true,
      depth : Int32 = Int32::MAX

    # What a fork will hold, before anything is written. `top` is the
    # forked note and, if chosen, its descendants, parents before
    # children. `linked` is every other note that comes in through a
    # link, and goes in the folder.
    record Selection, note : Note, top : Array(Note), linked : Array(Note) do
      # Notes carried from home. The folder is not counted: it is not
      # one of home's notes.
      def count : Int32
        top.size + linked.size
      end

      def notes : Array(Note)
        top + linked
      end
    end

    record Result, path : String, copy_id : String, root : String,
      note_count : Int32, bytes : Int64

    def self.choose(home : Database, note_id : Int64, choices : Choices = Choices.new) : Selection
      notes = Notes.new(home.db)
      note = notes.find(note_id) || raise Error.new("no note #{note_id}")

      top = [note]
      if choices.children
        below = notes.subtree(note_id, choices.depth).reject { |n| n.id == note_id }
        top.concat(parents_first(note_id, below))
      end

      carried = top.map(&.id).to_set
      linked = [] of Note
      sources = choices.links_out ? [notes.links_out(note_id)] : [] of Array(Note)
      sources << notes.backlinks(note_id) if choices.backlinks
      sources.each do |list|
        list.each do |other|
          next if carried.includes?(other.id)
          carried << other.id
          linked << other
        end
      end
      Selection.new(note, top, linked)
    end

    # The counts the Fork dialog shows beside each box, the same whether
    # the box is ticked or not, so a person can see what ticking it would
    # add. Linked notes already among the children are not counted again,
    # because ticking that box would not add them. `guidance_levels` is
    # how many notes' guidance governs the note; `guidance_blocked` is
    # why it cannot be carried, when it cannot.
    record Candidates, children : Int32, links_out : Int32, backlinks : Int32,
      guidance_levels : Int32, guidance_blocked : String?

    def self.candidates(home : Database, note_id : Int64) : Candidates
      notes = Notes.new(home.db)
      below = notes.subtree(note_id, Int32::MAX).map(&.id).to_set
      below << note_id
      outs = notes.links_out(note_id).count { |n| !below.includes?(n.id) }
      backs = notes.backlinks(note_id).count { |n| !below.includes?(n.id) }
      cascade = Guidance.new(home.db).cascade(note_id)
      Candidates.new(below.size - 1, outs, backs, cascade.segments.size, cascade.blocked.try(&.reason))
    end

    # Titles of the notes the carried notes link to that the fork leaves
    # out: their links stay in the text and draw as missing in the fork.
    def self.left_out_links(home : Database, selection : Selection) : Array(String)
      notes = Notes.new(home.db)
      carried = selection.notes.map(&.id).to_set
      selection.notes.flat_map { |n| notes.links_out(n.id) }
        .reject { |n| carried.includes?(n.id) }.map(&.title).uniq!.sort!
    end

    # `subtree` does not promise an order; inserting a child before its
    # parent would have no row to point at.
    private def self.parents_first(root_id : Int64, below : Array(Note)) : Array(Note)
      by_parent = below.group_by(&.parent_id)
      ordered = [] of Note
      queue = [root_id]
      while id = queue.shift?
        (by_parent[id]? || [] of Note).sort_by(&.sort_key).each do |child|
          ordered << child
          queue << child.id
        end
      end
      ordered
    end

    # Write the fork to `destination` and record it at home. A failure
    # leaves nothing behind: the file is built under a temporary name and
    # linked into place last, and home's record is undone if that fails.
    # A process killed between the record and the link is the exception:
    # home keeps a record of a fork no file carries.
    #
    # `reason` is recorded on home's pin of the fork (`Merkle#pin!`). Only
    # Serve's fork-on-request route passes one, `SERVED_REASON`, so that
    # `.retire!` forgets no fork a person made.
    def self.write!(home : Database, note_id : Int64, destination : String,
                    choices : Choices = Choices.new, reason : String? = nil,
                    holder : String? = nil) : Result
      raise Error.new("#{destination} already exists") if File.exists?(destination) || File.symlink?(destination)
      # Home's record of the fork lives in home's file. A notebook that
      # has never been saved has no file, so the record would be gone at
      # quit and the fork could never come back.
      if home.in_memory?
        raise Error.new("this notebook has not been saved to a file yet, so it cannot " \
                        "record the fork; save it first")
      end
      if File.expand_path(destination) == File.expand_path(home.path)
        raise Error.new("a fork cannot be written over the notebook it is forked from")
      end
      selection = choose(home, note_id, choices)
      from_home = choices.guidance ? flattened_guidance(home, note_id) : nil
      copy_id = UUID.random.hexstring
      temp = "#{destination}.forking-#{copy_id}"

      begin
        root, objects, edges = build(home, selection, temp, copy_id, choices, from_home)
        stamp_home!(home, copy_id, root, objects, edges, reason, holder)
        begin
          place(temp, destination)
        rescue ex
          unstamp_home(home, copy_id)
          raise ex
        end
        Result.new(destination, copy_id, root, selection.count, File.size(destination).to_i64)
      ensure
        {temp, "#{temp}-wal", "#{temp}-shm"}.each { |path| File.delete?(path) }
      end
    end

    # The build half of `.write!`, for a process that must not write home:
    # builds the fork file at `destination` and says what it is, and
    # records nothing at home. `home` may be a read-only handle
    # (`Database.open_reader(read_only: true)`). The fork file carries its
    # own tree's objects and its own `published_copies` row, so home can
    # adopt it later from the file alone (`.adopt!`). `burl-backend fork
    # --stamp=false` runs this in a child process so that burl-ui's serve
    # route does not build on the frame (plan 1507, BUG syncfreeze: one
    # frame of 17.3 s, measured 2026-11-22).
    def self.build_only!(home : Database, note_id : Int64, destination : String,
                         choices : Choices = Choices.new) : Result
      raise Error.new("#{destination} already exists") if File.exists?(destination) || File.symlink?(destination)
      if File.expand_path(destination) == File.expand_path(home.path)
        raise Error.new("a fork cannot be written over the notebook it is forked from")
      end
      selection = choose(home, note_id, choices)
      from_home = choices.guidance ? flattened_guidance(home, note_id) : nil
      copy_id = UUID.random.hexstring
      temp = "#{destination}.forking-#{copy_id}"

      begin
        root, _, _ = build(home, selection, temp, copy_id, choices, from_home, collect: false)
        place(temp, destination)
        Result.new(destination, copy_id, root, selection.count, File.size(destination).to_i64)
      ensure
        {temp, "#{temp}-wal", "#{temp}-shm"}.each { |path| File.delete?(path) }
      end
    end

    # Rows per transaction while `.adopt!` copies a fork's objects into
    # home. A transaction this size is milliseconds, and the yield between
    # two is what lets burl-ui's frame run.
    ADOPT_CHUNK = 1000

    # For specs only: called with the new fork file's one connection as
    # soon as the build creates it, before any note is copied, so a spec
    # can watch the build's writes (`fork_materialise_spec.cr` counts body
    # writes). Nil, and never set, outside specs.
    class_property on_create : Proc(DB::Connection, Nil)? = nil

    # Home's record of a fork that `.build_only!` made elsewhere: what
    # `.stamp_home!` does, reading the objects from the fork file instead
    # of from memory, and `ADOPT_CHUNK` rows to a transaction with a
    # `Fiber.yield` between. On burl-ui this runs on the frame's thread,
    # and one bulk INSERT of the same rows (about 40,000 objects and
    # 370,000 edges) took 0.9 s there (measured 2026-11-22). The objects go
    # in first and the `published_copies` row and the pin last and
    # together, so home never holds the row without the pin. A failure
    # before that leaves objects no pin names, which `INSERT OR IGNORE`
    # makes harmless to a retry. Answers the fork's root.
    def self.adopt!(home : Database, copy_id : String, fork_path : String, reason : String? = nil,
                    chunk : Int32 = ADOPT_CHUNK,
                    holder : String? = nil) : String
      if home.in_memory?
        raise Error.new("this notebook has not been saved to a file yet, so it cannot " \
                        "record the fork; save it first")
      end
      fork = Database.open_reader(fork_path, query_only: true, checkpoint_on_close: false, read_only: true)
      begin
        root = fork.db.query_one?("SELECT fork_root FROM published_copies WHERE copy_id = ?", copy_id, as: Bytes)
        raise Error.new("the fork file records no copy #{copy_id}") unless root
        copy_rows(home, fork,
          "SELECT hash, kind, size, body FROM objects",
          "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, ?, ?, ?)", chunk) do |rs|
          [rs.read(Bytes), rs.read(String), rs.read(Int64), rs.read(String)] of DB::Any
        end
        copy_lists(home, fork, chunk)
        hex = Merkle.hex(root)
        WriteTransaction.open(home.db) do |conn|
          conn.exec("INSERT INTO published_copies (copy_id, fork_root, is_copy, holder) VALUES (?, ?, 0, ?)", copy_id, root, holder)
          Merkle.new(conn).pin!("fork:#{copy_id}", hex, reason)
        end
        hex
      ensure
        fork.close
      end
    end

    # Put the built file at `destination` without replacing anything that
    # appeared there during the build, which the check at the top of
    # `write!` cannot see. link(2) refuses an existing name, a dangling
    # symlink included; rename(2) would replace it. A USB stick (FAT,
    # exFAT), an SMB share and some FUSE folders have no hard links, and
    # those are where a fork is most often written, so there it falls back
    # to checking and renaming, and the race is only as narrow as that
    # filesystem allows. The temp name is removed by `write!`'s `ensure`.
    # `link` is a parameter so a spec can be a filesystem without links.
    # How link(2) says a filesystem has no hard links. Linux uses EPERM or
    # EOPNOTSUPP (95), and some FUSE mounts ENOSYS. macOS says ENOTSUP
    # (45), a different number from its EOPNOTSUPP (102), and Crystal's
    # `Errno` has no member for it, so it is built from `LibC` there
    # (read off Crystal 1.21.0's `lib_c` darwin errno.cr). The darwin arm
    # is type-checked by cross-compiling to aarch64-apple-darwin, which
    # burl-support ran on 2026-10-30. No spec runs it, and nothing here
    # has measured what macOS's link(2) returns.
    NO_HARD_LINKS = {% if flag?(:darwin) %}
                      [Errno::EPERM, Errno::EOPNOTSUPP, Errno::ENOSYS, Errno.new(LibC::ENOTSUP)]
                    {% else %}
                      [Errno::EPERM, Errno::EOPNOTSUPP, Errno::ENOSYS]
                    {% end %}

    def self.place(temp : String, destination : String,
                   link : Proc(String, String, Nil) = ->(from : String, to : String) { File.link(from, to) }) : Nil
      link.call(temp, destination)
    rescue ex : File::AlreadyExistsError
      raise Error.new("#{destination} already exists")
    rescue ex : File::Error
      raise ex unless ex.os_error.in?(NO_HARD_LINKS)
      if File.exists?(destination) || File.symlink?(destination)
        raise Error.new("#{destination} already exists")
      end
      File.rename(temp, destination)
    end

    private alias ObjectRow = {Bytes, String, Int64, String}
    private alias EdgeRow = {Bytes, Int64, Bytes}

    # Builds the fork file at `temp`, stamps it as a copy, and returns
    # its tree and every object in its store, for home to adopt.
    private def self.build(home : Database, selection : Selection, temp : String,
                           copy_id : String, choices : Choices, from_home : String?,
                           collect : Bool = true) : {String, Array(ObjectRow), Array(EdgeRow)}
      fork = Database.create(temp)
      begin
        on_create.try { |hook| fork.db.using_connection { |conn| hook.call(conn) } }
        ids = {} of Int64 => Int64 # home's note id => the fork's
        WriteTransaction.open(fork.db) do |conn|
          selection.top.each do |note|
            parent = note.id == selection.note.id ? nil : ids[note.parent_id.not_nil!]
            own = choices.guidance && note.id != selection.note.id
            ids[note.id] = copy_note(home, conn, note, parent, note.sort_key, own)
          end
        end
        write_from_home(fork, ids[selection.note.id], selection.note.stable_id, from_home) if from_home
        # Every fork says which note it was forked from, so the drain home
        # can name it and place it (`Import`, plan 412 F2).
        WriteTransaction.open(fork.db) do |conn|
          FileSettings.new(fork.db, Merkle.new(conn)).set!("fork_of", selection.note.stable_id, on: conn)
        end

        unless selection.linked.empty?
          folder = Notes.new(fork.db).create(nil, LINKED_FOLDER)
          WriteTransaction.open(fork.db) do |conn|
            key = nil.as(String?)
            selection.linked.each do |note|
              key = SortKey.key_between(key, nil, DeviceId.current)
              ids[note.id] = copy_note(home, conn, note, folder.id, key, choices.guidance)
            end
          end
        end

        # And which note is which at home: the fork numbers its notes
        # afresh (`copy_note`), so without this a reader of the fork cannot
        # say that a note is 1564 at home. Copy-local, so it never drains
        # back (burl-coordinator, 2026-11-19, plan 1507 DROID-SCREENS: the
        # phone's search by note id).
        WriteTransaction.open(fork.db) do |conn|
          FileSettings.new(fork.db, Merkle.new(conn)).set!("home_ids", home_ids_json(selection), on: conn)
        end

        copy_attachments(home, fork, ids)
        copy_identity(home, fork)

        fork_notes = Notes.new(fork.db)
        ids.each_value do |id|
          if body = fork.db.query_one?("SELECT body FROM notes WHERE id = :id", id, as: String)
            fork_notes.sync_links!(id, body)
          end
        end
        keep_times(fork, selection, ids)
        # ADR-0067: a copy starts with an empty log, and building this one
        # logged a `create` for its linked folder. Before the rebuild, so
        # the version that row named is not kept in the fork.
        WriteTransaction.open(fork.db) { |conn| conn.exec "DELETE FROM note_log" }

        root = fork.merkle.rebuild!
        WriteTransaction.open(fork.db) do |conn|
          conn.exec(<<-SQL, copy_id, Merkle.bin(root))
            INSERT INTO published_copies (copy_id, fork_root, is_copy) VALUES (:copy_id, :fork_root, 1)
            SQL
          Merkle.new(conn).pin!("fork:#{copy_id}", root)
        end
        keep_only_the_fork_tree(fork)

        objects, edges = collect ? tree_rows(fork) : {[] of ObjectRow, [] of EdgeRow}
        fork.save
        {root, objects, edges}
      ensure
        fork.close
      end
    end

    # Every object and edge of `fork`'s store, for `.stamp_home!`.
    private def self.tree_rows(fork : Database) : {Array(ObjectRow), Array(EdgeRow)}
      objects = [] of ObjectRow
      fork.db.query("SELECT hash, kind, size, body FROM objects") do |rs|
        rs.each { objects << {rs.read(Bytes), rs.read(String), rs.read(Int64), rs.read(String)} }
      end
      edges = [] of EdgeRow
      fork.db.query("SELECT parent_hash, seq, child_hash FROM object_edges") do |rs|
        rs.each { edges << {rs.read(Bytes), rs.read(Int64), rs.read(Bytes)} }
      end
      {objects, edges}
    end

    # Plan 1507, FIX F6 (desk test 1639): every carried note keeps home's
    # created_at and updated_at. `copy_note` inserts without them, so they
    # default to now, and the block triggers, the attachments and the link
    # sync each move updated_at again. So this runs after all of those. A
    # phone compares updated_at across syncs to say which notes changed,
    # and said "242 notes changed" when none had. Neither column is in the
    # tree's hash, and `notes_set_updated_at` does not fire on an UPDATE of
    # only these two, so the fork's root is unchanged.
    private def self.keep_times(fork : Database, selection : Selection, ids : Hash(Int64, Int64)) : Nil
      WriteTransaction.open(fork.db) do |conn|
        selection.notes.each do |note|
          next unless id = ids[note.id]?
          conn.exec("UPDATE notes SET created_at = :created, updated_at = :updated WHERE id = :id", # rule:keeptimes
            note.created_at, note.updated_at, id)
        end
      end
    end

    # One note's row, its lines and its live remarks, with every stable id
    # as home has it. A remark somebody removed stays home: it is not
    # shown, and a fork is read by people the remover may not have meant
    # it for. Writes through `conn` directly, as `Checkout` does.
    #
    # The lines land inside the `blocks_deferred` window, and the body is
    # materialized once after them, as `Checkout` and `Import` do.
    # Outside it every block insert re-materializes the whole body and
    # `notes_fts_au` re-indexes it, so a note costs the square of its
    # length: a fork of a home with two 2.65 MB notes ran over 12 minutes,
    # 93% of it here (measured 2026-11-28 with perf on a copy;
    # `fork_materialise_spec.cr`). A fork is every phone's first sync.
    private def self.copy_note(home : Database, conn : DB::Connection, note : Note,
                               parent_id : Int64?, sort_key : String,
                               own_guidance : Bool) : Int64
      archived = note.archived? ? 1 : 0
      deleted = note.deleted? ? 1 : 0
      conn.exec(<<-SQL, parent_id, sort_key, note.title, note.icon, note.format, note.extension, note.rich_spans, note.view, archived, deleted, note.stable_id)
        INSERT INTO notes (parent_id, sort_key, title, body, icon, format, extension, rich_spans, view, archived, deleted, stable_id)
        VALUES (:parent_id, :sort_key, :title, '', :icon, :format, :extension, :rich_spans, :view, :archived, :deleted, :stable_id)
        SQL
      id = conn.scalar("SELECT last_insert_rowid()").as(Int64)

      conn.exec "INSERT OR IGNORE INTO blocks_deferred (note_id) VALUES (:id)", id # rule:deferblocks
      home.db.query_all(<<-SQL, note.id, as: {String, String, String?, String}).each do |(ordinal, text, spans, sid)|
        SELECT ordinal, text, rich_spans, stable_id FROM blocks WHERE note_id = :id ORDER BY ordinal
        SQL
        conn.exec(<<-SQL, id, ordinal, text, spans, sid)
          INSERT INTO blocks (note_id, ordinal, text, rich_spans, stable_id)
          VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
          SQL
      end
      conn.exec "DELETE FROM blocks_deferred WHERE note_id = :id", id
      Blocks.new(conn, merkle: Merkle.new(conn)).materialise!(conn, id)

      if own_guidance
        home.db.query_all(<<-SQL, note.id, as: {String, String, String?, String}).each do |(ordinal, text, spans, sid)|
          SELECT ordinal, text, rich_spans, stable_id FROM guidance_blocks WHERE note_id = :id ORDER BY ordinal
          SQL
          conn.exec(<<-SQL, id, ordinal, text, spans, sid)
            INSERT INTO guidance_blocks (note_id, ordinal, text, rich_spans, stable_id)
            VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
            SQL
        end
      end

      home.db.query_all(<<-SQL, note.stable_id, as: {String, String, String, String, String, String, String?, Int64, Int64, String?}).each do |row|
        SELECT stable_id, line_stable_id, author, at, line_text, text, retired_at, removed, removed_seq, removed_at
        FROM annotations WHERE note_stable_id = :sid AND removed = 0
        SQL
        sid, line, author, at, line_text, text, retired_at, removed, removed_seq, removed_at = row
        conn.exec(<<-SQL, sid, note.stable_id, line, author, at, line_text, text, retired_at, removed, removed_seq, removed_at)
          INSERT INTO annotations (stable_id, note_stable_id, line_stable_id, author, at, line_text, text, retired_at, removed, removed_seq, removed_at)
          VALUES (:sid, :note_sid, :line, :author, :at, :line_text, :text, :retired_at, :removed, :removed_seq, :removed_at)
          SQL
      end
      copy_write_conflicts(home, conn, note.id)
      id
    end

    # The note's unanswered write conflicts (plan 2052 PHONEQUEUE P1), so
    # a phone answers what home owes. Each row is copied as home holds it:
    # the same line, versions, origin and time. Answered rows stay home's,
    # since they are its record and owe nothing. The table is outside the
    # Merkle tree (`migrate.cr`, v15), so the copy's root hash is the
    # notes' alone, as before.
    private def self.copy_write_conflicts(home : Database, conn : DB::Connection, note_id : Int64) : Nil
      home.db.query_all(<<-SQL, note_id, as: {String, String, String?, String, String, String}).each do |row|
        SELECT c.note_stable_id, c.block_stable_id, c.base_text, c.theirs_text, c.origin, c.created_at
        FROM write_conflicts c JOIN blocks b ON b.stable_id = c.block_stable_id
        WHERE b.note_id = :id AND c.resolved_at IS NULL ORDER BY c.id
        SQL
        conn.exec(<<-SQL, *row)
          INSERT INTO write_conflicts (note_stable_id, block_stable_id, base_text, theirs_text, origin, created_at)
          VALUES (:note_sid, :block_sid, :base, :theirs, :origin, :created_at)
          SQL
      end
    end

    # Every embedded attachment of every carried note (Paul, F1 review
    # item 3, "Yes, always"), read from home and
    # added to the fork's copy of the note through `Attachments#add`, so
    # the fork stores it the way any attach would. Skipped: a shortcut,
    # which is a path on this machine, and an absent one, whose bytes
    # this notebook does not have either.
    #
    # Each is written without rehashing the note (`Attachments#insert_unhashed`):
    # the tree is rebuilt once after this (`Merkle#rebuild!` in `.build`),
    # so the hash is the one the finished rows give. An archived note
    # needs nothing lifted, since no `ReadOnly` check runs. One window
    # per note.
    private def self.copy_attachments(home : Database, fork : Database,
                                      ids : Hash(Int64, Int64)) : Nil
      from = Attachments.new(home.db)
      ids.each do |home_id, fork_id|
        found = from.list(home_id).reject { |a| a.kind.shortcut? || a.absent? }
        next if found.empty?
        WriteTransaction.open(fork.db) do |conn|
          to = Attachments.new(conn)
          found.each { |a| to.insert_unhashed(conn, fork_id, a.filename, from.open_bytes(a), a.mime) }
        end
      end
    end

    # Plan 247, FORKCLOSURE: the fork file keeps only the tree its pin
    # names. Building it still rehashes along the way (each
    # `FileSettings#set!` publishes a root), and every published root names
    # a checkpoint: states of a file nobody has seen yet, which no merge
    # can use as a base. Their objects would ride the fork to the phone
    # and come home again on the drain. So the checkpoints go, and what
    # only they reached is collected, before home stamps the store.
    #
    # Every list is rewritten in full first (ADR-0063, writer rule 6). The
    # build makes ordinary writes before its rebuild, and a note written
    # twice there would get a delta of a version nobody will see, which
    # the rebuild cannot undo: `Merkle#store` keeps an object it already
    # holds. A delta's base is one of its edges, so the collection would
    # keep that version alive and send it with the fork. No build path
    # writes a note twice today (measured 2026-11-28: 0 delta rows in a
    # 47-note fork without this line), so this guards the next one.
    private def self.keep_only_the_fork_tree(fork : Database) : Nil
      WriteTransaction.open(fork.db) do |conn|
        conn.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
        EdgeLists.flatten!(conn)
      end
      fork.merkle.gc!
    end

    # Everything that governs the forked note at home, outermost first,
    # or nil when nothing does. A blocked cascade is refused rather than
    # carried in part (Paul, F1 review item 2, "Refuse, with a line"):
    # the levels missing from it are where prohibitions live, so a part
    # is different guidance, not less of it (`Guidance::Cascade`).
    private def self.flattened_guidance(home : Database, note_id : Int64) : String?
      cascade = Guidance.new(home.db).cascade(note_id)
      if blocked = cascade.blocked
        raise Error.new("home's guidance for this note cannot be carried: #{blocked.reason}. " \
                        "Untick the guidance box, or settle it at home first")
      end
      cascade.text
    end

    # The forked note's guidance in the fork is home's cascade as one
    # text, under fresh line ids, and the `guidance_from_home` pin names
    # the note so `ReadOnly.check!` refuses edits to it. Only this note
    # (Paul, F1 review item 1, "Top note only"): carried notes keep their
    # own guidance, editable in the fork.
    private def self.write_from_home(fork : Database, note_id : Int64, stable_id : String,
                                     text : String) : Nil
      WriteTransaction.open(fork.db) do |conn|
        previous = nil.as(String?)
        text.split('\n').each do |line|
          previous = SortKey.key_between(previous, nil, DeviceId.current)
          conn.exec(<<-SQL, note_id, previous, line, UUID.random.hexstring)
            INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id)
            VALUES (:note_id, :ordinal, :text, :stable_id)
            SQL
        end
        FileSettings.new(fork.db, Merkle.new(conn)).set!("guidance_from_home", stable_id, on: conn)
      end
    end

    # Plan 411 ID1-SCHEMA: home's identity rows the fork needs. Every key,
    # alias certificate and cross-signature, so the fork's reader can
    # verify without home. Only the attributions of lines the fork carries
    # under home's ids, and only the writes those name: an attribution
    # names a line, and a left-out line's author is about text the fork
    # does not hold. No root signature: home's roots are not the fork's
    # tree.
    private def self.copy_identity(home : Database, fork : Database) : Nil
      lines = fork.db.query_all("SELECT stable_id FROM blocks UNION SELECT stable_id FROM guidance_blocks",
        as: String).to_json
      attributed = home.db.query_all(
        "SELECT DISTINCT write_id FROM line_attributions WHERE line_stable_id IN (SELECT value FROM json_each(?))",
        lines, as: String).to_json
      chosen = {
        "identity_keys"      => {"1", [] of DB::Any},
        "alias_certificates" => {"1", [] of DB::Any},
        "cross_signatures"   => {"1", [] of DB::Any},
        "key_revocations"    => {"1", [] of DB::Any},
        "line_attributions"  => {"line_stable_id IN (SELECT value FROM json_each(?))", [lines.as(DB::Any)]},
        "attribution_writes" => {"write_id IN (SELECT value FROM json_each(?))", [attributed.as(DB::Any)]},
      }
      rows = Import::IdentityRows.new
      chosen.each do |table, (where, args)|
        columns = home.db.query_all("SELECT name FROM pragma_table_info(?) ORDER BY cid", table, as: String)
        found = [] of Array(DB::Any)
        # In the order the rows arrived here, so the fork's reader can tell
        # which arrived last (`Attribution.line_author`). A `WHERE` on the
        # key reads it through its covering index, in key order, otherwise
        # (measured: `SEARCH ... USING COVERING INDEX`).
        home.db.query("SELECT #{columns.join(", ")} FROM #{table} WHERE #{where} ORDER BY rowid", args: args) do |rs|
          rs.each { found << columns.map { rs.read.as(DB::Any) } }
        end
        rows[table] = {columns, found}
      end
      WriteTransaction.open(fork.db) do |conn|
        Import.union_identity!(conn, rows)
        # The fork is home's notebook for links (ADR-0059): `Database.create`
        # minted it an id of its own, which is replaced by home's here, in the
        # window that gives it home's link rows. A fork that kept its own id
        # would be a different notebook, and those rows would verify nowhere.
        conn.exec("UPDATE notebook_identity SET id = ?", home.notebook_id)
      end
    end

    # Home's record of the fork: the same `published_copies` row and
    # `fork:<copy_id>` pin Save As writes, naming the fork's tree rather
    # than home's, plus that tree's objects so the pin has something to
    # keep. One window, so home never holds the row without the pin.
    #
    # A list is written only for a hash home stores no rows for: home may
    # store it as a delta, and the fork's full list beside it would make it
    # read as a broken one (ADR-0063). Asked before the objects land,
    # inside the same window.
    private def self.stamp_home!(home : Database, copy_id : String, root : String,
                                 objects : Array(ObjectRow), edges : Array(EdgeRow),
                                 reason : String? = nil,
                                 holder : String? = nil) : Nil
      WriteTransaction.open(home.db) do |conn|
        held = Set(String).new
        edges.each do |(parent, _, _)|
          key = parent.hexstring
          next if held.includes?(key)
          held << key if conn.query_one?("SELECT 1 FROM object_edges WHERE parent_hash = ? LIMIT 1", parent, as: Int64) ||
                         conn.query_one?("SELECT 1 FROM edge_copies WHERE parent_hash = ? LIMIT 1", parent, as: Int64)
        end
        objects.each do |(hash, kind, size, body)|
          conn.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (:h, :k, :s, :b)",
            hash, kind, size, body)
        end
        edges.each do |(parent, seq, child)|
          next if held.includes?(parent.hexstring)
          conn.exec("INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (:p, :s, :c)",
            parent, seq, child)
        end
        conn.exec(<<-SQL, copy_id, Merkle.bin(root), holder)
          INSERT INTO published_copies (copy_id, fork_root, is_copy, holder) VALUES (:copy_id, :fork_root, 0, :holder)
          SQL
        Merkle.new(conn).pin!("fork:#{copy_id}", root, reason)
      end
    end

    # What `.retire!` did with a copy id, and why.
    enum Retired
      Forgotten  # a served fork that had drained: its pins and row are gone
      Unknown    # home has no fork by that id
      NotServed  # a fork a person made: never forgotten this way
      NotDrained # a served fork not drained yet: forgetting it would lose work
      NotYours   # a served fork made for another holder (ADR-0059 section 6)

      def message : String
        case self
        in Forgotten  then "forgotten"
        in Unknown    then "no fork by that id at this host"
        in NotServed  then "not a fork this server made; only a person forgets it"
        in NotDrained then "not drained yet; it is kept until it is"
        in NotYours   then "this fork was made for another device"
        end
      end
    end

    # The holder a fork made for a caller admitted by the code carries (ADR-0059 section 6).
    CODE_HOLDER = "code"

    # The reason home's pin carries for a fork made for a serve request.
    SERVED_REASON = "served fork"

    # The copy ids of the forks a serve made for a phone (plan 1507,
    # DROID-PULL), as `retire!` tells them: their `fork:` pin carries
    # SERVED_REASON. Newest first, as `Database#published_copies` lists.
    def self.served_ids(home : Database) : Set(String)
      ids = Set(String).new
      home.db.query("SELECT name FROM merkle_roots WHERE reason = :r AND name LIKE 'fork:%'", SERVED_REASON) do |rs|
        rs.each { ids << rs.read(String).lchop("fork:") }
      end
      ids
    end

    # What forgetting `copy_id` would let compaction free: the objects
    # its `fork:` pin reaches that no other root does, and their bytes
    # (plan 280, ORPHANFORKS). "Other root" is every root
    # `Merkle::REACHABLE_CTE` keeps (the other pins and the open conflicts'
    # trees), so this is the same walk compaction makes, minus this pin.
    # Read only. Two walks of the store, so it costs about what a
    # compaction's mark does.
    def self.held(home : Database, copy_id : String) : {Int64, Int64}
      pin = "fork:#{copy_id}"
      home.db.query_one(<<-SQL, pin, pin, as: {Int64, Int64})
        WITH RECURSIVE
        others(hash) AS (
            SELECT hash FROM merkle_roots WHERE name <> ?
            UNION
            SELECT base_hash FROM merge_conflicts WHERE resolved_at IS NULL AND base_hash IS NOT NULL
            UNION
            SELECT mine_hash FROM merge_conflicts WHERE resolved_at IS NULL AND mine_hash IS NOT NULL
            UNION
            SELECT theirs_hash FROM merge_conflicts WHERE resolved_at IS NULL
            UNION
            SELECT e.child_hash FROM object_edges e JOIN others r ON e.parent_hash = r.hash
        ),
        mine(hash) AS (
            SELECT hash FROM merkle_roots WHERE name = ?
            UNION
            SELECT e.child_hash FROM object_edges e JOIN mine r ON e.parent_hash = r.hash
        )
        SELECT count(*), coalesce(sum(o.size), 0)
        FROM mine m JOIN objects o ON o.hash = m.hash
        WHERE m.hash NOT IN (SELECT hash FROM others)
        SQL
    end

    # Forgets the fork `copy_id` at home, its pins and its row, but only
    # if Serve's fork-on-request route made it (`SERVED_REASON` on its
    # pin) and it has drained (`consumed_at`). A phone retires the fork it
    # last pulled when it asks for the next one, by which time its send
    # has drained it (plan 1507, DROID-PULL), so home keeps one pin and
    # one row per phone rather than one per sync. A fork a person made is
    # refused, drained or not: they may still be working in it, and
    # forgetting it would take the base its next drain diffs against.
    #
    # `root` (plan 1507, F5-A, with F8 folded in; burl-router's review on
    # 1643): the root of the phone's copy as it is now. A phone with
    # nothing to send no longer sends, so its fork never drains; it says
    # its copy's root instead, and the fork is forgotten when that root is
    # the base home recorded for it (`consumed_root || fork_root`). Equal
    # means the copy has not moved since that base, so there is nothing a
    # drain would bring and nothing lost. Home checks the claim against
    # its own record, never the phone's word: a wrong root reads
    # NotDrained, as an undrained fork always has. The drain itself still
    # writes nothing on a copy that has not moved (#453: a non-event is a
    # non-write).
    def self.retire!(home : Database, copy_id : String, root : String? = nil, holder : String? = nil) : Retired
      row = home.db.query_one?(<<-SQL, copy_id, as: {Int64, Bytes, Bytes?})
        SELECT consumed_at IS NOT NULL, fork_root, consumed_root
        FROM published_copies WHERE copy_id = :id AND is_copy = 0
        SQL
      return Retired::Unknown if row.nil?
      drained_flag, fork_root, consumed_root = row
      reason = home.db.query_one?(
        "SELECT reason FROM merkle_roots WHERE name = :name", "fork:#{copy_id}", as: String?)
      return Retired::NotServed unless reason == SERVED_REASON
      # `holder` (plan 1629 LINK-1, ADR-0059 section 6): a fork with a holder
      # is retired by that holder alone, so another admitted caller cannot
      # make a trusted device lose its base. One with none (a fork a v36
      # build made, or a person made) keeps today's rule, so a migrated
      # file keeps every fork it holds. Asked before `NotDrained`, so a caller that
      # is not the holder learns nothing about the fork's state.
      recorded = home.db.query_one?("SELECT holder FROM published_copies WHERE copy_id = :id AND is_copy = 0",
        copy_id, as: String?)
      unmoved = root == Merkle.hex(consumed_root || fork_root) # rule:retireunmoved
      # LINK-1b: a real phone pulls its first fork by the code (holder `code`) and syncs signed from
      # then on, so its later retire of that first fork comes from its own key. It proves it holds
      # exactly that copy by the root it sends, which must be the base home recorded; a code holder
      # could have been anyone with the code, so a key that proves the copy is no worse. A fork held
      # by another key stays that key's, and a signed caller with no or a wrong root is refused.
      code_fork_proved = recorded == CODE_HOLDER && holder && holder != CODE_HOLDER && unmoved
      return Retired::NotYours if recorded && recorded != holder && !code_fork_proved
      return Retired::NotDrained unless drained_flag == 1 || unmoved
      home.forget_copy!(copy_id) ? Retired::Forgotten : Retired::Unknown
    end

    # The adopted objects stay: nothing roots them once the pin is gone,
    # so the next compaction collects them.
    private def self.unstamp_home(home : Database, copy_id : String) : Nil
      WriteTransaction.open(home.db) do |conn|
        Merkle.new(conn).unpin!("fork:#{copy_id}")
        conn.exec("DELETE FROM published_copies WHERE copy_id = :copy_id", copy_id)
      end
    rescue ex : SQLite3::Exception
      # Swallowed for `Database#stamp_fork!`'s reason: the caller's own
      # failure is already in flight, and a leftover row and pin are a
      # leak a later forget can retire, never a half state. Said on
      # stderr so the leftover can be found.
      STDERR.puts "burl: fork #{copy_id} was not written, and its record here could not be undone: #{ex.message}"
    end
  end
end

require "./fork_held"
