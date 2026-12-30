require "uuid"
require "digest/sha256"
require "./note"
require "./wiki_links"
require "./link_identity"
require "./rich_spans"
require "./sort_key"
require "./sort_twins"
require "./device_id"
require "./attribution"
require "./write_transaction"
require "./write_log"
require "./write_queue"
require "./joiners"
require "./force_align"
require "./blocks"
require "./merkle"
require "./attachments"
require "./trace"

module Burl
  # The traversal/search interface ADR-0006 calls for
  # (`Notes.reachable`, `Notes.backlinks`, ...), over the SQLite dialect
  # verified in `backend/db/queries.sql`. Each method here is a
  # transcription of one query there, kept in the same order and with the
  # same comment-worthy caveats — if `queries.sql` changes, change this to
  # match, not the other way around.
  class Notes
    # `archived` since #538: a search returns archived notes rather
    # than hiding them, and the caller groups on this rather than
    # consuming two collections. See `Burl::Search::Section#archived`,
    # which carries the same decision one layer up.
    record SearchHit, id : Int64, title : String, rank : Float64, archived : Bool

    # The clause a search carries unless the caller opts in (#538):
    # **archived notes are excluded by default.**
    #
    # Paul's ruling is *"able to include"* -- so a caller that says
    # nothing is asking about live notes, and one that asks gets both,
    # live first and every row flagged. The polarity is the point: a
    # default of include would put every settled fact somebody ever
    # archived underneath every search they run.
    #
    # Interpolated rather than bound, and the string is a constant: the
    # queries below bind by name and SQLite gives a repeated `:query`
    # one index, so an extra parameter would have to be threaded
    # through four call sites in the right order for no gain.
    #
    # **The parentheses at the call sites are load-bearing.** `AND`
    # binds tighter than `OR`, so appending this to
    # `WHERE title LIKE x OR body LIKE x` would parse as
    # `title LIKE x OR (body LIKE x AND archived = 0)` -- and an
    # archived note whose *title* matched would still come back. A
    # half-exclusion that works for body hits and not title hits is the
    # quietest possible version of this bug, so every multi-term
    # predicate below is wrapped and `archive_search_spec.cr` carries a
    # title-only fixture that no body-matching example can stand in
    # for.
    # A deleted note is never a search result, archived or not: it is in
    # Deleted to be restored or emptied, not found (ADR-0066). Under D1 it
    # was archived, and "include archived" showed it.
    private def archived_clause(include_archived : Bool, column : String = "archived") : String
      deleted = column.sub("archived", "deleted")
      include_archived ? "AND #{deleted} = 0" : "AND #{column} = 0 AND #{deleted} = 0"
    end

    # How many notes a search **would** match, split live and archived,
    # ignoring any limit (#559).
    #
    # ## Why this exists at all
    #
    # `#search`, `#search_like`, `#search_titles_like` and
    # `#search_regexp` apply their limit in SQL, so what they return
    # cannot say whether there was more. Every other listing in the MCP
    # table reports a full count above a listing that may be shorter --
    # `burl_search` was the one that could not, and archiving made it
    # visible: `ORDER BY archived, ...` puts live rows first, so a
    # caller that explicitly opted into archived notes and had its
    # limit filled by live ones got an answer with nothing archived in
    # it and no way to tell.
    #
    # **The bug is older and wider than archiving**: the same query has
    # always been able to truncate silently for any caller. Archiving
    # supplied a loud symptom for a quiet defect.
    #
    # ## Why a second query rather than counting the rows
    #
    # Counting what came back counts the page. Dropping the SQL limit
    # and counting in Crystal would make `burl_search` fetch every
    # match for a common word, which is the cost the limit is there to
    # avoid. One `GROUP BY archived` over the same predicate is two
    # rows at most and stays indexed.
    #
    # **And the predicate is shared rather than repeated.** Each mode's
    # `WHERE` is built once and used by both its row query and this
    # one, so they cannot drift -- which is the failure `TERM_KEYS`'
    # comment already names one file over ("a key in `#serialize` and
    # not `#parse` is a silent half-feature") and which #557 is filed
    # about in a third place.
    record SearchTotals, live : Int32, archived : Int32 do
      def total : Int32
        live + archived
      end
    end

    def search_totals(query : String, include_archived : Bool = false) : SearchTotals
      totals_from(<<-SQL, query, include_archived)
        SELECT n.archived, COUNT(*)
        FROM notes_fts
        JOIN notes n ON n.id = notes_fts.rowid
        #{fts_where(include_archived)}
        GROUP BY n.archived
        SQL
    end

    def search_titles_like_totals(query : String,
                                  include_archived : Bool = false) : SearchTotals
      totals_from(<<-SQL, query, include_archived)
        SELECT archived, COUNT(*) FROM notes
        #{titles_like_where(include_archived)}
        GROUP BY archived
        SQL
    end

    def search_regexp_totals(pattern : String,
                             include_archived : Bool = false) : SearchTotals
      totals_from(<<-SQL, pattern, include_archived)
        SELECT archived, COUNT(*) FROM notes
        #{regexp_where(include_archived)}
        GROUP BY archived
        SQL
    end

    # Each note with an unanswered write conflict, and the lines it is on
    # (`WriteConflicts.lines_by_note`), for the search's conflicts kind.
    def write_conflict_lines : Hash(Int64, Set(Int32))
      WriteConflicts.lines_by_note(@db)
    end

    # When each note's newest unanswered write conflict arrived.
    def write_conflict_newest : Hash(Int64, String)
      WriteConflicts.newest_by_note(@db)
    end

    private def totals_from(sql : String, arg : String,
                            include_archived : Bool) : SearchTotals
      live = 0
      archived = 0
      @db.query(sql, arg) do |rs|
        rs.each do
          flag = rs.read(Int64) != 0
          count = rs.read(Int64).to_i32
          flag ? (archived = count) : (live = count)
        end
      end
      # A caller that did not opt in gets `archived: 0` because the
      # predicate excluded them -- not because there are none. That is
      # the same answer the rows give and the same answer the clause
      # means, so the two cannot disagree.
      SearchTotals.new(live: live, archived: archived)
    end

    # The four predicates, each written once and read twice: by the
    # query that returns rows and by the one that counts them.
    private def fts_where(include_archived : Bool) : String
      "WHERE notes_fts MATCH :query #{archived_clause(include_archived, "n.archived")}"
    end

    private def like_where(include_archived : Bool) : String
      "WHERE (title LIKE '%' || :query || '%' ESCAPE '\\' " \
      "OR body LIKE '%' || :query || '%' ESCAPE '\\') " \
      "#{archived_clause(include_archived)}"
    end

    private def titles_like_where(include_archived : Bool) : String
      "WHERE title LIKE '%' || :query || '%' ESCAPE '\\' " \
      "#{archived_clause(include_archived)}"
    end

    private def regexp_where(include_archived : Bool) : String
      "WHERE (title REGEXP :pattern OR body REGEXP :pattern) " \
      "#{archived_clause(include_archived)}"
    end

    # Raised by `move` instead of letting `parent_id` be set to a value
    # `would_cycle?` already flagged -- docs/design/0002-schema.md is
    # explicit that this is application-enforced, not a schema constraint.
    class CycleError < Exception
      def initialize(id : Int64, new_parent_id : Int64)
        super("moving note #{id} under #{new_parent_id} would create a cycle")
      end
    end

    # The largest note count a `.burl` can hold (ticket #106).
    #
    # `Database#save`/`#compact!`/`#save_copy_to` all rebuild the lean
    # tail as one ZIP entry per note plus a fixed `README.txt` entry
    # (`#tail_entries`), and the classic (non-ZIP64) EOCD record this
    # codebase writes declares its entry count as a `UInt16`
    # (`ZipWriter.build`, `zip_writer.cr`). `UInt16::MAX` (65,535) is
    # therefore the ceiling on *entries*, and the README always claims
    # one of them, so the ceiling on *notes* is one less. Deliberately
    # ZIP64-free: see the ADR note on `ZipWriter` for why full ZIP64
    # support was rejected in favour of this hard limit, decided and
    # recorded on #106 rather than left implicit in a crash.
    #
    # Measured, not assumed: `backend/db/note_count_bench.cr` reaches
    # this exact ceiling, and `backend/spec/notes_capacity_spec.cr`
    # proves a database sitting at it still saves, compacts and copies
    # normally, and that the *next* note is refused here rather than
    # letting `ZipWriter.build` raise a bare `OverflowError` at save
    # time, or worse, at the forced save `Database.open` runs after any
    # pending migration (`database.cr`, ticket #65's interaction).
    MAX_NOTES = UInt16::MAX.to_i32 - 1 # 65_534

    # Raised by `#create` instead of letting a `.burl` grow past
    # `MAX_NOTES` and only discover it as a bare `OverflowError` out of
    # `ZipWriter.build`, possibly not until the next save or the next
    # migration-forced open (#65). Raised here, at note-creation time,
    # so the ceiling is met while there is still something to do about
    # it -- delete a note and try again -- rather than after a session's
    # worth of edits refuses to save at all.
    class TooManyNotesError < Exception
      getter count : Int32

      def initialize(@count : Int32)
        super("cannot create note: this .burl already holds #{@count} notes, " \
              "the most the lean-tail ZIP format's UInt16 entry count can " \
              "address (ticket #106) -- delete a note before creating another")
      end
    end

    # Refused by `#create` and `#rename`: a title that held something and
    # keeps nothing once its control characters are folded and its edge
    # spaces stripped. `#create` has no rule of its own for an empty title
    # (it stores ""), so this refuses rather than turn "\n" into a blank
    # row nobody can name or link to. Only those two refuse, because a
    # person or an agent is there to read the error and try again. Import,
    # restore and checkout store "" instead, so one title never refuses a
    # whole pull or undo.
    class TitleFoldsEmptyError < Exception
      def initialize(title : String)
        super("a note title must keep some text: #{title.inspect} is only " \
              "control characters and spaces")
      end
    end

    # A title as it is stored, and the one rule every writer of
    # `notes.title` goes through (plan 285, BUG NULTITLE): `#create`,
    # `#rename` and `#restore` here, `Import`'s create and update, and
    # `Checkout` once its gate has passed. `Migrate` copies rows as they
    # are and is exempt.
    #
    # Invalid UTF-8 is scrubbed to U+FFFD first. Then every run of control
    # characters (Unicode Cc: NUL, newline, tab, DEL, C1) and of the line
    # and paragraph separators U+2028 and U+2029 becomes one space, and
    # ASCII spaces at either end go. Other spaces, a no-break space among
    # them, stay where they are. A title with none of those comes back
    # equal. `refuse_empty` raises `TitleFoldsEmptyError` where the result
    # would be "" from a title that was not.
    #
    # A title is one line everywhere it is shown, and SQLite's text
    # functions stop at a NUL: "a\nb\u0000c\td" was stored as 7 bytes and
    # read back as "a\nb" (measured 2026-10-17). "Title\n" folded without
    # the strip was stored as "Title ", which `[[Title]]` does not name.
    # Titles stored before the fold stay as they are until rewritten.
    def self.fold_title(title : String, refuse_empty : Bool = false) : String
      clean = title.valid_encoding? ? title : title.scrub
      # Bidi controls and zero-width characters go first, to nothing: they
      # have no width, so the control fold below would otherwise leave a
      # gap in a title that showed none (REVIEW 1604 Q22, Paul 2026-11-22).
      if clean.each_char.any? { |ch| title_invisible?(ch) }
        clean = String.build do |io|
          clean.each_char { |ch| io << ch unless title_invisible?(ch) }
        end
      end
      # The joiners that do something stay (REVIEW JOINERS), judged once the
      # other invisible characters are gone.
      clean = Joiners.tidy(clean)
      if clean.each_char.any? { |ch| title_break?(ch) }
        clean = String.build do |io|
          folding = false
          clean.each_char do |ch|
            if title_break?(ch)
              io << ' ' unless folding
              folding = true
            else
              io << ch
              folding = false
            end
          end
        end
      end
      kept = clean.strip(' ')
      raise TitleFoldsEmptyError.new(title) if refuse_empty && kept.empty? && !title.empty?
      kept
    end

    # Bidi marks, embeddings, overrides and isolates, the zero-width space,
    # the word joiner and the BOM. U+200C and U+200D are `Joiners`'s.
    private def self.title_invisible?(ch : Char) : Bool
      case ch.ord
      when 0x061C, 0x200B, 0x200E, 0x200F, 0x202A..0x202E, 0x2060, 0x2066..0x2069, 0xFEFF then true
      else                                                                                     false
      end
    end

    # Crystal's `control?` takes in every format character, the joiners too.
    private def self.title_break?(ch : Char) : Bool
      (ch.control? && !Joiners.joiner?(ch)) || ch == ' ' || ch == ' '
    end

    # The Merkle tree over this database (ADR-0016 part 5, ticket #45).
    #
    # Every mutation below ends in a `@merkle.touch!`, and that is the
    # entire change-tracking invariant — there are no dirty flags and no
    # counters to forget to bump, because a hash is derived from content.
    #
    # **And it runs inside the window that wrote the rows** (ticket #548).
    # A `touch!` after the window has closed hashes a tree a second writer
    # is free to have moved in between, and pays for a transaction of its
    # own to do it. `#in_write_window` is what every method below opens
    # instead, so the rows and the hash they imply commit together.
    # `backend/spec/touch_window_spec.cr` asserts the session each
    # `touch!` actually ran on, and that is the half no hash comparison
    # can reach: a `touch!` outside the window computes the same hash.
    #
    # It is still an invariant spread over every mutation in this class,
    # which is exactly the shape ADR-0015 was bitten by, so
    # `Merkle#consistent?`
    # recomputes the whole tree from the rows and
    # `backend/spec/merkle_spec.cr` asserts it after every one of them: a
    # `touch!` deleted from any method below fails a spec rather than
    # going unnoticed until two devices meet.
    getter merkle : Merkle

    # The attachments of this notebook, on the same session: what a verb
    # that renames or moves an attachment works through (plan 430, slice
    # 1a), since `VerbForward#run` hands it a `Notes` and nothing else.
    # Inside `#atomically` that session is the window's connection, so the
    # attachment writes commit with the window.
    def attachments : Attachments
      Attachments.new(@db)
    end

    # A note's content, as rows (ADR-0016 part 3, ticket #40).
    #
    # **`notes.body` is materialised from this table, not written.** Every
    # method below that used to `UPDATE notes SET body` now writes blocks
    # and lets schema.sql's triggers rewrite the column, and there are
    # exactly three exceptions, all `INSERT INTO notes` (`#create`,
    # `#restore` and `#archive_section!`), where the row has to exist
    # before a block can reference it and the value is immediately
    # re-materialised from the blocks that follow. (This said "two" until
    # #576's review found `#archive_section!`'s; its body is `''` and
    # `replace_all` re-materialises it at once, so it was harmless, but
    # the inventory below is only worth anything if it is complete.)
    #
    # That inventory is the point. #43 and #45 landed in the same batch
    # each correct alone, and the bug lived only where they met -- a body
    # rewritten through a write path neither of their specs knew existed.
    # This changes where body text *comes from*, so the write paths were
    # counted rather than assumed: `#create`, `#restore`, `#archive_section!`,
    # `#set_body` and `#bind_link_ids!` are all of them, and `backend/spec/blocks_spec.cr`
    # asserts `body == blocks` after every one.
    getter blocks : Blocks

    # `device_id` is a constructor parameter rather than a lookup inside
    # the two key helpers so a spec can hold two `Notes` over one database
    # and have them behave as two machines — which is the only way to
    # prove ticket #44's convergence claim without two machines. Nothing
    # in the app passes it; `Burl::DeviceId.current` is the answer
    # everywhere real.
    #
    # `bypass` names why this handle does not ask `ReadOnly` before it
    # writes (plan 285); nil, the default, is every handle a person's or
    # an assistant's write goes through. The one caller passing one is
    # `Conflicts`, with `ReadOnly::Bypass::ConflictResolver`, whose
    # header says why.
    #
    # `writer` is who this handle's body writes are recorded as (plan 411,
    # ID1-NAMES): the process's writer unless a caller names another, and
    # nil, which records nothing, when the binary set none.
    def initialize(@db : Merkle::Session, @device_id : String = DeviceId.current,
                   @bypass : ReadOnly::Bypass? = nil,
                   @writer : Attribution::Writer? = Attribution.process)
      @merkle = Merkle.new(@db)
      # One `Merkle`, shared, rather than two views of one store: the read
      # counter `merkle_spec.cr` asserts a bound on is per handle, and two
      # of them would make "how much did this cost" unanswerable.
      @blocks = Blocks.new(@db, @device_id, @merkle)
    end

    # `Blocks#on_connection`'s twin, for this handle's own reads and
    # writes -- `#sync_links!` and `#remap_rich_spans!` are the two that
    # run inside `#publishing`'s window (#412).
    def on_connection(conn : DB::Connection, &)
      session = @db
      @db = conn
      begin
        yield
      ensure
        @db = session
      end
    end

    # One write window over a body write **and the hash that describes
    # it** (#412).
    #
    # ## What it closes
    #
    # Every body mutator used to commit its rows in `Blocks#deferring`'s
    # window and then call `Merkle#touch!`, which opens a second one.
    # Between the two commits the rows are new and `note_hashes` still
    # names the old object, so `#find_with_hash` -- itself made atomic by
    # #355 -- honestly reports a body and a hash that describe different
    # revisions. Its header called that survivor free, on the argument
    # that a base older than the body makes the next merge keep the
    # intervening lines. Measured, it is not: `mcp_spec.cr`'s three
    # "412:" examples get a doubled line, and a `write_conflicts` row for
    # a collision that never happened.
    #
    # ## Why the write side and not the reader
    #
    # A reader that reconstructed the body from the object its hash names
    # would make that one *answer* consistent and leave the *file* wrong
    # -- and wrong durably, not just concurrently. The rows and the hash
    # were two transactions, so a process that died between them left the
    # body a revision ahead of its hash permanently, and nothing repairs
    # that on open: `Migrate`'s only rehash is #169's one-time v2-to-v3
    # pass, a schema step rather than a consistency check (and #439 is
    # about how little even that inspects).
    #
    # The hash is also read by far more than one reader -- `serve`'s
    # `/roots` and the snapshot's `X-Burl-Root`, a drain computing
    # `differing_fields`, `compact!` deciding reachability, `burl stats`,
    # and whatever binary opens the file next. #361 is the cautionary
    # case for the third of those.
    #
    # ## Why this is not #68's double rehash coming back
    #
    # It adds no rehash. The `touch!` here is the one the mutator already
    # made; what changed is the connection it runs on.
    # `Merkle#on_connection` (#347) is the same tool
    # `Import.record_consumption_on_copy` uses to put its pin inside the
    # window that is already open, and for the same reason.
    #
    # ## Why the transaction is safe here
    #
    # `Blocks#deferring_hash`'s comment warns that the deferred `touch!`
    # is the one `#replace_all` runs *after* its transaction -- and that
    # warning is about `Merkle#touch!` opening **its own** transaction
    # inside somebody else's, which deadlocks against the lock the outer
    # one holds. `#on_connection` is precisely what removes that: the
    # rehash runs on the window's connection rather than asking the pool
    # for a second one. Nothing here opens a nested `BEGIN` --
    # `WriteTransaction.open` yields a `DB::Connection` straight through.
    #
    # **And it is where an archived note's body refuses** (plan 285):
    # every body writer comes through here, so one `Body` check covers a
    # write, a task tick and a table cell, and a body writer added later.
    #
    # `save:` is the body writers' (ADR-0067, HV1): a `save` row for the
    # note, in this window, when the write changed its hash. A write that
    # left it as it was, such as a save of an unchanged buffer, logs
    # nothing. The link binders come through here too and leave it off:
    # they rewrite ids in a body whose save is already logged.
    private def publishing(id : Int64, save : Bool = false, &)
      # What this save brings, for the steps that follow a heading made again.
      @blocks.came_in.clear if @publishing_depth.zero?
      @publishing_depth += 1
      result = begin
        WriteTransaction.open(@db) do |conn|
          guard!(conn, id, ReadOnly::Write::Body)
          before = save ? NoteLog.version_of(conn, id) : nil
          on_connection(conn) do
            @blocks.on_connection(conn) do
              @merkle.on_connection(conn) do
                inner = @blocks.deferring_hash(id) { yield }
                @merkle.touch!(id)
                NoteLog.append!(conn, id, "save") if save && NoteLog.version_of(conn, id) != before
                inner
              end
            end
          end
        end
      ensure
        @publishing_depth -= 1
      end
      # Once the outermost window has closed (RL9a's tables, `#sync_links!`).
      resync_tables! if @publishing_depth.zero?
      result
    end

    # Records who wrote the lines the block changes (plan 411, ID1-NAMES).
    # Only the six body writers call it, inside their window, so the rows
    # commit with the lines. A handle with no writer records nothing.
    private def attributing(id : Int64, &)
      QuestionTicks.writing(@db, id)
      writer = @writer
      return yield unless writer
      before = Attribution.lines(@blocks.of(id))
      result = yield
      WriteTransaction.open(@db) do |conn|
        Attribution.record!(conn, writer, before, @blocks.of(id), Notes.new_stable_id)
      end
      result
    end

    # Whether this handle asks `ReadOnly` at all: every handle but one
    # built with a named `ReadOnly::Bypass`.
    private def guarded? : Bool
      @bypass.nil?
    end

    # Asks `ReadOnly` whether `write` may reach `id`, on the window's
    # connection. Every writer here names its `Write`, the allowed ones
    # too, so what an archived note takes is the allow-list's decision
    # and never a writer's omission.
    private def guard!(conn : DB::Connection, id : Int64, write : ReadOnly::Write) : Nil
      ReadOnly.check!(conn, id, write) if guarded?
    end

    # Whether a guarded handle leaves `id` alone: the derived writes
    # that are not a person's verb -- binding a link id into a referrer
    # (`#bind_link_ids!`) and unbinding it on undo (`#unbind!`) -- skip
    # an archived note, or one in Deleted, rather than refusing the make
    # or the rename that caused them. It asks what `ReadOnly.check!` asks
    # of the row, so no write it lets through is refused there.
    private def skips_archived?(id : Int64) : Bool
      guarded? && Notes.held_at_home?(@db, id)
    end

    # A code note, whose text binding leaves alone (BUG CODEBIND).
    private def code_note?(id : Int64) : Bool
      @db.query_one?("SELECT format FROM notes WHERE id = :id", id, as: String) == "code"
    end

    # `#publishing`'s window with the hashing left to the caller.
    #
    # Same four layers and the same reason for each -- see `#publishing`
    # -- for the methods that cannot hand their note id to a wrapper.
    # `#create` and `#restore` do not have one until the INSERT inside
    # has run; `#move` and `#delete` hash a *parent* the block has to
    # read first; and `#move` hashes twice, conditionally.
    #
    # `WriteTransaction.open` yields a `DB::Connection` straight through,
    # so a `#sync_links!` or a `Merkle#touch!` that opens its own window
    # nests no `BEGIN` once its session is this connection.
    private def in_write_window(&)
      WriteTransaction.open(@db) do |conn|
        on_connection(conn) do
          @blocks.on_connection(conn) do
            @merkle.on_connection(conn) do
              yield conn
            end
          end
        end
      end
    end

    # Runs the block as ONE write window: every `Notes` writer called in
    # it commits together, or -- on any raise, a refusal included -- none
    # does (plan 285 backlog (b), lane-unarchiveone). The writers nest in
    # it as they already nest in one another: `WriteTransaction.open` on
    # this window's connection yields straight through.
    #
    # **It adds no capability.** It only groups calls that are already
    # public, each of which still asks `ReadOnly` inside the window, and
    # the MCP's archived-target refusals are untouched (no tool calls
    # this). It must never grow an archiving meaning: un-archiving stays
    # an unnamed pair of existing calls (`EditController#perform_move`'s
    # ruling), and this is only how that pair commits as one.
    # `block` is given the window's connection, for a row that is not a
    # note's and must land with the change (a scheduled run's count, plan
    # 2623 R7).
    def atomically(&)
      in_write_window do |conn|
        @merkle.deferring(conn) { yield conn }
      end
    end

    # A `note_log` row for `id` (ADR-0067), in a window of its own, or in
    # the caller's `#atomically` so it commits with the change it records.
    def log!(id : Int64, kind : String, from_parent_id : Int64? = nil, from_sort_key : String? = nil) : Nil
      in_write_window { |conn| NoteLog.append!(conn, id, kind, from_parent_id, from_sort_key) }
    end

    # `purge` rows for notes already removed, and their earlier rows'
    # versions cleared (ADR-0067, `NoteLog.purged!`).
    def log_purged!(stable_ids : Array(String)) : Nil
      in_write_window { |conn| NoteLog.purged!(conn, stable_ids) }
    end

    # Raised by `#roll_back!` when the entry cannot be rolled back to.
    class RollBackError < Exception
    end

    # Roll back (plan 285 HV2, REVIEW 2138): sets note `id`'s lines back
    # to the version `note_log` row `seq` kept, and keeps every later
    # entry. Only the lines: the title, icon, format and place stay as
    # they are, so a rename entry's Roll back puts back that version's
    # text and not its title (ADR-0067).
    #
    # The lines go through `#set_body_lines` under their own ids, so a
    # line that never changed keeps its identity, and its `save` row is
    # turned into a `rollback` row whose `from_sort_key` is `seq`, in the
    # same window. Returns false, and writes nothing, when the lines are
    # already the version's.
    def roll_back!(id : Int64, seq : Int64) : Bool
      row = NoteLog.kept_at(@db, seq) || raise RollBackError.new("no history entry #{seq}")
      note, version = row
      stable_id = find(id).try(&.stable_id) || raise RollBackError.new("no note #{id}")
      raise RollBackError.new("history entry #{seq} is not note #{id}'s") unless note == stable_id
      hash = version.try { |v| Merkle.hex(v) } || raise RollBackError.new("that version is not kept")
      lines = blocks_at(id, hash) || raise RollBackError.new("that version is no longer in the file")
      in_write_window do |conn|
        last = NoteLog.last_seq(conn)
        set_body_lines(id, lines.map { |b| {b.stable_id.as(String?), b.text} }, remap_spans: true)
        NoteLog.mark_rollback!(conn, stable_id, seq, last)
      end
    end

    # Where the log's newest `delete` row says `stable_id` was
    # (`NoteLog.deleted_from`).
    def deleted_from(stable_id : String) : {String?, String}?
      NoteLog.deleted_from(@db, stable_id)
    end

    # Structural changes, traced (Open 351, plan note 253's S-struct).
    # Paul, 2026-09-26: every structural change is traced in burl-ui
    # **and** burl-mcp, "just structure" -- so `#create`, `#restore`,
    # `#rename`, `#set_archived`, `#move` and `#delete` each run inside
    # one of these, around the whole body (ADR-0044 §1's method
    # boundary), and a body edit runs inside none. The two processes
    # differ only in `service.name`, which each binary's exporter sets.
    #
    # **A span names the note by its `stable_id`, verbatim, and its
    # parents the same way.** That is ADR-0044 §3's amendment of
    # 2026-09-26 (plan note 253, D6: Paul, "Verbatim id"). Never a title
    # or anything else §3 refuses: `#rename`'s span names the note and
    # not what it was renamed to. Every lookup is gated on
    # `Span#recording?`, so with tracing off this costs a no-op span and
    # no query.
    #
    # `Trace.parent` is how an MCP tool call's span becomes this span's
    # parent; under burl-ui it is nil and the span is a root.
    #
    # Wrapped here rather than by a `previous_def` override in another
    # file: that was tried, and `#restore` -- whose default argument
    # reads another parameter -- silently kept its untraced definition.
    private def structural_span(verb : String, &)
      Trace.tracer.span("burl.notes.#{verb}", parent: Trace.parent) do |span|
        yield span
      end
    end

    # The value a parent attribute takes for the top level, where
    # `parent_id` is NULL. `.new_stable_id` mints hex (a UUID v7, or a
    # seeded SHA-256 prefix), so it cannot collide with one of those.
    TRACE_ROOT = "root"

    # A note's stable id for a span, `TRACE_ROOT` for the top level, and
    # "missing" for an id with no row -- which a span says rather than
    # raises over, because the method it wraps decides what a missing
    # row means.
    private def trace_stable_id(id : Int64?) : String
      return TRACE_ROOT unless id
      @db.query_one?("SELECT stable_id FROM notes WHERE id = :id", id, as: String) || "missing"
    end

    # Read before `#move` and `#delete` run, because afterwards the old
    # parent is gone.
    private def trace_parent_id(id : Int64) : Int64?
      @db.query_one?("SELECT parent_id FROM notes WHERE id = :id", id, as: Int64?)
    end

    # `sort_key` for a new last child of `parent_id` (root when nil): a
    # fractional key just past the current maximum, or an opening key for
    # a first child.
    #
    # `MAX(sort_key)` over a TEXT column is the maximum under BINARY
    # collation, which is the same order `#children`'s `ORDER BY` uses —
    # the whole point of the encoding is that there is only ever one
    # order and SQL already knows it.
    def next_sort_key(parent_id : Int64?) : String
      max = @db.scalar(<<-SQL, parent_id).as(String?)
        SELECT MAX(sort_key) FROM notes WHERE parent_id IS :parent_id
        SQL
      # After a note a waiting change puts there too (slice 2b).
      waiting_children(parent_id).each do |note|
        max = note.sort_key if note.sort_key > (max || "")
      end
      short_key(parent_id, max, nil)
    end

    # A `sort_key` strictly between two siblings' keys. Either bound may
    # be nil for "insert at the start" / "insert at the end" of the
    # sibling list, and both may be, for the first note in an empty group.
    #
    # Unlike the REAL midpoint this replaced, the result is never a
    # midpoint of anything: it is the shortest string the encoding can put
    # in the gap, plus this device's suffix. Two devices calling this with
    # the same neighbours get two different keys, both inside the gap, in
    # an order both of them compute the same way — see `Burl::SortKey`.
    #
    # `under` is the parent of the two: a key over `SortKey::NOTE_MADE` is
    # given up for one in another of its gaps (`#short_key`).
    def sort_key_between(before : String?, after : String?, *, under parent_id : Int64?) : String
      short_key(parent_id, before, after)
    end

    # A key between `before` and `after`. One over `SortKey::NOTE_MADE` comes
    # of a sibling with a very long key, and the answer is then the nearest
    # gap under `parent_id`, between two siblings or before the first, whose
    # key is not over it. With no such gap it is the long one.
    private def short_key(parent_id : Int64?, before : String?, after : String?) : String
      asked = SortKey.key_between(before, after, @device_id)
      return asked if asked.size <= SortKey::NOTE_MADE # rule:shortkey
      keys = @db.query_all("SELECT sort_key FROM notes WHERE parent_id IS ?", parent_id, as: String)
      keys.concat(waiting_children(parent_id).map(&.sort_key)) # rule:shortwaiting
      Notes.nearest_short_key(keys.uniq!.sort!, before, @device_id) || asked
    end

    # The key of at most `SortKey::NOTE_MADE` characters in the gap of
    # `keys`, sorted, nearest the one above `before`; nil when no gap has one.
    def self.nearest_short_key(keys : Array(String), before : String?, device_id : String) : String?
      # Gap `g` is below `keys[g]`; the one asked for is above `before`.
      wanted = before ? keys.count { |key| key <= before } : 0
      (0..keys.size).to_a.sort_by! { |g| {(g - wanted).abs, g} }.each do |g| # rule:nearest
        key = SortKey.key_between(g > 0 ? keys[g - 1] : nil, keys[g]?, device_id)
        return key if key.size <= SortKey::NOTE_MADE
      end
      nil
    end

    # A fresh `notes.stable_id`: 32 lowercase hex characters, no dashes.
    #
    # UUIDv7, so ids generated on one device sort by creation time, which
    # costs nothing here and is free ordering information for anything
    # downstream. The **rendering** is the part that is load-bearing and
    # not negotiable: the same 32-hex string goes in this column, in a
    # `[[Text::id]]` link's id half, and into a content hash, and a dashed
    # form in any one of those three would be a different identifier for
    # the same note.
    def self.new_stable_id : String
      if seeded = seeded_stable_id
        return seeded
      end
      UUID.v7.hexstring
    end

    # The testability override, and it is `BURL_DEVICE_ID`'s pattern
    # rather than a new one (#107).
    #
    # `DeviceId::ENV_VAR` exists for the same reason and answers the same
    # shape -- "32 lowercase hex characters, the same rendering
    # `notes.stable_id` uses", in its own words. The render harness
    # already pins four run-varying sources for reproducibility
    # (`BURL_UI_CLOCK`, `BURL_UI_TODAY`, `BURL_UI_FRAME_TIME`,
    # `BURL_DEVICE_ID`); a minted id is the fifth, and it is the same
    # decision rather than a new kind of one.
    #
    # ## It must be a SEQUENCE, which is where this differs from a device id
    #
    # `DeviceId.current` may return a constant: one machine, one id. This
    # may not. A scenario can mint two notes, and three do mint one each
    # -- so a fixed value would trade non-reproducibility for **id
    # collisions**, which is worse and quieter: two notes claiming one
    # identity is the thing ADR-0016 part 1 exists to prevent, and
    # nothing would say so out loud.
    #
    # So the seed names a *stream*: `<seed>` plus a per-process counter,
    # digested to the same 32 hex characters a UUIDv7 renders as. Two
    # mints in one process differ; two processes with the same seed
    # produce the same pair. `notes_spec.cr` asserts both halves, because
    # a constant passes the first assertion silently.
    #
    # ## What it does not touch
    #
    # Only the mint point. `demo_seed.cr`'s ids are written literally and
    # never come through here, so the nine `.rules` files that assert a
    # seeded `0de0…` id keep asserting exactly what they assert -- which
    # is *why* there is nothing to find, rather than the result of having
    # looked.
    ENV_VAR_STABLE_ID_SEED = "BURL_STABLE_ID_SEED"

    @@seeded_minted = 0

    private def self.seeded_stable_id : String?
      seed = ENV[ENV_VAR_STABLE_ID_SEED]?
      return nil unless seed
      seed = seed.strip
      return nil if seed.empty?
      @@seeded_minted += 1
      Digest::SHA256.hexdigest("#{seed}/#{@@seeded_minted}")[0, 32]
    end

    # Puts the seeded stream back to its start. For specs that mint under
    # one seed and then want the same ids again; nothing in the app calls
    # it, and it is a no-op when no seed is set.
    def self.reset_stable_id_stream! : Nil
      @@seeded_minted = 0
    end

    # `RETURNING`'s columns, in `notes`' own physical order, which
    # `Note.from_result_set` reads positionally -- `format`,
    # `rich_spans`, `stable_id` and `extension` are last here because
    # schema.sql appends them last, deliberately (see the comments on
    # those columns).
    #
    # `sort_key` used to be wrapped in `CAST(... AS REAL)` here, to work
    # around crystal-sqlite3 reporting a whole-number REAL straight out of
    # `RETURNING` as `SQLITE_INTEGER`. That went with the column's type:
    # a TEXT fractional key has no such ambiguity, and `#create`'s spec
    # reads one straight back out of `RETURNING` to say so.
    RETURNING_NOTE = "RETURNING id, parent_id, sort_key, " \
                     "title, body, icon, created_at, updated_at, format, rich_spans, " \
                     "stable_id, extension, view, archived, deleted"

    # Creates a note under `parent_id` (nil for a root note). `sort_key`
    # defaults to appending as the last child -- callers doing an
    # inline "new sibling after the selected row" (docs/design/0001-ui-
    # overview.md SS5's Enter binding) pass `sort_key_between` explicitly
    # instead. Returns the full row via `RETURNING`, populated with the
    # schema's own `created_at`/`updated_at` defaults rather than
    # recomputing them client-side.
    #
    # `stable_id` is generated here and is not a parameter: a note's
    # identity is made once, when the note is, and the only caller that
    # legitimately supplies one is `#restore`, which has its own method
    # because it is putting a note *back* rather than making one.
    #
    # `extension` is a parameter and `rich_spans` is not, which is not an
    # inconsistency: styling is produced by editing a note and there is
    # none to supply at the moment one is made, while a `'code'` note's
    # language is known by whoever is creating it. Without it, making one
    # through `burl_note_create` would take two calls and the note would
    # exist unhighlighted in between.
    def create(parent_id : Int64?, title : String, body : String = "",
               icon : String? = nil, sort_key : String? = nil,
               format : String = "markdown", extension : String? = nil) : Note
      stable_id = Notes.new_stable_id
      create_as(stable_id, parent_id, title, body, icon, sort_key, format, extension)
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log under the id minted here, so
      # the note keeps it when a newer burl replays the entry (WLOG-6).
      raise ex if ex.is_a?(KeptInLog) || stable_id.nil?
      # A waiting parent names its child in the queue alone, and the queue
      # shows the child in its place at once (slice 2b).
      parent = parent_id.try { |pid| stable_id_for(pid) }
      sort_key ||= next_sort_key(parent_id) if waiting_queue
      created = WriteLog::Created.new(Notes.fold_title(title, refuse_empty: true), format, parent,
        sort_key, icon, extension, Blocks.split(body))
      QuestionTicks.keeping_new!(@db, created.title, format, Blocks.split(body))
      WriteLog.keep!(@db, "create", stable_id, nil, created.to_json, ex)
    end

    # `#create`, under a `stable_id` the caller names: `#create` mints one,
    # and a write-log replay passes the one its entry kept (WLOG-6).
    private def create_as(stable_id : String, parent_id : Int64?, title : String, body : String,
                          icon : String?, sort_key : String?, format : String, extension : String?) : Note
      title = Notes.fold_title(title, refuse_empty: true)
      structural_span("create") do |span|
        current = count
        raise TooManyNotesError.new(current.to_i32) if current >= MAX_NOTES
        key = sort_key || next_sort_key(parent_id)
        if span.recording?
          span.attributes["burl.note.stable_id"] = stable_id
          span.attributes["burl.note.new_parent_stable_id"] = trace_stable_id(parent_id)
        end
        in_write_window do |conn|
          ReadOnly.check_create!(conn, parent_id) if guarded?
          key = SortTwins.free(conn, parent_id, key, stable_id) # rule:createfree
          note = conn.query_one(<<-SQL, parent_id, key, title, body, icon, format, stable_id, extension) { |rs| Note.from_result_set(rs) }
            INSERT INTO notes (parent_id, sort_key, title, body, icon, format, stable_id, extension)
            VALUES (:parent_id, :sort_key, :title, :body, :icon, :format, :stable_id, :extension)
            #{RETURNING_NOTE}
            SQL
          # The row is inserted with its body and then immediately given the
          # blocks that spell it, which rewrites the identical text back into
          # the column. One of the two places `notes.body` is still written
          # directly, and the only order that can work: a block references a
          # note, so the note has to exist first.
          # One *deferral*, closed after the last thing that can raise
          # before the hash is due -- `#set_body` explains why the boundary
          # sits there rather than around the block write alone. It is not
          # the write window: `#in_write_window` above is that, and the two
          # spans answer different questions. The deferral decides *when*
          # the hash is computed, the window decides *on which connection*
          # (ticket #548).
          @blocks.deferring_hash(note.id) do
            attributing(note.id) { @blocks.replace_all(note.id, body) }
            # Both directions of D7, and both are real here: a note can be
            # created with a body already full of links (undo/redo, an import,
            # a template), and its *title* can be what a dozen other notes
            # have been writing `[[...]]` at all along.
            sync_links!(note.id, body)
            resync_referrers!(title)
          end
          @merkle.touch!(note.id)
          # ADR-0067, HV1: in this window, so the note and its first row
          # commit together.
          NoteLog.append!(conn, note.id, "create")
          note
        end
      end
    end

    # Explicit-id variant of `create`, used only to undo a `delete` by
    # reinserting a captured row with its original id -- SQLite's
    # INTEGER PRIMARY KEY happily accepts an explicit value instead of
    # autoassigning one, and the `notes_fts_ai` trigger reindexes it the
    # same as any other insert.
    #
    # `format` defaults to the captured row's own format, not to
    # "markdown": undoing a delete has to give the note back exactly as it
    # was, and a flat "markdown" default here would silently rewrite a
    # todotxt or plain note into a markdown one on undo. It stays an
    # explicit parameter so a caller reinserting a row under a deliberately
    # different format still can.
    #
    # `rich_spans` rides along for the same reason and is not a parameter:
    # nobody restoring a note wants *different* styling than it had, and
    # leaving it out would silently strip a richtext note's formatting on
    # undo while giving its text back intact -- the worst of both.
    #
    # `stable_id` rides along for the third time and for the strongest
    # version of the same reason: a restored note that came back with a
    # *new* identity would be a different note to every `[[Text::id]]`
    # link pointing at it and to every content hash over it, so an undo
    # would silently break exactly the relationships ADR-0016 part 1
    # exists to make survivable.
    # `blocks` rides along for the fourth time and completes the argument.
    # A note's blocks are its content and its content's *identities*, and
    # since ticket #40 those identities are inside the note's content hash
    # -- so a note restored with fresh block ids would come back with a
    # different hash despite being textually identical, and every peer
    # would see a thousand blocks deleted and a thousand created where
    # nothing happened at all. `#delete` returns exactly what this takes;
    # a caller that passes nothing gets blocks re-split from the body,
    # which is right for an import and wrong for an undo.
    #
    # `extension` rides along for the fifth time and for `rich_spans`'
    # own reason: it is the only thing that says what language a restored
    # `'code'` note is in, and an undo that dropped it would hand back a
    # note that still says `code` and has lost its highlighting with
    # nothing on screen explaining why.
    #
    # A live row put back inside the Archive is refused, as a move there
    # is (Paul, plan 280, 2026-10-31: "Refuse it"). An archived row is a
    # replay and is not asked. `entering: false` says the row's parent
    # comes back in the same batch, which `#restore_subtree` passes.
    def restore(note : Note, format : String = note.format,
                blocks : Array(Blocks::Block)? = nil, entering : Bool = true,
                guidance : Array(Guidance::Line)? = nil,
                attachments : Array(Attachments::Kept)? = nil) : Note
      structural_span("restore") do |span|
        if span.recording?
          span.attributes["burl.note.stable_id"] = note.stable_id
          span.attributes["burl.note.new_parent_stable_id"] = trace_stable_id(note.parent_id)
        end
        in_write_window do |conn|
          if guarded? && entering && !note.archived?
            ReadOnly.check_enter!(conn, note.parent_id, ReadOnly::Entry::Restore)
          end
          key = SortTwins.free(conn, note.parent_id, note.sort_key, note.stable_id) # rule:restorefree
          restored = conn.query_one(<<-SQL, note.id, note.parent_id, key, Notes.fold_title(note.title), note.body, note.icon, format, note.rich_spans, note.stable_id, note.extension, note.view, note.archived? ? 1 : 0, note.deleted? ? 1 : 0) { |rs| Note.from_result_set(rs) }
            INSERT INTO notes (id, parent_id, sort_key, title, body, icon, format, rich_spans, stable_id, extension, view, archived, deleted)
            VALUES (:id, :parent_id, :sort_key, :title, :body, :icon, :format, :rich_spans, :stable_id, :extension, :view, :archived, :deleted)
            #{RETURNING_NOTE}
            SQL
          # The window runs to the end of `#resync_referrers!`, which is the
          # reachable case rather than a theoretical one: that call reaches
          # `#bind_link_ids!` -> `Blocks#rewrite_texts`, which raises by
          # design when a binding changes a line count. With the window
          # closed before it, that raise would skip the `touch!` below and
          # leave a restored note whose rows are back and whose hash is not.
          QuestionTicks.writing(conn, restored.id)
          @blocks.deferring_hash(restored.id) do
            if blocks
              @blocks.restore_all(restored.id, blocks)
            else
              @blocks.replace_all(restored.id, restored.body)
            end
            # Undoing a delete has to give back the *edges* too, and both
            # directions of them were cascaded away with the row: the links
            # this note made (rebuilt from its own body) and the links other
            # notes made to it (rebuilt from theirs, found by title AND by
            # id -- by title alone missed every id-bound link whose text
            # differs, #576). Rebuilding rather than
            # remembering is what makes this correct without `delete` having
            # had to capture anything -- ticket #10.
            sync_links!(restored.id, restored.body)
            # Edges only. `resync_referrers!` also binds every referrer's
            # unbound `[[Title]]` to `[[Title::id]]`, which rewrote the
            # bodies of notes nobody had touched (140 in the 2026-11-30
            # incident, code spans included). Binding belongs to create and
            # rename; an undo only gives the cascaded edges back.
            each_referrer(restored.title) { |id, body| sync_links!(id, body) }
            # #576: the title scan above cannot find a link bound by id
            # whose text half no longer matches -- `[[Old::<id>]]` after a
            # rename, or any embed of one of this note's lines -- and the
            # delete's cascade took that link's edge.
            resync_id_referrers!(restored.id, restored.stable_id, blocks)
            # ...and the *marks*, on the same reasoning one table over
            # (#473). `#delete` now sweeps this note's unresolved write
            # conflicts to `'stranded'`, because the cascade takes their
            # blocks and leaves them invisible and unanswerable. Undo has to
            # put them back, or a delete would become the one gesture that
            # silently discards somebody else's unanswered line -- and it
            # can, because `#restore_all` above reinstates every block under
            # its original `stable_id`.
            #
            # Only meaningful on the `blocks` branch: the `#replace_all`
            # branch mints fresh identities, so there is nothing for a mark
            # to be about. Passing the ids either way would be harmless and
            # would also be a claim this method cannot make.
            WriteConflicts.revive!(conn, blocks.map(&.stable_id)) if blocks
            # Guidance and attachments cascaded away with the row as well,
            # and neither is in `blocks`. Both go back before the one touch
            # below, so the note hashes with them. Callers with nothing to
            # pass (the MCP's `burl_note_restore`, a create's redo) put
            # nothing back.
            if guidance && !guidance.empty?
              Guidance.new(@db, @device_id, @merkle).restore_all(restored.id, guidance)
            end
            if attachments && !attachments.empty?
              store = Attachments.new(conn)
              attachments.each do |kept|
                if bytes = kept.bytes
                  store.insert_unhashed(conn, restored.id, kept.filename, bytes, kept.mime)
                else
                  conn.exec(<<-SQL, restored.id, kept.filename, kept.external_path, kept.origin)
                    INSERT INTO shortcuts (note_id, filename, external_path, origin)
                    VALUES (:note_id, :filename, :external_path, :origin)
                    SQL
                end
              end
            end
          end
          # A restored note comes back with its original `stable_id` **and
          # with every column `Merkle.serialize_note` reads**, so it hashes
          # to exactly what it hashed to before the delete -- an undo puts
          # the tree back byte for byte (the row and its blocks, its
          # guidance and attachments when the caller captured them, and
          # the notes that link to it, whose bodies it does not touch)
          # rather than producing a new
          # identity, or the same identity with different content, that
          # every other peer would see as a change nobody made.
          #
          # **That sentence was false between `burl-note-v6` and #558.**
          # `archived` joined the hash and did not join the INSERT above,
          # so undoing the delete of an archived note produced a different
          # hash, `Merkle::Diff` reported field `archived`, and a peer read
          # the undo as an edit -- landing as a drain conflict on a field
          # nobody had touched. The guarantee is the thing to assert, and
          # `archive_restore_spec.cr` asserts it rather than the flag:
          # a spec that only checked the column would have gone green on a
          # fix that restored the value and moved the hash anyway.
          #
          # `view` rides along too, and it is the one column here that is
          # **not** in the hash (schema.sql argues that at length). It is
          # carried for the plainer reason: an undo that gave a note back
          # in a different rendering than it was taken in has not put it
          # back.
          @merkle.touch!(restored.id)
          restored
        end
      end
    end

    # Undoes a delete: puts back `rows` (parent before child, as
    # `#subtree` lists them) with each note's blocks, in one window, so a
    # refused row leaves none of them back.
    #
    # Only a row whose parent is not in `rows` is asked whether it may
    # enter the Archive. A live row under a parent restored in the same
    # batch was there a moment ago: a folder archived before #564 has
    # live children, and undoing its delete is a replay of that state.
    def restore_subtree(rows : Array(Note), blocks : Hash(Int64, Array(Blocks::Block)),
                        guidance : Hash(Int64, Array(Guidance::Line)) = {} of Int64 => Array(Guidance::Line),
                        attachments : Hash(Int64, Array(Attachments::Kept)) = {} of Int64 => Array(Attachments::Kept)) : Array(Note)
      ids = rows.map(&.id).to_set
      restored = [] of Note
      atomically do
        restored = rows.map do |n|
          restore(n, blocks: blocks[n.id]?, entering: !ids.includes?(n.parent_id),
            guidance: guidance[n.id]?, attachments: attachments[n.id]?)
        end
      end
      restored
    end

    # Renaming re-resolves links in both directions, because a title is
    # what a `[[...]]` names: everything that pointed here by the old
    # title stops resolving, and everything that has been writing the
    # new title into its body starts.
    #
    # Notably *not* a rewrite of anyone's body text. A rename that
    # silently edited other notes' prose would be a much bigger promise
    # than this one makes -- the links follow the text, the text does
    # not follow the rename.
    #
    # That rule is intact, and ticket #43 is worth reading against it
    # rather than as an exception to it. `#bind_referrers!` below does
    # write into other notes' bodies, and what it writes is the
    # *invisible* half of a link: not one character a reader can see
    # moves, changes or disappears. The prohibition was about silently
    # editing what somebody's prose says, and this cannot. See
    # `#bind_link_ids!` for the full argument -- and do not read the
    # call below as the rule having been quietly dropped.
    #
    # Returns the title as stored, which `.fold_title` may have changed.
    # `refuse_empty: false` is for a caller putting back a title the note
    # already had -- the undo and redo of a rename -- which stores "" as
    # `#restore` does rather than refuse.
    def rename(id : Int64, title : String, refuse_empty : Bool = true) : String
      title = Notes.fold_title(title, refuse_empty: refuse_empty)
      structural_span("rename") do |span|
        span.attributes["burl.note.stable_id"] = trace_stable_id(id) if span.recording?
        previous = @db.query_one?("SELECT title FROM notes WHERE id = :id", id, as: String)
        # Ticket #43, and the ordering is the whole of it: bind while the
        # old title still resolves. A moment later it names nothing, and
        # the links that were about to break are the ones no later pass
        # can identify. `#bind_referrers!` writes down the answer this
        # rename is about to invalidate -- see `#bind_link_ids!` for why
        # that is not the body rewrite this method still refuses to do.
        # Refused before `#bind_referrers!`, which writes other notes' bodies:
        # a rename an archived note refuses leaves every note as it was.
        ReadOnly.check!(@db, id, ReadOnly::Write::Rename) if guarded?
        bind_referrers!(previous) if previous && previous != title
        # ## Why the read above is not in this window (ticket #317)
        #
        # #317 listed this as a write minting a value from a read with no
        # transaction around either, and half of that is right: the write
        # takes one now, so a refusal arrives as `Burl::WriteRefused` and
        # cannot leave the pooled connection pinned to a stale snapshot
        # (#319). The other half does not hold, and joining the two would
        # cost more than it buys.
        #
        # Nothing here is *minted*. `previous` is written nowhere;
        # `notes.title` is deliberately not UNIQUE (schema.sql says why),
        # so there is no constraint two peers can collide on, and the only
        # thing the read decides is which referrers get reconciled -- a
        # reconciliation `#bind_link_ids!` argues is convergent and
        # idempotent, so running it against a title that has just stopped
        # being current costs a pass and changes no bytes.
        #
        # And `#bind_referrers!` has to run *between* the read and the
        # write -- bind while the old title still resolves, as above -- so
        # one window over both would have to contain it. The read and that
        # bind are what stay outside; everything after the write does not.
        #
        # **The cost this paragraph used to quote is no longer the
        # objection** (ticket #548). It said threading a single connection
        # through `#each_referrer`, `#bind_link_ids!`,
        # `Blocks#rewrite_texts`, `Blocks#deferring`, `Merkle#touch!` and
        # `#sync_links!` was a restructuring rather than a transaction,
        # because each owns its own window and two document a deadlock as
        # the reason (`Blocks#replace_all`, `#sync_links!`). Four of those
        # six now run on this method's connection and none of them
        # deadlocks: `WriteTransaction.open` yields a `DB::Connection`
        # straight through, so a window opened inside one nests no `BEGIN`
        # and takes no second lock. So the argument for leaving the read
        # and the bind outside is the one above -- nothing here is minted
        # -- and it is no longer the threading.
        in_write_window do |conn|
          guard!(conn, id, ReadOnly::Write::Rename)
          conn.exec "UPDATE notes SET title = :title WHERE id = :id", title, id
          resync_referrers!(previous) if previous && previous != title
          resync_referrers!(title)
          @merkle.touch!(id)
          # ADR-0067: in this window, so the rename and its row commit together.
          NoteLog.append!(conn, id, "rename") if previous && previous != title
        end
      end
      title
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log, the old title as its base and
      # the new one as its change (WLOG-6). Replay applies it either way.
      raise ex if ex.is_a?(KeptInLog)
      old = find(id).try(&.title)
      WriteLog.keep!(@db, "rename", id, old.to_json, Notes.fold_title(title, refuse_empty: refuse_empty).to_json, ex)
    end

    # What `#rename(id, title)` would write, written nowhere: the title as
    # it would be stored, and the body every note it would rewrite would
    # end up with, by id (plan 430, slice 0's preview).
    #
    # It walks `#rename`'s three binding passes in the order `#rename`
    # runs them, over the bodies as each pass would leave them: bind every
    # `[[old title]]` while the old title still resolves, bind what is
    # left of them once it does not, then bind every waiting
    # `[[new title]]`. The second and third resolve titles as they will be
    # after the rename (`#resolve_title_stable_id_renamed`), which is the
    # one thing a read before the write has to imagine. It refuses what
    # `#rename` refuses, the same way: an empty title, an archived note.
    def rename_preview(id : Int64, title : String) : {String, Hash(Int64, String)}
      title = Notes.fold_title(title, refuse_empty: true)
      ReadOnly.check!(@db, id, ReadOnly::Write::Rename) if guarded?
      previous = @db.query_one?("SELECT title FROM notes WHERE id = :id", id, as: String)
      bodies = {} of Int64 => String
      if previous && previous != title
        preview_bind(bodies, previous) { |target| resolve_title_stable_id(target) }
        preview_bind(bodies, previous) { |target| resolve_title_stable_id_renamed(target, id, title) }
      end
      preview_bind(bodies, title) { |target| resolve_title_stable_id_renamed(target, id, title) }
      {title, bodies}
    end

    # The bodies a new note titled `title`, with `stable_id`, would bind
    # as it is created: `#archive_section!`'s `resync_referrers!` over
    # every `[[title` link, written nowhere. The new note has the highest
    # id, so a note already holding the title keeps every link it
    # resolves, as `#resolve_title_row`'s lowest-id rule keeps it.
    def create_preview(title : String, stable_id : String) : Hash(Int64, String)
      key = LinkIdentity.resolution_key(title)
      bodies = {} of Int64 => String
      preview_bind(bodies, title) do |target|
        resolve_title_stable_id(target) ||
          (LinkIdentity.resolution_key(target) == key ? stable_id : nil)
      end
      bodies
    end

    # One binding pass of `#rename_preview`: every note that mentions
    # `[[title`, bound as `#bind_link_ids!` would bind it, over the body a
    # previous pass left in `bodies`. An archived referrer keeps its text,
    # as it does in `#bind_link_ids!`.
    private def preview_bind(bodies : Hash(Int64, String), title : String, & : String -> String?) : Nil
      each_referrer(title) do |id, stored|
        body = bodies[id]? || stored
        bound, insertions = WikiLinks.bind(body) { |ref| yield ref.target }
        next if insertions.empty? || skips_archived?(id) || code_note?(id)
        bodies[id] = bound
      end
    end

    # `#resolve_title_stable_id` as it would answer once note `renamed`
    # is titled `new_title`: the same lowest-id rule over the same
    # candidates, with that one note's title read as the new one.
    private def resolve_title_stable_id_renamed(title : String, renamed : Int64, new_title : String) : String?
      key = LinkIdentity.resolution_key(title)
      candidates = [] of {Int64, String, String}
      @db.query(<<-SQL, title, renamed) do |rs|
        SELECT id, stable_id, title FROM notes
        WHERE title = :title COLLATE NOCASE OR id = :renamed ORDER BY id
        SQL
        rs.each { candidates << {rs.read(Int64), rs.read(String), rs.read(String)} }
      end
      candidates.each do |(id, stable_id, candidate)|
        candidate = new_title if id == renamed
        return stable_id if LinkIdentity.resolution_key(candidate) == key
      end
      nil
    end

    # Replaces a note's whole body.
    #
    # ## Why a whole-body setter still exists after ticket #40
    #
    # Because three callers write whole bodies and always will: the MCP
    # server's `burl_note_set_body`/`burl_note_append` (a model hands over
    # a document, not a block id), any importer, and
    # `ui/src/burl_ui/demo_seed.cr`. None of them has block ids and none
    # of them should have to invent any.
    #
    # ## The identity rule, and why it is not the heuristic ADR-0016
    # ## rejects
    #
    # A block keeps its identity when the line **at that index** is
    # **textually identical**; otherwise the old block is deleted and a
    # fresh id is minted. That is the whole rule. There is no similarity
    # score, no edit distance, no longest-common-subsequence, no window,
    # no threshold and nothing to tune -- two total functions of the two
    # arrays, `==` on `Int32` and `==` on `String`.
    #
    # ADR-0016 part 3 rejects "deriving blocks from a text buffer", and
    # what it rejects is *matching blocks across two versions*: guessing
    # that this paragraph is a descendant of that one, a guess that "fails
    # exactly when a large edit makes it matter most" and fails
    # **silently**, because a wrong guess still produces plausible blocks.
    # This cannot guess. Where the answer is not certain it does not
    # produce a doubtful match, it produces a new block -- which is the
    # honest answer to "is this the same line", and the answer a merge can
    # safely act on.
    #
    # What it costs is that an edit which *shifts* lines -- pressing Enter
    # near the top of a long note -- re-mints every id below the caret,
    # because index equality is what it is. That is the price of not
    # guessing, it is measured in `backend/db/blocks_perf_bench.cr`, and
    # it is transitional: once ticket #46's editor holds real block ids
    # this rule stops being consulted for the edits the editor makes, and
    # is left only for the three whole-body callers above, where there is
    # no better information to be had.
    def set_body(id : Int64, body : String) : Nil
      # Deferred, because `#replace_all` ends in a `touch!` of its own
      # and the one below would throw that hash away -- a whole second
      # `Merkle#recompute!` over every block of this note, and over every
      # ancestor, to arrive at the hash the first pass already computed
      # (ticket #68). The obligation below is unchanged; this only stops
      # it being discharged twice.
      #
      # `#sync_links!` is *inside* the window rather than after it, and
      # that is the whole safety argument rather than tidiness: the rows
      # are committed by the time it runs, so a raise here with the
      # window already closed would skip the `touch!` below and leave the
      # note unhashed. Inside, `#deferring_hash` discharges the hash as
      # it unwinds. Links are not in the note's hash, so nothing about
      # the ordering changes.
      #
      # ## The fourth obligation (#299)
      #
      # `rich_spans` is character offsets into the very text this
      # replaces, so a whole-body write that left the column alone left a
      # richtext note styled over words that are not there any more.
      # Read *before* the write, because the offsets that have to be
      # re-mapped are offsets into the body as it stands now, and one
      # query for both columns because a note that has never been styled
      # must pay nothing beyond it -- see `#remap_rich_spans!`.
      spans = rich_spans_before(id)
      publishing(id, save: true) do
        attributing(id) { @blocks.replace_all(id, body) }
        sync_links!(id, body)
        # *Inside* the window, for the reason `#bind_link_ids!` spells
        # out at the same point: `rich_spans` is covered by
        # `Merkle.serialize_note`, so it is hashed state changing after
        # the blocks and before the `touch!`. Closing the window earlier
        # would record the note without its re-mapped spans.
        remap_rich_spans!(id, spans, body)
      end
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log, base unknown (WLOG-2).
      keep_save!(id, ex, WriteLog::UNKNOWN_BASE, Blocks.split(body).map { |text| {nil.as(String?), text} })
    end

    # Adds `text` to the end of a note, without reading -- or rewriting
    # -- anything above it (ticket #315).
    #
    # The fourth body-writing method, and it exists for the reason the
    # other three do: one method per kind of caller, each discharging all
    # three obligations (the rows, the links derived from them, the hash
    # over them). What makes this one its own method rather than sugar
    # over `#set_body` is that "append" is the one body write that does
    # not need the rest of the body at all, and a `#set_body` shaped
    # append has to read it, hold it across a transaction it does not
    # own, and write it back -- which is precisely how two `burl-mcp`
    # peers appending to one note lost each other's lines and collided on
    # `blocks.ordinal`. `Blocks#append_paragraph` argues the mechanism.
    #
    # `#sync_links!` still needs the whole body, because a `[[Wiki link]]`
    # is a property of the note and not of the line that spelt it. It
    # reads it back after the append rather than composing it, so what
    # gets indexed is what the database actually holds -- including any
    # line a peer appended in between, which is the right answer and the
    # one `#set_body` gives too.
    #
    # Returns the stable ids of `text`'s own lines, in order, as
    # `Blocks#append_paragraph` minted them (plan 309: a question is keyed
    # on the heading row this call wrote, never on a row matched by text).
    def append_body(id : Int64, text : String) : Array(String)
      spans = rich_spans_before(id)
      written = [] of String
      publishing(id, save: true) do
        written = attributing(id) { @blocks.append_paragraph(id, text) }
        body = @db.query_one?("SELECT body FROM notes WHERE id = :id", id, as: String) ||
               raise Blocks::Error.new("no note #{id} to append to")
        sync_links!(id, body)
        remap_rich_spans!(id, spans, body)
      end
      written
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log, base unknown (WLOG-2). The
      # change is the whole body the append would have left.
      keep_save!(id, ex, WriteLog::UNKNOWN_BASE, appended_lines(id, text))
    end

    # The note's lines after `Blocks#append_paragraph` would add `text`,
    # read without writing: its rule, mirrored. An empty note (one blank
    # line or none) becomes `text`'s lines. Otherwise trailing blank lines
    # go, one blank line separates, and `text`'s lines follow, new lines
    # with no id.
    private def appended_lines(id : Int64, text : String) : Array({String?, String})
      existing = @blocks.of(id)
      added = Blocks.split(text).map { |line| {nil.as(String?), line} }
      return added if existing.size <= 1 && existing.all? { |block| block.text.empty? }
      keep = existing.size
      while keep > 1 && existing[keep - 1].text.empty?
        keep -= 1
      end
      existing[0, keep].map { |block| {block.stable_id.as(String?), block.text} } +
        [{nil.as(String?), ""}] + added
    end

    # Keeps a refused save in the write log and raises `KeptInLog`
    # (`WriteLog.keep_save!`). A `KeptInLog` from a writer this one
    # called is passed on as it is, so one save is never kept twice.
    private def keep_save!(id : Int64, refused : Exception, base : String,
                           change : Array({String?, String}), read : Array(Blocks::Block)? = nil) : NoReturn
      raise refused if refused.is_a?(KeptInLog)
      QuestionTicks.keeping!(@db, id, change, read)
      WriteLog.keep_save!(@db, id, base, change, refused)
    end

    # Replays write-log entry `entry`, a `save`, in ONE window: its change
    # goes into the note and the entry is deleted, or neither (ADR-0070
    # section 4, plan 2320 WLOG-4 and WLOG-5). Answers whether it was
    # applied.
    #
    # **A clash asks; nothing is applied clean that could overwrite text**
    # (WLOG-5, coordinator, 2026-12-07):
    #
    # - a known base goes through `#merge_body_lines` against that base,
    #   as `Side::Theirs`. A line only the entry changed lands. A line both
    #   the entry and the note changed keeps the note's text, and the
    #   entry's is queued as "sent";
    # - a base of `"unknown"` is never applied clean. It takes Paul's force
    #   ruling of 2026-11-22: a line with text keeps it and the entry's
    #   version is queued as "sent", an empty line takes it, and a line
    #   with no id is added. A change whose lines carry no ids (a
    #   `set_body`) is aligned by `#force_body` first, so it duplicates
    #   nothing. A deletion it carries is not applied: the line stays
    #   (plan 2320's backlog).
    #
    # Inside `NoteLog.replaying`, so the history row has via 'log' and the
    # entry's by and at, and a queued line's `created_at` is the entry's
    # `at`. A note in Deleted, archived or purged since is WLOG-7's: see
    # `#replay_save!`, `#replay_rename!` and `#replay_move!`, and a create,
    # a move, a delete and a restore each have their own. A second burl
    # that applied it first leaves no row, and this one skips it.
    def replay_kept!(entry : WriteLog::Entry) : Bool
      applied = false
      in_write_window do |conn|
        next unless conn.query_one?("SELECT 1 FROM write_log WHERE seq = ?", entry.seq, as: Int64)
        applied = NoteLog.replaying(entry.by, entry.at) { apply_kept!(conn, entry) }
        conn.exec "DELETE FROM write_log WHERE seq = ?", entry.seq if applied
      end
      applied
    rescue ReadOnly::Refused | JSON::ParseException | TypeCastError
      # A guarded note, or a change that is not the format's JSON: left in
      # the log, never a crash at open.
      false
    end

    # Lands one batch of the window's queue (ADR-0074 section 3) in ONE
    # window: each entry through `#replay_kept!`'s writers, then the mark
    # `key` set to `through`, the batch's last `seq`, in the same commit.
    # A batch at or below the mark already landed, and lands nothing. So a
    # crash between this commit and the queue file's deletion lands
    # nothing twice. Answers how many entries landed.
    #
    # History says `via = 'queue'`, with each entry's `by` and `at`. A
    # writer's refusal raises and rolls the whole batch back, mark
    # included: `WriteQueue#land!` sets the batch aside and moves on.
    #
    # `titles` holds the queue's renames of notes that are not there, by
    # the note's `stable_id`: a later save to such a note comes back as a
    # new note under that title rather than its first line, and takes it
    # out of the hash (`#replay_purged_save!`). A rename of a missing note
    # lands nothing and goes into `unapplied`, for the queue to keep.
    #
    # `made` holds the notes the queue itself makes (its `create`s). A save
    # to one is that note's whole text as the window last held it, written
    # with no base and no line ids (`WriteQueue#append!`), and lands as the
    # text it is: nobody else has had the note to change (slice 2b).
    #
    # `not_moved` gathers the queue's moves the notebook does not take,
    # by the note's `stable_id` (`#replay_queued_move!`, REVIEW 2768).
    def land_queued!(entries : Array(WriteLog::Entry), key : String, through : Int64,
                     titles : Hash(String, String)? = nil,
                     unapplied : Array(WriteLog::Entry)? = nil,
                     made : Set(String)? = nil,
                     not_moved : Hash(String, WriteQueue::NotMoved)? = nil) : Int32
      landed = 0
      saved = @queue_titles
      saved_made = @queue_made
      saved_not_moved = @queue_not_moved
      @queue_made = made
      @queue_not_moved = not_moved
      @queue_titles = titles || {} of String => String
      begin
        in_write_window do |conn|
          mark = FileSettings.value_on(conn, key).try(&.to_i64?) || 0_i64
          next if through <= mark
          entries.each do |entry|
            next if entry.seq <= mark
            if NoteLog.replaying(entry.by, entry.at, via: "queue") { apply_kept!(conn, entry) }
              landed += 1
            else
              unapplied.try(&.<<(entry))
            end
          end
          FileSettings.put_on!(conn, key, through.to_s, @device_id)
          @merkle.update_root!
        end
      ensure
        @queue_titles = saved
        @queue_made = saved_made
        @queue_not_moved = saved_not_moved
      end
      landed
    end

    # The queue's renames of missing notes while `#land_queued!` runs, or
    # nil outside it. **Every write to this is in `#land_queued!`.**
    @queue_titles : Hash(String, String)? = nil

    # The notes the queue landing now made, or nil. **Every write to this is
    # in `#land_queued!`.**
    @queue_made : Set(String)? = nil

    # The moves the queue landing now did not make, or nil. **Every write
    # to this is in `#land_queued!`.**
    @queue_not_moved : Hash(String, WriteQueue::NotMoved)? = nil

    # One kept entry through its kind's writer, inside the caller's window.
    private def apply_kept!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      case entry.kind
      when "save"    then replay_save!(conn, entry)
      when "create"  then replay_create!(conn, entry)
      when "rename"  then replay_rename!(conn, entry)
      when "move"    then replay_move!(conn, entry)
      when "delete"  then replay_delete!(conn, entry)
      when "restore" then replay_restore!(conn, entry)
      else                false
      end
    end

    # A kept `save`, inside `#replay_kept!`'s window (WLOG-4, WLOG-5,
    # WLOG-7). Always applied, so no logged text waits unseen:
    #
    # - a live note takes it as WLOG-5 rules;
    # - a note in Deleted takes it there, through the `Replay` bypass
    #   (ADR-0070 section 4);
    # - an archived note keeps its text: each line the entry changed is
    #   queued as a "sent" conflict, which the Conflicts view lists, and a
    #   line the entry added goes in through the bypass, since an added
    #   line edits nobody's text (coordinator, 2026-12-08, WLOG-7 Q2);
    # - a purged note comes back as a new top-level note with the text
    #   (`#replay_purged_save!`).
    # - a note the window's queue made takes the whole text a waiting save
    #   kept of it (`#land_queued!`'s `made`, slice 2b).
    private def replay_save!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      id = conn.query_one?("SELECT id FROM notes WHERE stable_id = ?", entry.note, as: Int64)
      return replay_purged_save!(conn, entry) unless id
      if (made = @queue_made) && made.includes?(entry.note) && entry.base == WriteLog::UNKNOWN_BASE
        (Deleted.deleted?(self, id) ? replayer(conn) : self).set_body_lines(id, entry.lines)
        return true
      end
      if Deleted.deleted?(self, id)
        apply_kept_save!(replayer(conn), id, entry)
      elsif conn.query_one?("SELECT archived FROM notes WHERE id = ?", id, as: Bool)
        replay_archived_save!(conn, id, entry)
      else
        apply_kept_save!(self, id, entry)
      end
      true
    end

    # WLOG-5's rule, through `notes`: a known base merges three ways, an
    # unknown one never applies clean.
    private def apply_kept_save!(notes : Notes, id : Int64, entry : WriteLog::Entry) : Nil
      base = entry.known_base
      change = entry.lines
      if base
        notes.merge_body_lines(id, change, replay_base(id, base), Blocks::Side::Theirs)
      elsif change.map(&.[0]).all?(Nil)
        notes.force_body(id, Blocks.join(change.map(&.[1])))
      else
        notes.force_body_lines(id, change)
      end
    end

    # A handle on the replay window's connection that may write a note in
    # Deleted or the Archive (`ReadOnly::Bypass::Replay`).
    private def replayer(conn : DB::Connection) : Notes
      Notes.new(conn, @device_id, ReadOnly::Bypass::Replay, @writer)
    end

    # A kept save to an archived note (WLOG-7 Q2). The note keeps its
    # text: a line the entry changed is queued as a "sent" conflict on
    # that line, with the entry's base text when it has one. A line the
    # entry added (no id, or an id the note does not have) goes in where
    # the entry put it, after the last line it named before it, through
    # the bypass. A line the entry left out is kept.
    private def replay_archived_save!(conn : DB::Connection, id : Int64, entry : WriteLog::Entry) : Nil
      current = @blocks.of(id)
      texts = current.to_h { |block| {block.stable_id, block.text} }
      base = (entry.known_base || [] of {String, String}).to_h
      added = Hash(String?, Array({String?, String})).new { |h, k| h[k] = [] of {String?, String} }
      anchor = nil.as(String?)
      change = entry.lines
      change.each do |(sid, text)|
        if sid && (now = texts[sid]?)
          WriteConflicts.queue!(conn, entry.note, sid, base[sid]?, text, WriteConflicts::Origin::Submitted) unless now == text
          anchor = sid
        else
          added[anchor] << {nil.as(String?), text}
        end
      end
      return if added.empty?
      lines = added.fetch(nil, [] of {String?, String}).dup
      current.each do |block|
        lines << {block.stable_id.as(String?), block.text}
        lines.concat(added.fetch(block.stable_id, [] of {String?, String}))
      end
      replayer(conn).merge_body_lines(id, lines, current, Blocks::Side::Theirs)
    end

    # A kept save to a note purged since (WLOG-7 Q3): its text comes back
    # as a new top-level note, so no logged text is dropped. Titled by the
    # newest `rename` the log holds for that note, else by the text's
    # first non-empty line, trimmed. A save with no text at all has
    # nothing to keep, and is done.
    private def replay_purged_save!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      texts = entry.lines.map(&.[1])
      return true if texts.all?(&.strip.empty?)
      renamed = conn.query_one?(
        "SELECT change FROM write_log WHERE note = ? AND kind = 'rename' ORDER BY seq DESC LIMIT 1",
        entry.note, as: String)
      title = @queue_titles.try(&.delete(entry.note)) ||
              (renamed ? String.from_json(renamed) : texts.find! { |text| !text.strip.empty? }.strip)
      # Landing the queue, a note this notebook never had (its `create` was
      # set aside) comes back under its own id, so the queue's later saves
      # to it land in it rather than each making another note. A note that
      # was here once, and purged, still gets a new id.
      fresh = @queue_titles && !NoteLog.any?(conn, entry.note)
      create_as(fresh ? entry.note : Notes.new_stable_id, nil, title, Blocks.join(texts), nil, nil, "markdown", nil)
      # The renames that named it are spent (`#replay_rename!` left them).
      conn.exec "DELETE FROM write_log WHERE note = ? AND kind = 'rename'", entry.note
      true
    end

    # A kept `create` (WLOG-6), inside `#replay_kept!`'s window: the note
    # is made under the `stable_id` the entry kept, so whatever names it
    # still finds it. A parent that is gone or in Deleted puts it at the
    # top of the tree, and a sort key already taken there gets the next
    # one. True, writing nothing, when a note with that id is already
    # there: a burl that replayed it first.
    private def replay_create!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      return true if conn.query_one?("SELECT 1 FROM notes WHERE stable_id = ?", entry.note, as: Int64)
      made = WriteLog::Created.from_json(entry.change)
      parent_id = made.parent.try { |sid| conn.query_one?("SELECT id FROM notes WHERE stable_id = ?", sid, as: Int64) }
      parent_id = nil if parent_id && Deleted.deleted?(self, parent_id)
      key = made.sort_key
      if key && conn.query_one?("SELECT 1 FROM notes WHERE parent_id IS ? AND sort_key = ?", parent_id, key, as: Int64)
        key = nil
      end
      create_as(entry.note, parent_id, made.title, Blocks.join(made.lines), made.icon, key, made.format, made.extension)
      true
    end

    # A kept `rename` (WLOG-6), inside `#replay_kept!`'s window. Applied
    # whatever the title is now, as a second rename would be (ADR-0070
    # section 4); its history row keeps the title it replaced, so Roll
    # back finds it. A note in Deleted or the Archive is renamed there,
    # through the bypass (WLOG-7). A note purged since has no row to
    # rename: the entry is done, and a kept save to it takes this title
    # (`#replay_purged_save!`).
    private def replay_rename!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      id = conn.query_one?("SELECT id FROM notes WHERE stable_id = ?", entry.note, as: Int64)
      # Purged: done, unless a kept save to the note is still in the log,
      # which takes this title and clears it (`#replay_purged_save!`).
      # Landing the window's queue, it is never done here: the queue
      # passes the title to a later save, or keeps the rename (ADR-0074
      # section 3).
      unless id
        return false if @queue_titles
        return !conn.query_one?("SELECT 1 FROM write_log WHERE note = ? AND kind = 'save'", entry.note, as: Int64)
      end
      held = Notes.held_at_home?(conn, id)
      (held ? replayer(conn) : self).rename(id, String.from_json(entry.change))
      true
    end

    # A kept `move` (WLOG-7), or a waiting one of the window's queue: one
    # the notebook cannot take is not made, the note stays where the
    # notebook has it, and the entry is done, with why kept for the window
    # to say (`#replay_queued_move!`, notes_queued_move.cr). The note, then
    # the parent, gone, in Deleted or in the Archive since, or the parent
    # now under the note. A kept move used to put the note at the top of
    # the tree when its parent was gone or deleted, and to wait in the log
    # for good under a parent archived since (Paul, REVIEW 2781 item 1,
    # 2026-12-21: "As a waiting move does since REVIEW 2768").
    private def replay_move!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      not_moved = @queue_not_moved || @kept_not_moved || {} of String => WriteQueue::NotMoved
      replay_queued_move!(conn, entry, not_moved)
    end

    # A kept `delete` (WLOG-7): the note goes to Deleted, unless it is
    # already there or gone, when the entry is simply done.
    private def replay_delete!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      id = conn.query_one?("SELECT id FROM notes WHERE stable_id = ?", entry.note, as: Int64) || return true
      return true if Deleted.deleted?(self, id)
      Deleted.trash!(replayer(conn), id)
      true
    end

    # A kept `restore` (WLOG-7): a note at the top of Deleted goes back to
    # the place the entry kept. One that is not there (back already, or
    # gone) leaves the entry done.
    private def replay_restore!(conn : DB::Connection, entry : WriteLog::Entry) : Bool
      id = conn.query_one?("SELECT id FROM notes WHERE stable_id = ?", entry.note, as: Int64) || return true
      section = resolve_stable_id(Deleted::SECTION_STABLE_ID)
      return true unless section && conn.query_one?("SELECT parent_id FROM notes WHERE id = ?", id, as: Int64?) == section
      Deleted.restore!(replayer(conn), id)
      true
    end

    # An entry's base pairs as the blocks `#merge_body_lines` takes. A line
    # still in the note borrows its ordinal, so the merge can match a
    # re-minted successor to it; a line gone since has none to borrow.
    private def replay_base(id : Int64, pairs : Array({String, String})) : Array(Blocks::Block)
      ordinals = @blocks.of(id).to_h { |block| {block.stable_id, block.ordinal} }
      pairs.map do |(stable_id, text)|
        Blocks::Block.new(0_i64, id, ordinals[stable_id]? || "", text, nil, stable_id)
      end
    end

    # The `{rich_spans, body}` a span re-map needs, or nil when this note
    # has no spans and the whole pass can be skipped.
    #
    # That early nil is the entire performance argument for #299: a
    # plain, markdown, todo.txt or code note -- every note that has never
    # been styled -- pays one indexed lookup of a NULL column and nothing
    # else, which is the same trade `App#sync_rich_spans!` makes with its
    # `@rich_spans.empty?` return. One query rather than "ask for the
    # spans, then ask for the body" because SQLite reads the row either
    # way, and two statements would only add a round trip for the case
    # that does the work.
    private def rich_spans_before(id : Int64) : {String, String}?
      row = @db.query_one?("SELECT rich_spans, body FROM notes WHERE id = :id", id) do |rs|
        {rs.read(String?), rs.read(String)}
      end
      return nil unless row
      spans, body = row
      return nil if spans.nil? || spans.blank?
      {spans, body}
    end

    # Writes `before`'s spans back, re-mapped for a body that now spells
    # `after`. A no-op when `#rich_spans_before` found nothing to do.
    #
    # `Burl::RichSpans.remap` owns the arithmetic and the argument for
    # it; what belongs here is only that the write happens on the same
    # path as the text, with no state between them a caller could hold
    # wrong. `Notes#set_rich_spans` is deliberately not what this calls:
    # that method is the UI's setter and ends in a `touch!` of its own,
    # and this one runs inside a deferral whose caller does the hashing.
    private def remap_rich_spans!(id : Int64, before : {String, String}?, after : String) : Nil
      return unless before
      spans, body = before
      return if body == after
      WriteTransaction.open(@db) do |conn|
        conn.exec "UPDATE notes SET rich_spans = :spans WHERE id = :id",
          RichSpans.remap(spans, body, after), id
      end
    end

    # `#set_body` for a caller that already knows which block each of its
    # lines is -- the body editor, since ticket #46, and nothing else.
    #
    # It exists rather than the UI calling `blocks.reconcile` and
    # `#sync_links!` in sequence for the reason the last batch's
    # intersection bug taught: a write path that reaches body text has
    # three obligations (the rows, the links derived from them, the hash
    # over them), and the way that goes wrong is a caller remembering two
    # of the three. There is one body-writing method per kind of caller,
    # and each of them discharges all three.
    #
    # Returns one stable id per line, which the editor writes back into
    # its buffer -- see `Blocks#reconcile` for what the ids mean and
    # `ui/src/burl_ui/body_blocks.cr` for the cycle they close.
    #
    # `remap_spans:` carries a richtext note's styling across the write, as
    # `#merge_body` does (#554). Only the MCP tools ask for it: the editor
    # keeps its spans itself (`App#sync_rich_spans!`) and would have them
    # moved twice (plan 280 slice 3, decided 2026-09-26).
    def set_body_lines(id : Int64, lines : Array({String?, String}),
                       require_line : String? = nil, remap_spans : Bool = false) : Array(String)
      spans = remap_spans ? rich_spans_before(id) : nil
      # One window over both writes, for the reason `#set_body` spells
      # out: `#reconcile` commits before it would have hashed, so a raise
      # from `#sync_links!` outside the window would skip the `touch!`
      # below and leave the note's rows ahead of its hash.
      ids = publishing(id, save: true) do
        require!(id, require_line)
        resupplied = [] of String
        written = attributing(id) { @blocks.reconcile(id, lines, resupplied) }
        # From the same array the blocks were written from, not from a
        # re-read of `notes.body`: they are equal by the materialisation's
        # definition, and deriving it here keeps this method's cost
        # independent of the note's size in the way the whole ticket is
        # about.
        body = Blocks.join(lines.map(&.[1]))
        sync_links!(id, body)
        remap_rich_spans!(id, spans, body) # rule:remapset
        resync_id_referrers!(id, resupplied.to_set) unless resupplied.empty?
        written
      end
      ids
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log, base unknown (WLOG-2).
      keep_save!(id, ex, WriteLog::UNKNOWN_BASE, lines)
    end

    # `#set_body_lines` for a buffer that also carries the blocks it was
    # loaded from -- ticket #270. `Blocks#merge_buffer` is the whole
    # difference and carries the argument; this wrapper exists for the
    # reason `#set_body_lines` gives: every body-writing path discharges
    # all three obligations (rows, links, hash) itself, so no caller can
    # remember two of the three.
    #
    # `sync_links!` reads the *merged* body off the result rather than
    # joining the caller's lines, because when the merge diverged the
    # caller's lines are precisely what the note no longer spells.
    #
    # ## `side` is required, and this wrapper used to answer it (#373)
    #
    # It had one caller -- burl's own editor -- and passed
    # `Blocks::Side::Mine` on its behalf, under a comment reading "named
    # at the call site rather than defaulted: `Blocks::Side` has no
    # default precisely so the two mirror-image callers cannot drift
    # into each other's answer". That was true of `#merge_buffer` and
    # quietly untrue here, because this method *was* the call site and
    # it had decided.
    #
    # #373 gave it the second caller: `burl_task_delete` removes a line
    # by identity, which is this path rather than `#merge_body`'s
    # (`#task_delete`'s own header argues why), and it is a second
    # writer arriving over the wire rather than the person at the
    # screen. So the choice moves out to the call sites rather than
    # acquiring a default. A default could only be `Mine`, and the whole
    # of #338 is that guessing `Mine` for a remote writer publishes its
    # text over somebody's open editor -- silently, since the collision
    # branch is the only one that can tell the two apart.
    #
    # `remap_spans:` as for `#set_body_lines`: the MCP tools' merge, never
    # the editor's.
    def merge_body_lines(id : Int64, lines : Array({String?, String}),
                         base : Array(Blocks::Block),
                         side : Blocks::Side, require_line : String? = nil,
                         remap_spans : Bool = false,
                         force : Bool = false) : Blocks::BufferMerge
      spans = remap_spans ? rich_spans_before(id) : nil
      merged = publishing(id, save: true) do
        require!(id, require_line)
        resupplied = [] of String
        result = attributing(id) { @blocks.merge_buffer(id, lines, base, side, resupplied, force: force) }
        sync_links!(id, result.body)
        remap_rich_spans!(id, spans, result.body) # rule:remapmerge
        resync_id_referrers!(id, resupplied.to_set) unless resupplied.empty?
        result
      end
      merged
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log with the caller's read as its
      # base, or unknown for a forced write, which read nothing (WLOG-2).
      keep_save!(id, ex, force ? WriteLog::UNKNOWN_BASE : WriteLog.base_of(base), lines,
        force ? nil : base)
    end

    # A forced write: `lines` with no base, which may not overwrite a
    # person's text. A line with text keeps it and the forced version is
    # filed as "sent"; see `Blocks#merge_buffer`'s `force:` paragraph for
    # the four cases (plan 284 slice 1, Paul 2026-11-22). The `side` is
    # always `Theirs`: a forced write is a second writer by definition.
    def force_body_lines(id : Int64, lines : Array({String?, String}),
                         require_line : String? = nil,
                         remap_spans : Bool = false) : Blocks::BufferMerge
      no_base = [] of Blocks::Block
      merge_body_lines(id, lines, no_base, Blocks::Side::Theirs,
        require_line: require_line, remap_spans: remap_spans, force: true)
    end

    # `#force_body_lines` for a whole body, whose lines carry no ids.
    # `ForceAlign.pair` says which note line each sent line replaces (plan
    # 2052, FORCEALIGN). A sent line it pairs with nothing is new. A note
    # line nothing pairs with is not named, so it stays when it holds text.
    def force_body(id : Int64, body : String, remap_spans : Bool = false) : Blocks::BufferMerge
      current = @blocks.of(id)
      texts = Blocks.split(body)
      paired = ForceAlign.pair(current.map(&.text), texts)
      lines = texts.map_with_index do |text, i|
        {paired[i].try { |at| current[at].stable_id }.as(String?), text}
      end
      force_body_lines(id, lines, remap_spans: remap_spans)
    end

    # A write that named a line it needs (`require_line` on
    # `#set_body_lines` and `#merge_body_lines`), and the line was not in
    # the note when the write's own window read it.
    class LineGone < Exception
      getter stable_id : String

      def initialize(@stable_id : String)
        super("line #{@stable_id} is not in the note")
      end
    end

    # `#merge_body` handed a body that adds or removes lines (BODYIDSHIFT).
    # Its message is a refusal a person or an agent can read: the MCP
    # passes any exception's message back as the tool's error.
    class LineCountChanged < Exception
      def initialize(note_id : Int64, base_lines : Int32, body_lines : Int32)
        super("rejected: this write would change note #{note_id} from #{base_lines} to #{body_lines} lines " \
              "through a whole-body merge, which would move every later line's identity onto its " \
              "neighbour; nothing was written")
      end
    end

    # `require_line`'s check, made inside `#publishing`: that window is
    # `BEGIN IMMEDIATE` and `@blocks` reads on its connection, so no
    # writer can land between this read and the write it guards, and the
    # raise rolls back everything the window would have written (plan
    # 409; it was a read ahead of the write first, and a deletion landing
    # between the two gave the very placement it refuses). A line a
    # whole-body writer re-minted since counts as gone: its id is not in
    # the note, and which line inherited its slot is a guess.
    private def require!(id : Int64, require_line : String?) : Nil
      return unless require_line
      raise LineGone.new(require_line) if @blocks.of(id).none? { |block| block.stable_id == require_line }
    end

    # `#set_body` for a whole-body writer that also remembers **which
    # version it read** -- ticket #297, and the MCP server is the caller
    # it was written for.
    #
    # ## What was wrong with `#set_body` alone
    #
    # `#set_body` -> `Blocks#replace_all` has no base and no merge, so a
    # write computed from a stale read is last-writer-wins: the value
    # written is complete, valid and durable, and whatever landed between
    # the read and the write is simply gone. `Database`'s
    # `wal_autocheckpoint=0` and its `flock` do not help and were never
    # meant to -- they stop two writers' *saves* truncating each other's
    # committed pages, which is physical corruption, and a lost update is
    # not that. SQLite serialises transactions; it has no opinion about
    # whether the input was current.
    #
    # ## Why this is `#merge_buffer` rather than a compare-and-swap
    #
    # A refusal on a moved hash is a second concurrency scheme over one
    # file, and it is the weaker one: a caller that edited a different
    # part of the note gets told to try again rather than succeeding.
    # `Blocks#merge_buffer` already resolves three ways, and its own
    # comment already names `#replace_all` -- "the path every whole-body
    # writer takes, **including the MCP server**" -- as the foreign
    # writer it matches back up. The protection was never missing; it was
    # one-directional. The editor absorbed this side's writes and this
    # side absorbed nothing. So the conflict behaviour needed no
    # designing either: both lines survive, already specced.
    #
    # ## The one thing that had to be decided: which block each line is
    #
    # `#merge_buffer` wants `{stable_id?, text}` per line, and a
    # whole-body writer has no ids to give -- that asymmetry is the whole
    # reason `#set_body` exists beside `#set_body_lines`. So the ids come
    # from `base` **by index**, which is `#replace_all`'s own identity
    # rule and not a new one: the line at an index is the block at that
    # index. The only thing that changes is which side the index is taken
    # against. `#replace_all` indexes into the *current* rows, which is
    # exactly how it overwrites a concurrent write; this indexes into the
    # base the caller actually read, which is what turns the same rule
    # into a merge.
    #
    # It is deliberately not a longest-common-subsequence or any other
    # cross-version match: ADR-0016 part 3 rejects those by name, on the
    # grounds that a wrong guess still produces plausible blocks and
    # fails silently. Index alignment cannot guess -- where the answer is
    # not certain it hands `#merge_buffer` a line that has moved, and a
    # moved line is resolved by the same three-way rules as any other.
    #
    # **Only for a body with as many lines as `base`** (plan 280
    # BODYIDSHIFT, ruled by burl-coordinator 2026-11-19). Index alignment
    # is right for lines rewritten in place, and silently wrong for an
    # insert or a delete: every later line takes its neighbour's id, so a
    # remark, a caret or a link on line N+1 moves to line N. A caller that
    # adds or removes a line knows which one, and passes ids through
    # `#merge_body_lines`. A body of another length raises
    # `LineCountChanged` rather than shifting ids nobody can see move.
    def merge_body(id : Int64, body : String,
                   base : Array(Blocks::Block)) : Blocks::BufferMerge
      texts = Blocks.split(body)
      raise LineCountChanged.new(id, base.size, texts.size) unless texts.size == base.size
      lines = texts.map_with_index do |text, i|
        {base[i]?.try(&.stable_id).as(String?), text}
      end
      # Read before the write, for `#set_body`'s reason: these are
      # offsets into the body as it stands now (#299). The re-map is
      # against the *merged* body rather than the caller's, because when
      # the merge diverged the caller's body is precisely what the note
      # does not spell.
      spans = rich_spans_before(id)
      merged = publishing(id, save: true) do
        # `Side::Theirs`: this body arrived from a second writer, so a
        # collision leaves the line as the person at the screen last
        # saved it and files *this* body's version for them to answer
        # (#338). That is a change of outcome from #297, and a
        # deliberate one -- it used to be this caller's line that kept
        # the slot, with the owner's pushed underneath it as an extra
        # line nobody was told about.
        result = attributing(id) { @blocks.merge_buffer(id, lines, base, Blocks::Side::Theirs) }
        sync_links!(id, result.body)
        remap_rich_spans!(id, spans, result.body)
        result
      end
      merged
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log with the caller's read as its
      # base (WLOG-2). `lines` is set before the window opens, so a
      # refusal always finds it.
      raise ex unless lines
      keep_save!(id, ex, WriteLog.base_of(base), lines, base)
    end

    # Raised by `#blocks_at` when a base hash names something that is not
    # this note's own past -- another note's version, or an object of the
    # wrong kind. Distinct from the nil `#blocks_at` returns for a
    # version the collector has taken, because the two want opposite
    # advice: one is a caller sending the wrong string, the other is a
    # caller whose read has simply expired.
    class BaseMismatch < Exception
    end

    # A base that is this note's own object, in a note tag this build
    # reads, which does not parse (plan 280, lane-unreadname). A
    # `BaseMismatch`, so every caller that falls back on one still does.
    # Its message is the sentence burl-ui's footer says, with the parse's
    # reason; it used to say "is not a note object", which was wrong --
    # it is one, damaged. `MCP::Tools` adds the way out.
    class BaseUnreadable < BaseMismatch
      def initialize(id : Int64, title : String, reason : String)
        super("#{Merkle.unreadable_note_sentence(id, title)} (#{reason})")
      end
    end

    # The blocks note `id` had when its content hashed to `base_hash`,
    # ready to hand to `#merge_body` -- or **nil when the object store no
    # longer holds that version**.
    #
    # ## The base is a hash, not a block set
    #
    # `Merkle.serialize_block` hashes a block's *identity and* its text,
    # and a note object names its block hashes in ordinal order, so a
    # note's whole line structure is recoverable from 64 hex characters.
    # `merkle.cr`'s `NOTE_TAG` comment says block identity was put inside
    # the tree precisely "so a merge could say *this block* changed", and
    # this is that merge asking for it. What it buys is that the client
    # holds the base and holds it as a string: no server-side session
    # state, nothing to expire, nothing to lock.
    #
    # ## Nil is a refusal, not a fallback
    #
    # `Merkle#gc!` frees objects nothing pins, so a base can genuinely
    # stop existing -- and a caller whose base is gone must be told,
    # never quietly given `#replace_all` instead. A guarantee that holds
    # *usually* is worse than no guarantee at all, because callers stop
    # checking. The caller's move is to re-read the note and re-apply its
    # change to the body that comes back.
    #
    # ## The ordinals are borrowed, and that is the one soft edge
    #
    # A block object carries `stable_id`, `text` and `rich_spans`; it
    # does not carry `ordinal`, because an ordinal is a local sort key
    # and ADR-0016 keeps every local key out of the hash. `#merge_buffer`
    # reads base ordinals for exactly one purpose -- its `successor` map,
    # which matches a re-minted id back to the block it replaced by
    # noticing they sit at the same ordinal -- so they are taken from the
    # live rows **by position**.
    #
    # That is the assumption the successor map already rests on:
    # `#replace_all` edits a line by re-minting its id *in the same
    # slot*, keeping the row and its ordinal, so an in-place foreign edit
    # sits at the same index it did at base. Where lines were inserted or
    # removed the position no longer names the same slot, no successor is
    # found, and the map falls to its own miss case -- the foreign block
    # survives beside the caller's line instead of composing with it.
    # Coarser, never lossy; nothing the caller wrote is dropped by a
    # missed match.
    #
    # Base blocks past the end of the live rows get `""`, which no real
    # ordinal can be, so they match nothing rather than matching by
    # accident.
    def blocks_at(id : Int64, base_hash : String) : Array(Blocks::Block)?
      row = find(id) || raise BaseMismatch.new("no note with id #{id}")
      object =
        begin
          @merkle.note_object?(base_hash)
        rescue ex : Merkle::Error
          if reason = @merkle.unreadable_note_reason(base_hash)
            # Named as this note only when it is this note's live object;
            # an unparseable object cannot say whose version it was.
            raise BaseUnreadable.new(id, row.title, reason) if @merkle.hash_of(id) == base_hash
            raise BaseMismatch.new("#{base_hash} is a note object this burl cannot read (#{reason})")
          end
          # Now only an object of another kind (a block, say): the one
          # case where "not a note object" is true.
          raise BaseMismatch.new(
            "#{base_hash} is in the object store but is not a note object (#{ex.message})")
        end
      return nil unless object
      unless object.stable_id == row.stable_id
        raise BaseMismatch.new(
          "#{base_hash} is a version of a different note (#{object.stable_id}), " \
          "not of note #{id} (#{row.stable_id})")
      end
      objects = @merkle.block_objects?(object) || return nil

      current = @blocks.of(id)
      objects.map_with_index do |block, i|
        # A rowid of 0 because these rows do not exist any more and
        # nothing downstream reads one: `#merge_buffer` uses a base
        # block's `stable_id`, `ordinal` and `text` and nothing else.
        # Handing out a plausible-looking rowid would be the worse lie.
        Blocks::Block.new(
          id: 0_i64,
          note_id: id,
          ordinal: current[i]?.try(&.ordinal) || "",
          text: block.text,
          rich_spans: block.rich_spans,
          stable_id: block.stable_id)
      end
    end

    # Switches how `body` is interpreted. No Crystal-side validation of
    # `format`: schema.sql's CHECK constraint is the single authority on
    # the allowed set, and duplicating it here would be a second place to
    # forget to update. An invalid value raises out of SQLite.
    def set_format(id : Int64, format : String) : Nil
      in_write_window do |conn|
        guard!(conn, id, ReadOnly::Write::Format)
        QuestionTicks.writing(conn, id)
        conn.exec "UPDATE notes SET format = :format WHERE id = :id", format, id
        @merkle.touch!(id)
      end
    end

    # Sets — or clears, with `nil` — the note's icon (ADR-0023 §4, ticket
    # #123). **The writer `notes.icon` has never had.**
    #
    # The column is as old as the schema and has had a reader on `Note`,
    # a comparison in `Burl::Merkle::Diff` and a place in
    # `notes_set_updated_at`'s column list since ticket #60 put it inside
    # the content hash. Nothing anywhere could change it, so none of that
    # machinery had ever fired. This method is what starts it firing, and
    # the consequence is worth stating here rather than leaving to be
    # discovered from a sync log: **`@merkle.touch!` is not optional and
    # not a copy-paste.** An icon is inside `Merkle.serialize_note`'s
    # field list, so a note that changed icon hashes differently,
    # `merkle_diff` reports it as `Modified` naming `icon`, and a peer
    # receives it as a change. That is correct — two notebooks that look
    # different must not compare equal — and it is precisely the
    # conclusion "it is only chrome" would talk somebody out of.
    #
    # No validation of the value, on the same single-authority rule
    # `set_format` states for its own: what an icon *means* belongs to
    # the renderer (`Burl::UI::Icon`, which is where the `marker:`/
    # `shader:` namespace is defined and where an unknown one falls back
    # to the text marker), exactly as `rich_spans`' shape belongs to
    # `ui/src/burl_ui/rich_text.cr`. `backend/` stores the string. The
    # difference from `format` is only that there is no CHECK to defer to
    # either — deliberately, since schema.sql argues at length that
    # `notes.icon` must accept values this build has never heard of so a
    # `.burl` written by a newer burl still opens.
    #
    # `String?` rather than `String`, because "no icon" is a real and
    # reachable state (it is what every note in existence has today) and
    # it has to be spellable *back to* from the picker. NULL and the
    # empty string are not the same value to SQLite and would not be the
    # same bytes to the hash, so the caller's `nil` lands as NULL —
    # leaving the column exactly as an untouched note's, which is what
    # makes "set an icon, then clear it" restore the note's original
    # hash rather than merely something equivalent-looking.
    #
    # `#set_extension` below reached the same nilable-parameter answer
    # from a different column and a different ticket, which is worth
    # naming rather than deduplicating: a setter whose column has a
    # meaningful NULL takes `String?` and writes it, and `#set_format`'s
    # not being nilable is the exception with its own reason.
    #
    # ## A second caller arrived while this branch sat unmerged (#149)
    #
    # `Burl::Conflicts` wants it too: resolving a note-scalar
    # conflict as theirs has to write *every* field the two sides
    # disagreed about, and `icon` was the one with no setter -- it had
    # only ever been written by `#create` and `#restore`. Going through
    # here rather than a direct UPDATE in that module is what stops the
    # `touch!` being something each caller remembers separately, which
    # is a mistake nothing reports: the note's hash simply stays wrong
    # until something else touches it.
    def set_icon(id : Int64, icon : String?) : Nil
      in_write_window do |conn|
        guard!(conn, id, ReadOnly::Write::Icon)
        conn.exec "UPDATE notes SET icon = :icon WHERE id = :id", icon, id
        @merkle.touch!(id)
      end
    end

    # The file extension a `'code'` note carries, and therefore which
    # highlighting profile it gets. `nil` clears it, which is a real
    # value and not an absence of one: a code note with no extension is
    # the case `SyntaxHighlighter.language` answers with its
    # language-less rules, exactly as an untagged fence is.
    #
    # No validation, and not even a check that the note *is* `'code'` --
    # schema.sql carries no CHECK on this column on purpose (an
    # extension nobody has written a profile for still degrades to those
    # same rules rather than being rejected), and the format question
    # belongs to the surface offering the control. Storing an extension
    # on a markdown note is inert rather than wrong, and it is what
    # keeps a round trip through `'markdown'` and back lossless, the
    # same property `#set_format` refuses to break for `rich_spans`.
    #
    # `#touch!` for the reason every other setter here calls it, and it
    # is load-bearing rather than tidy: `extension` **is** in
    # `Merkle.serialize_note` (`burl-note-v3`, ticket #169), so changing
    # it changes the note's hash and this is what propagates that.
    #
    # **This comment said the opposite until 2026-09-16**, and the way
    # it survived is worth one sentence, because the shape is not the
    # ordinary expired premise. It read *"`extension` is not in
    # `Merkle.serialize_note`, so this recomputes a hash that cannot
    # have changed ... and the day `extension` joins the serialisation
    # -- ticket #169 -- this line is already right."* #169 landed. The
    # **conclusion came true** -- the line is right -- and a reader
    # checking it finds correct code and moves on, carrying away a dead
    # premise that invites deleting the call beneath it as a no-op.
    # A prediction that comes true protects the false half it was
    # attached to.
    def set_extension(id : Int64, extension : String?) : Nil
      in_write_window do |conn|
        guard!(conn, id, ReadOnly::Write::Format)
        conn.exec "UPDATE notes SET extension = :extension WHERE id = :id", extension, id
        @merkle.touch!(id)
      end
    end

    # Which view the note opens in when it is read (ticket #325), or
    # `nil` for the format's own rendering. No validation and no
    # enumeration, on `#set_extension`'s reasoning directly above: the
    # set of views belongs to whatever can draw one, and a value this
    # build has no renderer for is inert rather than wrong.
    #
    # **It is the one setter here that does not call `#touch!`, and that
    # is the whole point of the column.** Every other write through this
    # class ends in a rehash because every other column it writes is
    # inside `Merkle.serialize_note`; `view` deliberately is not. Two
    # files whose only difference is which view somebody has open are
    # equal notes, and hashing this would make them unequal ones -- a
    # drain would then have a "conflict" whose every answer changes
    # somebody's screen without touching a word they wrote. schema.sql's
    # comment on the column carries the argument in full, together with
    # why the same reasoning keeps `view` out of
    # `notes_set_updated_at`'s `UPDATE OF` list: toggling a view is not
    # editing a note.
    #
    # So the invariant this class otherwise keeps -- "every write
    # through `Notes` touches the tree" -- has one stated exception
    # rather than a quiet one. `#set_extension`'s comment is the
    # precedent for stating it here rather than leaving it to be
    # discovered from the other side.
    def set_view(id : Int64, view : String?) : Nil
      WriteTransaction.open(@db) do |conn|
        guard!(conn, id, ReadOnly::Write::View)
        conn.exec "UPDATE notes SET view = :view WHERE id = :id", view, id
      end
    end

    # Replaces a `"richtext"` note's styling runs. Mirrors `set_body`
    # exactly, including having no validation of its own: `json` is
    # `ui/src/burl_ui/rich_text.cr`'s serialisation and that module is the
    # authority on its shape, the same way schema.sql's CHECK is the
    # authority on `format`. A backend that parsed this would be a second
    # place to keep the format definition, and `burl-backend` deliberately
    # doesn't know what a span is.
    #
    # Kept separate from `set_body` rather than folded into it even though
    # the UI always calls both together: the two columns have genuinely
    # different lifetimes -- every note has a body, only a styled note has
    # spans -- and a combined setter would have to invent something to
    # write for the notes that don't.
    def set_rich_spans(id : Int64, json : String?) : Nil
      in_write_window do |conn|
        guard!(conn, id, ReadOnly::Write::Body)
        conn.exec "UPDATE notes SET rich_spans = :rich_spans WHERE id = :id", json, id
        @merkle.touch!(id)
      end
    end

    # Sets or clears the archived flag (#538). The *only* write a note in
    # this state accepts, and the inverse is deliberately not a verb of
    # its own -- un-archiving is a `#move` out of the Archive section
    # plus this called with `false`, and the moment that pair acquires a
    # name it becomes a surface the "an assistant archives, only a person
    # un-archives" rule exists to keep closed.
    #
    # `#touch!` for the reason every setter here calls it, and it is the
    # whole mechanism rather than an invariant kept for tidiness:
    # `archived` **is** in `Merkle.serialize_note` (`burl-note-v6`,
    # #538), so this is what makes an archived note archived on the
    # other side of a drain. `backend/spec/archive_drain_spec.cr` is the
    # fixture that measured it, and deleting this line is how the flag
    # would stop travelling.
    #
    # **This comment claimed the opposite, and unlike `#set_extension`'s
    # it was never true**: `git log -S` puts `def set_archived` and
    # `net(io, row.archived ...)` in one commit, `83a19488`. Not an
    # expiry -- wrong when it was typed, in the same diff as the thing
    # that falsified it, written by the person who wrote both halves.
    # It read as forward-looking because it ended in *"the day the
    # column joins the serialisation this line is already right"*, which
    # was true on arrival and is exactly what stopped it being read as a
    # claim about today.
    def set_archived(id : Int64, archived : Bool) : Nil
      structural_span("set_archived") do |span|
        if span.recording?
          span.attributes["burl.note.stable_id"] = trace_stable_id(id)
          span.attributes["burl.note.archived"] = archived
        end
        in_write_window do |conn|
          conn.exec "UPDATE notes SET archived = :archived WHERE id = :id", archived ? 1 : 0, id
          @merkle.touch!(id)
        end
      end
    end

    # Flags every live descendant of `id` archived and returns the notes
    # it flagged, read as they were before the flag (#564).
    #
    # The subtree is read inside the write window, after the lock is
    # taken: `#on_connection` points `@db` at the window's connection, so
    # `#subtree` reads what the window writes against, and no other
    # process can add a child, or move a note in or out, between the read
    # and the flag. Inside `#atomically` this joins the caller's window.
    # Archiving only: there is deliberately no clearing counterpart (see
    # `#set_archived`).
    def archive_descendants!(id : Int64) : Array(Note)
      structural_span("archive_descendants") do |span|
        span.attributes["burl.note.stable_id"] = trace_stable_id(id) if span.recording?
        in_write_window do |conn|
          live = subtree(id, Int32::MAX).reject(&.archived?)
          live.each do |note|
            conn.exec "UPDATE notes SET archived = 1 WHERE id = :id", note.id
            @merkle.touch!(note.id)
          end
          live
        end
      end
    end

    # The root `Archive` section, found by identity or made if this file
    # has never had one (#538).
    #
    # The second legitimate caller of an explicit `stable_id`, after
    # `#restore`, and for a reason `Burl::Archive::SECTION_STABLE_ID`
    # argues in full: two files that each grew a section must recognise
    # them as one section when either is drained into the other, and a
    # minted id cannot do that. It is spelled out here rather than
    # widening `#create` with a parameter, because a general
    # "create with this identity" is exactly the door ADR-0016 part 1
    # closes. The two well-known sections, this and `#deleted_section!`,
    # are the only rooms behind it, and `#well_known_section!` is their
    # one way in.
    #
    # `#next_sort_key(nil)` and therefore **last among the roots at the
    # moment it is made** -- see `Burl::Archive` for why that is append
    # rather than a fixed key, and what it costs on a drain.
    def archive_section! : Note
      well_known_section!(Archive::SECTION_STABLE_ID, Archive::SECTION_TITLE)
    end

    # The root `Deleted` section, on `#archive_section!`'s terms (plan 285
    # DELETEGUARD, `Burl::Deleted`).
    # The section itself reads `deleted = 1` (ADR-0066, option B1): its
    # object is then in a deleted twin tag, live for as long as the
    # notebook has had a delete, which is what keeps an older build
    # read-only rather than sweeping history.
    def deleted_section! : Note
      section = well_known_section!(Deleted::SECTION_STABLE_ID, Deleted::SECTION_TITLE)
      return section if section.deleted?
      in_write_window do |conn|
        conn.exec "UPDATE notes SET deleted = 1 WHERE id = :id", section.id
        @merkle.touch!(section.id)
      end
      find(section.id).not_nil!
    end

    private def well_known_section!(stable_id : String, title : String) : Note
      if id = resolve_stable_id(stable_id)
        return find(id).not_nil!
      end
      current = count
      raise TooManyNotesError.new(current.to_i32) if current >= MAX_NOTES
      key = next_sort_key(nil)
      in_write_window do |conn|
        note = conn.query_one(<<-SQL, key, title, stable_id) { |rs| Note.from_result_set(rs) }
          INSERT INTO notes (parent_id, sort_key, title, body, icon, format, stable_id)
          VALUES (NULL, :sort_key, :title, '', NULL, 'markdown', :stable_id)
          #{RETURNING_NOTE}
          SQL
        @blocks.deferring_hash(note.id) do
          @blocks.replace_all(note.id, "")
          # An empty body links to nothing, but a note somewhere may have
          # been writing `[[Archive]]` at this title all along -- the
          # second half of `#create`'s D7, which is the half that does not
          # depend on the body being non-empty.
          resync_referrers!(note.title)
        end
        @merkle.touch!(note.id)
        note
      end
    end

    def find(id : Int64, on : Merkle::Session = @db) : Note?
      return waiting_find(id) if WriteQueue.provisional?(id)
      rows("SELECT * FROM notes WHERE id = :id", id, on: on).first?
    end

    # A note **and the hash of the same revision of it**, read together
    # (ticket #355).
    #
    # ## Why this is not `#find` plus `Merkle#hash_of`
    #
    # That is what `burl-mcp`'s single-note answers did before #355;
    # the pairing lives in `MCP::Tools#note_snapshot` now. The two reads
    # went out on two pooled connections at two different instants. A
    # peer writing in between -- the person typing in burl, or a second
    # assistant, which ADR-0015 says is the normal case rather than the
    # edge one -- left the caller holding a stale `body` beside a `hash`
    # naming the *newer* version. That pair is worse than either read
    # alone: `#blocks_at` resolves the hash to the peer's blocks, so a
    # later `#merge_body` takes the peer's lines as its own base, finds
    # nothing diverged, and writes them away with `conflicts == 0`.
    #
    # ## One deferred `BEGIN`, not `WriteTransaction`
    #
    # A read snapshot is all this needs, and SQLite's WAL gives one for
    # free: crystal-db's bare `BEGIN` is `DEFERRED`, the first statement
    # pins a snapshot, and every read after it on that connection sees
    # the same database. Nothing here writes, so none of
    # `WriteTransaction`'s reasons apply -- there is no upgrade to be
    # refused with `SQLITE_BUSY_SNAPSHOT`, and taking the write lock for
    # a read would serialise `burl_note_read` against the owner's typing
    # for no gain.
    #
    # ## The inequality that survives, and why it is the safe one
    #
    # Every mutator here commits its rows and *then* calls
    # `Merkle#touch!` in a second transaction, so a snapshot taken
    # between the two sees a body newer than its hash. That is the
    # direction this can still be wrong in, and it costs nothing: a base
    # older than the body makes the next merge treat the intervening
    # lines as a divergence, which keeps them. It is the opposite pairing
    # -- a hash newer than the body -- that discards, and that is the one
    # this method makes impossible.
    #
    # Nil only when the note is gone, the same answer `#find` gives.
    def find_with_hash(id : Int64) : {Note, String?}?
      # Inside a write window (`#atomically`) the reads are already of one
      # state, the window's own, and SQLite begins no second transaction.
      if (window = @db).is_a?(DB::Connection)
        note = find(id, on: window) || return nil
        return {note, @merkle.hash_of(id, on: window)}
      end
      found = nil.as({Note, String?}?)
      @db.transaction do |tx|
        conn = tx.connection
        if note = find(id, on: conn)
          found = {note, @merkle.hash_of(id, on: conn)}
        end
      end
      found
    end

    # Direct children of `parent_id` (nil for root notes), sibling order --
    # the "who's next to whom" query the UI editing layer needs for Tab/
    # Shift-Tab reparenting and Enter-inserts-a-sibling, as distinct from
    # `subtree`'s "the whole descendant list, any depth" (ADR-0006).
    #
    # `NOT_A_VIEW`, because a sibling list is a selection surface for the
    # verbs: `indent_selected` takes the previous sibling as the new
    # parent, and a view -- which sorts after every root it was kept
    # among, and before any root created after it -- must never be that
    # neighbour. No `including_views` twin, deliberately: nothing needs
    # one, and `#views` already lists them.
    def children(parent_id : Int64?) : Array(Note)
      found = rows("SELECT * FROM notes WHERE parent_id IS :parent_id AND #{NOT_A_VIEW} ORDER BY sort_key", parent_id)
      children_as_waiting(found, parent_id)
    end

    # Reparents and/or reorders `id`. Raises `CycleError` rather than
    # letting the caller corrupt the tree if `new_parent_id` is `id`
    # itself or one of its own descendants -- `would_cycle?` only needs
    # calling when there's an actual new parent to check; moving to root
    # (`new_parent_id` nil) can never cycle.
    #
    # ## The cycle check is inside the write window (ticket #317)
    #
    # #317 went looking for writes that mint a value from a read taken
    # outside a transaction and named four; this is the one it did not
    # name and the only one in the group where a stale read costs
    # something that cannot be recomputed. Nothing here is *minted* --
    # `sort_key` arrives from the caller -- but `#would_cycle?` is a
    # read the write depends on for correctness, and two peers reparenting
    # two notes onto each other both read "no cycle" and both write one.
    # A cycle is not a lost edit: `#subtree`'s recursive CTE and
    # `Merkle#touch!`'s walk up the parents both stop terminating, and
    # nothing in the schema forbids it, so the tree is simply corrupt
    # afterwards.
    #
    # `BEGIN IMMEDIATE` is exactly the fix `Burl::WriteTransaction`
    # describes: the write lock is taken before the check runs, so the
    # loser waits and re-reads a tree the winner has already changed.
    # Everything inside goes through `conn` -- `@db` would check out a
    # second connection that is not in this transaction.
    #
    # Logs a `move` row (ADR-0067) when the note changed place, unless `log`
    # is false: `Deleted` places a restored note itself and logs `restore`.
    def move(id : Int64, new_parent_id : Int64?, sort_key : String, log : Bool = true) : Nil
      reparent(id, new_parent_id, sort_key, archiving: false, log_move: log)
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept in the write log, with the old place in the
      # columns `note_log` keeps it in and the new one as its change
      # (WLOG-7).
      raise ex if ex.is_a?(KeptInLog)
      old = find(id).try { |note| {note.parent_id, note.sort_key} }
      parent = new_parent_id.try { |pid| stable_id_for(pid) }
      WriteLog.keep!(@db, "move", id, nil, WriteLog::Placed.new(parent, sort_key).to_json, ex,
        old.try(&.[0]), old.try(&.[1]))
    end

    # Moves a live note into the Archive and flags it archived, in one
    # window: the only way a live note enters, since `#move` refuses
    # that (Paul, plan 280, 2026-10-31: "Refuse it"). Two callers, both
    # `ReadOnly::Bypass::Transition`: `Archive.archive!`, and the undo
    # of a move that took a note out of the Archive. `parent_id` must be
    # inside the Archive; flagging a note anywhere else is #562's split.
    def archive_into!(id : Int64, parent_id : Int64, sort_key : String) : Nil
      reparent(id, parent_id, sort_key, archiving: true)
    end

    # Moves a note, archived or not, under the Deleted section, without
    # asking `ReadOnly`: a delete is a transition (`ReadOnly::Bypass`), as
    # an archive is, and the section counts as inside. Leaves `archived`
    # as it was, so a note archived before it was deleted comes back
    # archived (ADR-0066). `Deleted.trash!` is the one caller.
    def delete_into!(id : Int64, section_id : Int64, sort_key : String) : Nil
      reparent(id, section_id, sort_key, archiving: false, deleting: true)
    end

    # Sets `deleted` on `id` and every note under it, and answers the ids
    # it changed (ADR-0066).
    def mark_deleted!(id : Int64) : Array(Int64)
      structural_span("mark_deleted") do
        in_write_window do |conn|
          ids = [id] + subtree(id, Int32::MAX).map(&.id)
          changed = ids.select do |note_id|
            conn.exec("UPDATE notes SET deleted = 1 WHERE id = :id AND deleted = 0", note_id).rows_affected > 0
          end
          changed.each { |note_id| @merkle.touch!(note_id) }
          changed
        end
      end
    end

    # Clears `deleted` on each of `ids`: the restore and the undo of a
    # delete (ADR-0066).
    def clear_deleted!(ids : Array(Int64)) : Nil
      structural_span("clear_deleted") do
        in_write_window do |conn|
          ids.each do |note_id|
            next unless conn.exec("UPDATE notes SET deleted = 0 WHERE id = :id AND deleted = 1", note_id).rows_affected > 0
            @merkle.touch!(note_id)
          end
        end
      end
    end

    private def reparent(id : Int64, new_parent_id : Int64?, sort_key : String, archiving : Bool,
                         deleting : Bool = false, log_move : Bool = false) : Nil
      structural_span("move") do |span|
        if span.recording?
          span.attributes["burl.note.stable_id"] = trace_stable_id(id)
          span.attributes["burl.note.old_parent_stable_id"] = trace_stable_id(trace_parent_id(id))
          span.attributes["burl.note.new_parent_stable_id"] = trace_stable_id(new_parent_id)
        end
        in_write_window do |conn|
          if new_parent_id && would_cycle?(conn, id, new_parent_id)
            raise CycleError.new(id, new_parent_id)
          end
          # An archived note may leave the Archive and may not be moved
          # anywhere inside it (plan 285): `MoveOut` is allowed, `MoveWithin`
          # is not. A live note may not be moved in either, unless this
          # move archives it.
          if guarded? && !deleting
            inside = new_parent_id && ReadOnly.inside_archive?(conn, new_parent_id)
            guard!(conn, id, inside ? ReadOnly::Write::MoveWithin : ReadOnly::Write::MoveOut)
            # Only a live note gets here when `inside`: `guard!` has just
            # refused an archived note's `MoveWithin`.
            ReadOnly.check_enter!(conn, new_parent_id, ReadOnly::Entry::Move) if inside && !archiving
          end
          # Read before the write: a move changes *two* paths, and the old
          # one stops being reachable from the note the instant `parent_id`
          # changes. Touching only the new path would leave every former
          # ancestor claiming a subtree it no longer has -- and it would be
          # invisible, since the note's own hash and the root's both moved.
          previous = conn.query_one?(
            "SELECT parent_id, sort_key FROM notes WHERE id = :id", id, as: {Int64?, String})
          previous_parent_id = previous.try(&.[0])
          conn.query_one?("SELECT stable_id FROM notes WHERE id = ?", id, as: String).try do |stable_id|
            sort_key = SortTwins.free(conn, new_parent_id, sort_key, stable_id) # rule:movefree
          end
          conn.exec "UPDATE notes SET parent_id = :parent_id, sort_key = :sort_key WHERE id = :id",
            new_parent_id, sort_key, id
          @merkle.moved!(id)
          @merkle.touch!(id)
          @merkle.touch!(previous_parent_id) if previous_parent_id != new_parent_id
          set_archived(id, true) if archiving
          if log_move && previous && (previous[0] != new_parent_id || previous[1] != sort_key)
            NoteLog.append!(conn, id, "move", previous[0], previous[1])
          end
        end
      end
    end

    # Deletes `id` and, via `ON DELETE CASCADE`, its entire subtree and
    # any `links`/attachment rows referencing any of those notes. There
    # is deliberately no undo *inside* this method -- the caller
    # (docs/design/0003-ui-patterns.md's "Multi-Level Undo... must cover
    # tree structure changes") is expected to capture `subtree` plus the
    # note itself before calling this, and replay `restore` in reverse
    # (deepest-first is not required; `restore` sets explicit ids and
    # `parent_id` before any triggers care about ordering) to undo it.
    # Links into and out of the deleted notes come back on `restore`
    # (ticket #10, closed with D7): they are derived from body text, so
    # restoring the rows restores the text, and `#restore` re-derives
    # both directions from it. Nothing needs capturing here.
    #
    # The blocks of the deleted subtree go with it, and a caller that
    # means to undo has to capture them first with `#subtree_blocks` --
    # the same way it already captures the `Note` rows. **This
    # deliberately does not return them**, even though that would read
    # better: `Burl::UI::EditController` wraps this call in a `Proc(Nil)`
    # and Crystal target-types a `->` literal from the expected type, so a
    # non-nil return here compiles silently and then segfaults when the
    # undo is actually invoked. That is not hypothetical -- it is written
    # down in that file, in a comment left by whoever found it by running
    # `redo` rather than by reading anything.
    def delete(id : Int64) : Nil
      structural_span("delete") do |span|
        if span.recording?
          span.attributes["burl.note.stable_id"] = trace_stable_id(id)
          span.attributes["burl.note.old_parent_stable_id"] = trace_stable_id(trace_parent_id(id))
        end
        # The parent has to be read while the note still exists, and it is
        # the parent -- not the note -- that gets touched: the note and its
        # whole subtree are about to stop existing, and their `note_hashes`
        # rows go with them by `ON DELETE CASCADE`. The *objects* stay,
        # which is what makes "present in the fork-point tree, absent in
        # mine" mean deleted without a tombstone anywhere.
        row = @db.query_one?("SELECT parent_id, stable_id FROM notes WHERE id = :id", id,
          as: {Int64?, String})
        # The objects staying is necessary but not sufficient: nothing
        # naming them, they are garbage, and the next `compact!` frees
        # them. Naming the pre-delete tree is what turns "gone" into
        # "unreachable but present" (ticket #153, ADR-0026) -- every
        # destructive operation retains before it writes, and a delete is
        # the archetype. The stable id in the reason is for a future
        # browse surface; it identifies nothing to the code.
        @merkle.retain_delete!(id, "delete #{row[1]}") if row
        # The read above stays outside this window for `#rename`'s reason:
        # `#retain!` runs between the two and owns a window of its own, so
        # joining them would mean threading a connection through `Merkle`.
        # Nothing is minted from `row` either -- it names a retained
        # snapshot and addresses the trailing `touch!`, and a peer that
        # deleted this note in between costs a retain nobody reads and a
        # `DELETE` that affects no rows (ticket #317).
        in_write_window do |conn|
          guard!(conn, id, ReadOnly::Write::Delete)
          # ADR-0067, HV1: the note and its subtree leave the file, so the
          # log keeps none of their bytes, whoever removed them.
          NoteLog.forget_subtree!(conn, id)
          conn.exec "DELETE FROM notes WHERE id = :id", id
          # #473. `blocks.note_id` is `ON DELETE CASCADE`, so the statement
          # above takes every block of this note and its whole subtree with
          # it -- and `write_conflicts` has no foreign key at all, so its
          # rows simply stay. Unresolved, with no block left for
          # `SELECT_PENDING`'s JOIN to find, they are invisible to every
          # count, gutter and resolver in the app *and* are never retired:
          # `#sweep!`'s three existing callers are `Blocks#reconcile`,
          # `Blocks#replace_all` and `#resolve_line!`, and a note deletion
          # is none of them.
          #
          # That is strictly worse than the state `#sweep!` was written
          # for. A row stranded by an edit at least ends up stamped
          # `'stranded'`, which is what lets `sqlite3` forensics tell
          # "invisible and finished" apart from "work still to do"; these
          # got neither the visibility nor the stamp.
          #
          # **Inside this transaction and after the `DELETE`**, on #315's
          # rule and on `#sweep!`'s own: it has to see the blocks already
          # gone, and it has to run on the connection that removed them.
          #
          # `#restore` undoes this with `WriteConflicts.revive!` -- the
          # marks come back with the lines, because a delete here is
          # undoable and `Blocks#restore_all` puts every block back under
          # its original `stable_id`.
          WriteConflicts.sweep!(conn)
          @merkle.touch!(row.try(&.[0]))
        end
      end
    end

    # Every block of `id` and of its whole subtree, in the order
    # `#restore` wants them back — the block half of the undo payload,
    # captured before a `#delete` the same way `#subtree` is.
    #
    # Needed because a note's blocks carry the identities its content hash
    # is built from (ticket #40): restore without them and the text comes
    # back under new line ids, which every peer reads as every line having
    # been deleted and retyped. `Blocks::Block` carries its own `note_id`,
    # so one flat array covers a whole subtree and the caller never has to
    # keep notes and blocks paired.
    #
    # One recursive query rather than one per note: deleting a subtree is
    # a single user action and should not be a query per descendant.
    def subtree_blocks(id : Int64) : Array(Blocks::Block)
      blocks = [] of Blocks::Block
      @db.query(<<-SQL, id) do |rs|
        WITH RECURSIVE subtree(id) AS (
            SELECT id FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id FROM notes n JOIN subtree s ON n.parent_id = s.id
        )
        SELECT b.id, b.note_id, b.ordinal, b.text, b.rich_spans, b.stable_id
        FROM blocks b JOIN subtree s ON s.id = b.note_id
        ORDER BY b.note_id, b.ordinal
        SQL
        rs.each do
          blocks << Blocks::Block.new(
            id: rs.read(Int64), note_id: rs.read(Int64), ordinal: rs.read(String),
            text: rs.read(String), rich_spans: rs.read(String?), stable_id: rs.read(String))
        end
      end
      blocks
    end

    # Every guidance line of `id` and its descendants, keyed by note: what an
    # undo of a delete captures beside `#subtree_blocks`, because the
    # cascade takes `guidance_blocks` with the rows.
    def subtree_guidance(id : Int64) : Hash(Int64, Array(Guidance::Line))
      lines = {} of Int64 => Array(Guidance::Line)
      @db.query(<<-SQL, id) do |rs|
        WITH RECURSIVE subtree(id) AS (
            SELECT id FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id FROM notes n JOIN subtree s ON n.parent_id = s.id
        )
        SELECT g.note_id, g.stable_id, g.ordinal, g.text, g.rich_spans
        FROM guidance_blocks g JOIN subtree s ON s.id = g.note_id
        ORDER BY g.note_id, g.ordinal
        SQL
        rs.each do
          note_id = rs.read(Int64)
          (lines[note_id] ||= [] of Guidance::Line) << Guidance::Line.new(
            rs.read(String), rs.read(String), rs.read(String), rs.read(String?))
        end
      end
      lines
    end

    # The attachments of `id` and its descendants, with their bytes, keyed
    # by note: the third thing an undo of a delete captures, for the same
    # reason as `#subtree_guidance` (`sqlar`, `note_files` and `shortcuts`
    # all cascade with the row). The bytes are held in memory.
    def subtree_attachments(id : Int64) : Hash(Int64, Array(Attachments::Kept))
      store = Attachments.new(@db)
      kept = {} of Int64 => Array(Attachments::Kept)
      ([id] + subtree(id, 1_000_000).map(&.id)).each do |note_id|
        found = store.keep(note_id)
        kept[note_id] = found unless found.empty?
      end
      kept
    end

    # Every note, in no particular tree order -- callers that need tree
    # structure (e.g. `Burl::UI::TreeView`) group by `parent_id`
    # themselves. Not one of `queries.sql`'s example queries; added for
    # callers that need the whole tree in memory at once (single-user
    # desktop scale makes this the reasonable default, not a query per
    # visible node).
    # The selection-surface rule (#500, ADR-0041 §6), as one SQL predicate
    # with two readers. A smart view is a `notes` row so that its clauses
    # are blocks and travel, and it is hidden from every place a person
    # selects a note: the tree (`#all`), and the sibling lists the tree
    # verbs walk (`#children`, where an unfiltered list once made Tab
    # reparent a note under a view the tree never draws, losing it from
    # sight with no error anywhere). **Add a third reader here, never a
    # third predicate**: two enforcement points that know about each
    # other are fine; two that each believe they are the only one is how
    # the third selection surface gets written without a filter.
    #
    # A literal rather than a bound parameter, so the two queries carry
    # no extra argument to forget and the predicate reads on the page.
    #
    # **One exception: a view at the top of Deleted is a note** (plan 285
    # DELETEGUARD D2). Every delete goes to Deleted, a view's band `x`
    # included, and a trashed view must be restorable as a note is --
    # from its row in Deleted, with Restore or a for-good Delete. So the
    # predicate admits it, and `#views` (`IN_DELETED`'s complement) drops
    # it: the two halves stay disjoint, and the band stops drawing a view
    # in the same write that puts it on the tree. A search never finds it,
    # as it finds no deleted note.
    #
    # The field, not the place (ADR-0066): a view anywhere in Deleted.
    IN_DELETED = "deleted = 1"
    NOT_A_VIEW = "(format != '#{Note::VIEW_FORMAT}' OR #{IN_DELETED})"

    # Every note a person can select -- every row `NOT_A_VIEW` admits.
    # No tree, listing or search offers a view as a note; the *copies* of
    # the file keep it on purpose. The lean tail and the markdown export
    # (`Database#notes_as_markdown`) are copies of the notebook rather
    # than places a note is chosen, and a view left out of a recovery copy
    # is data the file was meant to carry, silently gone -- the same
    # failure one layer up. Likewise the two travellers ask for views by
    # name: a checkout restores every row and a drain re-syncs every body.
    # `#count` and `MAX_NOTES` count views too, and say so rather than
    # special-case: a view is a row and the lean tail's cap is on rows.
    #
    # And a saved search is never a search result, in three places that
    # should be read as one rule: the FTS triggers skip the format
    # (`schema.sql`, `notes_fts_*`), `Search.run` reads `#all`, and
    # `Tasks#all` selects by format. #180's objection to a row the tree
    # verbs can reach is answered by the row never being handed to them.
    def all(including_views : Bool = false) : Array(Note)
      found = including_views ? rows("SELECT * FROM notes") : rows("SELECT * FROM notes WHERE #{NOT_A_VIEW}")
      with_waiting(found) { true }
    end

    # The smart views alone (#500), for whoever lists or opens them --
    # less a view in Deleted, which is a note there (`NOT_A_VIEW`).
    def views : Array(Note)
      rows("SELECT * FROM notes WHERE format = :view AND NOT #{IN_DELETED} ORDER BY sort_key",
        Note::VIEW_FORMAT)
    end

    # How many notes the database holds.
    #
    # A scalar rather than `all.size`, and that is the whole reason it
    # exists as its own method: its caller is the UI footer's file-details
    # zone (`Burl::UI::Footer`), which asks once per drawn frame, and
    # materialising every row into a `Note` struct sixty times a second
    # only to call `#size` on the array and throw it away is the one shape
    # of this question that would actually cost something.
    def count : Int64
      @db.scalar("SELECT COUNT(*) FROM notes").as(Int64)
    end

    # How many notes are wearing exactly this `notes.icon` string.
    #
    # Deliberately takes the **whole stored value**, not a shader name:
    # `set_icon` above spends a paragraph on why what an icon *means*
    # belongs to the renderer, and a method here that knew how to build a
    # `shader:<name>` string would be that authority moving without the
    # comment moving with it. This asks the one question the column can
    # answer on its own — how many rows hold these bytes — and leaves the
    # spelling to whoever knows it.
    #
    # `burl_shader_delete` is the caller: deleting a shader is safe and
    # reversible precisely because it rewrites no note (see `Shaders`),
    # but "and eleven notes are wearing it" is the sentence that makes
    # that reversibility something the caller can act on rather than
    # discover.
    def count_with_icon(icon : String) : Int64
      @db.scalar("SELECT COUNT(*) FROM notes WHERE icon = :icon", icon).as(Int64)
    end

    # Descendants of `id`, within `depth` levels. Tree structure can't
    # cycle by construction (`would_cycle?` below is what enforces that
    # before a move), so `UNION ALL` is safe and faster than the `UNION`
    # the links-graph queries need.
    def subtree(id : Int64, depth : Int32) : Array(Note)
      # :id repeats (first occurrence, then again in the outer WHERE) but
      # SQLite gives repeated named params the same bind slot, and
      # crystal-db binds positionally against that slot count -- so one
      # arg per *distinct* name, in first-occurrence order, not one per
      # occurrence. See the note atop backend/db/queries.sql.
      found = rows(<<-SQL, id, depth)
        WITH RECURSIVE subtree(id, depth) AS (
            SELECT id, 0 FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id, s.depth + 1
            FROM notes n
            JOIN subtree s ON n.parent_id = s.id
            WHERE s.depth < :depth
        )
        SELECT n.*
        FROM subtree s
        JOIN notes n ON n.id = s.id
        WHERE s.id <> :id
        ORDER BY s.depth, n.sort_key
        SQL
      found + waiting_below(id, found, depth)
    end

    # Ancestors of `id`, root first (breadcrumbs).
    def ancestors(id : Int64) : Array(Note)
      return waiting_ancestors(id) if WriteQueue.provisional?(id) || waiting_queue.try(&.changing?)
      rows(<<-SQL, id)
        WITH RECURSIVE ancestors(id, parent_id, depth) AS (
            SELECT id, parent_id, 0 FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id, n.parent_id, a.depth + 1
            FROM notes n
            JOIN ancestors a ON n.id = a.parent_id
        )
        SELECT n.*
        FROM ancestors a
        JOIN notes n ON n.id = a.id
        ORDER BY a.depth DESC
        SQL
    end

    # True if moving `id` under `new_parent` would create a cycle (i.e.
    # `new_parent` is `id` itself or one of its own descendants). Call
    # this before `UPDATE notes SET parent_id = new_parent ...` and reject
    # the move if it returns true — not enforced at the schema level, per
    # docs/design/0002-schema.md.
    def would_cycle?(id : Int64, new_parent : Int64) : Bool
      would_cycle?(@db, id, new_parent)
    end

    # On a given session, so `#move` can ask it under its own write lock
    # rather than in autocommit before taking one (ticket #317).
    def would_cycle?(session : DB::Database | DB::Connection, id : Int64, new_parent : Int64) : Bool
      session.scalar(<<-SQL, id, new_parent).as(Int64) != 0
        WITH RECURSIVE descendants(id) AS (
            SELECT id FROM notes WHERE id = :id
            UNION ALL
            SELECT n.id FROM notes n JOIN descendants d ON n.parent_id = d.id
        )
        SELECT EXISTS (SELECT 1 FROM descendants WHERE id = :new_parent)
        SQL
    end

    # Notes with an explicit `ref` link pointing at `id`.
    def backlinks(id : Int64) : Array(Note)
      rows(<<-SQL, id)
        SELECT n.*
        FROM links l
        JOIN notes n ON n.id = l.src_id
        WHERE l.dst_id = :id AND l.kind = 'ref'
        ORDER BY n.title
        SQL
    end

    # Notes `id` links *to* -- the mirror of `#backlinks`, and the query
    # behind the CONTEXT column's LINKS OUT section.
    #
    # Only resolved links appear here, because only resolved links are
    # rows: `links.dst_id` is a foreign key, so `[[No such note]]` has
    # nothing to point at and is not in this table at all. A caller that
    # wants to show dangling links too (the UI does) has to read them
    # from the body text with `WikiLinks`, which is the one place that
    # knows about link *text* as opposed to link *edges*.
    def links_out(id : Int64) : Array(Note)
      rows(<<-SQL, id)
        SELECT n.*
        FROM links l
        JOIN notes n ON n.id = l.dst_id
        WHERE l.src_id = :id AND l.kind = 'ref'
        ORDER BY n.title
        SQL
    end

    # Every `ref` edge at once, as `{src_id, dst_id}` pairs -- what
    # `Burl::LinksGraph` reads instead of one `#links_out` per note
    # (ADR-0030, ticket #274). Ordered so that anything built from the
    # list is deterministic.
    def ref_links : Array({Int64, Int64})
      pairs = [] of {Int64, Int64}
      @db.query("SELECT src_id, dst_id FROM links WHERE kind = 'ref' ORDER BY src_id, dst_id") do |rs|
        rs.each { pairs << {rs.read(Int64), rs.read(Int64)} }
      end
      pairs
    end

    # --- D7: wikilinks (ticket #1) --------------------------------------
    #
    # `links` rows of kind `ref` are *derived* from note bodies: the
    # body text is the source of truth and this table is the index over
    # it, rebuilt from the text every time either side of the
    # relationship changes. Nothing here is a second place a user can
    # edit a link.
    #
    # Two directions have to stay true, and they are triggered by
    # different events:
    #
    #   - a note's body changed -> re-extract *its* links
    #     (`#sync_links!`, from `#set_body`/`#create`/`#restore`)
    #   - a title appeared or changed -> re-extract everyone who might
    #     have been writing `[[that title]]` and getting nothing
    #     (`#resync_referrers!`, from `#create`/`#rename`/`#restore`)
    #
    # Without the second, `[[Ideas]]` typed before a note called *Ideas*
    # exists would stay dangling forever even after the note was
    # created, which is the exact order people actually write in --
    # mention it, then make it.
    #
    # Ticket #43 gave the second direction one extra action rather than a
    # third trigger: the moment a title resolves is also the moment the
    # answer can be written down, so `#resync_referrers!` binds a stable
    # id into the referring text (`#bind_link_ids!`) before it
    # reconciles the edges. Nothing binds on `#set_body`, deliberately --
    # that path runs on every autosave flush, against text a person has
    # a caret in, and rewriting the row underneath a live editor would
    # be churn at best: the editor would flush its own unbound copy back
    # on the next keystroke. Links authored while the target already
    # exists are #41's picker's job; links authored before it are this
    # one's.
    #
    # Deletion needs neither: `links.dst_id`/`src_id` are both
    # `ON DELETE CASCADE`, so removing a note removes every edge
    # touching it. The referring *text* stays as it was, which is right
    # -- it becomes a dangling link, the same thing it was before the
    # target existed.

    # Reconciles `id`'s outgoing `ref` links against what its body says.
    #
    # Diffed in Crystal (read the current set, compare, write only the
    # difference) rather than "delete all, insert all": `links` carries a
    # `created_at` this would otherwise reset on every autosave, and an
    # unchanged body -- the overwhelmingly common case, since this runs
    # on every body flush -- does no writes at all and takes no
    # transaction.
    #
    # Self-links are dropped rather than rejected: `[[This note]]` in the
    # note called *This note* is a perfectly ordinary thing to type, and
    # schema.sql's `CHECK (src_id <> dst_id)` would turn it into an
    # exception out of an autosave.
    #
    # Then the notes *embedding* a line of this one are reconciled too
    # (`#resync_embedders!`), because an embed's edge depends on where its
    # line is as well as on its own text.
    def sync_links!(id : Int64, body : String) : Nil
      reconcile_links!(id, body)
      resync_embedders!(id)
      # The recipes that read a table of this note, after the write that
      # changed it (RL9b).
      @tables_to_resync << id
      resync_tables! if @publishing_depth.zero?
    end

    # `#sync_links!`'s first half: this note's own edges, and nobody
    # else's. Split out so `#resync_embedders!` can reconcile a referrer
    # without that in turn re-syncing *its* embedders -- two notes
    # embedding each other would otherwise recurse until the stack ran
    # out.
    #
    # **Every row is `ref` and there is one per `{src, dst}` pair,
    # however many lines of `dst` this body embeds** (plan note 188,
    # slice 2). ADR-0016 warns that block-granular links need `DISTINCT`
    # on `#backlinks`/`#links_out`; that warning is about `links` gaining
    # a block column, which this slice does not add. `wanted` is a set of
    # *note* ids, and the table's `PRIMARY KEY (src_id, dst_id, kind)`
    # would refuse a second row anyway, so an embed of two lines of one
    # note beside a plain `[[link]]` to it is still one row, and the two
    # queries stay without `DISTINCT`. A block column would change that,
    # and `notes_links_spec`'s "lists a note once" example is the guard.
    private def reconcile_links!(id : Int64, body : String) : Nil
      wanted = Set(Int64).new
      # `.distinct`, not `.extract`: one `#resolve_ref` per *link* rather
      # than per occurrence, distinct by the note a link names rather
      # than by the text it reads as. After ticket #43 two links reading
      # the same can point at different notes and two reading
      # differently (a stale text half beside a fresh one) can point at
      # the same, so the text half is the wrong key in both directions.
      # That rule used to be written out here, and again in the context
      # pane's dangling column; ticket #58 moved it into `WikiLinks`,
      # which is the only place that can state it once.
      WikiLinks.distinct(body).each do |ref|
        dst = ref.transclude ? resolve_embed(ref) : resolve_ref(ref)
        wanted << dst if dst && dst != id
      end

      current = Set(Int64).new
      @db.query("SELECT dst_id FROM links WHERE src_id = :id AND kind = 'ref'", id) do |rs|
        rs.each { current << rs.read(Int64) }
      end
      return if current == wanted

      # One write transaction, and every statement through the yielded
      # connection -- `@db` would check out a *second* pooled connection,
      # which would not join this transaction and, for a
      # `Database.in_memory` (pool pinned to one connection), would not
      # succeed at all. Same constraint `Attachments#add_chunked`
      # documents.
      WriteTransaction.open(@db) do |conn|
        (current - wanted).each do |dst|
          conn.exec "DELETE FROM links WHERE src_id = :src AND dst_id = :dst AND kind = 'ref'", id, dst
        end
        (wanted - current).each do |dst|
          conn.exec "INSERT INTO links (src_id, dst_id, kind) VALUES (:src, :dst, 'ref')", id, dst
        end
      end
    end

    # Re-reconciles every note with a `ref` edge to `id` whose body holds
    # an embed, after `id`'s body was written.
    #
    # An embed's edge is derived from two notes: the host's text names a
    # line, and the line's *note* is the edge's `dst`. A write to the
    # source that deletes that line -- or re-mints it, as an opaque
    # `#set_body` does to every changed line -- leaves the host's body
    # untouched, so without this the host kept an edge to a note it no
    # longer embeds anything of: the source's BACKLINKS listed the host
    # and the host's LINKS OUT said both `S` and `S (line missing)`.
    #
    # Only notes already holding an edge to `id`, and only those whose
    # body contains `![[` at all: an indexed read of `links_dst_id_kind_idx`
    # and an `instr` over a handful of bodies, so the ordinary autosave
    # of a note nobody embeds pays one empty query.
    #
    # **What this does not cover:** the opposite direction. A line id that
    # *reappears* in `id` gives a host that has no edge to `id` yet, so it
    # is not in this query. That case is `#resync_id_referrers!`'s (#576),
    # reached only for ids that actually came back -- a restored note's,
    # or ones `Blocks#reconcile` reports as re-supplied -- because finding
    # it here would mean scanning every body for every new line id on
    # every autosave.
    private def resync_embedders!(id : Int64) : Nil
      embedders = [] of {Int64, String}
      @db.query(<<-SQL, id) do |rs|
        SELECT n.id, n.body
        FROM links l
        JOIN notes n ON n.id = l.src_id
        WHERE l.dst_id = :id AND l.kind = 'ref' AND instr(n.body, '![[') > 0
        SQL
        rs.each { embedders << {rs.read(Int64), rs.read(String)} }
      end
      embedders.each { |(src, body)| reconcile_links!(src, body) }
    end

    # Re-reconciles every note whose body binds `stable_id` -- the note's
    # own id, or one of `blocks`' line ids -- after the note has come back
    # (#576, plan 188 R2).
    #
    # `#resync_referrers!` finds referrers by TITLE, which is right for a
    # link that resolves by title and blind to one bound by id whose text
    # half differs: `[[Second root note::<id>]]` after a rename, and every
    # embed, `![[Title::<line id>]]`, whose title half is never refreshed.
    # The delete's `ON DELETE CASCADE` removed that link's edge, so after
    # the undo the host drew a live link with no row behind it -- empty
    # LINKS OUT, missing BACKLINKS -- until its own next write or a drain
    # (measured on 58776670, plan 188's backlog).
    #
    # The line ids come from `blocks`, the rows the restore just wrote, and
    # not from a read: those are exactly the ids that came back, and a
    # restore with no blocks minted fresh ids that nothing can already
    # embed. A scan of every body holding a bound link (`::`), parsed and
    # matched against a set: a restore is an undo, not an autosave, and at
    # desktop scale this is the same order of work as the title scan above.
    private def resync_id_referrers!(id : Int64, stable_id : String,
                                     blocks : Array(Blocks::Block)?) : Nil
      ids = Set{stable_id}
      blocks.try &.each { |block| ids << block.stable_id }
      resync_id_referrers!(id, ids)
    end

    # The scan itself: every other note whose body binds one of `ids`.
    #
    # Also #576's second trigger: a line that comes back with its OLD id
    # into a note that was never deleted. **The editor's own Ctrl+Z does
    # this**: `TextEditor`'s undo snapshot carries line ids, so deleting a
    # line, letting it autosave and pressing Ctrl+Z hands
    # `#set_body_lines` the deleted line's id again (measured with real
    # keys on lane-576's binary: the block gone after the first autosave,
    # back under the same id after the second). The line returns wearing
    # that id while a host embedding it stayed edgeless --
    # `#resync_embedders!` only reaches hosts that already have an edge.
    # (The MCP's `lines` write refuses a stable id the note does not have,
    # so it is not a way in.) Those two writers scan only the ids
    # `Blocks#reconcile` reports as re-supplied (named by the caller,
    # absent from the note), so an ordinary autosave never reaches this.
    #
    # **Narrowed in SQL for a few ids**, because an undo is ordinary
    # editing and the scan's cost is every body holding any bound link:
    # 550-650 ms on a 3,000-note file when it parsed them all, against
    # one `instr` per id for SQLite to answer. A restore of a long note
    # brings back many ids at once, and one `instr` term per id over every
    # body would cost more than the broad filter, so past
    # `ID_SCAN_TERMS` it falls back to `'::'` and parses.
    ID_SCAN_TERMS = 16

    private def resync_id_referrers!(id : Int64, ids : Set(String)) : Nil
      hosts = [] of {Int64, String}
      if ids.size <= ID_SCAN_TERMS
        terms = Array.new(ids.size, "instr(body, ?) > 0").join(" OR ")
        args = [id.as(DB::Any)] + ids.map(&.as(DB::Any))
        @db.query("SELECT id, body FROM notes WHERE id != ? AND (#{terms})", args: args) do |rs|
          rs.each { hosts << {rs.read(Int64), rs.read(String)} }
        end
      else
        @db.query("SELECT id, body FROM notes WHERE id != :id AND instr(body, '::') > 0", id) do |rs|
          rs.each { hosts << {rs.read(Int64), rs.read(String)} }
        end
      end
      hosts.each do |(host, body)|
        next unless WikiLinks.extract(body).any? { |ref| (bound = ref.id) && ids.includes?(bound) }
        reconcile_links!(host, body)
      end
    end

    # Re-extracts the links of every note whose body mentions `[[title`,
    # so a title that just came into existence (or just changed) starts
    # resolving links that were dangling.
    #
    # A `LIKE` scan over `body` with no index behind it, deliberately:
    # the alternative is a table of unresolved link *text* kept in sync
    # alongside the resolved edges, i.e. a second derived structure with
    # its own staleness bugs, to speed up an operation that happens when
    # a human creates or renames a note. At single-user desktop scale
    # this is a scan of a few hundred short rows.
    #
    # Matches on `[[` plus the title rather than the title alone so that
    # renaming a note called `a` does not re-sync every note containing
    # the letter a.
    def resync_referrers!(title : String) : Nil
      # Bind first, then reconcile the edges from whatever the body says
      # afterwards -- one pass, and `#sync_links!` never sees a body the
      # row no longer holds.
      each_referrer(title) do |id, body|
        bound = bind_link_ids!(id, body)
        sync_links!(id, bound || body)
      end
    end

    # Every note whose body mentions `[[title`, with its body -- the scan
    # `#resync_referrers!` and `#bind_referrers!` share.
    #
    # Buffered before the block runs a single query of its own, because
    # the block writes: reading a cursor while writing through the same
    # pool is the shape of problem that works until it does not.
    private def each_referrer(title : String, & : Int64, String ->) : Nil
      return if title.strip.empty?
      pattern = "%#{WikiLinks::OPEN}#{escape_like(title)}%"
      candidates = [] of {Int64, String}
      # `\\`, not `\` -- Crystal heredocs process escapes, see
      # `#search_like` for the full story on that one.
      @db.query(<<-SQL, pattern) do |rs|
        SELECT id, body FROM notes WHERE body LIKE :pattern ESCAPE '\\'
        SQL
        rs.each { candidates << {rs.read(Int64), rs.read(String)} }
      end
      candidates.each { |(id, body)| yield id, body }
    end

    # --- ticket #43: binding a stable id into the text -------------------

    # Binds every note that mentions `[[title`, while `title` still
    # resolves.
    #
    # The mirror of `#resync_referrers!`, and it fires at the mirror
    # moment: that one runs *after* a title starts existing, this one
    # runs *before* one stops. Both are the same act -- "the answer is
    # knowable now, write it down" -- and rename is the only event where
    # "now" is before rather than after.
    #
    # Without this, the ticket's headline case is the one it misses. A
    # link typed at a note that already existed never went through
    # `#resync_referrers!` (nothing resolved late; it resolved
    # immediately), so it is still unbound when a rename comes along --
    # which is exactly the link the rename breaks, and by then the old
    # title names nothing and no later pass can tell what it meant.
    def bind_referrers!(title : String) : Nil
      each_referrer(title) { |id, body| bind_link_ids!(id, body) }
    end

    # What a drain's rebind needs from before the drain (BUG
    # DRAINRENAMELINKS, plan 280; Paul, 2026-10-31: "Rebind, like a local
    # rename"): the notes that link one of `titles`, each with its lines as
    # they are now, and what every unbound link in them resolves to now, by
    # `LinkIdentity.resolution_key`. Taken before the drain applies
    # anything, because a local rename binds while every title still names
    # what it named; after the drain a swapped title, or one the renamed
    # note now shares, resolves to another note.
    record RenameReferrers,
      lines : Hash(Int64, Set({String, String})),
      resolved : Hash(String, String?),
      by_title : Hash(String, Array(Int64))

    def rename_referrers(titles : Enumerable(String)) : RenameReferrers
      lines = {} of Int64 => Set({String, String})
      resolved = {} of String => String?
      by_title = {} of String => Array(Int64)
      titles.each do |title|
        ids = by_title[title] = [] of Int64
        each_referrer(title) do |id, body|
          ids << id
          next if lines.has_key?(id)
          lines[id] = blocks.of(id).map { |line| {line.stable_id, line.text} }.to_set
          WikiLinks.extract(body).each do |ref|
            next if ref.bound?
            key = LinkIdentity.resolution_key(ref.target)
            resolved[key] = resolve_title_stable_id(ref.target) unless resolved.has_key?(key)
          end
        end
      end
      RenameReferrers.new(lines, resolved, by_title)
    end

    # `#bind_referrers!` for renames that have already landed: a drain
    # that took the copy's title for each of `titles` (the old titles).
    # Each referrer is bound once, every link to what it named before the
    # drain (`#rename_referrers`), so the body comes out as renames made
    # at home before the drain would have left it; a title home had no
    # note for then resolves as it does now.
    #
    # Only lines the drain left as home had them are bound, same stable
    # id and same text (burl-coordinator, 2026-11-01). A line the copy
    # wrote, in a note home had or one the copy made, is the copy's to
    # bind: one it wrote before its own rename arrives already bound, and
    # one it wrote after names a title the copy no longer had, so binding
    # it here would change what the copy meant.
    def bind_after_drain!(referrers : RenameReferrers, titles : Enumerable(String)) : Nil
      titles.flat_map { |title| referrers.by_title[title]? || [] of Int64 }.uniq!.each do |id|
        kept = referrers.lines[id]? || next
        body = @db.query_one?("SELECT body FROM notes WHERE id = :id", id, as: String) || next
        # Each line's first character in `body`, which is the lines joined
        # by newlines, and whether the drain left it as home had it.
        starts = [] of Int32
        unchanged = [] of Bool
        at = 0
        blocks.of(id).each do |line|
          starts << at
          unchanged << kept.includes?({line.stable_id, line.text})
          at += line.text.size + 1
        end
        bind_link_ids!(id, body) do |ref|
          line = (starts.bsearch_index { |start| start > ref.start } || starts.size) - 1
          next nil unless unchanged[line]?
          referrers.resolved[LinkIdentity.resolution_key(ref.target)]? || resolve_title_stable_id(ref.target)
        end
      end
    end

    # Writes `::<stable_id>` into every unbound `[[link]]` in `id`'s body
    # whose target title resolves, returning the rewritten body or nil
    # when nothing changed.
    #
    # ## Why this is not the body rewrite `#rename` refuses to do
    #
    # `#rename` is explicit that it is "notably *not* a rewrite of
    # anyone's body text", and this is called from the same three events
    # rename's own `#resync_referrers!` is. The rule has not been
    # dropped; it has been read for what it protects. **Injection adds
    # the invisible half of a link and never changes a visible
    # character.** Every character a reader can see -- including the
    # spaces inside `[[ Ideas ]]` -- is in the same order afterwards, and
    # the only difference is a machine-readable suffix that nothing
    # displays (ticket #42 hides it on screen; `WikiLinks::Ref#display`
    # has never included it). The prohibition was against silently
    # editing what somebody's prose *says*, and that survives intact.
    #
    # The converse holds too, and is why there is no "refresh the stale
    # text half" pass here: a link whose text no longer matches its
    # target's title still works, so rewriting it would buy nothing and
    # would cost exactly the thing above -- it would change characters a
    # reader can see. ADR-0016 part 2 calls that refresh cosmetic and
    # optional; this is the argument for leaving it out entirely.
    #
    # ## Why it is safe to run from anywhere, and idempotent
    #
    # Already-bound links are skipped by the scanner, so a second pass
    # over the same body inserts nothing, returns nil and writes nothing
    # at all. That is what keeps this out of a change set: every device
    # resolves the same title to the same *stable* id independently and
    # lands on identical bytes, so ADR-0016's sync never has to carry the
    # rewrite (ticket #39). It converges by agreeing, not by exchanging.
    #
    # ## Two side effects that are deliberate
    #
    # `rich_spans` is shifted, because those are character offsets into
    # the body this just made longer -- see `Burl::RichSpans` for why
    # that arithmetic had to be re-implemented in the backend rather than
    # calling `Burl::UI::RichText.shift`.
    #
    # `updated_at` is put *back*, in a second UPDATE that the
    # `notes_set_updated_at` trigger deliberately does not watch. An
    # invisible rewrite should not make a dozen notes report themselves
    # as just-modified because somebody renamed one unrelated note; the
    # timestamp is presentation, and this changed nothing presentable.
    # (It is outside the content hash either way -- ADR-0016 part 5
    # excludes wall-clock time so two devices cannot diverge on nothing.)
    def bind_link_ids!(id : Int64, body : String) : String?
      bind_link_ids!(id, body) { |ref| resolve_title_stable_id(ref.target) }
    end

    # The same write, with the stable id each link is bound to (or nil to
    # leave it unbound) answered by the block: a drain's rebind answers
    # from home's titles before the drain (`#bind_after_drain!`).
    def bind_link_ids!(id : Int64, body : String, & : WikiLinks::Ref -> String?) : String?
      bound, insertions = WikiLinks.bind(body) { |ref| yield ref }
      return nil if insertions.empty?
      # An archived referrer, or one in Deleted, keeps its text (plan 285,
      # a rename binding into one was measured writing it): its link stays
      # unbound, and its edges are still reconciled by the caller's `#sync_links!`.
      return nil if skips_archived?(id)
      # So does a code note (plan 285, BUG CODEBIND): its `[[...]]` is as
      # often the language's own syntax as a link -- TOML's `[[bin]]`, bash's
      # `[[ -f x ]]` -- and binding wrote `[[bin::<id>]]` into a Cargo.toml
      # the moment a note was titled "bin". Its links still resolve by title
      # and its edges are still reconciled; what it gives up is a real link
      # in code following its target's rename.
      return nil if code_note?(id)

      row = @db.query_one?("SELECT rich_spans, updated_at FROM notes WHERE id = :id", id) do |rs|
        {rs.read(String?), rs.read(String)}
      end
      return nil unless row
      spans, updated_at = row

      # ## Through blocks, and **in place** (ticket #40)
      #
      # This is the one write path in the codebase that rewrites a note
      # other than the one being edited, so it is also the one most worth
      # spelling out after `notes.body` stopped being written directly.
      #
      # `#rewrite_texts`, not `Blocks#replace_all`, and the difference is
      # the argument above rather than an optimisation. Binding is
      # *invisible* and *convergent*: it changes no character a reader can
      # see, it inserts no newline, and every device performs it
      # independently and lands on identical bytes, which is exactly why
      # ADR-0016 never has to carry the rewrite in a change set. Send it
      # through `#replace_all` and the lines it touched would come back
      # with new block ids -- different ones on each device -- and a
      # rewrite designed to need no sync would become the thing two
      # devices disagree about.
      #
      # The line count cannot change, and that is structural rather than
      # hoped for: `WikiLinks.extract` stops scanning at a newline, so a
      # link never spans one and an inserted `::<id>` lands strictly
      # inside the line it was found on. `#rewrite_texts` raises if that
      # is ever untrue rather than quietly re-blocking the note.
      #
      # One write transaction and every statement through the yielded
      # connection, for the reason `#sync_links!` documents just above.
      # The `rich_spans` write below is *inside* the window on purpose,
      # and it is the one site where the boundary genuinely matters:
      # `rich_spans` is covered by `Merkle.serialize_note`, so it is
      # hashed state changing after the blocks and before the `touch!`.
      # Closing the window earlier and hashing there would record the
      # note without its shifted spans; closing it here keeps the single
      # `touch!` below as the one that sees everything.
      # This note's *body* just changed, so its hash has to follow -- and
      # the rehash belongs here rather than in the two callers because
      # this is the only place the write happens. It is `#publishing`'s
      # since #412, which puts it in the same window as the rows.
      #
      # Worth stating plainly, because it is the one write path in the
      # codebase that mutates a note other than the one being edited:
      # every other rehash sits in a mutation method next to the row it
      # changes, and binding rewrites *referring* notes. #43 and #45 were
      # built in parallel and each was correct alone; the gap existed
      # only where they met, and it was silent, since nothing compares a
      # hash until a second device does. `merge_intersection_spec.cr` is
      # the guard.
      #
      # It is also the site #412's ticket does not name, and the reason
      # to count rather than trust a list: a read of a *referring* note
      # landed in the same window as a read of an edited one, and nothing
      # about "four body mutators" would have found it.
      shifted = RichSpans.shift(spans, insertions)
      before_blocks = @bindings_sink ? @blocks.of(id) : nil
      publishing(id) do
        # A referrer with a body and NO blocks rows (plan 280, H2) gets the
        # blocks that spell its bound body, with fresh ids, instead of the
        # in-place rewrite -- which refuses any rewrite whose line count
        # differs from the rows it finds, so a rename crashed on such a
        # note with `has 0 blocks, not M`. No write path here makes that
        # state (measured: 0 of 304 notes in a real notebook, with a
        # positive control), but a hand-restored file can be in it, and
        # `BodyBlocks.load` already tolerates it on the same terms: the
        # note repairs itself on its first write. This is that write.
        #
        # Asked inside the window, so the answer and the write see the
        # same rows. A note WITH blocks keeps `#rewrite_texts`, and its
        # refusal of a real line-count change is untouched.
        #
        # The undo record below records these fresh blocks too (plan 280,
        # lane-h2b), so `#unbind!` reverts this note exactly as it reverts
        # one that had blocks. It used to record `lines = []` here, and an
        # undo then depended on what ELSE the note linked: a rename binds
        # in two passes (old title, new title), the first pass gave the
        # note its blocks and recorded nothing, the second found them and
        # recorded its own lines -- so the undo reverted half the note
        # (burl-ff's h3). Those fresh ids are not "resupplied" ones
        # (lane-576): the note had no ids for anything to bind to.
        if @blocks.of(id).empty?
          @blocks.replace_all(id, bound)
        else
          @blocks.rewrite_texts(id, Blocks.split(bound))
        end
        WriteTransaction.open(@db) do |conn|
          conn.exec "UPDATE notes SET rich_spans = :spans WHERE id = :id", shifted, id
          conn.exec "UPDATE notes SET updated_at = :updated_at WHERE id = :id", updated_at, id
        end
      end
      if (sink = @bindings_sink) && before_blocks
        after = Blocks.split(bound)
        lines = if before_blocks.empty?
                  # No blocks before the write: the "before" of each line is
                  # the text this call was asked to bind, and its id is the
                  # fresh block `#replace_all` just gave it. Binding inserts
                  # ids inside lines and never changes how many there are;
                  # if that ever stopped being true the record is left
                  # empty rather than paired line-for-line wrongly.
                  before = Blocks.split(body)
                  fresh = @blocks.of(id)
                  if before.size == after.size && fresh.size == after.size
                    fresh.each_with_index.compact_map do |(block, i)|
                      {block.stable_id, before[i], after[i]} unless before[i] == after[i]
                    end.to_a
                  else
                    [] of {String, String, String}
                  end
                else
                  before_blocks.each_with_index.compact_map do |(block, i)|
                    {block.stable_id, block.text, after[i]} unless block.text == after[i]
                  end.to_a
                end
        sink << Binding.new(id, spans, shifted, lines)
      end
      bound
    end

    # --- plan 188 R1: an undo reverses the bindings a title wrote ---------
    #
    # `#bind_link_ids!` is the one write into a note other than the one
    # being changed, and an operation that makes a title start existing
    # (`#create`, `#rename`, `#restore`, through `#resync_referrers!`)
    # binds every waiting `[[Title]]` to it. The editor's undo of that
    # operation used to put the note back and leave those bindings: a
    # rename undone left `[[Ghost::<X>]]` live and opening X, and a create
    # undone left `[[Ghost::<dead id>]]` that no later Ghost could ever
    # answer (measured on 58776670, plan 188's backlog). So an operation
    # that can be undone records what it bound, and its undo hands the
    # record to `#unbind!`.

    # One note a binding pass rewrote: its rich spans before and after the
    # shift, and each line it changed, as {block stable_id, before, after}.
    record Binding, note_id : Int64, spans_before : String?, spans_after : String?,
      lines : Array({String, String, String})

    # Where `#bind_link_ids!` reports while a `#recording_bindings` block
    # runs; nil otherwise, which is every caller but the editor's undo.
    @bindings_sink : Array(Binding)? = nil

    # Runs the block and returns its value with every binding
    # `#bind_link_ids!` wrote during it, in order. Nests: an inner
    # recording sees only its own.
    def recording_bindings(& : -> T) : {T, Array(Binding)} forall T
      outer = @bindings_sink
      sink = [] of Binding
      @bindings_sink = sink
      begin
        result = yield
      ensure
        @bindings_sink = outer
      end
      {result, sink}
    end

    # Puts back what `bindings` wrote, newest first, **only where nothing
    # has moved since**: a line is reverted only if it still reads what
    # the binding wrote, and the note's rich spans are still the shifted
    # ones. A line somebody edited after the rename is theirs and is left
    # as it is. The edges follow the text, through `#sync_links!`.
    #
    # **Per line where the note has no spans, all or nothing where it
    # has** (plan 188's backlog, coordinator 2026-10-06). A note with
    # rich spans is reverted whole or not at all: half a revert would
    # leave the spans' offsets describing text that is not there. A note
    # with none (markdown, plain, todotxt) has no offsets to keep
    # consistent, so its untouched bound lines revert even when another
    # line was edited, instead of staying bound to the note the undo took
    # away.
    #
    # The same in-place `#rewrite_texts` and the same `updated_at` rule as
    # the binding it reverses, for the reasons argued there: the line ids
    # survive, and nothing a reader can see changed.
    def unbind!(bindings : Array(Binding)) : Nil
      bindings.reverse_each do |binding|
        # Never bound into an archived note (`#bind_link_ids!`), so there
        # is nothing of this to take back out of one.
        next if skips_archived?(binding.note_id)
        current = @blocks.of(binding.note_id)
        texts = current.map(&.text)
        per_line = binding.spans_before.nil? && binding.spans_after.nil?
        reverted = 0
        # A local of its own name: ameba's ExcessiveAllocations reads
        # `.lines.each` as String#lines, whatever the receiver is.
        changes = binding.lines
        changes.each do |(stable_id, before, after)|
          next unless i = current.index { |block| block.stable_id == stable_id }
          next unless texts[i] == after
          texts[i] = before
          reverted += 1
        end
        next if binding.lines.empty?
        next unless per_line ? reverted > 0 : reverted == binding.lines.size
        row = @db.query_one?("SELECT rich_spans, updated_at FROM notes WHERE id = :id", binding.note_id) do |rs|
          {rs.read(String?), rs.read(String)}
        end
        next unless row && row[0] == binding.spans_after
        updated_at = row[1]
        publishing(binding.note_id) do
          @blocks.rewrite_texts(binding.note_id, texts)
          WriteTransaction.open(@db) do |conn|
            conn.exec "UPDATE notes SET rich_spans = :spans WHERE id = :id", binding.spans_before, binding.note_id
            conn.exec "UPDATE notes SET updated_at = :updated_at WHERE id = :id", updated_at, binding.note_id
          end
        end
        sync_links!(binding.note_id, texts.join('\n'))
      end
    end

    # The note a `[[link]]` points at, or nil.
    #
    # **A bound link resolves by id and only by id.** There is no
    # fall-back to the text half, and that is the point of the feature:
    # the id is authoritative, so the link survives its target being
    # renamed, and a bound id that resolves to nothing here means the
    # target genuinely is not in this database -- deleted, or written on
    # another device that has not synced yet. Falling back to a title
    # match would turn "this link is dangling" into "this link now points
    # at whatever happens to be called that", which is exactly the
    # silent re-guess binding exists to remove. A dangling link keeps its
    # id, so restoring the target re-resolves it *exactly* rather than by
    # name.
    def resolve_ref(ref : WikiLinks::Ref) : Int64?
      if stable_id = ref.id
        resolve_stable_id(stable_id)
      else
        resolve_title(ref.target)
      end
    end

    # The note holding the line an embed (`![[Title::<line id>]]`) names,
    # or nil when that line is not in this database (plan note 188,
    # slice 2).
    #
    # Beside `#resolve_ref` rather than inside it, on purpose: that one
    # answers "which note does following this link go to", and its
    # callers are the follow paths -- Ctrl+Enter and a click on a link.
    # Following an embed is slice 3 of the plan, and goes to the *line*;
    # until then an embed follows nowhere, which `#resolve_ref` keeps
    # true by looking a line id up as a note and missing. The edge is the
    # only question this answers.
    def resolve_embed(ref : WikiLinks::Ref) : Int64?
      return nil unless ref.transclude && (line_id = ref.id)
      @blocks.note_id_of?(line_id)
    end

    # The handle these notes are read through, for a verb that works on
    # rows `Notes` does not own: `seen.clear_all`'s `note_seen` (REVIEW
    # 1522 S4).
    def session : Merkle::Session
      @db
    end

    # The note carrying `stable_id`, or nil. Indexed for free by the
    # column's own UNIQUE constraint.
    def resolve_stable_id(stable_id : String) : Int64?
      stored_id(stable_id) || waiting_queue.try(&.provisional_id(stable_id))
    end

    # The note a `[[target]]` names, or nil when nothing carries that
    # title.
    #
    # Case-insensitive, and ties broken by lowest id -- i.e. the oldest
    # note wins. Titles are not unique and nothing here wants them to be
    # (two notes called *Notes* under different parents is normal), so
    # resolution needs *a* rule; "the one that has been called this the
    # longest" is the least surprising one, and being deterministic is
    # what keeps a save from silently repointing a link because a query
    # came back in a different order.
    #
    # Since ticket #43 this is the *binding* mechanism rather than the
    # standing one: `#bind_link_ids!` asks this question once and writes
    # the answer into the text, after which the link resolves by id and
    # this tie-break is never re-run against it. A duplicate title that
    # used to be silently re-guessed on every save is now a choice made
    # once and recorded -- which also means the choice is visible in the
    # body text, where a person can see it and change it.
    def resolve_title(title : String) : Int64?
      resolve_title_row(title).try(&.[0]) || waiting_title(title)
    end

    # `#resolve_title`'s answer as a stable id rather than a rowid -- the
    # same lookup, one column over, rather than two round trips. A
    # separate method rather than a flag because the tie-break comment
    # above is the contract, and both callers depend on the two answers
    # naming the same note.
    private def resolve_title_stable_id(title : String) : String?
      resolve_title_row(title).try(&.[1])
    end

    # The one title lookup behind both resolvers, restructured for
    # ADR-0030 (ticket #274) so that resolution and virtual-id derivation
    # share a normalization *function* rather than two agreeing
    # implementations.
    #
    # `LinkIdentity.resolution_key` is the definition of "same target":
    # the candidates below are accepted or rejected by comparing keys in
    # Crystal, and `LinkIdentity.derived_stable_id` hashes the identical
    # key. The `COLLATE NOCASE` clause stays because it is what reaches
    # `notes_title_nocase_idx` -- `dangling_links_bench.cr` is the record
    # of why this lookup must stay indexed (it runs once per distinct
    # link on every autosave flush) -- and NOCASE equality *is* key
    # equality: both fold exactly ASCII `A-Z` and nothing else, which
    # `links_graph_spec.cr` pins from both sides. If they ever diverged,
    # the failure is a missed candidate here, never a wrong acceptance:
    # the judge is this method's `select`, not the index.
    private def resolve_title_row(title : String) : {Int64, String}?
      key = LinkIdentity.resolution_key(title)
      candidates = [] of {Int64, String, String}
      @db.query(<<-SQL, title) do |rs|
        SELECT id, stable_id, title FROM notes WHERE title = :title COLLATE NOCASE ORDER BY id
        SQL
        rs.each { candidates << {rs.read(Int64), rs.read(String), rs.read(String)} }
      end
      candidates.each do |(id, stable_id, candidate)|
        return {id, stable_id} if LinkIdentity.resolution_key(candidate) == key
      end
      nil
    end

    # `%`, `_` and the escape character itself, escaped for a `LIKE`
    # pattern -- a note titled `50%` is a legal title and a wildcard in
    # SQL.
    private def escape_like(text : String) : String
      text.gsub('\\', "\\\\").gsub("%", "\\%").gsub("_", "\\_")
    end

    # Notes tagged with the tag-note `id` (myBase: click a label, list its
    # contents).
    def tagged_with(id : Int64) : Array(Note)
      rows(<<-SQL, id)
        SELECT n.*
        FROM links l
        JOIN notes n ON n.id = l.src_id
        WHERE l.dst_id = :id AND l.kind = 'tag'
        ORDER BY n.title
        SQL
    end

    # `text` as an FTS5 query of plain words: every whitespace-separated
    # word must appear, and nothing in it is query syntax (BUG
    # SEARCHQUOTE, plan 409). Each word is quoted, with any quote inside
    # it doubled, so "zero-length" is a word rather than a column filter
    # and "AND" is a word rather than an operator.
    #
    # A trailing `*` stays outside the quotes, so `pelic*` is still a
    # prefix search. That is the one piece of syntax kept, because it is
    # what a person typing a partial word already had: before this, a bare
    # partial word matched nothing and a starred one matched as a prefix.
    # A word that is only stars is quoted whole -- an empty phrase, which
    # FTS5 ignores, where a bare `*` would be a syntax error.
    def self.fts_words(text : String) : String
      text.split.map { |word|
        stem = word.rstrip('*')
        quoted = %("#{(stem.empty? ? word : stem).gsub('"', %(""))}")
        stem.empty? || stem == word ? quoted : "#{quoted}*"
      }.join(' ')
    end

    # Find-as-you-type, ranked. FTS5's MATCH already parses quoted phrases
    # and its own NOT/AND/OR/NEAR operators; unlike Postgres's
    # websearch_to_tsquery it does not treat a leading "-" as exclusion on
    # its own -- rewrite a leading "-token" to "NOT token" in `query`
    # before calling this if that natural-query UX is wanted
    # (docs/design/0001-ui-overview.md SS3). Lower (more negative) rank is
    # a better match; title is weighted above body via bm25's arguments,
    # mirroring the old setweight('A')/setweight('B').
    def search(query : String, limit : Int32 = 20,
               include_archived : Bool = false) : Array(SearchHit)
      hits = [] of SearchHit
      @db.query(<<-SQL, query, limit) do |rs|
        SELECT n.id, n.title, bm25(notes_fts, 2.0, 1.0) AS rank, n.archived
        FROM notes_fts
        JOIN notes n ON n.id = notes_fts.rowid
        #{fts_where(include_archived)}
        -- Live results lead, archived ones follow: the grouping Paul
        -- asked for, produced by the query rather than re-sorted by
        -- every caller. Within each group the original order is
        -- untouched.
        ORDER BY archived, rank
        LIMIT :limit
        SQL
        rs.each { hits << SearchHit.new(rs.read(Int64), rs.read(String), rs.read(Float64), rs.read(Int64) != 0) }
      end
      hits
    end

    # Substring search over title/body -- the SQLite analogue of the old
    # `~*` regex flag when the caller wants plain substring matching
    # rather than a real pattern (SQLite's LIKE is ASCII case-insensitive
    # by default).
    def search_like(query : String, limit : Int32 = 20,
                    include_archived : Bool = false) : Array({Int64, String, Bool})
      results = [] of {Int64, String, Bool}
      # `\\`, not `\`: Crystal heredocs process escape sequences like a
      # double-quoted string, so a literal `'\'` here gets read as an
      # escaped quote and silently becomes `''` (empty) by the time
      # SQLite sees it -- found by running this, not by reading it (SQLite
      # then rejects `ESCAPE ''` outright, at least, rather than
      # miscompiling silently).
      @db.query(<<-SQL, query, limit) do |rs|
        SELECT id, title, archived
        FROM notes
        #{like_where(include_archived)}
        ORDER BY archived, title
        LIMIT :limit
        SQL
        rs.each { results << {rs.read(Int64), rs.read(String), rs.read(Int64) != 0} }
      end
      results
    end

    # The title-only half of `#search_like`, for the find UI's `tree`
    # scope (docs/design/mockups.html rev 2 SS4: three chips, `all` /
    # `.re` / `tree`, where `tree` means "match the outline, not the
    # prose").
    #
    # A second query rather than filtering `#search_like`'s results in
    # the caller, and the `LIMIT` is exactly why: `#search_like` caps at
    # `limit` rows *before* anything can look at them, ordered by title,
    # so a database whose first 20 alphabetical matches all matched on
    # `body` would hand the caller nothing to keep -- reporting "no
    # titles match" for a query that matches plenty of them. Filtering
    # after a limit is only ever correct when the limit is applied to
    # the same predicate the filter uses, and here it is not.
    #
    # Same `LIKE ... ESCAPE '\\'` shape as `#search_like` (see its own
    # note on why the backslash is doubled), and the same ASCII
    # case-insensitivity SQLite's LIKE gives for free.
    def search_titles_like(query : String, limit : Int32 = 20,
                           include_archived : Bool = false) : Array({Int64, String, Bool})
      results = [] of {Int64, String, Bool}
      @db.query(<<-SQL, query, limit) do |rs|
        SELECT id, title, archived
        FROM notes
        #{titles_like_where(include_archived)}
        ORDER BY archived, title
        LIMIT :limit
        SQL
        rs.each { results << {rs.read(Int64), rs.read(String), rs.read(Int64) != 0} }
      end
      results
    end

    # Real regex search, the direct analogue of Postgres's `~*`.
    # crystal-sqlite3 registers a `regexp` function (backed by Crystal's
    # own `Regex`) on every connection it opens, so `REGEXP` works with no
    # extra setup -- verified against the actual driver.
    def search_regexp(pattern : String, limit : Int32 = 20,
                      include_archived : Bool = false) : Array({Int64, String, Bool})
      results = [] of {Int64, String, Bool}
      @db.query(<<-SQL, pattern, limit) do |rs|
        SELECT id, title, archived
        FROM notes
        #{regexp_where(include_archived)}
        ORDER BY archived, title
        LIMIT :limit
        SQL
        rs.each { results << {rs.read(Int64), rs.read(String), rs.read(Int64) != 0} }
      end
      results
    end

    # `on` defaults to the pool and is passed a single connection by the
    # one caller that needs its reads to share a snapshot -- see
    # `#find_with_hash`.
    #
    # A rename waiting in the window's queue shows at once (slice 2b).
    private def rows(sql : String, *args, on : Merkle::Session = @db) : Array(Note)
      notes = [] of Note
      on.query(sql, *args) { |rs| rs.each { notes << Note.from_result_set(rs) } }
      with_waiting_changes(notes)
    end

    # Who this handle's writes are recorded as, or nil when it records
    # none. burl-mcp names a remark's author with it (plan 185 slice 5).
    def writer : Attribution::Writer?
      @writer
    end

    # Runs the block with this handle's writes recorded as `writer`'s. A
    # handle that records none still records none.
    def written_by(writer : Attribution::Writer, &)
      before = @writer
      @writer = writer if before
      yield
    ensure
      @writer = before
    end

    # A remark against one line (ADR-0052, plan 185). `Annotations`
    # holds the rule; these are the two verbs plan 185 named on `Notes`,
    # sharing this handle's `Merkle` so the remark and its rehash land in
    # one window.
    def annotate(note_id : Int64, line_stable_id : String, text : String,
                 author : String = DeviceId.current,
                 at : String? = nil) : Annotations::Annotation
      Annotations.new(@db, @merkle).annotate(note_id, line_stable_id, text, author, at)
    end

    def annotations(note_id : Int64, include_removed : Bool = false) : Array(Annotations::Annotation)
      Annotations.new(@db, @merkle).of(note_id, include_removed)
    end

    # ADR-0052's amendment: removing a remark travels, and undo revokes it.
    def remove_annotation(stable_id : String, at : String = Annotations.now) : Annotations::Annotation
      Annotations.new(@db, @merkle).remove(stable_id, at)
    end

    def restore_annotation(stable_id : String, at : String = Annotations.now) : Annotations::Annotation
      Annotations.new(@db, @merkle).restore(stable_id, at)
    end
  end
end

require "./notes_waiting"
require "./notes_queued_move"
require "./notes_table_resync"
