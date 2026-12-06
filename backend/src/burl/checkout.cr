require "db"
require "./merkle"
require "./write_transaction"
require "./sort_key"
require "./device_id"
require "./notes"

module Burl
  # Whole-tree checkout: rewrite `notes` and `blocks` to match a named
  # root, out of the object store — the reverse of `Merkle#rebuild!`'s
  # direction, and the revert half of ticket #153 (ADR-0026).
  #
  # ## What a checkout can and cannot give back
  #
  # The store carries everything a note *is* to a peer: `stable_id`,
  # parent, `sort_key`, title, format, icon, `rich_spans`, and every
  # block's identity and text. It deliberately does not carry local
  # rowids or `created_at`/`updated_at` (see `Merkle.serialize_note`), so
  # a note that still exists keeps its rowid — and with it its
  # attachments, whose tables key on that rowid — while a note that was
  # deleted comes back under a fresh rowid with its `stable_id` intact,
  # which is the identity every link, hash and peer actually uses.
  # Attachments of a note the checkout *deletes* go with it: they were
  # never in the store to begin with (#60), and that gap is theirs, not
  # this file's.
  #
  # ## The invariant this participates in
  #
  # A revert is a destructive write like any other, so it names a
  # `'history'` root of the tree it is about to replace before touching
  # a row. Reverting a revert is therefore always possible, and nothing
  # this class does can destroy state — only rearrange which tree the
  # rows currently show.
  #
  # ## Write discipline
  #
  # Everything structural happens on one connection inside one
  # `Burl::WriteTransaction` window (ticket #480; it was a hand-rolled
  # `using_connection` plus a raw `BEGIN IMMEDIATE` -- the same
  # transaction and none of the discipline, on the longest write this
  # codebase performs). **`WriteAudit` never saw that and could not
  # have**: its hook records only when `sqlite3_get_autocommit` is
  # non-zero, which is outside *any* transaction, so a hand-rolled
  # `BEGIN IMMEDIATE` satisfied it exactly as well as a window. That is
  # why `Checkout` appears nowhere in `write_audit.cr`'s inventory --
  # not an oversight, nothing to report. `write_audit_spec.cr`'s #341
  # example says the same of `Import.apply!`.
  #
  # The window ends with a full `Merkle#rebuild!` and a
  # comparison of the rebuilt root against the target — a checkout that
  # cannot reproduce its target rolls back rather than committing an
  # approximation. "Reproduce" is *the same tree*, not the same bytes,
  # and the difference is ticket #479: a target recorded under an older
  # serialisation cannot rebuild to its stored hash however faithfully
  # it is applied, so a mismatch is re-asked against
  # `Merkle#restated(target)` before it is believed. That second
  # question is the identity on any tree already spelled in current
  # tags, so nothing is loosened for a file that has never seen a bump.
  # Row writes go through plain SQL rather
  # than `Notes`/`Blocks`, which are pool-bound and open transactions of
  # their own; the body-materialising and FTS triggers fire exactly as
  # they would for any writer, which is the point of them being triggers.
  #
  # The `links` pass runs *after* the commit, through `Notes#sync_links!`
  # per note — the same discipline `Notes#restore` follows (its window
  # comment tells the story). Between commit and that pass the link rows
  # for re-created notes are missing; every body is already back, so the
  # pass is a pure function of committed state and re-running it heals
  # whatever a crash in that window left.
  module Checkout
    class Error < Exception
    end

    # Rewrites the tree to match the root named `name` and returns the
    # name of the `'history'` root retained for the tree it replaced.
    def self.revert!(db : Database, name : String,
                     device : String = DeviceId.current) : String
      revert!(db, name, device, attachments: true) { }
    end

    # The same, with `before_rebuild` run inside the window after the rows
    # are rewritten and before the tree is rebuilt and compared. The diff
    # sync's live switch (plan 247 slice B, `SyncExchange.switch!`) puts a
    # note's attachments there, since the rebuilt hash covers them and the
    # row pass above does not write them. Such a caller leaves `attachments`
    # false, because its own hook runs after the rows and would meet a
    # refusal here for bytes it is about to bring; `Checkout.revert!(db, name)`
    # passes true, and then the checkout restores them itself.
    def self.revert!(db : Database, name : String, device : String,
                     attachments : Bool = false,
                     &before_rebuild : DB::Connection -> Nil) : String
      merkle = db.merkle
      raise Error.new("cannot revert to the live root") if name == Merkle::LIVE_ROOT
      target = merkle.root_hash_named(name) ||
               raise Error.new("no root named #{name.inspect}")
      retained = merkle.retain!("revert to #{name}")

      begin
        # Ticket #480. This was `db.db.using_connection` plus a raw
        # `conn.exec "BEGIN IMMEDIATE"` and a hand-rolled
        # `COMMIT`/`ROLLBACK` pair -- the same transaction, and none of
        # the discipline every other writer on this file follows. What
        # `.open` adds, on the longest write this codebase performs:
        # `reset_statements` before the `BEGIN`, so a statement an
        # earlier refusal left active is not paid for here (#316); a
        # typed `Burl::WriteRefused` when the `BEGIN` is refused or the
        # `COMMIT` does not commit, which is the class
        # `App#write_to_database!` and Ctrl+S both act on (#319); and
        # the statement reset *after* a refusal, before the connection
        # returns to the pool, which is what stops every later read on
        # it answering out of one frozen snapshot.
        #
        # The `rescue` below is unchanged and still needed. The
        # retention above stays outside this window, and #438's argument
        # for that survives #480 -- see the note on `#retain!` there.
        WriteTransaction.open(db.db) do |conn|
          apply!(conn, target, device, attachments)
          before_rebuild.call(conn)
          store = Merkle.new(conn)
          rebuilt = store.rebuild!
          unless rebuilt == target
            # Ticket #479. The cheap comparison has failed, which used
            # to end the verb. It has two causes and they deserve
            # opposite answers: the checkout really did not reproduce
            # the target, or the target is spelled in an older
            # serialisation than this build writes and could not have
            # been reproduced byte for byte by anything.
            #
            # `Merkle#restated` tells them apart -- it is the identity
            # on a tree that is already current, so this second
            # comparison is the first one for every file that has not
            # lived through a bump, and it is only reached at all once
            # the first has failed. See its header for why that is a
            # correction rather than a relaxation.
            expected = store.restated(target)
            unless rebuilt == expected
              raise Error.new(
                "checkout of #{name} rebuilt to #{rebuilt}, not #{expected} — rolled back")
            end
          end
          fold_titles!(conn, store)
          unwind_imports(conn, target)
        end
      rescue ex
        # Ticket #438. The `#retain!` above is deliberately *outside*
        # this transaction and stays there: it opens its own write
        # window, which is what makes a revert refused under contention
        # arrive as a typed `Burl::WriteRefused` at the first write the
        # verb performs rather than as a bare SQLite error from
        # somewhere inside it -- #317's argument, and it is about this
        # caller by name.
        #
        # The price is that the `ROLLBACK` cannot reach the retention,
        # so before this the rollback was clean in every respect except
        # one: a revert that raised left behind a `history:` row reading
        # "revert to X" for a revert that never happened. That row is
        # wrong twice over. It **lies** to the listing #410 is about to
        # build, where it is indistinguishable from a revert that
        # succeeded and was later reverted back. And it **pins** -- a
        # `history` row is a GC root by definition, so it holds a whole
        # tree against `Merkle#gc!` until `#prune_history!` ages it past
        # `HISTORY_KEEP_MAX_DAYS` or pushes it out of
        # `HISTORY_KEEP_COUNT` -- and while it sits there it occupies
        # one of those slots, retiring somebody's real undo point that
        # much sooner.
        #
        # So the transaction cannot undo it and this can. `#unpin!` is
        # keyed on the name and indifferent to `kind`; it is the only
        # single-row delete `merkle_roots` has, `#prune_history!` being
        # a policy sweep rather than an undo.
        begin
          merkle.unpin!(retained)
        rescue
          # The same rule the `ROLLBACK` above follows, for the same
          # reason: the original failure is the interesting one and must
          # not be replaced by a failure to tidy up after it. A row left
          # behind here is this defect in its original form, which is a
          # better outcome than losing the reason the revert failed.
        end
        raise ex
      end

      # The link graph derives from bodies and rowids, and the rowids of
      # re-created notes are new — rebuild it from what was committed.
      # Titles all resolve before the first link is synced, which is the
      # ordering ADR-0016 §6 requires of any merge-shaped write.
      notes = Notes.new(db.db)
      notes.all(including_views: true).each { |note| notes.sync_links!(note.id, note.body) }
      retained
    end

    # Reverting to the tree an import replaced is also *unwinding* that
    # import (#149, ADR-0026): its queued conflicts describe text this
    # checkout just removed, so they go; the import-tied pins that held
    # the base and theirs trees go with them (they never held the
    # queue's three sides — an unresolved row is its own GC root, #361);
    # and a discovered source's `import:<id>:consumed` record rewinds
    # rather than going, which since #392 is the same verb the fork pin
    # uses rather than a different one. It used to be a deletion, and
    # that was right while every drain left a record of its own: this
    # import's record went and the previous drain's stood. #392 made a
    # source keep one record that each drain advances, so a deletion
    # would now take the previous drain's record with it and send the
    # next drain back past work it had already done -- #375 through the
    # revert door. Rewinding is what makes those bytes drainable again
    # from the right place, exactly as rewinding the fork pin is for a
    # stamped copy. Before #375 that record shared the
    # `import:<id>:theirs` name and got this for free, which was the
    # whole argument for sharing and the reason nobody noticed that
    # `Conflicts.retire_pins_if_drained` deleted it too, on a clock that
    # had nothing to do with reverting;
    # the fork pin rewinds to the base the import diffed from, so the
    # next drain of that copy re-diffs from the state this database has
    # actually returned to; and the home-side consumed record rewinds
    # the same way — to nothing when the import was the lineage's first
    # drain, else to the previous drain's root. The `imports` row stays:
    # it is provenance of something that happened, not state.
    #
    # Idempotent on purpose. Two imports can legitimately share a
    # `pre_import_root` (import, revert, import again from identical
    # home state), and unwinding an already-unwound import repeats
    # deletes that match nothing and updates that change nothing.
    #
    # The pin rewind is guarded on the base object still being present:
    # an unconflicted import leaves its base unpinned, so a `compact!`
    # since may have collected it, and `merkle_roots.hash` references
    # `objects`. A pin that cannot rewind stays where it is — the next
    # drain of that copy then refuses on the pin gate, which is an
    # honest "this lineage needs re-publishing" rather than a broken
    # reference.
    private def self.unwind_imports(conn : DB::Connection, target : String) : Nil
      rows = [] of {String, String?, String}
      conn.query(<<-SQL, Merkle.bin(target)) do |rs|
        SELECT import_id, copy_id, fork_root FROM imports
        WHERE pre_import_root = :target AND merged_root IS NOT NULL
        SQL
        rs.each { rows << {rs.read(String), rs.read(String?), Merkle.hex(rs.read(Bytes))} }
      end
      rows.each do |(import_id, copy_id, base)|
        conn.exec "DELETE FROM merge_conflicts WHERE import_id = :id", import_id
        conn.exec("DELETE FROM merkle_roots WHERE name IN (:base, :theirs)",
          "import:#{import_id}:base", "import:#{import_id}:theirs")
        unless copy_id
          # The discovered half of the rewind, and it is the same shape
          # as the stamped one below rather than a deletion (#392).
          #
          # Since #392 a discovered source keeps **one** consumed record
          # and each drain supersedes the last, so deleting this one --
          # which is all this used to do, and was right while every
          # drain left its own -- would throw away the previous drain's
          # record along with this drain's. The next drain of those
          # bytes would then fall back past work it had already done and
          # re-ask a question somebody answered, which is #375 arriving
          # through the revert door.
          #
          # So: rewind to `base`, exactly as `fork:<copy_id>` rewinds,
          # when `base` is itself a tree some earlier discovered drain
          # consumed; delete when it is not, because then this import
          # *was* this source's first drain and there is nothing behind
          # it -- the case `import_spec.cr`'s "375: reverting an import
          # releases the discovered source's record" is about, and the
          # exact counterpart of the stamped branch's `original == base`
          # test below.
          #
          # `imports` is the right table to ask, and only because of
          # what is being asked. #375's warning is that
          # `imports.theirs_root` cannot *find* a base -- `.prepare_file`
          # only reaches the row once `discover_base` has already
          # matched a name. Deciding whether a rewind has a target is a
          # different question with the name in hand, and the row is
          # provenance of a drain that really happened, which is
          # precisely what makes it trustworthy here.
          #
          # Guarded on the object still being present for the reason the
          # fork pin is: an unconflicted import leaves its base unpinned,
          # so a `compact!` since may have collected it, and
          # `merkle_roots.hash` references `objects`. A record that
          # cannot rewind is deleted rather than left naming this
          # import's tree, which would claim a drain that has just been
          # undone.
          rewindable =
            conn.query_one?("SELECT 1 FROM objects WHERE hash = :hash", Merkle.bin(base), as: Int64) &&
              conn.query_one?(<<-SQL, Merkle.bin(base), import_id, as: Int64)
                SELECT 1 FROM imports
                WHERE copy_id IS NULL AND theirs_root = :base AND import_id <> :self
                LIMIT 1
                SQL
          if rewindable
            conn.exec("UPDATE merkle_roots SET hash = :hash WHERE name = :name",
              Merkle.bin(base), "import:#{import_id}:consumed")
          else
            conn.exec("DELETE FROM merkle_roots WHERE name = :name",
              "import:#{import_id}:consumed")
          end
          next
        end
        if conn.query_one?("SELECT 1 FROM objects WHERE hash = :hash", Merkle.bin(base), as: Int64)
          conn.exec("UPDATE merkle_roots SET hash = :hash WHERE name = :name",
            Merkle.bin(base), "fork:#{copy_id}")
        end
        original = Merkle.hex?(conn.query_one?(
          "SELECT fork_root FROM published_copies WHERE copy_id = :id", copy_id, as: Bytes?))
        next unless original
        if original == base
          conn.exec("UPDATE published_copies SET consumed_at = NULL, consumed_root = NULL WHERE copy_id = :id",
            copy_id)
        else
          conn.exec("UPDATE published_copies SET consumed_root = :root WHERE copy_id = :id",
            Merkle.bin(base), copy_id)
        end
      end
    end

    # Folds every title the target held from before `Notes.fold_title`
    # existed (plan 285, BUG NULTITLE), as an ordinary edit made after the
    # revert, inside its transaction. It runs after the equality gate
    # because a fold inside `.upsert` rebuilds a tree that cannot equal
    # the target, and the gate then refuses every revert to such a root
    # (measured 2026-10-17: "rebuilt to 5f59f786…, not c4b915c3…"). So
    # the revert reproduces the target exactly and then changes it, and
    # the live root differs from the target by exactly these titles. The
    # history shows the fold as a change on top of the revert, which is
    # what happened.
    #
    # Read as a blob, because SQLite's text read stops at a NUL and the
    # fold should see the whole title the store held.
    private def self.fold_titles!(conn : DB::Connection, store : Merkle) : Nil
      folds = [] of {Int64, String}
      conn.query("SELECT id, CAST(title AS BLOB) FROM notes") do |rs|
        rs.each do
          id = rs.read(Int64)
          title = String.new(rs.read(Bytes))
          folded = Notes.fold_title(title)
          folds << {id, folded} unless folded == title
        end
      end
      folds.each do |id, folded|
        conn.exec "UPDATE notes SET title = :title WHERE id = :id", folded, id
        store.touch!(id)
      end
    end

    # One checkout's working state: what exists now, what the target
    # holds, and what still has to have its blocks rewritten.
    private class Pass
      getter conn : DB::Connection
      getter store : Merkle
      getter device : String
      # stable id -> rowid, for every note currently in the file, kept
      # current as inserts mint new rowids.
      getter ids = {} of String => Int64
      # rowid -> stored hash, read once; a note whose stored hash equals
      # its target hash is already byte-identical, blocks included.
      getter hashes = {} of Int64 => String
      # every stable id the target tree names — the survivors.
      getter wanted = Set(String).new
      # notes whose rows were written and whose blocks must follow.
      getter rewrite = [] of {Int64, Merkle::NoteObject}

      def initialize(@conn, @device)
        @store = Merkle.new(@conn)
        @conn.query(<<-SQL) do |rs|
          SELECT n.id, n.stable_id, h.hash
          FROM notes n LEFT JOIN note_hashes h ON h.note_id = n.id
          SQL
          rs.each do
            id = rs.read(Int64)
            stable_id = rs.read(String)
            hash = Merkle.hex?(rs.read(Bytes?))
            @ids[stable_id] = id
            @hashes[id] = hash if hash
          end
        end
      end
    end

    private def self.apply!(conn : DB::Connection, target : String,
                            device : String, attachments : Bool = false) : Nil
      pass = Pass.new(conn, device)

      # Upsert the whole target tree, parents before children so a fresh
      # row's parent_id always names a row that is already there. Nothing
      # is deleted yet: a note that moved out from under a doomed parent
      # has to be re-parented *before* that parent's cascade could take
      # it along.
      pass.store.root_children(target).each { |child| upsert(pass, child, nil) }

      # What each rewritten note's attachments have to become, and the
      # bytes it takes to get there, read now: the extinct notes below
      # still hold rows the bytes may live in, and their cascade takes
      # them. A file whose bytes are nowhere in this file refuses the
      # whole checkout here, naming it, rather than at the hash gate.
      attach = attachments ? plan_attachments(pass) : [] of AttachPlan

      # Only now are the extinct notes safe to drop: every survivor's
      # parent_id points into the target tree, so a cascade can only
      # reach other extinct notes. Attachments and links follow their
      # rows out, per the header comment.
      pass.ids.each do |stable_id, id|
        conn.exec "DELETE FROM notes WHERE id = :id", id unless pass.wanted.includes?(stable_id)
      end

      # Blocks, in two phases across all rewritten notes rather than
      # note by note: `blocks.stable_id` is UNIQUE across the file, and a
      # block that moved between two rewritten notes would collide with
      # its old row if inserts started before every delete had run.
      #
      # Inside the `blocks_deferred` window, and each body materialized
      # once at the end. Outside it every block insert and delete
      # re-materializes the whole body and `notes_fts_au` re-indexes it,
      # so a rewritten note costs the square of its length: about 85 s for
      # a 3,591-line note in a diff pull (measured 2026-11-28 on a
      # `.backup` copy of burl.burl; `checkout_materialise_spec.cr`). The
      # window's rows go with the transaction if anything here raises.
      pass.rewrite.each { |(id, _)| conn.exec "INSERT OR IGNORE INTO blocks_deferred (note_id) VALUES (:id)", id } # rule:deferblocks
      pass.rewrite.each { |(id, _)| conn.exec "DELETE FROM blocks WHERE note_id = :id", id }
      pass.rewrite.each do |(id, note)|
        previous = nil.as(String?)
        note.blocks.each do |block_hash|
          block = pass.store.block_object(block_hash)
          # Fresh ordinals in stored order. Ordinal *values* are not part
          # of any hash — only the order they sort into is — so a fresh,
          # evenly-spread sequence reproduces the note exactly, the same
          # argument `Migrate.seed_blocks` makes.
          previous = SortKey.key_between(previous, nil, pass.device)
          conn.exec(<<-SQL, id, previous, block.text, block.rich_spans, block.stable_id)
            INSERT INTO blocks (note_id, ordinal, text, rich_spans, stable_id)
            VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
            SQL
        end
      end
      blocks = Blocks.new(conn, merkle: pass.store)
      pass.rewrite.each do |(id, _)|
        conn.exec "DELETE FROM blocks_deferred WHERE note_id = :id", id
        blocks.materialise!(conn, id)
      end

      # Guidance, the same two phases for the same reason (#525).
      #
      # **`pass.rewrite` is the right population and that is not
      # obvious.** It holds every note whose stored hash differed from
      # the target's, and guidance is *inside* the note hash -- so a note
      # whose guidance moved is necessarily in here, and a note absent
      # from it necessarily has the target's guidance already. The
      # alternative -- walking every note -- would be correct and would
      # also rewrite rows that were already right.
      #
      # A note that left the tree needs nothing here: its row is gone by
      # now and `ON DELETE CASCADE` took its guidance with it.
      pass.rewrite.each { |(id, _)| conn.exec "DELETE FROM guidance_blocks WHERE note_id = :id", id }
      pass.rewrite.each do |(id, note)|
        guidance_hash = note.guidance
        next unless guidance_hash
        previous = nil.as(String?)
        pass.store.guidance_object(guidance_hash).blocks.each do |block_hash|
          block = pass.store.block_object(block_hash)
          # Fresh ordinals in stored order, for the blocks loop's reason
          # directly above: the values are outside every hash and only
          # the order they sort into is in one.
          previous = SortKey.key_between(previous, nil, pass.device)
          conn.exec(<<-SQL, id, previous, block.text, block.rich_spans, block.stable_id)
            INSERT INTO guidance_blocks (note_id, ordinal, text, rich_spans, stable_id)
            VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
            SQL
        end
      end

      # ADR-0052: remarks, over the same population for guidance's reason
      # -- they are inside the note hash. After the blocks, so
      # `Annotations.write` retires a remark whose line the target lacks.
      #
      # **A revert removes remarks the target does not hold**, and that
      # is the one place a remark row is deleted: the file is being made
      # to *be* the target, and a row outside its tree would fail the
      # rebuilt-hash comparison `revert!` ends with.
      pass.rewrite.each do |(_, note)|
        conn.exec "DELETE FROM annotations WHERE note_stable_id = :sid", note.stable_id
      end
      pass.rewrite.each do |(_, note)|
        pass.store.annotations_of(note).each do |a|
          Annotations.write(conn, Annotations::Annotation.new(a.stable_id, note.stable_id,
            a.line_stable_id, a.author, a.at, a.line_text, a.text, nil,
            a.removed, a.removed_seq, a.removed_at))
        end
      end

      # Attachments, over the same population for the same reason: they
      # are inside the note hash, and a re-created note's rows went with
      # the cascade. Modelled on `SyncExchange.match_attachments!`.
      write_attachments!(conn, attach)

      # Correct only while `apply!` has exactly one caller, `revert!`,
      # whose whole job is to make the file *be* the target: the DELETE
      # inside has no WHERE. A second caller -- a drain, a partial
      # checkout -- would inherit a line that empties the file's pins,
      # and should not; measured 2026-09-08, `import.cr` names this
      # method only in comments.
      restore_settings(conn, pass, target)
    end

    # One note's attachments, set against what its rows hold now.
    private record AttachPlan,
      id : Int64,
      drop_sqlar : Array(String),
      drop_files : Array(Int64),
      drop_shortcuts : Array(Int64),
      add : Array({String, String?, Bytes}),
      add_shortcuts : Array({String, String, String?})

    # The attachments pass's plan for every note in `pass.rewrite`, or a
    # `Checkout::Error` naming each file the target lists whose bytes (or,
    # for a shortcut, whose row to copy) are not in this file. Writes
    # nothing. A note whose rows already match plans nothing.
    private def self.plan_attachments(pass : Pass) : Array(AttachPlan)
      found = {} of String => Bytes?
      missing = [] of String
      plans = [] of AttachPlan
      pass.rewrite.each do |(id, note)|
        if plan = plan_note_attachments(pass.conn, id, note, found, missing)
          plans << plan
        end
      end
      unless missing.empty?
        raise Error.new("attachments the checkout cannot restore, their bytes are not in this file -- rolled back:\n" +
                        missing.join("\n"))
      end
      plans
    end

    # One note's plan, nil when its rows already match. `found` caches the
    # bytes looked up by content hash; `missing` collects what is gone.
    private def self.plan_note_attachments(conn : DB::Connection, id : Int64, note : Merkle::NoteObject,
                                           found : Hash(String, Bytes?), missing : Array(String)) : AttachPlan?
      attachments = Attachments.new(conn)
      sqlar_keys = Set({String, String?, String}).new
      linked_keys = Set(String).new
      drop_sqlar = [] of String
      drop_files = [] of Int64
      drop_shortcuts = [] of Int64
      add = [] of {String, String?, Bytes}
      add_shortcuts = [] of {String, String, String?}

      wanted_files = note.attached.files.map { |f| {f.filename, f.mime, f.content_hash} }
      wanted_linked = note.attached.linked.map(&.content_hash).to_set
      wanted_shortcuts = note.attached.shortcuts.map(&.filename)
      have_shortcuts = Set(String).new

      attachments.list(id).each do |a|
        if a.kind.shortcut?
          sid = a.shortcut_id.not_nil!
          if wanted_shortcuts.includes?(a.filename) && have_shortcuts.add?(a.filename)
            next
          end
          drop_shortcuts << sid
        elsif a.kind.sqlar?
          key = {a.filename, a.mime, SyncExchange.stored_hash(conn, a)}
          next if wanted_files.includes?(key) && sqlar_keys.add?(key)
          drop_sqlar << a.sqlar_name
        else
          hash = SyncExchange.stored_hash(conn, a)
          next if wanted_linked.includes?(hash) && linked_keys.add?(hash)
          drop_files << a.file_id.not_nil!
        end
      end

      need = ->(filename : String, mime : String?, hash : String) do
        bytes = found.fetch(hash) { found[hash] = Attachments.local_bytes(conn, hash) }
        if bytes
          add << {filename, mime, bytes}
        else
          missing << "#{note.title}: #{filename} (#{hash[0, 8]})"
        end
      end
      wanted_files.each do |(filename, mime, hash)|
        need.call(filename, mime, hash) unless sqlar_keys.includes?({filename, mime, hash})
      end
      note.attached.linked.each do |l|
        need.call(l.name || l.content_hash, l.mime, l.content_hash) unless linked_keys.includes?(l.content_hash)
      end
      wanted_shortcuts.each do |filename|
        next if have_shortcuts.includes?(filename)
        row = conn.query_one?("SELECT external_path, origin FROM shortcuts WHERE filename = ? LIMIT 1",
          filename, as: {String, String?})
        if row
          add_shortcuts << {filename, row[0], row[1]}
        else
          missing << "#{note.title}: #{filename} (shortcut)"
        end
      end
      return nil if drop_sqlar.empty? && drop_files.empty? && drop_shortcuts.empty? && add.empty? && add_shortcuts.empty?
      AttachPlan.new(id, drop_sqlar, drop_files, drop_shortcuts, add, add_shortcuts)
    end

    private def self.write_attachments!(conn : DB::Connection, plans : Array(AttachPlan)) : Nil
      attachments = Attachments.new(conn)
      plans.each do |plan|
        plan.drop_sqlar.each { |name| conn.exec "DELETE FROM sqlar WHERE name = ?", name }
        plan.drop_files.each { |fid| conn.exec "DELETE FROM note_files WHERE note_id = ? AND file_id = ?", plan.id, fid }
        plan.drop_shortcuts.each { |sid| conn.exec "DELETE FROM shortcuts WHERE id = ?", sid }
        plan.add.each { |(filename, mime, bytes)| attachments.insert_unhashed(conn, plan.id, filename, bytes, mime) }
        plan.add_shortcuts.each do |(filename, path, origin)|
          conn.exec "INSERT INTO shortcuts (note_id, filename, external_path, origin) VALUES (?, ?, ?, ?)",
            plan.id, filename, path, origin
        end
      end
    end

    # The target root's pins become the file's pins (ADR-0040 §7).
    #
    # Not tidiness. `revert!` rebuilds the tree afterwards and refuses
    # unless the rebuilt root *is* the target, and since `burl-tree-v2`
    # the root names the file's settings object -- so a checkout that
    # left `file_settings` alone would rebuild a root carrying today's
    # pins, not the target's, and refuse whenever a pin had moved since
    # the root was recorded. Restoring them here is what makes the
    # equality below hold for a v2 target at all; a `burl-tree-v1` target
    # has no settings field, reads as no pins, and meets #479's equality
    # for the same reason every pre-bump root does.
    #
    # Every row goes, known keys and unknown alike, because every row
    # was in the hash. `device` is this one and `updated_at` is now: the
    # person reverting is the writer, and a drain reading that evidence
    # later is reading a true statement about who last set the value.
    private def self.restore_settings(conn : DB::Connection, pass : Pass, target : String) : Nil
      settings = pass.store.root_settings(target)
      conn.exec "DELETE FROM file_settings"
      return unless settings
      settings.pairs.each do |(key, value)|
        conn.exec(<<-SQL, key, value, pass.device)
          INSERT INTO file_settings (key, value, device) VALUES (:key, :value, :device)
          SQL
      end
    end

    # One note of the target tree: write its row if it differs, recurse
    # into its children either way.
    #
    # "Differs" is one hash comparison, and it is exact rather than
    # heuristic: a note's hash covers its identity, its row fields, its
    # blocks *and its children's hashes* (`Merkle.serialize_note`), so a
    # matching stored hash proves the row and its blocks are already
    # byte-identical — the walk still descends, because the *rows* under
    # it are cheap to confirm and the `wanted` set needs every stable id
    # regardless.
    #
    # Writes an archived note's row and blocks without asking `ReadOnly`:
    # this is `ReadOnly::Bypass::Checkout`, a replay of a tree that
    # existed, named there so the exceptions can be enumerated.
    #
    # Every scalar the note object carries is written, `archived` and
    # `extension` included (plan 285, lane-285b). Until 2026-10-14 those
    # two were left as they were, so a revert across an archive, or an
    # extension change, rebuilt a tree that was not the target, and the
    # equality gate refused it ("rebuilt to X, not Y";
    # `checkout_archive_spec.cr`).
    private def self.upsert(pass : Pass, hash : String, parent_id : Int64?) : Nil
      note = pass.store.note_object(hash)
      pass.wanted << note.stable_id
      id = pass.ids[note.stable_id]?
      archived = note.archived ? 1 : 0
      # ADR-0066: a revert across a delete or a restore rebuilds the
      # target's `deleted` as it does `archived`.
      deleted = note.deleted ? 1 : 0
      if id
        unless pass.hashes[id]? == hash
          pass.conn.exec(<<-SQL, parent_id, note.sort_key, note.title, note.icon, note.format, note.extension, note.rich_spans, archived, deleted, id)
            UPDATE notes
            SET parent_id = :parent_id, sort_key = :sort_key, title = :title,
                icon = :icon, format = :format, extension = :extension,
                rich_spans = :rich_spans, archived = :archived, deleted = :deleted
            WHERE id = :id
            SQL
          pass.rewrite << {id, note}
        end
      else
        # Body starts empty and is materialised by the block triggers as
        # the blocks land — the same path every ordinary writer takes.
        pass.conn.exec(<<-SQL, parent_id, note.sort_key, note.title, note.icon, note.format, note.extension, note.rich_spans, archived, deleted, note.stable_id)
          INSERT INTO notes (parent_id, sort_key, title, body, icon, format, extension, rich_spans, archived, deleted, stable_id)
          VALUES (:parent_id, :sort_key, :title, '', :icon, :format, :extension, :rich_spans, :archived, :deleted, :stable_id)
          SQL
        id = pass.conn.scalar("SELECT last_insert_rowid()").as(Int64)
        pass.ids[note.stable_id] = id
        pass.rewrite << {id, note}
      end
      note.children.each { |child| upsert(pass, child, id) }
    end
  end
end
