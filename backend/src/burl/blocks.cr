require "uuid"
require "db"
require "./sort_key"
require "./device_id"
require "./write_transaction"
require "./diff3"
require "./write_conflicts"

module Burl
  # A note's content as rows: ADR-0016 part 3, ticket #40.
  #
  # ## A block is a line
  #
  #     notes.body == blocks.map(&.text).join("\n")
  #
  # exactly, always, for every note and every `format`. `.split` and
  # `.join` below are the two halves of that identity and they are each
  # other's inverse on **every** string, including the awkward ones: a
  # trailing newline, a run of blank lines, a body that is nothing but one
  # empty line. A blank line is a block whose `text` is `""` -- an absence
  # would make the round trip lossy, and a lossy round trip in the
  # migration would silently reshape notes somebody already wrote.
  #
  # Line granularity rather than the ADR's "paragraph" is what makes this
  # affordable. `RaylibWidgets::TextEditor` already models its buffer as
  # `Array(String)` with "no element ever contains a newline", and every
  # mutation it has is a whole-line assign, `insert` or `delete_at`. So the
  # correspondence between a block and what the editor holds is
  # *structural*: the editor carries a parallel array of block ids through
  # the three operations it already performs, and nothing has to match
  # blocks across two versions of a buffer.
  #
  # ## What maintains `notes.body`
  #
  # Three triggers in schema.sql, not this class. Writing a block row from
  # stock `sqlite3` updates the note's body and reindexes `notes_fts`, and
  # that is deliberate -- ADR-0011's recovery ladder does not stop being
  # true because a table was added.
  #
  # The one thing this class does own is *when* that work happens.
  # `#deferring` suspends the materialisation for one note across a
  # multi-row write and does it once at the end, because the triggers are
  # FOR EACH ROW (SQLite has no statement-level trigger) and the
  # materialisation is a whole-note concatenation, so N rows written
  # naively is N concatenations. On a thousand-line note that is 1702 ms
  # against 6 ms -- see `backend/db/blocks_perf_bench.cr`, and
  # `blocks_deferred`'s comment in schema.sql for why an empty table is the
  # safe resting state.
  class Blocks
    class Error < Exception
    end

    # One row of `blocks`. `id` is a rowid and local to this database;
    # `stable_id` is the identity that travels.
    record Block,
      id : Int64,
      note_id : Int64,
      ordinal : String,
      text : String,
      rich_spans : String?,
      stable_id : String

    SELECT_BLOCK = "SELECT id, note_id, ordinal, text, rich_spans, stable_id FROM blocks"

    # **Every mutator below ends in a `@merkle.touch!`**, exactly as every
    # mutator in `Burl::Notes` does, and for the reason that class spells
    # out: a block's text and identity are inside its note's content hash
    # since `burl-note-v2`, so a block write that did not rehash would
    # leave the tree describing content the file no longer has -- and it
    # would be **silent**, since nothing compares a hash until a second
    # device exists. That is the exact shape of the bug #43 and #45
    # produced where they met, arriving through a write path neither of
    # them had.
    #
    # Spelled `#touch_or_defer!` since ticket #68, which changed who
    # answers rather than whether it is asked. A `Burl::Notes` method
    # that writes blocks *and* hashes afterwards wraps the write in
    # `#deferring_hash`, and the mutator's own rehash -- an entire second
    # `Merkle#recompute!` over every block of the note, thrown away by
    # the `touch!` that follows it -- is left to that caller.
    #
    # `Merkle#consistent?` recomputes the whole tree from the rows, and
    # `backend/spec/blocks_spec.cr` asks it after every method here.
    getter merkle : Merkle

    # `device_id` is a constructor parameter for the reason `Notes`' is:
    # a spec holding two `Blocks` over one database is the only way to
    # prove that two devices inserting into the same slot converge without
    # having two machines.
    #
    # `merkle` is a parameter so `Notes` can hand over the one it already
    # has rather than there being two views of one store; a `Blocks` built
    # on its own makes its own, which is what a spec and a benchmark want.
    def initialize(@db : Merkle::Session, @device_id : String = DeviceId.current,
                   merkle : Merkle? = nil)
      @merkle = merkle || Merkle.new(@db)
      @hash_deferred = Set(Int64).new
    end

    # Run `block` with every read and write of this handle on `conn`
    # (#412), the way `Merkle#on_connection` does for the store.
    #
    # The reason is the same one #347 had for the pin in
    # `Import.record_consumption_on_copy`: a caller holding a write
    # window needs its second write *inside* that window, and reaching
    # through the pool instead checks out a different connection and
    # asks it for the lock this one is already holding -- which blocks
    # for `BUSY_TIMEOUT_MS` and then raises "database is locked", naming
    # another program when the other program is this one.
    def on_connection(conn : DB::Connection, &)
      session = @db
      @db = conn
      begin
        yield
      ensure
        @db = session
      end
    end

    # ------------------------------------------------------------------
    # The round trip
    # ------------------------------------------------------------------

    # A body split into the lines that become blocks.
    #
    # `String#lines(chomp: true)` is deliberately *not* what this is:
    # that method drops the empty final element after a trailing newline,
    # which is exactly the information the round trip has to keep. Plain
    # `split('\n')` keeps it, and keeps `""` mapping to one empty block
    # rather than to none.
    def self.split(body : String) : Array(String)
      body.split('\n')
    end

    # The inverse. `.join(.split(body)) == body` for every `body`, which
    # `backend/spec/blocks_spec.cr` asserts over a table of the awkward
    # ones rather than over prose.
    def self.join(texts : Enumerable(String)) : String
      texts.join('\n')
    end

    # ------------------------------------------------------------------
    # Reading
    # ------------------------------------------------------------------

    # A note's blocks in ordinal order -- the order they concatenate in,
    # which is the order the materialising triggers use and the order the
    # Merkle serialisation hashes them in. All three are the same plain
    # `ORDER BY ordinal` and have to be.
    def of(note_id : Int64) : Array(Block)
      of(@db, note_id)
    end

    # The same question asked *on a given session*, which for a write
    # transaction's connection is the only way to get an answer that is
    # still true when the write lands (ticket #315). Reading through
    # `@db` from inside a transaction checks out a second connection,
    # which is a different snapshot and, for `Database.in_memory`, no
    # connection at all.
    def of(session : DB::Database | DB::Connection, note_id : Int64) : Array(Block)
      rows(session, "#{SELECT_BLOCK} WHERE note_id = :note_id ORDER BY ordinal", note_id)
    end

    def find(stable_id : String) : Block?
      rows("#{SELECT_BLOCK} WHERE stable_id = :stable_id", stable_id).first?
    end

    # The note's text, from the blocks rather than from `notes.body`. The
    # two must agree; `backend/spec/blocks_spec.cr` is what says so, and
    # this exists so that assertion has something to compare against that
    # never reads the materialised column.
    def text_of(note_id : Int64) : String
      Blocks.join(of(note_id).map(&.text))
    end

    def count(note_id : Int64) : Int64
      @db.scalar("SELECT COUNT(*) FROM blocks WHERE note_id = :note_id", note_id).as(Int64)
    end

    # ------------------------------------------------------------------
    # Writing
    # ------------------------------------------------------------------

    # A fresh `blocks.stable_id`: 32 lowercase hex, no dashes, from the
    # same generator `Notes.new_stable_id` uses. One representation
    # everywhere, for the reason that column's comment gives -- the value
    # ends up in a content hash and a dashed form would be a different
    # identifier for the same block.
    def self.new_stable_id : String
      UUID.v7.hexstring
    end

    # Replaces one block's text, keeping its identity. The single call the
    # editor makes on an ordinary keystroke flush, and the reason the API
    # exists at all: after wave 3b the editor knows which block changed
    # and says so, instead of handing back a whole buffer for `Notes` to
    # re-derive.
    def set_text(stable_id : String, text : String) : Nil
      note_id = WriteTransaction.open(@db) do |conn|
        id = note_id_of(conn, stable_id)
        conn.exec "UPDATE blocks SET text = :text WHERE stable_id = :stable_id", text, stable_id
        id
      end
      touch_or_defer!(note_id)
    end

    # Replaces one block's text *and* its formatting, in one window. The
    # resolver's call (#506): a span is an offset into the text beside
    # it, so on a block whose text is being replaced the two columns are
    # one value, and writing them as two transactions would publish a
    # moment -- and, if the second write never came, a file -- where the
    # old spans sit over the new words. That is the corruption the
    # second write exists to prevent, so it is not a second write.
    def set_text(stable_id : String, text : String, rich_spans : String?) : Nil
      note_id = WriteTransaction.open(@db) do |conn|
        id = note_id_of(conn, stable_id)
        conn.exec "UPDATE blocks SET text = :text, rich_spans = :rich_spans WHERE stable_id = :stable_id",
          text, rich_spans, stable_id
        id
      end
      touch_or_defer!(note_id)
    end

    def set_rich_spans(stable_id : String, json : String?) : Nil
      note_id = WriteTransaction.open(@db) do |conn|
        id = note_id_of(conn, stable_id)
        conn.exec "UPDATE blocks SET rich_spans = :json WHERE stable_id = :stable_id", json, stable_id
        id
      end
      touch_or_defer!(note_id)
    end

    # The note a block belongs to, raising rather than returning nil: a
    # caller naming a block that is not there has a bug, and the
    # alternative is a mutator that silently does nothing.
    def note_id_of(stable_id : String) : Int64
      note_id_of(@db, stable_id)
    end

    # On a given session, for the reason `#max_ordinal` gives one: a
    # mutator that reads this and then writes wants both on the write
    # transaction's own connection (ticket #317), not on a second
    # checkout that is not in the transaction and, for a
    # `Database.in_memory`, would not succeed at all.
    def note_id_of(session : DB::Database | DB::Connection, stable_id : String) : Int64
      note_id_of?(session, stable_id) || raise Error.new("no block #{stable_id}")
    end

    # The same question where a missing block is an answer rather than a
    # bug: an embed (`![[Title::<line id>]]`) names a line that can be
    # deleted or re-minted under it, and then it dangles (plan note 188).
    def note_id_of?(stable_id : String) : Int64?
      note_id_of?(@db, stable_id)
    end

    def note_id_of?(session : DB::Database | DB::Connection, stable_id : String) : Int64?
      session.query_one?("SELECT note_id FROM blocks WHERE stable_id = :stable_id", stable_id, as: Int64)
    end

    # Inserts a new block into `note_id` between two ordinals, either of
    # which may be nil for "at the start" / "at the end". Returns it.
    #
    # The ordinal comes from `Burl::SortKey` with this device's suffix, so
    # two devices inserting into the same gap while offline produce two
    # different keys, both inside the gap, in an order both compute the
    # same way -- the identical mechanism sibling order already uses.
    def insert(note_id : Int64, text : String = "",
               after : String? = nil, before : String? = nil,
               stable_id : String = Blocks.new_stable_id,
               rich_spans : String? = nil) : Block
      ordinal = SortKey.key_between(after, before, @device_id)
      WriteTransaction.open(@db) do |conn|
        conn.exec(<<-SQL, note_id, ordinal, text, rich_spans, stable_id)
          INSERT INTO blocks (note_id, ordinal, text, rich_spans, stable_id)
          VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
          SQL
      end
      touch_or_defer!(note_id)
      find(stable_id) || raise Error.new("block #{stable_id} vanished on insert")
    end

    # Appends a block after the note's current last one.
    #
    # **Two statements, not one transaction**, and that is a real
    # limitation rather than an oversight: the `MAX(ordinal)` this mints
    # from is read in autocommit, so a second writer appending to the
    # same note between the two produces the same key and one of the two
    # `INSERT`s dies on `UNIQUE (note_id, ordinal)`. Anything that can
    # meet a second writer wants `#append_paragraph` instead, which puts
    # the read and the insert inside one `BEGIN IMMEDIATE`. Nothing in
    # `backend/` or `ui/` calls this any more -- only specs do, and it
    # stays because it is the shortest way for one to add a block and
    # because `concurrency_spec.cr` uses its shape to reproduce the
    # collision this warning is about.
    def append(note_id : Int64, text : String = "",
               stable_id : String = Blocks.new_stable_id) : Block
      insert(note_id, text, after: max_ordinal(note_id), stable_id: stable_id)
    end

    # Adds `text` to the end of a note as its own paragraph, atomically
    # against every other writer (ticket #315).
    #
    # ## What "atomically" buys, and what it replaces
    #
    # `burl_note_append` used to be a whole-body rewrite: read
    # `notes.body`, concatenate, hand the result to `Notes#set_body`.
    # Two `burl-mcp` peers doing that to one note is three separate
    # races in a trench coat -- both read the same body, both mint the
    # same next `blocks.ordinal` from the same stale row set, and the
    # loser either dies on the UNIQUE constraint or silently overwrites
    # the winner's line. Measured against four peers and one note: 600
    # appends produced `UNIQUE constraint failed: blocks.note_id,
    # blocks.ordinal`, hundreds of `database is locked`, and a note that
    # had lost most of what was written to it.
    #
    # Appending *blocks* removes all three at once. Nothing above the
    # note's tail is rewritten, so nothing above it can be lost; the
    # ordinals are minted from a read taken under the same write lock
    # that inserts them, so no second writer can get between the two;
    # and two peers appending concurrently both keep their line, in
    # whatever order they committed. That is the honest meaning of
    # "safer than burl_note_set_body", which the tool's own description
    # had been claiming while rewriting the whole body.
    #
    # ## The blank line
    #
    # One blank line between what was there and what is being added, and
    # never a leading one on an empty note. Markdown treats a single
    # newline as a soft break inside the same paragraph, so appending a
    # new paragraph with one `\n` would silently glue it onto the last
    # sentence of the previous one. Trailing blank lines are absorbed
    # rather than added to, so appending twice cannot drift the gap wider
    # each time -- but **at least one block always survives**, which is
    # what makes this identical to the `body.rstrip('\n')` it replaces
    # rather than merely similar: `rstrip` on a body of nothing but
    # newlines leaves `""`, and `""` is one empty line, not none.
    #
    # Returns the stable ids minted for `text`'s own lines, in order, not
    # the separating blank: the only way a caller can name what *it*
    # appended when a peer may append the same text in the same moment.
    def append_paragraph(note_id : Int64, text : String) : Array(String)
      lines = Blocks.split(text)
      minted = [] of String
      deferring(note_id) do |conn|
        existing = of(conn, note_id)
        # A note whose body is `""` is exactly one empty block, and the
        # append replaces it outright: `"" + "\n\n" + text` would have
        # opened the note with two blank lines nobody asked for. A note
        # with *no* blocks is the same answer for a shape the round trip
        # does not produce but `#delete` can leave behind.
        if existing.size <= 1 && existing.all? { |block| block.text.empty? }
          existing.each { |block| conn.exec "DELETE FROM blocks WHERE id = :id", block.id }
          write = lines
          previous = nil.as(String?)
        else
          # One block always survives, which is what makes this the same
          # rule as `body.rstrip('\n')` rather than a stricter one.
          keep = existing.size
          while keep > 1 && existing[keep - 1].text.empty?
            keep -= 1
          end
          existing[keep..].each { |block| conn.exec "DELETE FROM blocks WHERE id = :id", block.id }
          write = [""] + lines
          previous = existing[keep - 1].ordinal.as(String?)
        end
        write.each do |line|
          previous = SortKey.key_between(previous, nil, @device_id)
          minted << insert_row(conn, note_id, previous.not_nil!, line)
        end
      end
      touch_or_defer!(note_id)
      minted.last(lines.size)
    end

    def delete(stable_id : String) : Nil
      note_id = WriteTransaction.open(@db) do |conn|
        id = note_id_of(conn, stable_id)
        conn.exec "DELETE FROM blocks WHERE stable_id = :stable_id", stable_id
        id
      end
      touch_or_defer!(note_id)
    end

    # Moves a block into the gap between two ordinals. A reorder is a new
    # ordinal and nothing else -- the row keeps its id, its stable id and
    # its text, which is the entire reason ordering is a fractional index
    # rather than a position column that would have to renumber its
    # neighbours.
    #
    # ## The write window here does not make the mint safe, and cannot
    #
    # #317 read this method as "`#replace_all` before #315 moved the read
    # inside the window", and it is worth writing down that it is not.
    # `#replace_all` reads the ordinals it mints from; this one is
    # *handed* them. `after` and `before` are strings the caller already
    # read, outside any lock, so no `BEGIN IMMEDIATE` opened in here can
    # cover that read -- two peers handed the same neighbours compute the
    # same `SortKey.key_between` (they share `BURL_DEVICE_ID` by design)
    # and the second `UPDATE` dies on `UNIQUE (note_id, ordinal)`.
    # Measured on this tree: two `#reorder` calls into one gap,
    # `UNIQUE constraint failed: blocks.note_id, blocks.ordinal`, with
    # the window in place.
    #
    # Closing that would mean taking block ids rather than ordinals and
    # resolving the neighbours in here, which is a different signature
    # and a different ticket. It is not urgent because this method has no
    # production caller at all -- `blocks_spec.cr` is the only thing that
    # calls it, and the editor's Alt+Up/Alt+Down reorder siblings through
    # `Notes#move`, not blocks through this.
    #
    # What the window *is* for is the other half of #317, which is real
    # here: a bare `@db.exec` that meets contention leaves a statement
    # active on the pooled connection, and every read that connection
    # serves afterwards comes out of one frozen snapshot with nothing
    # raising (#319). See `Burl::WriteTransaction`.
    def reorder(stable_id : String, after : String? = nil, before : String? = nil) : Nil
      ordinal = SortKey.key_between(after, before, @device_id)
      note_id = WriteTransaction.open(@db) do |conn|
        id = note_id_of(conn, stable_id)
        conn.exec "UPDATE blocks SET ordinal = :ordinal WHERE stable_id = :stable_id",
          ordinal, stable_id
        id
      end
      touch_or_defer!(note_id)
    end

    # The largest ordinal in a note, or nil for a note with no blocks --
    # `MAX` over a TEXT column is the maximum under BINARY collation,
    # which is the same order everything else here sorts by.
    def max_ordinal(note_id : Int64) : String?
      max_ordinal(@db, note_id)
    end

    # On a given session, for the reason `#of` gives: the ordinal this
    # answers with is only safe to mint from if it was read inside the
    # transaction that inserts (ticket #315).
    def max_ordinal(session : DB::Database | DB::Connection, note_id : Int64) : String?
      session.scalar("SELECT MAX(ordinal) FROM blocks WHERE note_id = :note_id", note_id).as(String?)
    end

    # ------------------------------------------------------------------
    # Bulk writes
    # ------------------------------------------------------------------

    # Suspends `note_id`'s body materialisation for the duration of the
    # block, then materialises once.
    #
    # Everything inside runs on **one** connection inside one
    # transaction. Both halves are load-bearing: `@db` would check out a
    # second pooled connection that is not in this transaction and, for a
    # `Database.in_memory` (pool pinned to one connection), would not
    # succeed at all -- the same constraint `Notes#sync_links!` documents
    # -- and the transaction is what makes the deferral row unable to
    # outlive the writes it covers. A crash mid-window rolls back the row
    # and the blocks together, so the resting state stays "no rows, every
    # write materialises".
    #
    # Reentrant only in the sense that it does not have to be: nothing
    # here nests, and `INSERT` (not `INSERT OR IGNORE`) is what would say
    # so loudly if that ever changed.
    #
    # `Burl::WriteTransaction` rather than `@db.transaction` since #315,
    # and that is not a refactor: crystal-db's `BEGIN` is `DEFERRED`, so
    # every read a caller does inside this window could be overtaken by
    # another writer before the matching write landed. See that module
    # for what that cost -- a `UNIQUE (note_id, ordinal)` violation on a
    # plain `burl_note_append`, and a `busy_timeout` that could not fire.
    def deferring(note_id : Int64, &) : Nil
      WriteTransaction.open(@db) do |conn|
        conn.exec "INSERT INTO blocks_deferred (note_id) VALUES (:note_id)", note_id
        begin
          yield conn
        ensure
          conn.exec "DELETE FROM blocks_deferred WHERE note_id = :note_id", note_id
        end
        materialise!(conn, note_id)
      end
    end

    # `#deferring`'s twin one layer up: suppress the per-mutator
    # `#touch!` for the length of a composite write and leave the caller
    # to hash once on the way out.
    #
    # `Burl::Notes` is the caller that needs it. `#set_body` is
    # `replace_all`, then `sync_links!`, then its own `touch!` -- so the
    # mutator's rehash is thrown away by the one that follows it, and
    # thrown away is not free. `Merkle#recompute!` re-reads every block
    # row of the note, SHA-256s each of them, re-sends all N block texts
    # to `store_leaves` and rebuilds the whole note object before
    # discovering nothing moved. `#touch!` walks up, so every ancestor
    # pays for the second pass too (ticket #68).
    #
    # This does **not** weaken the invariant at the top of this class.
    # Every mutator still asks to rehash; this is only what answers, and
    # the one answer it gives is "not yet, your caller will". A note left
    # unhashed is precisely the silent bug that invariant exists to
    # prevent, which is why the deferral is scoped to a block and
    # restored in an `ensure` rather than being a flag anyone can set.
    #
    # Per note id rather than one flag on this instance, and that is not
    # symmetry with `blocks_deferred` for its own sake. A single flag
    # would suppress the rehash of *every* note for as long as it was
    # held, so two fibers sharing one `Blocks` -- Crystal's DB layer can
    # yield on IO -- would let one composite write swallow an unrelated
    # note's `touch!` and leave it silently unhashed. Keyed by note, the
    # only hash a deferral can suppress is the one its own caller has
    # undertaken to discharge.
    #
    # No transaction of its own, deliberately, and that is the difference
    # from `#deferring` rather than an omission: the `touch!` being
    # deferred is the one `#replace_all` takes care to run *after* its
    # transaction, for the deadlock its comment spells out.
    def deferring_hash(note_id : Int64, &)
      fresh = !@hash_deferred.includes?(note_id)
      @hash_deferred << note_id
      begin
        yield
      rescue ex
        # The suppressed rehash still has to happen. `#replace_all`
        # commits its rows and only then touches -- deliberately, see its
        # own comment -- so on the way out of a failed write the rows are
        # already durable and the caller's trailing `touch!` is precisely
        # what the raise skips. Without this, deferring turns "the raise
        # cost you the links" into "the raise cost you the hash", which
        # is a worse trade and a silent one.
        #
        # The key comes off first, or the `touch!` below would be
        # suppressed by the very window it is unwinding.
        @hash_deferred.delete(note_id) if fresh
        begin
          @merkle.touch!(note_id) if fresh
        rescue
          # A recovery hash that cannot itself run leaves the tree
          # exactly where the pre-#68 code left it when `#replace_all`'s
          # own post-transaction `touch!` hit the same problem -- stale,
          # and repaired by `Merkle#rebuild!`. What it must never do is
          # replace the error the caller is actually trying to report:
          # the likeliest trigger here is a second writer holding the
          # database (`burl-mcp` is a supported one), and that would take
          # a legible "database is locked" and hand back whatever the
          # second failure looked like instead.
        end
        raise ex
      ensure
        # Idempotent by way of `Set#delete`, and still needed: the rescue
        # above only runs on the raising path.
        @hash_deferred.delete(note_id) if fresh
      end
    end

    # What every mutator in this class ends in: rehash now, unless a
    # `#deferring_hash` caller has undertaken to do it itself.
    private def touch_or_defer!(note_id : Int64) : Nil
      @merkle.touch!(note_id) unless @hash_deferred.includes?(note_id)
    end

    # The materialisation, spelled the same way the triggers spell it.
    # Called on the way out of `#deferring`, and available on its own as
    # the repair for a body somebody managed to desynchronise.
    def materialise!(session : DB::Database | DB::Connection, note_id : Int64) : Nil
      session.exec(<<-SQL, note_id)
        UPDATE notes
        SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                    FROM (SELECT text FROM blocks
                          WHERE note_id = :note_id ORDER BY ordinal) b)
        WHERE id = :note_id
        SQL
    end

    # The session-less form, which is the standalone repair rather than
    # `#deferring`'s exit -- so it opens its own window (#322). #317 read
    # "every `Blocks` mutator" as the twelve in its table and this was
    # not among them; `Burl::WriteAudit` is what found it, from a spec
    # that calls it directly.
    def materialise!(note_id : Int64) : Nil
      WriteTransaction.open(@db) { |conn| materialise!(conn, note_id) }
    end

    # ------------------------------------------------------------------
    # Proving it
    # ------------------------------------------------------------------

    # Every note whose `body` disagrees with its blocks — empty for a
    # database nothing has written behind the triggers' back.
    #
    # The direct analogue of `Merkle#stale_notes`, and needed for the same
    # reason at a different layer. Since `burl-note-v2` the content hash
    # covers the *blocks*, so a hand-edited `notes.body` no longer moves
    # it: `Merkle#consistent?` would say the tree is fine while the column
    # the whole application reads had quietly stopped agreeing with the
    # rows behind it. This is the question that catches that, and
    # `backend/spec/blocks_spec.cr` asks it after every mutation `Notes`
    # offers.
    #
    # One statement, phrased exactly the way the triggers phrase the
    # materialisation, so the two cannot drift into two different opinions
    # about what a body is.
    def desynchronised : Array(Int64)
      ids = [] of Int64
      @db.query(<<-SQL) do |rs|
        SELECT n.id FROM notes n
        WHERE n.body <> (SELECT COALESCE(group_concat(b.text, char(10)), '')
                         FROM (SELECT text FROM blocks
                               WHERE note_id = n.id ORDER BY ordinal) b)
        ORDER BY n.id
        SQL
        rs.each { ids << rs.read(Int64) }
      end
      ids
    end

    def consistent? : Bool
      desynchronised.empty?
    end

    # Gives `note_id` the blocks that spell `body`, replacing whatever it
    # has, and returns them.
    #
    # **Identity is preserved where the line at an index is textually
    # unchanged, and minted fresh otherwise.** See `Notes#set_body`, which
    # is the caller that matters and where the argument for that rule
    # lives.
    #
    # Writes only what differs, which is what keeps an ordinary autosave
    # -- one line changed in a note of any size -- to one `UPDATE`.
    #
    # That sentence, and the cost of the cases where it does not hold,
    # are asserted rather than claimed since ticket #306:
    # `backend/spec/counted_work_spec.cr` fixes the rows written and the
    # identities kept for a retype, a first-line deletion and an
    # insertion at the top, against both this method and `#reconcile`.
    # The millisecond figures quoted below are still a benchmark's, and
    # still nobody's gate -- see that spec's header for why a wall-clock
    # threshold would be the wrong gate on this machine.
    def replace_all(note_id : Int64, body : String) : Array(Block)
      wanted = Blocks.split(body)
      # Outside the write lock, and only to answer "is there anything to
      # do at all". A save that changes nothing -- the common autosave --
      # must not take the write lock away from a peer for the length of a
      # transaction it would then roll straight back. Being stale is
      # harmless here: it can only say "there is work", and the read that
      # decides *what* work happens below, inside the transaction.
      current = of(note_id)
      if current.size == wanted.size
        unchanged = true
        current.each_with_index { |block, i| unchanged = false if block.text != wanted[i] }
        return current if unchanged
      end

      deferring(note_id) do |conn|
        # Read again, on the transaction's own connection and under its
        # write lock (ticket #315). The ordinals minted at the bottom of
        # this block come from these rows, so a `current` fetched before
        # the lock was held is exactly how two peers ended up computing
        # the same `blocks.ordinal` and colliding on it.
        current = of(conn, note_id)
        keep = current.size < wanted.size ? current.size : wanted.size
        # A changed line becomes a different block **in the same slot**:
        # the row keeps its rowid and, more to the point, its `ordinal`,
        # and what changes is its text and its `stable_id`. That is the
        # identity rule -- to every peer and every hash this is a new
        # block, because `stable_id` is what a block *is* -- implemented
        # without touching the order at all.
        #
        # The alternative shapes were both worse, and measurably so. A
        # fresh ordinal sequence for the whole note means two `UPDATE`s
        # per line on every save (the column is half of a UNIQUE
        # constraint, so the old keys have to be parked out of the way
        # first), which took a one-line edit of a thousand-line note from
        # 9 ms to 21 ms. Delete-and-reinsert with a key generated between
        # the neighbours grows the key by a character on every edit at the
        # same index, so a line somebody keeps rewriting accumulates one
        # character per autosave flush, forever.
        keep.times do |i|
          next if current[i].text == wanted[i]
          # The re-mint is a change of identity, not a deletion, and
          # #338's marks have to follow it. A `write_conflicts` row is
          # anchored to a `stable_id` precisely so it can outlive lines
          # moving around it; leaving it pointing at the id this
          # statement is retiring would strand it on every whole-body
          # write, which is `burl_note_set_body` without a `base` --
          # every caller that predates #297.
          minted = Blocks.new_stable_id
          conn.exec "UPDATE blocks SET text = :text, stable_id = :stable_id WHERE id = :id",
            wanted[i], minted, current[i].id
          WriteConflicts.retarget!(conn, current[i].stable_id, minted)
        end

        trimmed = current[keep..]
        trimmed.each { |block| conn.exec "DELETE FROM blocks WHERE id = :id", block.id }
        # After the deletes, and only when there were any: a line that
        # has genuinely gone takes its unanswered marks out of the
        # pending set with it, and `#sweep!` is what records that in the
        # table rather than leaving rows no surface can reach.
        WriteConflicts.sweep!(conn) unless trimmed.empty?

        # Whatever the note grew by goes on the end, keys walked up from
        # the last surviving one with `SortKey.after` -- one character
        # each in the common case, which is what `SortKey.after`'s
        # scan-from-the-left exists to give.
        previous = keep.zero? ? nil : current[keep - 1].ordinal
        (keep...wanted.size).each do |i|
          previous = SortKey.key_between(previous, nil, @device_id)
          insert_row(conn, note_id, previous.not_nil!, wanted[i])
        end
      end
      # After the transaction, not inside it: `Merkle#touch!` opens its
      # own, and nesting one inside `#deferring`'s would put a second
      # pooled connection outside the transaction that is holding the
      # deferral row -- which for a `Database.in_memory` (pool pinned to
      # one connection) does not merely misbehave, it deadlocks.
      touch_or_defer!(note_id)
      of(note_id)
    end

    # Reconciles a note's blocks against a buffer that already **knows
    # which block each of its lines is** -- ticket #46, and the reason
    # `#set_text`'s comment says "after wave 3b the editor knows which
    # block changed and says so".
    #
    # `lines` is the editor's whole buffer as `{stable_id?, text}` in line
    # order: an id the owner was handed by a previous call, or `nil` for a
    # line that has never been stored. The return is one stable id per
    # line, in the same order, which the owner writes back into its
    # buffer.
    #
    # ## Why this is not `#replace_all` with extra steps
    #
    # `#replace_all` has to *guess*, and it guesses the only honest way it
    # can: identity survives where the line at an index is textually
    # unchanged. Pressing Enter at the top of a thousand-line note shifts
    # every index below the caret, so every one of those blocks is
    # rewritten and re-minted -- a thousand `UPDATE`s and a thousand
    # identities destroyed, for one keystroke that created one line.
    #
    # Here nothing is guessed, because the buffer carried the answer: the
    # new line arrives with `nil` and every other line arrives with the id
    # it has always had. One `INSERT`, no `UPDATE`s, no lost identity.
    #
    # Both halves of that paragraph are gated (#306). On a hundred-line
    # note the insertion at the top is 101 rows and 101 new block objects
    # through `#replace_all` against 1 row and 1 object here, and a
    # re-minted identity is a re-minted *object* because `stable_id` is
    # inside the bytes `Merkle` hashes -- which is why this route can
    # return to a previous state for free and that one never can.
    #
    # ## What it writes
    #
    # The final state is *exactly* `lines`, which is the same promise
    # `#replace_all` makes and the same one `Notes#set_body` made before
    # it -- so a block in the table that the buffer does not name is
    # deleted, which is what keeps a second writer's insertion (ADR-0015)
    # from surviving as a duplicate line beside the buffer's own.
    #
    # Three shapes of line, and the third is the one worth reading twice:
    #
    # - **`nil` id** -- a new line. Inserted with a fresh id, its ordinal
    #   from `SortKey` between its surviving neighbours', so two devices
    #   splitting the same line while offline land in the same place.
    # - **an id the table has** -- kept, with its ordinal and its id
    #   untouched, and its text updated only if it differs.
    # - **an id the table does *not* have** -- inserted *under that id*.
    #   That is a resurrection, and it is exactly what an undo produces: a
    #   line deleted and flushed, then undone, comes back out of the
    #   editor's snapshot still carrying the id it had. Minting a fresh
    #   one there would make an undo a delete-plus-create to every peer,
    #   for text that never actually went anywhere.
    #
    # Everything runs inside one `#deferring`, so a flush that touched
    # forty lines materialises the body once rather than forty times, and
    # a crash in the middle leaves the note as it was.
    #
    # **The read moved inside that `#deferring` with #277**, and it
    # applies here as well as to `#merge_buffer`: the doom-list is
    # computed from `current`, so a block that arrived after a read taken
    # outside the lock is deleted as a line the caller never named.
    # `#replace_all` made the same move for ordinals in #315.
    #
    # It costs a write lock on a call with nothing to do, because
    # `#reconcile_on`'s early return is now inside the transaction rather
    # than before it. That is a chosen cost and a small one: both callers
    # -- `Notes#set_body_lines` and `#merge_buffer` -- are reached only
    # from a dirty buffer or a whole-body write arriving over the wire,
    # so nothing gets here with nothing to do. It is the case
    # `#replace_all`'s stale pre-read exists to keep out of the lock, and
    # there is no equivalent of it to keep out here.
    def reconcile(note_id : Int64, lines : Array({String?, String}), resupplied : Array(String)? = nil) : Array(String)
      ids = [] of String
      # `[0]`: the rows `#reconcile_on` also returns are #417's, and this
      # caller has no base to advance -- `Notes#set_body_lines` hands the
      # ids back to a buffer that keeps no snapshot.
      deferring(note_id) { |conn| ids = reconcile_on(conn, note_id, lines, resupplied)[0] }
      # Outside the transaction, for the reason `#replace_all` spells out
      # at the same point: `Merkle#touch!` opens its own.
      touch_or_defer!(note_id)
      ids
    end

    # `#reconcile`'s body, given a connection that is already inside the
    # write transaction and the `#deferring` block.
    #
    # Split out for #277. `#merge_buffer` has to compute its merge from a
    # read taken *under the write lock*, or a write landing between its
    # read and this one is invisible to the plan and present for the
    # doom-list below -- so it opens the one transaction, reads on it,
    # and calls this rather than `#reconcile`, which would open a second.
    # `Blocks#of(session, note_id)` exists for the same reason one level
    # down (#315), and this is that argument at the next scope up.
    #
    # It reads `current` itself rather than taking it, and that is not an
    # oversight: this read is on the transaction's connection, so it is
    # the *same* snapshot `#merge_buffer` planned against -- one read
    # would be an optimisation, two on one connection under one write
    # lock cannot disagree, and leaving the read here keeps the public
    # `#reconcile` a single call rather than two things a caller has to
    # order correctly.
    #
    # ## Why it returns the rows as well as the ids (#417)
    #
    # `App#flush_body!` used to advance `@body_base` with a *fresh*
    # `Blocks#of(id)` after this had committed -- a read outside the
    # write, with nothing bounding the gap. A second writer landing in it
    # put its block into the base without putting it into the editor, and
    # on the next flush `#merge_buffer` saw a base block the buffer did
    # not name with base and live text equal, excluded it from `foreign`,
    # and `#reconcile`'s doom-list deleted it as the person's own
    # deletion. No conflict row, no signal: the pre-#270 clobber, arriving
    # through the path #270 was written to close. #277 is the identical
    # defect one layer down, and its fix -- read under the lock that will
    # act on the read -- is this one: the base advances to what the flush
    # *wrote*, taken on the transaction's own connection, so there is no
    # gap for a writer to land in.
    #
    # **Re-read rather than assembled**, and that is deliberate. This
    # method knows every ordinal it kept and every one it minted, so the
    # row list could be built without a query -- and would be a second
    # implementation of ordinals, resurrection and demotion, correct on
    # the day it was written. One `#of` on the connection that just wrote
    # is the same answer with no second author. The early return needs no
    # query at all: it fires only when nothing was doomed, nothing
    # retexted and every line kept a block, so the survivors in buffer
    # order *are* the note's rows.
    private def reconcile_on(conn : DB::Connection, note_id : Int64,
                             lines : Array({String?, String}), resupplied : Array(String)? = nil) : {Array(String), Array(Block)}
      current = of(conn, note_id)
      by_id = {} of String => Block
      current.each { |block| by_id[block.stable_id] = block }

      # Which lines keep a block they already had. Walked forward with a
      # running ordinal so the survivors are *increasing*: a buffer whose
      # ids somehow arrive out of the table's order (nothing the editor
      # can produce, but a merge or a second writer could) gets the
      # offenders re-inserted at the right place rather than leaving the
      # note's rows in an order its body no longer spells.
      kept = Array(Block?).new(lines.size, nil)
      last_ordinal = nil.as(String?)
      lines.each_with_index do |line, i|
        id = line[0]
        next unless id
        block = by_id[id]?
        next unless block
        next if (previous = last_ordinal) && block.ordinal <= previous
        kept[i] = block
        last_ordinal = block.ordinal
      end

      surviving = Set(String).new
      kept.each { |block| surviving << block.stable_id if block }
      doomed = current.reject { |block| surviving.includes?(block.stable_id) }
      retexted = [] of {Block, String}
      kept.each_with_index do |block, i|
        retexted << {block, lines[i][1]} if block && block.text != lines[i][1]
      end

      if doomed.empty? && retexted.empty? && kept.none?(Nil)
        survivors = kept.map(&.not_nil!)
        return {survivors.map(&.stable_id), survivors}
      end

      # The ordinal an inserted line has to land *before*: the next line
      # that kept a block. One backward pass rather than a forward scan
      # per new line, which on a paste of a thousand fresh lines is the
      # difference between linear and quadratic.
      next_kept = Array(String?).new(lines.size, nil)
      following = nil.as(String?)
      (lines.size - 1).downto(0) do |i|
        next_kept[i] = following
        following = kept[i].try(&.ordinal) || following
      end

      ids = Array(String?).new(lines.size, nil)
      kept.each_with_index { |block, i| ids[i] = block.stable_id if block }

      # Deletes first, and it matters: a line demoted by the ordering
      # walk above is deleted here and re-inserted under the *same*
      # `stable_id` below, which the UNIQUE index would refuse in the
      # other order.
      doomed.each { |block| conn.exec "DELETE FROM blocks WHERE id = :id", block.id }
      retexted.each do |(block, text)|
        conn.exec "UPDATE blocks SET text = :text WHERE id = :id", text, block.id
      end

      previous = nil.as(String?)
      lines.each_with_index do |line, i|
        if block = kept[i]
          previous = block.ordinal
          next
        end
        ordinal = SortKey.key_between(previous, next_kept[i], @device_id)
        # A buffer naming one id on two lines is a bug on the owner's
        # side, but a UNIQUE violation in the middle of a save is a
        # worse answer than treating the second one as what it visibly
        # is: another line.
        stable = line[0]
        stable = nil if stable && surviving.includes?(stable)
        # #576: a caller naming a line this note does not hold now -- one
        # removed since the caller read it -- brings it back wearing its
        # old id, and whoever embeds that id needs its edge back. A line
        # that only MOVED is in `by_id` and is not one of these.
        resupplied << stable if resupplied && stable && !by_id.has_key?(stable)
        stable ||= Blocks.new_stable_id
        surviving << stable
        conn.exec(<<-SQL, note_id, ordinal, line[1], stable)
            INSERT INTO blocks (note_id, ordinal, text, stable_id)
            VALUES (:note_id, :ordinal, :text, :stable_id)
            SQL
        ids[i] = stable
        previous = ordinal
      end
      # Last inside the transaction, after the inserts rather than
      # after the deletes, and the ordering is the whole correctness of
      # it: the loop above re-inserts a *demoted* block under its own
      # `stable_id`, so a sweep run between the two would retire the
      # marks on a line that is still there. Guarded on `doomed`
      # because a flush that deleted nothing cannot have stranded
      # anything.
      WriteConflicts.sweep!(conn) unless doomed.empty?
      # The rows as this transaction leaves them (#417), on its own
      # connection and before it commits, so nothing can have landed
      # between the write and the read. The method comment argues why
      # this is a query rather than a list assembled from the three
      # loops above.
      {ids.map(&.not_nil!), of(conn, note_id)}
    end

    # Whose buffer `#merge_buffer` is being handed, which is the one
    # thing it cannot work out for itself and the one thing #338 needs it
    # to know.
    #
    # The two callers are mirror images. `Notes#merge_body_lines` is the
    # editor flushing what somebody is typing, so the buffer is **mine**
    # and the table holds a second writer's work. `Notes#merge_body` is
    # ADR-0015's whole-body writer arriving over the wire, so the buffer
    # is **theirs** and the table holds what the person at the screen
    # last saved. Every other branch of the merge treats those the same
    # and is right to -- a foreign insert is kept whoever is asking. The
    # collision branch cannot: #338 decides that the body goes on holding
    # the version belonging to the person at the screen, and which of the
    # two arguments that is depends entirely on who called.
    #
    # There is no default. A caller that guessed wrong would silently
    # publish a remote writer's text over somebody's open editor, which
    # is precisely the failure the ticket exists to end, so the enum is
    # required and each call site says which it is out loud.
    enum Side
      # The buffer is the person's own -- burl's editor, flushing.
      Mine
      # The buffer arrived from a second writer -- the MCP server, the
      # CLI, anything holding a whole body and a base.
      Theirs
    end

    # What `#merge_buffer` did, and what its caller owes in return.
    #
    # `ids` is one stable id per line the note now spells -- parallel to
    # the caller's own lines exactly when `diverged` is false, which is
    # the only case a caller may write them back into its buffer.
    # `diverged` true means the database now holds content the buffer
    # does not spell (a foreign block kept, a foreign edit adopted, a
    # composed merge), and the buffer's owner must reload rather than
    # trust its own lines. `body` is the merged text, so `Notes` can
    # re-derive links without re-reading the rows.
    #
    # `conflicts` counts overlapping edits, which since #338 are queued
    # into `write_conflicts` rather than written into the body as
    # adjacent line pairs. **A conflict no longer implies `diverged`**,
    # and that is the visible half of the change for a `Side::Mine`
    # caller: the body keeps the line the buffer already holds, so the
    # ids stay parallel, the editor keeps its caret, and nothing is
    # yanked out from under somebody mid-word. It was the old doubling
    # that forced a reload, not the collision.
    #
    # `blocks` is the note's rows as this merge left them, read on the
    # transaction's own connection before it committed (#417). It is
    # what an undiverged caller advances its base to, and it exists
    # because the obvious alternative -- re-reading the rows once the
    # call has returned -- is a read outside the write with nothing
    # bounding the gap, which is the whole of that ticket.
    # `#reconcile_on` carries the argument.
    #
    # **It is the note's rows and not the caller's lines**, so it is
    # meaningful on the diverged path too: it is precisely the list a
    # diverged caller would have had to re-read to rebuild itself. Only
    # `ids` carries the parallel-to-my-buffer promise, and only when
    # `diverged` is false.
    record BufferMerge,
      ids : Array(String),
      body : String,
      diverged : Bool,
      conflicts : Int32,
      blocks : Array(Block)

    # `#reconcile` for a buffer that also remembers what it was **loaded
    # from** -- ticket #270, and the gap that ticket names is exactly the
    # one sentence `#reconcile`'s contract could not say: "a block in
    # the table that the buffer does not name is deleted". True for the
    # blocks the buffer was seeded with and does not name *any more* --
    # those are the user's deletions -- and false for a block a second
    # writer (ADR-0015's assistant, another burl, the CLI) created while
    # the buffer was open, which the buffer has never seen and therefore
    # cannot name. Without `base`, `#reconcile` cannot tell the two
    # apart, and every external write died on the buffer's next flush.
    #
    # `base` is the block list the buffer was built from
    # (`Blocks#of(note_id)` at load time), and every question below is a
    # three-way comparison against it, block by block:
    #
    # - in `current`, not in `base`, not named by the buffer -- a
    #   **foreign insert**. Kept, at its own ordinal.
    # - in `base`, not named by the buffer -- the user really deleted
    #   the line. Doomed, as before -- unless a second writer *edited*
    #   it since base, in which case the edit outlives the deletion (the
    #   same "deletion loses to edit" rule `Import` documents).
    # - named by the buffer with both sides moved since base -- an
    #   **overlapping edit**. `Diff3.merge` per block first, which stays
    #   inside its size envelope because a block is one line; where the
    #   two edits genuinely collide, the line keeps the version belonging
    #   to the person at the screen and the other one is **queued into
    #   `write_conflicts`** (#338).
    #
    # ## The collision branch, and what #338 changed about it
    #
    # This comment used to end that last bullet with "the foreign text
    # survives *beside* it as the next line", and argue for it: queueing
    # was where it wanted to end up, `merge_conflicts` was drain-shaped
    # (a NOT NULL import to reference, three pinned store hashes) and a
    # live-save conflict has none of those, so keeping both lines
    # destroyed nothing and was visible in the reloaded buffer.
    #
    # The first half of that was right and is now done -- ticket #338
    # gave the live-save case its own table, shaped for it, and
    # `Burl::WriteConflicts` carries the argument. The second half was
    # wrong in a way a live demonstration made obvious. "Visible in the
    # reloaded buffer" is only visible to somebody who notices a line
    # they did not write appearing under one they did; the count went to
    # the *other* writer, over the wire, and the person whose text it was
    # got an extra line and no signal. It was also permanent: nothing in
    # burl could tell a doubled line from prose, so nothing could ever
    # offer to resolve it.
    #
    # So the collision now keeps exactly one line and files the other
    # where a person can be shown it. **Which one it keeps is `side`**,
    # and that argument exists for no other reason.
    #
    # One wrinkle `base` also has to absorb: `#replace_all` -- the path
    # every whole-body writer takes, including the MCP server -- edits a
    # line by re-minting its `stable_id` in the same slot. A foreign
    # edit therefore usually arrives as "base id gone, unknown id at the
    # identical ordinal", and matching those back up (the `successor`
    # map) is what stops an idle buffer from resurrecting the old line
    # *beside* the new one.
    #
    # The write itself is delegated to `#reconcile`: this method only
    # computes the line list the note should spell, and hands it over,
    # so there is exactly one implementation of ordinals, resurrection
    # and deferral. The read here and the read inside `#reconcile` are
    # two queries, not one transaction; a writer landing between them
    # meets the old behaviour for that one write. That window is a
    # frame's fraction where the bug this closes was open for the whole
    # life of the buffer.
    #
    # ## `force:` -- a write that read nothing (plan 284 slice 1)
    #
    # A forced MCP write has no base, because the caller named none. It
    # may not overwrite a person's text on that account, and Paul ruled
    # how it behaves on 2026-11-22: *"No: your text stays, the forced
    # lines are filed as 'sent'"*. So `force` stands in a base that says
    # the one thing true of every line: nobody agreed on what it said.
    # Each current row is its own ancestor with its text blanked, and
    # the three-way rules below then give the answer the ruling asks
    # for, with no second rule to drift from these:
    #
    # - a line that is empty now takes the forced text with no question
    #   (the buffer moved, the table did not);
    # - a line that has text and is sent different text keeps its text,
    #   and the forced one is queued as `Submitted` ("sent");
    # - a line that has text and is sent empty, or is not sent at all,
    #   is kept and the merge reports `diverged`;
    # - a line sent with no id is inserted.
    #
    # `Diff3` still runs and cannot compose here: against a blank ancestor
    # two different non-empty lines are two insertions at offset 0, which
    # `Diff3.overlapping?` always calls a collision, so `merge` answers nil
    # and the line is filed. (A mutant that bypasses it survives for that
    # reason: it is the same answer.) The row's `base_text` is nil, "no
    # common ancestor", rather than the blank this method made up.
    #
    # The conflict rows go in **before** `#reconcile`, inside that same
    # unlocked window, and the order is chosen rather than incidental --
    # `WriteConflicts.queue!` says why a crash between the two must land
    # on the side of a duplicate question rather than a deleted answer.
    def merge_buffer(note_id : Int64, lines : Array({String?, String}),
                     base : Array(Block), side : Side, resupplied : Array(String)? = nil, force : Bool = false) : BufferMerge
      # #277: one read, taken **inside** the write transaction that will
      # act on it, on that transaction's own connection.
      #
      # This used to read here, compute the whole merge, and hand the
      # line list to `#reconcile`, which read again -- two queries, no
      # transaction, and a write landing between them was invisible to
      # the plan and present for the doom-list. `#reconcile` then deleted
      # it as a line the merged list does not name, which is the right
      # thing to do with the list it was handed and the wrong list.
      # Measured: `diverged` false, `conflicts` 0, no `write_conflicts`
      # row, and the other writer's line simply gone.
      #
      # The shape is `#replace_all`'s, which fixed this exact defect for
      # ordinals in #315 -- "a `current` fetched before the lock was held
      # is exactly how two peers ended up computing the same
      # `blocks.ordinal`". The same sentence with `blocks.ordinal`
      # replaced by "the set of blocks that exist" is #277.
      #
      # **The deadlock `#replace_all` warns about is not this.** That one
      # is about `Merkle#touch!` running *inside* the write transaction,
      # because it opens its own; the `touch_or_defer!` below stays
      # outside for exactly that reason, as it always did one level down
      # in `#reconcile`.
      #
      # **The lock is taken with nothing to do at exactly two sites, and
      # the claim that used to stand here was false when written (#104).**
      # It said "every `App#flush_body!` call site is gated on
      # `@body_autosaver.dirty?`, so nothing reaches here with no work to
      # do".
      #
      # Counted mechanically on 2026-09-13 -- **23 call sites**:
      #
      # - **13** gated on `@body_autosaver.dirty?`.
      # - **2** gated on something that reduces to it: `flushed`
      #   (app.cr:2928) is `dirty?`, and `body_due` (app.cr:4622) is
      #   false unless the buffer is dirty.
      # - **1** gated on `@mode == Mode::EditBody` (app_actions.cr:1040),
      #   which is a *mode* gate and not a dirty gate at all.
      # - **7** bare.
      #
      # **But "bare" is not the same as "can flush with nothing to do",
      # and that is the correction the first correction missed.** Five of
      # the seven sit on the line *after* the code that dirtied the
      # buffer -- `@body_autosaver.edited` at app_table_cell.cr:328,
      # app_todotxt.cr:635, app_matrix.cr:1361 and
      # app_markdown_tasks.cr:302, and `insert_text` at
      # app_attachments.cr:1075. A dirty guard there is a tautology.
      #
      # So the population that reaches here with no work to do is **two**:
      # `#leave_body_editor!` (app_body.cr:840), which flushes on the way
      # out of the editor whether or not a key was pressed, and
      # `#script_remote_write!` (app_write_conflicts.cr:728), which is a
      # scenario hook.
      #
      # The behaviour is right and the reason was wrong, which is the
      # worse way round: an idle flush merges to a no-op rather than
      # clobbering, and `buffer_merge_spec.cr`'s "104:" example is that
      # case asserted. **The cost is unmeasured** -- nobody has counted
      # how often either site fires or what the lock is worth there -- and
      # this comment should not acquire a second unmeasured claim in
      # place of the first. If it matters, measure it; do not gate those
      # two on the strength of this paragraph, because
      # `#leave_body_editor!` flushing unconditionally is a decision
      # (`app_body.cr:820-822` states it) and not an oversight.
      ids = [] of String
      merged_body = ""
      diverged = false
      conflicts = 0
      # #417: the rows this merge leaves behind, taken inside the same
      # transaction. Declared out here rather than returned from the
      # block because `#deferring` yields for the connection, not for a
      # value.
      written = [] of Block
      deferring(note_id) do |conn|
        current = of(conn, note_id)
        # `force`: the ancestor is each current row with its text blanked, taken from
        # this same read. See `#merge_buffer`'s `force` paragraph.
        base = current.map(&.copy_with(text: "")) if force
        base_by_id = {} of String => Block
        base.each { |block| base_by_id[block.stable_id] = block }
        current_by_id = {} of String => Block
        current.each { |block| current_by_id[block.stable_id] = block }
        named = Set(String).new
        lines.each { |line| line[0].try { |id| named << id } }

        # `#replace_all`'s re-mint, matched back up: a current block whose
        # id neither base nor the buffer knows, sitting at the exact
        # ordinal of a base block that is itself gone, is that base
        # block's successor -- same slot, new identity, a foreign *edit*
        # rather than a foreign insert-plus-delete.
        base_by_ordinal = {} of String => Block
        base.each { |block| base_by_ordinal[block.ordinal] = block }
        successor = {} of String => Block
        succeeded = Set(String).new
        current.each do |block|
          next if base_by_id.has_key?(block.stable_id)
          predecessor = base_by_ordinal[block.ordinal]?
          next unless predecessor
          next if current_by_id.has_key?(predecessor.stable_id)
          successor[predecessor.stable_id] = block
          succeeded << block.stable_id
        end

        # Everything that must survive without the buffer speaking for it,
        # to be spliced between the buffer's lines where its ordinals put
        # it. Two kinds land here: **foreign inserts** (in `current`, in
        # neither `base` nor the buffer), and a base block the user
        # deleted that a second writer *edited* since base -- deletion
        # loses to edit, so the live version stays. A deleted line nobody
        # touched appears in neither list and falls to `#reconcile`'s
        # doom, which is what a deletion is.
        foreign = current.select do |block|
          !base_by_id.has_key?(block.stable_id) &&
            !succeeded.includes?(block.stable_id) &&
            !named.includes?(block.stable_id)
        end
        base.each do |block|
          next if named.includes?(block.stable_id)
          live = current_by_id[block.stable_id]? || successor[block.stable_id]?
          next unless live
          foreign << live if live.text != block.text
        end
        foreign.sort_by!(&.ordinal)

        merged = [] of {String?, String}
        diverged = false
        conflicts = 0
        next_foreign = 0
        # `{block stable id, base text, the version that did not keep the
        # line}`, collected rather than written as they are found: the
        # write is one statement per row against `write_conflicts` and it
        # wants the note's `stable_id`, which is a query worth not making
        # on the overwhelmingly common merge that collides with nothing.
        queued = [] of {String, String?, String, WriteConflicts::Origin}

        lines.each do |line|
          id = line[0]
          text = line[1]
          unless id
            # A line that has never been stored: `#reconcile`'s nil-id
            # insert, untouched by any of this.
            merged << {nil, text}
            next
          end
          held = base_by_id[id]?
          unless held
            # An id base never held. Either a resurrection out of the
            # editor's undo snapshot or a base that is somehow behind its
            # buffer; both times the buffer is the authority, exactly as
            # it was for every id before base existed.
            merged << {id.as(String?), text}
            next
          end
          live = current_by_id[id]? || successor[id]?
          unless live
            # Gone from the table with no successor at its slot: a
            # foreign deletion. The user's unchanged line adopts it; a
            # line the user *edited* outlives it, by resurrection --
            # deletion loses to edit, in both directions.
            if text == held.text
              diverged = true
            else
              merged << {id.as(String?), text}
            end
            next
          end
          while next_foreign < foreign.size && foreign[next_foreign].ordinal < live.ordinal
            merged << {foreign[next_foreign].stable_id.as(String?), foreign[next_foreign].text}
            diverged = true
            next_foreign += 1
          end
          live_id = live.stable_id.as(String?)
          if text == live.text
            merged << {live_id, text}
          elsif live.text == held.text
            # Only the buffer moved: the ordinary edit, written as ever.
            merged << {live_id, text}
          elsif text == held.text
            # Only the table moved: a foreign edit under an idle line.
            # The stale buffer text must not win -- this branch existing
            # is most of what #270 is about.
            merged << {live_id, live.text}
            diverged = true
          elsif composed = Diff3.merge(held.text, text, live.text)
            # Both moved, in regions that do not overlap. One line's text
            # is well inside Diff3's envelope, which is the granularity
            # that module was scoped to all along.
            merged << {live_id, composed}
            diverged = true
          else
            # Both moved, overlapping. One version keeps the line and the
            # other is queued for a person to answer (#338); `side` says
            # which, and the method comment says why that is the only
            # question this branch cannot answer for itself.
            #
            # **`diverged` is deliberately not set on the `Mine` arm.** The
            # line the buffer already holds is the line the note now
            # spells, so the ids stay parallel and the editor keeps its
            # caret -- the old doubling set the flag because it inserted a
            # line the buffer did not have, and a reload mid-word was that
            # insertion's cost rather than the collision's. On the `Theirs`
            # arm it is set for the same reason every other foreign-wins
            # branch above sets it: the caller's body is now precisely what
            # the note does not say.
            #
            # **The kept line keeps `live_id`, exactly as it always did.**
            # Which side owns a block's identity after a collision is
            # ADR-0016's question and is deliberately untouched here -- the
            # owner settled it on #338 as "as long as I know who is mine
            # and what is theirs I don't care who keeps the id". What is
            # gone is the *second* line this branch used to append under a
            # fresh id; what is recorded instead is `origin`, which says
            # how the filed version arrived rather than leaving that to be
            # inferred from an id that means something else.
            keeper, filed, origin = case side
                                    in Side::Mine
                                      {text, live.text, WriteConflicts::Origin::Stored}
                                    in Side::Theirs
                                      {live.text, text, WriteConflicts::Origin::Submitted}
                                    end
            merged << {live_id, keeper}
            queued << {live.stable_id, force ? nil : held.text, filed, origin}
            conflicts += 1
            diverged = true if side.theirs?
          end
        end
        while next_foreign < foreign.size
          merged << {foreign[next_foreign].stable_id.as(String?), foreign[next_foreign].text}
          diverged = true
          next_foreign += 1
        end
        # `""` is one empty block, never zero rows -- the round trip's
        # rule, kept even if every line above adopted a foreign deletion.
        merged << {nil, ""} if merged.empty?

        # On `conn`, with the reads and `#reconcile_on`'s writes, since
        # #277. The comment above used to argue the *order* of these two
        # against a crash between them -- `WriteConflicts.queue!` says a
        # crash there must land on the side of a duplicate question rather
        # than a deleted answer. That argument is now moot rather than
        # wrong: one transaction commits both or neither, so there is no
        # between. The order is kept anyway, because it costs nothing and
        # the reasoning is still the right reasoning if either ever leaves
        # this block.
        unless queued.empty?
          note_stable_id = conn.query_one(
            "SELECT stable_id FROM notes WHERE id = :note_id", note_id, as: String)
          queued.each do |(block_stable_id, base_text, theirs_text, origin)|
            WriteConflicts.queue!(conn, note_stable_id, block_stable_id, base_text,
              theirs_text, origin)
          end
        end

        ids, written = reconcile_on(conn, note_id, merged, resupplied)
        merged_body = Blocks.join(merged.map { |line| line[1] })
      end
      # Outside the transaction, for `#reconcile`'s reason: `Merkle#touch!`
      # opens its own.
      touch_or_defer!(note_id)
      BufferMerge.new(ids, merged_body, diverged, conflicts, written)
    end

    # Rewrites a note's blocks **in place**, one text per existing block,
    # keeping every id. The count has to match: this is for a rewrite that
    # is known not to change the line structure, and a caller that has
    # changed it is asking for `#replace_all` instead.
    #
    # Its one caller is `Notes#bind_link_ids!`, and the distinction from
    # `#replace_all` is the whole reason it exists. Binding inserts the
    # invisible half of a link -- it changes no character a reader can see
    # and no newline at all -- and every device performs it independently
    # and lands on identical bytes, which is what keeps it out of a change
    # set (ADR-0016, ticket #39: it converges by agreeing, not by
    # exchanging). Route it through `#replace_all` and that stops being
    # true: the lines it touches would come back with *new* block ids, two
    # devices would mint different ones for the same invisible rewrite,
    # and a rewrite designed to need no sync would become the thing they
    # disagree about.
    def rewrite_texts(note_id : Int64, texts : Array(String)) : Nil
      current = of(note_id)
      unless current.size == texts.size
        raise Error.new(
          "note #{note_id} has #{current.size} blocks, not #{texts.size}: " \
          "#rewrite_texts is for a rewrite that cannot change the line structure")
      end
      changed = current.each_with_index.reject { |block, i| block.text == texts[i] }.to_a
      return if changed.empty?

      deferring(note_id) do |conn|
        changed.each do |(block, i)|
          conn.exec "UPDATE blocks SET text = :text WHERE id = :id", texts[i], block.id
        end
      end
      touch_or_defer!(note_id)
    end

    # Reinserts blocks exactly as they were, ids and ordinals included --
    # what `Notes#restore` needs so that undoing a delete puts the note
    # back as *the same note*, block identities and therefore content hash
    # included, rather than as a textually identical stranger.
    def restore_all(note_id : Int64, blocks : Array(Block)) : Nil
      deferring(note_id) do |conn|
        conn.exec "DELETE FROM blocks WHERE note_id = :note_id", note_id
        blocks.each do |block|
          conn.exec(<<-SQL, note_id, block.ordinal, block.text, block.rich_spans, block.stable_id)
            INSERT INTO blocks (note_id, ordinal, text, rich_spans, stable_id)
            VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
            SQL
        end
      end
      touch_or_defer!(note_id)
    end

    private def insert_row(conn : DB::Connection, note_id : Int64,
                           ordinal : String, text : String) : String
      stable_id = Blocks.new_stable_id
      conn.exec(<<-SQL, note_id, ordinal, text, stable_id)
        INSERT INTO blocks (note_id, ordinal, text, stable_id)
        VALUES (:note_id, :ordinal, :text, :stable_id)
        SQL
      stable_id
    end

    private def rows(session : DB::Database | DB::Connection, sql : String, *args) : Array(Block)
      blocks = [] of Block
      session.query(sql, *args) { |rs| rs.each { blocks << read(rs) } }
      blocks
    end

    private def rows(sql : String, *args) : Array(Block)
      rows(@db, sql, *args)
    end

    private def read(rs : DB::ResultSet) : Block
      Block.new(
        id: rs.read(Int64),
        note_id: rs.read(Int64),
        ordinal: rs.read(String),
        text: rs.read(String),
        rich_spans: rs.read(String?),
        stable_id: rs.read(String),
      )
    end
  end
end
