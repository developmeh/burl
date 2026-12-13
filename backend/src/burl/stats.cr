require "./database"

module Burl
  # What a `.burl` is made of, counted (#308).
  #
  # Every number here already existed somewhere and none of them could be
  # asked for. `Database#needs_compaction?` measures the freelist and the
  # Merkle garbage on every autosave tick and throws both away behind a
  # `Bool`; `Merkle` knows the object store's shape and is only ever
  # asked about collecting it. The app has never needed more than the
  # verdict, so the measurements have never been anything but an
  # intermediate — which is exactly the shape #308 is about: a read path
  # with one caller is a read path whose contract is that caller's
  # assumptions.
  #
  # ## Numbers here, shape in the front-end
  #
  # This struct holds measurements and no formatting, and that split is
  # deliberate rather than tidiness. `Burl::CLI` renders it as one JSON
  # object because a shell needs a wire format; a future "about this
  # file" panel in `ui/` would render the same numbers as a table and
  # must not have to parse the CLI's line to do it. The moment this
  # struct grows a `to_json` it acquires a wire format, and a wire format
  # is a thing a second consumer copies rather than re-decides.
  #
  # `Tasks::Task#to_json` is the opposite call for the opposite reason
  # and the pair is worth reading together: a task is already written to
  # two wires by two front-ends, so its shape has to be stated once; this
  # is written to one wire by one front-end, so stating a shape here
  # would be inventing a second consumer's contract before it exists.
  #
  # ## What it costs, and why that is allowed here
  #
  # Roughly two `Merkle#garbage_bytes` walks — the recursive reachability
  # CTE, 7-16 ms on the owner's `burl.burl` — plus one full scan of
  # `objects`. The scan is the interesting one: `objects_size_idx` makes
  # a bare `SUM(size)` index-only, and the moment that sum is grouped by
  # `kind` SQLite has to visit the rows, which means reading every `body`
  # it passes. That is the 87 ms `schema.sql` warns about, on a
  # 26k-object store.
  #
  # It is affordable because of who asks. `#needs_compaction?` is on the
  # autosave path and is priced in frames; this is a verb a person or a
  # CI job runs once against a file, in a process that exits immediately
  # after. Nothing here may be called per frame, and nothing here is
  # cached — for `Tasks`' reason: a cached measurement of a file two
  # processes are writing (ADR-0015) is a measurement that goes wrong
  # without saying so.
  struct Stats
    # One `objects.kind`: how many, and how many bytes of `body` they
    # hold. Bytes rather than characters — that is what the `size` column
    # stores, and the two differ for any note carrying a non-ASCII
    # character.
    record Objects, count : Int64, bytes : Int64

    getter path : String
    # `PRAGMA user_version`, which `Burl::Migrate` is keyed on. The
    # cheapest fact in the file and the one a CI job comparing two
    # databases wants first, since every other count below is only
    # comparable between files at the same schema.
    getter schema_version : Int64
    # The whole file on disk, ADR-0011's lean tail included, and zero for
    # a database that has never been written (`Database.in_memory`).
    # `#database_bytes` is the SQLite half alone, so the difference
    # between the two is the polyglot tail — plus, briefly, whatever a
    # `-wal` sidecar has not been checkpointed back into the file yet.
    getter file_bytes : Int64
    getter page_size : Int64
    getter page_count : Int64
    getter notes : Int64
    getter blocks : Int64
    # `objects` and `merkle_roots` grouped by their `kind` column, and
    # **only the kinds actually present**.
    #
    # Padding the absent ones with zeros would need this file to hold the
    # legal set, and schema.sql's `CHECK (kind IN (...))` is the
    # authority on that set. `Note::FORMATS` is the precedent for
    # mirroring one — and it is only safe because `formats_spec.cr`
    # parses the CHECK back out and asserts the two agree. A third,
    # unguarded mirror here would rot the first time a kind was added,
    # and would rot *silently*: reporting zero for a kind the file is
    # full of reads exactly like a file that has none. A caller wanting a
    # zero writes `// 0` in `jq`.
    getter objects : Hash(String, Objects)
    # :ditto:
    #
    # Counts only. A root is a name and a hash, and its "size" is the
    # tree hanging under it — a different question, answered per root by
    # a reachability walk each, which is not a thing a report should do
    # once per row.
    getter roots : Hash(String, Int64)
    # `object_edges` rows: the parent -> child listing garbage collection
    # walks. Counted beside the objects rather than folded into them
    # because #194 was precisely the discovery that they are not
    # proportional to object *bodies* on a block-heavy file — they
    # outweighed them by 4.6x, and a report that hid them would hide the
    # thing that kept the compaction gate from firing for months.
    #
    # A count of rows, not of list entries: a list stored as a delta has
    # a base row and its added children here, and its copied runs in
    # `edge_copies` (ADR-0063). Neither figure sums the lists.
    getter object_edges : Int64
    # `edge_copies` rows: the copied runs of lists stored as deltas.
    getter edge_copies : Int64
    # Pages SQLite has freed and kept: `Database#reclaimable_bytes`.
    getter freelist_bytes : Int64
    # Unreachable Merkle objects and their edges: `Database#garbage_bytes`.
    getter garbage_bytes : Int64
    # The gate's own verdict, taken from `Database#needs_compaction?`
    # rather than recomputed from the two numbers above.
    #
    # That costs a second reachability walk and buys the one property
    # worth paying for: this report cannot disagree with the app. A
    # `#reclaimable_share` of 0.31 beside a `needs_compaction` of false
    # is not a contradiction — `COMPACT_MIN_BYTES` is the other half of
    # the gate, and both thresholds are reported for exactly that
    # reading — but a share computed here against a threshold applied
    # over there would be a second implementation of the rule, and the
    # two would part company the first time either moved.
    getter needs_compaction : Bool
    getter compact_min_bytes : Int64
    getter compact_min_ratio : Float64
    # The gate's second rule: reclaimable bytes at or past this size fire
    # it whatever their share (plan 247 GATESIZE).
    getter compact_size_bytes : Int64
    # Which rule said yes, "size" or "share", nil when the verdict is no
    # (`Database#last_compaction_rule`, read right after the verdict).
    getter compaction_rule : String?
    # Objects whose `kind` column disagrees with the tag inside their
    # body: `Merkle#tag_mismatches` (#387).
    #
    # **Reported, never refused, and here rather than on the open path
    # for that reason.** The invariant was an assumption for months and
    # is known to be violable -- this repo's own `burl.burl` holds one,
    # `f7c4e393...`, `kind = 'note'` over a `burl-note-v2` body,
    # reachable from 646 of its 868 roots and from none of its live
    # tree. A refusal wired into `Database.open` would take that file
    # and make burl decline to open it, converting a latent defect
    # nobody can currently reach into an outage for the person who has
    # one. A number in a report a person or a CI job runs is the
    # opposite trade: visible, actionable, and it closes no door.
    #
    # Empty in every file that has never had one, which is what makes a
    # non-empty list worth reading.
    getter tag_mismatches : Array(Merkle::TagMismatch)
    # Notes whose body rows disagree with the object their hash names:
    # `Merkle#body_mismatches` (#445).
    #
    # Beside `tag_mismatches` and for the same reason. #412 closed the
    # window that produced this state; closing a window does not repair
    # a file that went through it while it was open, and nothing on the
    # open path looks. Always emitted, empty in the ordinary case, so
    # that **"checked, none" and "this binary never looked" stay
    # different answers** -- which is the whole of why it is here rather
    # than behind a flag.
    getter body_mismatches : Array(Merkle::BodyMismatch)
    # Notes whose live object, in a note tag this build reads, does not
    # parse (plan 280, lane-unreadname): each named by its row, with the
    # one sentence burl-ui's footer and burl-mcp also say
    # (`Merkle.unreadable_note_sentence`) and the parse's own reason.
    # Read off `#body_mismatches`' `Unreadable` rows, so it costs a
    # second parse only for a note already found damaged. Before this,
    # one such note made `burl-backend stats` an unhandled exception.
    #
    # A live object in an older or a newer note tag is listed too, with
    # `form` saying which and the sentence saying so (Paul, 2026-10-31:
    # "Name older/newer"; lane-unreadactions). Before that, stats exited 1
    # on one.
    record UnreadableNote, note_id : Int64, title : String, message : String, reason : String,
      form : Merkle::NoteForm
    getter unreadable_notes : Array(UnreadableNote)

    # Rows whose foreign key names a row that is not there, from a full
    # `PRAGMA foreign_key_check`, grouped by the table holding them and
    # the table they point into (plan 281, OPENFAST).
    #
    # Beside `tag_mismatches` and for its reason: reported, never
    # refused, and here rather than on the open path. burl sets
    # `foreign_keys=1` on every connection it opens, so it cannot write
    # one of these; a file gets them from outside -- a replayed SQL
    # export (`PRAGMA foreign_keys=OFF` while it loads) or an edit in the
    # sqlite3 shell, where keys are off by default. Until OPENFAST the
    # only thing that noticed was the check at the end of `Migrate.run`,
    # on every open, which refused such a file outright and called it a
    # migration's fault. That check now runs only when the migration
    # wrote something (2.36 s of each open's write lock on a 334-MB
    # burl.burl), and this is where the rest of the file is looked at.
    # Always emitted, empty in the ordinary case.
    record DanglingReference, table : String, parent : String, rows : Int64
    getter dangling_references : Array(DanglingReference)
    # How many rows `#dangling_references` is about, each once: a row
    # whose keys point into two tables (`note_files` into `notes` and
    # `files`) is in two groups and is one row (burl-support, on
    # OPENFAST). A WITHOUT ROWID table names no row, so each of its
    # lines counts.
    getter dangling_rows : Int64

    # What a person does about `#dangling_references`, said once in the
    # report beside the rows.
    DANGLING_REMEDY = "Each row named here points at a row that does not exist. burl " \
                      "enforces these keys on everything it writes, so they came from " \
                      "outside it: a SQL replay or a sqlite3 edit with foreign keys off. " \
                      "Back up the file, then in sqlite3 run PRAGMA foreign_key_check to " \
                      "list them by table and rowid, and delete them or restore the rows " \
                      "they point at."

    def initialize(@path, @schema_version, @file_bytes, @page_size, @page_count,
                   @notes, @blocks, @objects, @roots, @object_edges,
                   @freelist_bytes, @garbage_bytes, @needs_compaction,
                   @compact_min_bytes, @compact_min_ratio,
                   @tag_mismatches = [] of Merkle::TagMismatch,
                   @body_mismatches = [] of Merkle::BodyMismatch,
                   @unreadable_notes = [] of UnreadableNote,
                   @dangling_references = [] of DanglingReference,
                   @dangling_rows = 0_i64,
                   @compact_size_bytes = Database::COMPACT_SIZE_BYTES,
                   @compaction_rule : String? = nil,
                   @edge_copies = 0_i64)
    end

    # The SQLite database proper: what `Database#save` truncates the file
    # to before appending the tail.
    def database_bytes : Int64
      @page_size * @page_count
    end

    def object_count : Int64
      @objects.values.sum(&.count)
    end

    def object_bytes : Int64
      @objects.values.sum(&.bytes)
    end

    def root_count : Int64
      @roots.values.sum
    end

    # Everything a compaction would hand back, and that as a share of the
    # SQLite database — the left-hand side of `#needs_compaction?`'s
    # ratio test. A database with no pages answers 0.0 rather than
    # dividing by zero, which is the same guard the gate itself makes.
    def reclaimable_bytes : Int64
      @freelist_bytes + @garbage_bytes
    end

    # :ditto:
    def reclaimable_share : Float64
      total = database_bytes
      return 0.0 if total.zero?
      reclaimable_bytes.to_f / total.to_f
    end

    def self.of(database : Database) : Stats
      db = database.db
      mismatches = database.merkle.body_mismatches
      dangling, dangling_rows = dangling_references_of(db)
      Stats.new(
        path: database.path,
        schema_version: db.scalar("PRAGMA user_version").as(Int64),
        # Asked of the filesystem rather than of `page_count`, and the
        # gap between the two answers is the point of asking: a `.burl`
        # whose file is smaller than its database is a polyglot whose
        # tail was never appended. `Database#in_memory?` is the one
        # legitimate zero.
        file_bytes: File.exists?(database.path) ? File.size(database.path).to_i64 : 0_i64,
        page_size: db.scalar("PRAGMA page_size").as(Int64),
        page_count: db.scalar("PRAGMA page_count").as(Int64),
        notes: db.scalar("SELECT count(*) FROM notes").as(Int64),
        blocks: db.scalar("SELECT count(*) FROM blocks").as(Int64),
        objects: objects_by_kind(db),
        roots: roots_by_kind(db),
        object_edges: db.scalar("SELECT count(*) FROM object_edges").as(Int64),
        edge_copies: edge_copies_of(db),
        freelist_bytes: database.reclaimable_bytes,
        garbage_bytes: database.garbage_bytes,
        needs_compaction: database.needs_compaction?,
        compact_min_bytes: Database::COMPACT_MIN_BYTES,
        compact_min_ratio: Database::COMPACT_MIN_RATIO,
        compact_size_bytes: Database::COMPACT_SIZE_BYTES,
        compaction_rule: database.last_compaction_rule,
        tag_mismatches: database.merkle.tag_mismatches,
        body_mismatches: mismatches,
        unreadable_notes: unreadable_notes_of(database, mismatches),
        dangling_references: dangling,
        dangling_rows: dangling_rows,
      )
    end

    # `#dangling_references`: `PRAGMA foreign_key_check`'s rows (table,
    # rowid, parent, key index), counted per table and parent. The check
    # says one line per *key* a row breaks, and a `links` row has two
    # into `notes`, so rows are counted by rowid; a WITHOUT ROWID table
    # has none to give, and each of its lines counts. With them, the
    # number of rows (`#dangling_rows`), from the same one pass: the
    # check is a walk of the whole file.
    #
    # `except` names tables to leave out: the check then runs table by
    # table over the rest, which is the same answer for them. `Import`
    # leaves out the edge tables, for the reason written at its call.
    def self.dangling_references_of(db : DB::Database,
                                    except : Array(String) = [] of String) : {Array(DanglingReference), Int64}
      rowids = Hash({String, String}, Set(Int64)).new { |h, k| h[k] = Set(Int64).new }
      keyless = Hash({String, String}, Int64).new(0_i64)
      rows = Set({String, Int64}).new
      checks =
        if except.empty?
          ["PRAGMA foreign_key_check"]
        else
          db.query_all("SELECT DISTINCT m.name FROM sqlite_schema m, pragma_foreign_key_list(m.name) f " \
                       "WHERE m.type = 'table' ORDER BY m.name", as: String)
            .reject { |table| except.includes?(table) }
            .map { |table| "PRAGMA foreign_key_check(#{Sql.quote_identifier(table)})" }
        end
      checks.each do |check|
        db.query(check) do |rs|
          rs.each do
            table = rs.read(String)
            rowid = rs.read(Int64?)
            parent = rs.read(String)
            rs.read # which of the table's foreign keys
            if rowid
              rowids[{table, parent}] << rowid
              rows << {table, rowid}
            else
              keyless[{table, parent}] += 1
            end
          end
        end
      end
      references = (rowids.keys + keyless.keys).uniq!.sort!.map do |key|
        DanglingReference.new(key[0], key[1], (rowids[key]?.try(&.size) || 0).to_i64 + keyless[key])
      end
      {references, rows.size.to_i64 + keyless.values.sum}
    end

    private def self.unreadable_notes_of(database : Database,
                                         mismatches : Array(Merkle::BodyMismatch)) : Array(UnreadableNote)
      mismatches.select(&.unreadable?).compact_map do |row|
        hash = row.hash || next
        form, reason = database.merkle.unreadable_note_form(hash) || next
        title = database.db.query_one?("SELECT title FROM notes WHERE id = ?", row.note_id, as: String) || next
        UnreadableNote.new(row.note_id, title, Merkle.unreadable_note_sentence(row.note_id, title, form), reason, form)
      end
    end

    # Zero when the table is absent, as on a v37 file read without being
    # migrated.
    private def self.edge_copies_of(db : DB::Database) : Int64
      return 0_i64 unless db.query_one?("SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'edge_copies'", as: Int64)
      db.scalar("SELECT count(*) FROM edge_copies").as(Int64)
    end

    # `COALESCE`, because `SUM` over a group SQLite found no rows for is
    # SQL NULL rather than 0 — a distinction that cannot arise here (a
    # `GROUP BY` emits no row for a kind with no rows) and would become
    # a nil in the type the day this grew a `WHERE`.
    private def self.objects_by_kind(db : DB::Database) : Hash(String, Objects)
      groups = {} of String => Objects
      db.query("SELECT kind, count(*), COALESCE(sum(size), 0) FROM objects GROUP BY kind") do |rs|
        rs.each do
          kind = rs.read(String)
          groups[kind] = Objects.new(count: rs.read(Int64), bytes: rs.read(Int64))
        end
      end
      groups
    end

    private def self.roots_by_kind(db : DB::Database) : Hash(String, Int64)
      groups = {} of String => Int64
      db.query("SELECT kind, count(*) FROM merkle_roots GROUP BY kind") do |rs|
        rs.each { groups[rs.read(String)] = rs.read(Int64) }
      end
      groups
    end
  end
end
