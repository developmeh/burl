require "db"
require "./sort_key"
require "./terminal_text"
# #563, ADR-0044 §1: `burl.db.migrate` and its per-step children.
require "./trace"
require "./device_id"
require "./wiki_links"
require "./rich_spans"
require "./blocks"
require "./merkle"
require "./notes"

module Burl
  # Forward-only schema migration, run from `Database.open`.
  #
  # burl is going to a new major version and backwards compatibility with
  # 0.x *behaviour* is explicitly not required — but a `.burl` on somebody's
  # disk holds their notes, and the file is the whole product (ADR-0010:
  # one portable file you can mail to somebody). So the schema changes and
  # the data comes with it.
  #
  # ## What decides whether a step runs (ADR-0025, ticket #162)
  #
  # **The schema, and never the version number.** Every step below asks
  # for the thing it creates -- a column, a table, an index, a CHECK, the
  # serialisation tag on the live tree -- and runs when that thing is
  # absent, whatever `PRAGMA user_version` claims.
  #
  # That is not fastidiousness. `user_version` is a single integer with no
  # owner, and burl has had three lineages allocating from it at once: the
  # shader branch stamped 7 and history-153 stamped 8 into `.burl` files
  # in daily use, off a master that was at 6, and neither branch was ever
  # pushed. The numbers are in the files anyway. A step guarded
  # `version < N && !probe` short-circuits on the number, so a file some
  # *other* lineage stamped above N arrives missing the thing, fails the
  # version test, and is skipped **in silence** -- nothing raises, and the
  # probe that would have caught it is sitting behind the guard that
  # skipped it. That shipped: a file with `objects` missing and a
  # `user_version` of 3 or more reached the end of this method with no
  # object store at all.
  #
  # Taking a number above the others only clears them by luck of
  # ordering. 9 clears 7 and 8; it does nothing about the 10 that the next
  # branch cut from here will take, and two such branches already exist.
  # So the number is not raised into safety, it is removed from the
  # decision. What it costs is one `pragma_table_info` or one
  # `sqlite_schema` lookup per step per open, and what it buys is that a
  # step is idempotent and order-independent by construction.
  #
  # Two consequences worth stating because they are easy to undo:
  #
  #   - **A step that does several things needs a probe per thing.** One
  #     guard over all of them reads the first answer and skips the rest.
  #     `#to_v3` and `#to_v5` are both written that way.
  #   - **A step has to report honestly whether it wrote anything**, since
  #     `Database.open` turns that into "rebuild ADR-0011's lean ZIP
  #     tail". Under-reporting is the dangerous direction. With the
  #     numbers gone, "this step ran, so it wrote" is no longer true by
  #     construction, and each step returns what it actually did.
  #
  # ## Where the version lives, now that it is bookkeeping
  #
  # In the database header, written by the last line of schema.sql. A
  # database created from that file is stamped current and never migrated;
  # a `.burl` written before the version existed reads 0, which is
  # SQLite's default and therefore also what every pre-existing file
  # already says without anybody having planned for it. It is still
  # stamped at the end of a run -- **forward only**, so a file another
  # lineage carried to 12 keeps 12 rather than being dragged back to 9.
  #
  # It is read **inside** the write transaction, not before it, and so is
  # every probe. burl and `burl-mcp` can open the same file at the same
  # moment (ADR-0015), and two processes that both saw "no `objects`
  # table" outside a transaction would both try to build it -- the second
  # one dropping what the first had just finished writing.
  # `BEGIN IMMEDIATE` takes the write lock first, so the loser of that
  # race probes a schema that already has everything and does nothing.
  #
  # ## Accepts are kept as they are (ADR-0077)
  #
  # An accept made since format 46 counts after every later step, while the
  # text and what it does are the same (Paul, 2026-12-27). Its signature
  # covers what the row stores and the text's hash, so:
  #
  #   - **A step keeps every row of `guidance_acceptance` and
  #     `recipe_acceptance`, of every computer, byte for byte**, the
  #     signature, the counter, the time and the reach text included. It
  #     signs nothing: the computer that upgrades a file has no key for
  #     another's rows.
  #   - **A change to a hash or to a signed statement keeps the old rule** as
  #     a frozen function, and a row counts if it verifies under the rule it
  #     was made with. That is so for a change with no step here, too.
  #   - **A new format needs a stored notebook** in
  #     `spec/fixtures/accepts/`. `accepts_survive_upgrades_spec.cr` is red
  #     until there is one.
  #
  # ## Titles are copied as they are
  #
  # Every table rebuild below copies `notes.title` without
  # `Notes.fold_title`. A migration rewrites a file's shape and never its
  # content, and a title folded here would change the note's hash under
  # every peer that holds the old one (plan 285, BUG NULTITLE).
  module Migrate
    class Error < Exception
    end

    # The version schema.sql stamps. Bump both together, and add a step
    # below in the same commit, with a stored notebook of the new format
    # ("Accepts are kept as they are", above).
    #
    # **It is bookkeeping, not control flow** (ticket #162). No step
    # branches on it; see the module comment. What it is still good for
    # is telling a human, or a bug report, roughly which schema a file was
    # last written by -- and that is worth keeping precisely because it is
    # the thing an integer with three uncoordinated allocators can still
    # honestly do.
    #
    # **It jumps 6 -> 10, and the gap is deliberate** (tickets #160,
    # #153, #149). 7, 8 and 9 are each stamped into `.burl` files
    # somebody is using -- 7 by the shader lineage's step, 8 by this
    # lineage's own `merkle_roots.kind` step before it rebased, 9 by
    # `notes.extension` on master. Taking a number already in the wild
    # would mean two different schemas that `PRAGMA user_version` cannot
    # tell apart.
    #
    # 8 is the one worth naming, because it was ours. Master's copy of
    # this comment predicted the resolution exactly -- "a branch cutting
    # from here is free to take 10" -- and that is all this is. The only
    # files ever stamped 8 are this worktree's playgrounds, and they come
    # forward like any other file: the steps below probe for what they
    # create, find it already there, and do nothing but let the number
    # move.
    #
    # The gap is kept rather than closed because it is now
    # *documentation of a real collision*, and because closing it would
    # buy nothing: no guard reads this number, so which value it holds
    # cannot make a step run or not run.
    #
    # **It stayed at 9 through ticket #169**, which rehashes every note
    # into `burl-note-v3`. That step changes no schema -- not a table, not
    # a column, not an index -- so a file it has run on and a file it has
    # not are the same database as far as this number describes one, and
    # `migrate_spec.cr` compares a migrated file's `sqlite_schema` against
    # a fresh one's on exactly that understanding. The serialisation
    # version it *does* change is recorded where it has always been: in
    # the first field of every note object. See `#live_tree_current?`.
    #
    # **11 (ADR-0026's proposed fourth kind, ticket #195).**
    # `merkle_roots.kind`'s CHECK widens again, to admit `'checkpoint'`
    # beside `'live'`, `'pin'` and `'history'` -- the same table-rebuild
    # shape `#to_v10` used to add `kind` in the first place, run a second
    # time to widen a CHECK that still cannot be `ALTER`ed. Guarded the
    # same way every step past #162 is: by asking `merkle_roots`'s stored
    # DDL whether `'checkpoint'` is already in it, not by the number.
    #
    # **12 is the personal dictionary** (ADR-0022, ticket #116): one new
    # table, `dictionary`, holding the words a person told burl to stop
    # flagging. That ticket was filed saying "schema v6", which was true
    # when it was written and had been wrong for five versions by the
    # time anybody read it -- a good illustration of why nothing here
    # branches on the number any more. The step below asks whether the
    # table is there.
    #
    # **13 is the shader lineage arriving** (ADR-0023 section 1, ticket
    # #121), and it is the paragraph about 7 being paid off rather than a
    # new allocation. That branch stamped **7** and guarded its step
    # `version < 7 && to_v7(conn)` -- the exact `&&` #162 exists to
    # remove, written before #162 existed. Merging it back could not keep
    # either half. The number is taken: master passed through 7, 8 and 9
    # while the branch sat, so a `.burl` the *current* master has opened
    # reads 12, would fail `version < 7`, and would be skipped in silence
    # with no `shaders` table -- which is #160's failure exactly, on the
    # lineage whose stamp is the reason #160 was written.
    #
    # **And it is 13 rather than 12 because the same thing happened
    # again.** The branch renumbered 7 to 12 in August; master shipped
    # #116's `dictionary` at 12 while it went on sitting; the collision
    # was found on 2026-09-02 and the step moved a second time. That is
    # three allocations of one integer by three lineages, and it is worth
    # writing down that the *cost* of the second move was zero: renaming
    # `#to_v12` to `#to_v13` changed no behaviour on any file, because
    # the guard is `#table?(conn, "shaders")` and nothing reads the
    # number. Under the pre-#162 rule the same move would have silently
    # skipped the step on every file already stamped 12.
    #
    # **14 is `notes.view`** (ticket #325): which rendering a note opens
    # in, `NULL` for the format's own. It is the first number in a long
    # while nobody had to fight over, and the reason belongs beside the
    # paragraph above rather than instead of it -- #325 was filed
    # *predicting* the collision, because master was at 12 and the
    # shader lineage was already at 13, so this feature's step would
    # have been a second `#to_v13`. Then ADR-0023 merged, there was one
    # lineage again, and 14 was simply free. The ticket listed three
    # ways out and the one that happened is the one the shader work had
    # recommended on its own account: land the long-lived branch.
    #
    # It is also the first step here that is a bare `ALTER TABLE ADD
    # COLUMN` -- see `#to_v14` for why this one does not need `#to_v9`'s
    # whole-table rebuild for a job that looks identical.
    #
    # **15 is `write_conflicts`** (ticket #338): where a concurrent-write
    # collision goes now that it is a queued, resolvable thing rather
    # than two versions of a line silently written into the body. Free
    # for 14's reason and with 14's lack of drama, which is what one
    # lineage buys.
    #
    # `#to_v15` is the first step here that creates a table **and** an
    # index, and it probes for each separately rather than treating
    # either as proof of the other. That is #162's "a step that does
    # several things needs a probe per thing" taken literally: the two
    # statements are not one atom to any file that met a build between
    # them, and one guard over both would leave such a file with the
    # table, no index, and nothing saying so.
    #
    # **16 is `file_chunks.size_raw`** (ticket #398): what a tier-2 chunk
    # inflates to, so a ranged read can seek to the chunk holding byte N
    # instead of inflating the N-1 chunks in front of it. `#to_v16` is
    # `#to_v15`'s shape -- a column and an index, one probe each -- and
    # backfills nothing, which its own comment argues at length.
    #
    # **17 is `object_edges` becoming `WITHOUT ROWID`** (ticket #447): a
    # storage clause, not a column, so `#to_v17` is `#widen_object_kinds`'
    # shape rather than `#to_v15`'s -- create, copy, drop, rename --
    # made shorter by `object_edges` having no inbound foreign key to
    # protect from a mid-rebuild re-parse. Rewrites the largest table in
    # every existing `.burl` and changes not one byte anybody can read
    # back through SQL; only the file gets smaller.
    #
    # **18 is `file_settings`, `'settings'` in `objects.kind`, and the
    # root tag moving to `burl-tree-v2`** (ADR-0040, ticket #49). Three
    # probes in `#to_v18`, and the third one is the shape 0025's rule 4
    # was written for: the root's serialisation changes, the guard
    # below reads a note's tag and cannot see a root's, so the step
    # drops the live root and hands the rebuild to the branch that
    # already means *rebuild*.
    #
    # **21 is 'every hash becomes a 32-byte BLOB' and
    # `burl-note-v5`/`burl-tree-v3`** (#542), migrated by clearing the
    # object store and rebuilding the live tree from `notes`/`blocks`.
    # It is above the rehash for `#to_v18`'s reason and one more of its
    # own: it drops `merkle_roots` outright, so the guard below has no
    # live root to read a tag off and the rebuild branch is what
    # repopulates the store.
    #
    # **22 is `notes.archived`** (#538): the flag that decides whether a
    # note may be written to, and therefore a field
    # `Merkle.serialize_note` covers. It is an `ALTER TABLE ADD COLUMN`
    # and rewrites no row, so it sits between `#to_v21` and the rehash
    # rather than among the steps that have to precede v21.
    #
    # **23 is `guidance_blocks`, `'guidance'` in `objects.kind`, and
    # the note tag moving to `burl-note-v7`** (#525). It creates one
    # table, widens one CHECK, and rewrites no existing row -- so it
    # sits beside v22 rather than among the steps that have to precede
    # v21, and above the rehash for `#to_v18`'s reason: `Merkle#compute`
    # reads `guidance_blocks` to build a note's guidance object, so the
    # table has to exist before the tree is built.
    #
    # **24 is `merge_conflicts.block_set`** (#525): which block set a
    # queued row's `block_stable_id` names, so a guidance conflict is an
    # ordinary one. An `ALTER TABLE ADD COLUMN` with a CHECK on the new
    # column alone -- `#to_v22`'s shape, legal on a populated STRICT
    # table and rewriting no row. It is the only step here that is
    # indifferent to the rehash: `merge_conflicts` is not a table
    # `Merkle.serialize_note` reads.
    #
    # **26 is `bindings`** (ADR-0024, slice 7 of #250's plan): one table
    # and one trigger, region to shader. `#to_v13`'s shape -- two
    # statements under one probe -- and `#to_v24`'s indifference to the
    # rehash for a stronger reason than that step has: no column of it
    # is read by `Merkle.serialize_note` *or* by `.serialize_root`, and
    # schema.sql argues beside the table why keeping it out of the tree
    # is the decision rather than the default. 25 has no entry in this
    # list; schema.sql's ladder at the bottom of the file is the one
    # that is complete.
    #
    # **27 is `annotations`** (ADR-0052): one table, two indexes, three
    # triggers on `blocks`, and two more `objects.kind` values. No rehash:
    # an unannotated note still serialises as `burl-note-v7`, so the
    # tree a file arrives with is already current.
    #
    # **30 is `imports.copy_id` without its foreign key** (BUG FORGETFK,
    # plan 280). A drain's record outlives the copy record it names, so
    # `forget` on a drained copy stops failing. A table rebuild, since a
    # foreign key cannot be dropped by `ALTER`. Nothing hashed, so no
    # rehash. See `#to_v30`.
    #
    # **31 is ADR-0054's held proposal, and TABLE-RESOLVE's cell** (plan
    # 280 MR-SCHEMA, plan 1009 slice 10; Paul batched the two into one
    # format change). `imports` gains a state and a superseding import,
    # `merge_conflicts` is rebuilt with a cell and three columns for who
    # answered a row and how to undo it, and `senders` is new. Nothing
    # here is hashed, so no rehash. See `#to_v31`.
    #
    # **32 is plan 411's identity tables** (SLICE ID1-SCHEMA): six new
    # tables of statements -- who wrote a line, the keys, alias
    # certificates, cross-signatures and signed roots. Outside the hash
    # and altering nothing, so no rehash. See `#to_v32`.
    #
    # **33 is ADR-0055, a drain that carries attachments** (plan 280,
    # #588). `merge_conflicts` is rebuilt so `kind` admits `attachment`
    # and gains the `attachment` column naming the file; `shortcuts` gains
    # `origin` and `imports` gains `carried_attachments` and
    # `skipped_attachments`, all by `ALTER`.
    # Attachments were already hashed, so no rehash. See `#to_v33`.
    #
    # **34 is the recipe format** (plan 430, slice 2): `notes.format`
    # admits `recipe`, by the same rebuild v19 made for `view`. See
    # `#to_v34`.
    #
    # **35 is a recipe's accepted reach** (plan 430, slice 4a):
    # `recipe_acceptance` gains `reach`, the verb notes a recipe calls at
    # any depth with the hash each was accepted at, by `ALTER`. A table
    # outside the hash, so no rehash. See `#to_v35`.
    #
    # **36 is three costs of every edit and save** (plan 1509, Paul
    # 2026-11-20): `notes_fts_au` fires only on the columns it reads, and
    # `notes` gains `notes_updated_at_idx` and `notes_archived_idx`.
    # Nothing hashed moves, so no rehash. See `#to_v36`.
    #
    # **37 is a notebook's id and a served fork's holder** (plan 1629,
    # ADR-0059, Paul's D12 and D13): the table `notebook_identity` and the
    # column `published_copies.holder`. Both outside the hash, so no
    # rehash, and both are structure older builds do not declare, so every
    # burl at 36 or older opens a v37 file read-only (ADR-0025). See
    # `#to_v37`.
    #
    # **38 is a key revocation** (plan 411, SLICE F4b, note 1862): the table
    # `key_revocations`, new and empty, one row per signed revocation of a
    # machine's key. Outside the hash, so no rehash, and structure older
    # builds do not declare, so every burl at 37 or older opens a v38 file
    # read-only (ADR-0025). See `#to_v38`. v38 also carries `recipe_runs`,
    # `stamps` and `stamp_removals`, and the sync record (`sync_peers`,
    # `sync_peer_roots`, plan 247 slice B), each created when absent.
    #
    # **39 is a deleted note** (ADR-0066, plan 285 DELETEGUARD F1): the
    # column `notes.deleted`, and notes deleted by position before it
    # converted once. Inside the hash through the note tag, so the notes in
    # Deleted rehash into `burl-note-v11` to `-v14` and no other note
    # moves. A column older builds do not declare, so every burl at 38 or
    # older opens a v39 file read-only. See `#to_v39`.
    # v39 also carries `note_log` (ADR-0067, plan 285 F2), a table outside the
    # hash. See `#to_v39_note_log`.
    #
    # **40 is trust, and a durable arrival order** (plan 411, REVIEW 2187,
    # Paul's item 4: "v40, all three together, after v39 ships"). The tables
    # `trust_records` and `guidance_writes`, new and empty, and
    # `line_attributions` rebuilt with `arrival INTEGER PRIMARY KEY`, its
    # rowid made a column so VACUUM keeps it. All outside the hash, so no
    # rehash. Structure older builds do not declare, so every burl at 39 or
    # older opens a v40 file read-only (ADR-0025). **Every v40 step lives in
    # `#to_v40`**, so a later change that rides v40 (Paul: format bumps ship
    # together) joins it there.
    #
    # **41 is shader signatures** (plan 411, REVIEW 2247, SHADER-TRUST). The
    # table `shader_writes`, new and empty: who wrote each shader source, and
    # the signature that lets it draw without asking. Outside the hash, so no
    # rehash. A table older builds do not declare, so every burl at 40 or
    # older opens a v41 file read-only (ADR-0025). Its own number rather than
    # a part of v40: v40 had run on notebooks before this landed, and a step
    # that has run is frozen. See `#to_v41`.
    #
    # **42 is the write log** (plan 2320, ADR-0070, WLOG-1). The table
    # `write_log`, new and empty, frozen in its shape from here on, and
    # `note_log.via`, NULL on every existing row. Both outside the hash, so
    # no rehash. A table and a column older builds do not declare, so every
    # burl at 41 or older opens a v42 file read-only (ADR-0025). See
    # `#to_v42`.
    #
    # **43 is the proposal pane** (plan 280, MR-PANE, note 1068).
    # `imports.source_name`, `applied_notes` and `applied_blocks`, columns older
    # builds do not declare, and `merge_conflicts.resolution = 'superseded'`,
    # a value with no DDL that an older build would read as an answer. All
    # outside the hash, so no rehash. Every burl at 42 or older opens it
    # read-only (ADR-0025). See `#to_v43`.
    #
    # **44 is the per-note attachment filename** (plan 280, #418-b, Paul
    # 2026-09-08: "(b) when #60 lands"). `note_files.filename`, NOT NULL,
    # by rebuild, filled from `files.name_hint`, so every note object
    # hashes as it did and nothing rehashes. A column older builds do not
    # declare, and one their INSERTs leave out, so every burl at 43 or
    # older opens a v44 file read-only (ADR-0025). See `#to_v44`.
    #
    # **45 is a counter on a guidance write** (plan 2542, REVIEW 2559 item
    # 7 and REVIEW 2561). `guidance_writes.counter`, in the primary key, by
    # rebuild, 0 on every existing row, so a signed write of a note's
    # guidance has an order that travels with it. Outside the hash, so no
    # rehash. A column older builds do not declare, so every burl at 44 or
    # older opens a v45 file read-only (ADR-0025). `guidance_acceptance.
    # at_counter` rides it, a column on this machine's own table. See
    # `#to_v45`.
    #
    # **46 is a signature on every accept** (plan 2542).
    # `guidance_acceptance.signature` and `recipe_acceptance.signature`,
    # NULL on every existing row. Both this computer's own, outside the
    # hash, so no rehash. Columns older builds do not declare, so every
    # burl at 45 or older opens a v46 file read-only (ADR-0025). The step
    # signs nothing. See `#to_v46`.
    CURRENT_VERSION = 46

    # The format a `.burl` is stamped with, read off its SQLite header
    # (`PRAGMA user_version` is the four big-endian bytes at offset 60),
    # or nil when the file is not a SQLite database. Read with plain file
    # I/O and no SQLite connection, so nothing can migrate the file,
    # switch its journal mode or write to it at all.
    #
    # The header can trail the WAL: a write not yet checkpointed into the
    # file is not in it. Every migration here ends in a checkpoint
    # (`Database.open` saves after one), so the WAL can only hold a newer
    # stamp than the header, never an older one.
    #
    # A file this process holds is asked through its open connection
    # (`Database.held_version`), which can also see a newer stamp.
    def self.stamped_version(path : String) : Int32?
      return Database.held_version(path) if Database.held_by_this_process?(path)
      File.open(path, "rb") do |file|
        header = Bytes.new(100)
        return nil unless file.read(header) == 100
        return nil unless String.new(header[0, 16]) == "SQLite format 3\0"
        IO::ByteFormat::BigEndian.decode(Int32, header[60, 4])
      end
    end

    # Why `serve --no-migrate=true` will not open `path`, or nil when it
    # may (plan 1507, REVIEW 1586: Paul, "Inside serve: --no-migrate").
    # Opening a notebook brings it to this build's format, one way, and a
    # notebook that burl-ui on the same machine cannot write any more is
    # how a newer burl-mcp left burl.burl on 2026-11-18 (v33 to v34). So
    # a file in any other format is refused, older or newer, and left as
    # it was. A missing file is not this check's to report.
    #
    # `upgrade` is the command that brings an older file up on purpose,
    # as the caller would run it: `burl-backend router upgrade NAME` for an
    # attached notebook, `burl-backend upgrade PATH` otherwise (plan 1723
    # UPGRADE; Paul, 2026-12-08: a headless machine cannot open a file in
    # burl-ui).
    def self.no_migrate_refusal(path : String, upgrade : String) : String?
      return nil unless File.exists?(path)
      stamped = stamped_version(path)
      return "not serving #{path}: it is not a notebook this burl can read (no SQLite header)" unless stamped
      return nil if stamped == CURRENT_VERSION
      if stamped > CURRENT_VERSION
        return "not serving #{path}: it is notebook format v#{stamped}, newer than this burl-backend " \
               "(v#{CURRENT_VERSION}); nothing was changed. Update burl to serve it"
      end
      "not serving #{path}: it is notebook format v#{stamped} and this burl-backend is v#{CURRENT_VERSION}, " \
      "so opening it would migrate it to v#{CURRENT_VERSION}; nothing was changed. " \
      "Run `#{upgrade}` to upgrade it, or serve it with the burl that matches it"
    end

    V1_INSERT = <<-SQL
      INSERT INTO notes_new
          (id, parent_id, sort_key, title, body, icon, created_at, updated_at,
           format, rich_spans, stable_id)
      VALUES (:id, :parent_id, :sort_key, :title, :body, :icon, :created_at,
              :updated_at, :format, :rich_spans, :stable_id)
      SQL

    # Brings `db` up to `CURRENT_VERSION`, returning true if anything was
    # actually rewritten — `Database.open` uses that to decide whether the
    # ZIP lean tail needs rebuilding, since a migration is a write and
    # ADR-0011's iron rule is that any write that grows the database
    # clobbers the tail.
    #
    # `parent` is #563's one concession to the absence of ambient
    # context (ADR-0044 §6 propagates none): `Database.open` hands its
    # own `burl.db.open` span in so the ladder is a child of the open it
    # happened inside rather than a trace nobody can join to it. Nil
    # everywhere else, including every spec that drives this directly,
    # and a nil parent is a root span rather than an error.
    #
    # **Cyclomatic complexity 31 against the tree's limit of 30, and
    # the exemption is here rather than a refactor being pretended
    # at.** `#to_v26` is the step that crossed it, and it did so by
    # adding exactly one guarded call to an ordered ladder -- which is
    # what *every* schema step adds, so this is the first of an
    # unbounded series rather than a threshold this method happened to
    # trip. The metric is counting how many schema versions exist.
    #
    # The refactor the gate is asking for would split the ladder, and
    # the ladder's order is the thing it exists to state: v3 before v4
    # because one hashes what the other rewrites, v18 directly above
    # the rehash because the rebuild reads the table it adds, v21 after
    # everything that rewrites a hashed row. A seam through that list
    # puts an arbitrary boundary inside an ordering argument, and the
    # two halves would have to be read together anyway to check it.
    # Each arm is also independent of every other -- one probe, one
    # call, one comment -- which is the property that makes a high
    # count here mean something different from a high count in
    # `app_markdown.cr:555`, where the branches read shared state.
    #
    # `.ameba.yml` names this shape as the sanctioned escape and asks
    # for the argument at the site, which is what this paragraph is.
    # Raising `MaxComplexity` was the alternative and is worse: it
    # would silence the gate for every method in the project to buy
    # one line here, and it would have to be raised again at v27.
    # ameba:disable Metrics/CyclomaticComplexity
    def self.run(db : DB::Database, device : String = DeviceId.current,
                 parent : Burl::OTel::Span? = nil,
                 known_tags : Enumerable(String) = Merkle::ALL_TAGS) : Bool
      Trace.tracer.span("burl.db.migrate", parent: parent) do |span|
        migrated = false
        db.using_connection do |conn|
          # `PRAGMA foreign_keys` is a no-op inside a transaction, so this
          # has to happen before `BEGIN` — and it has to happen at all,
          # because step 6 below drops `notes`, which is the target of
          # `ON DELETE CASCADE` from `links`, `sqlar`, `note_files` and
          # `shortcuts`. With foreign keys on, that one statement would take
          # every link and every attachment in the file with it. That is not
          # a hypothetical: flipping this one word to ON fails five of
          # `migrate_spec.cr`'s eight examples, which is how it was checked
          # rather than assumed.
          conn.exec "PRAGMA foreign_keys = OFF"
          begin
            WriteTransaction.begin!(conn)
            begin
              # What this transaction has changed, read before any step
              # runs, for `#check_foreign_keys` at the bottom (plan 281,
              # OPENFAST).
              before = Writes.of(conn)
              # `version` is read for one purpose only, and it is worth
              # saying which now that no step branches on it: the stamp at
              # the bottom. Every guard below asks the *schema* what it is
              # missing (ADR-0025, ticket #162). See the module comment for
              # why the number stopped being control flow.
              version = conn.scalar("PRAGMA user_version").as(Int64)
              # #563: the number the file ARRIVED at. `to_version` below
              # is a constant of this binary, so on its own it says
              # nothing; the pair is what makes #542's skew -- a file
              # stamped at one version under a binary expecting another
              # -- a thing a trace can show.
              span.attributes["burl.db.migrate.from_version"] = version
              if !stable_id_column?(conn)
                step(span, "v1") { to_v1(conn, device) }
                migrated = true
              end
              # After v1, not instead of it: v2 writes `stable_id`s into
              # body text, so it needs the column v1 adds. A 0.x file gets
              # every step in one pass, in this order.
              #
              # The left half of that `&&` is **not** a number wearing a
              # probe's clothes, and the distinction is the one thing in
              # this file that has to be read carefully rather than
              # pattern-matched. `#bodies_are_stored_text?` does not claim
              # "this step has already run"; it claims "this step's write
              # path is still this file's write path". v2 writes
              # `notes.body` with an UPDATE, and from v5 onwards
              # `notes.body` is a trigger-maintained concatenation of
              # `blocks.text` -- so on a file with `blocks`, that UPDATE
              # does not merely do unnecessary work, it desynchronises the
              # column from the rows it is derived from, and the next block
              # edit silently throws the binding away. The question of
              # whether the step is *needed* is answered where it belongs,
              # inside `#to_v2`, which computes exactly the set of bindings
              # missing and returns false when it is empty.
              migrated = true if bodies_are_stored_text?(conn) && step(span, "v2") { to_v2(conn) }
              # v3 before v4, and this order is load-bearing rather than
              # incidental: v2 rewrites body text and v3 hashes body text.
              # Building the tree first would record hashes for bodies that
              # are about to change, leaving every note's hash wrong on a
              # file that has never synced -- and wrong *silently*, since
              # nothing compares a hash until a second device exists.
              #
              # The guard used to be `version < 3 && !table?(conn,
              # "objects")` and that combination had a live bug in it,
              # named in #169's report: a file with `objects` missing and a
              # `user_version` of 3 or more short-circuits on the number,
              # so the step never runs, `#live_tree_current?` sees no
              # `objects` table and answers "current", and the file reaches
              # the end of `.run` with no object store at all and nothing
              # saying so. The probes now live inside the step, one per
              # table -- see `#to_v3`.
              migrated = true if step(span, "v3") { to_v3(conn) }
              # v4 is a bare `CREATE INDEX`, so unlike the three above it
              # has nothing to report: it rewrites no row and cannot change
              # a byte anybody could read back. `migrated` is only used to
              # decide whether ADR-0011's lean ZIP tail has to be rebuilt,
              # and an index does grow the file -- so it is deliberately
              # *not* left out of that flag.
              migrated = true if step(span, "v4") { to_v4(conn) }
              # v5 after v2, for the same reason v3 is: it hashes
              # body text, and v2 rewrites it. It also *re-*hashes what v3
              # hashed, because the serialisation moved to `burl-note-v2` --
              # so on a 0.x file v3 builds a v1 tree that v5 immediately
              # replaces. Left that way rather than made conditional: each
              # step has to keep producing its own version, and a v3 that
              # skipped its rebuild "because v5 is coming" would be wrong
              # for the file that is already at 3.
              migrated = true if step(span, "v5") { to_v5(conn, device) }
              # v6 is a bare `CREATE INDEX`, so v4's note above applies to it
              # unchanged -- including the part that matters: an index still
              # sets `migrated`, because it grows the file and ADR-0011's
              # lean tail has to be rebuilt even though no row moved.
              migrated = true if step(span, "v6") { to_v6(conn) }
              # v9 (ticket #160), and **the probe is the whole guard here
              # -- there is deliberately no `version < 9` beside it.**
              #
              # This was the first step written that way and the argument
              # is kept here, in full, because it is the argument every
              # guard above now rests on (#162). The shape it replaced --
              #
              #     if version < 3 && !table?(conn, "objects")
              #     if version < 8 && !column?(conn, "merkle_roots", "kind")
              #
              # -- reads as "probe-guarded", but the `&&` means the *number*
              # still decides. The probe only narrows: it stops a step
              # running on a file whose schema already has the thing under
              # a version that says otherwise, which is what every
              # `Burl::SqlExport` restore produced until #55 and what any
              # `.sql` file written before it still produces (current
              # schema, stamp 0, because a `sqlite_schema` dump carries no
              # header pragma and the export emitted none of its own). It
              # does nothing at all for the opposite disagreement.
              #
              # And the opposite disagreement is this ticket's whole
              # subject. Two unpushed lineages have allocated numbers off
              # master's line and stamped them into `.burl` files in daily
              # use -- 7 by the shader branch, 8 by history-153. Taking 9
              # happens to clear both, since 7 and 8 are still below it. It
              # does not clear the *next* one: a branch cut from here reads
              # `CURRENT_VERSION = 9` and takes 10, and a file it stamps
              # would arrive at this line with `version < 9` false and no
              # `extension` column, and be skipped in silence. Nothing
              # errors; the column simply never appears, on somebody's
              # notes.
              #
              # Asking the schema and only the schema costs one
              # `pragma_table_info` per open and removes the ordering
              # question entirely: the step runs when `notes` lacks
              # `extension`, whatever number the file carries, and does
              # nothing when it does not. `migrate_spec.cr` asserts both
              # directions, at 8 and at 12.
              #
              # Generalising this to *every* step is ticket #162 and is now
              # done: nothing above branches on `version` either. What is
              # left here is the paragraph's original point, which the
              # generalisation did not change -- this step is guarded by
              # asking `notes` for a column, and that is the whole guard.
              if !column?(conn, "notes", "extension")
                step(span, "v9") { to_v9(conn) }
                migrated = true
              end
              # Retention and reintegration (tickets #153 and #149):
              # `merkle_roots` gains `kind` and `reason`, and the three
              # provenance tables arrive beside it.
              #
              # **Above the tree rebuild, and that is load-bearing.**
              # `Merkle#rebuild!` writes its live row with an explicit
              # `kind` column, so on a file whose `merkle_roots` is still
              # the pre-`kind` shape this is not a question of migrating in
              # a tidy order -- the INSERT fails outright on a column that
              # is not there. The rule this file acquired in #169, that the
              # tree is built last, is untouched by moving this above it:
              # the step hashes nothing and adds no column `Merkle`
              # serialises.
              #
              # Guarded by a probe and nothing else (ADR-0026, ticket
              # #162). It arrived here reading `version < 8 && !column?(...)`
              # and that `&&` is the exact shape #162 exists to remove: the
              # number was 8 when this branch was the only thing past 6,
              # master reached 9 first, and the step now sits under 10. A
              # version gate would need rewriting every time the branch
              # moved -- and in between would skip in silence on any file
              # already stamped higher. Asking `merkle_roots` for its
              # column is true at every number.
              if !column?(conn, "merkle_roots", "kind")
                step(span, "v10") { to_v10(conn) }
                migrated = true
              end
              # v11 (ADR-0026's proposed fourth kind, ticket #195): widen
              # `merkle_roots.kind`'s CHECK to admit `'checkpoint'`. Guarded
              # after v10 rather than folded into it -- a file that arrives
              # here missing `kind` entirely gets both rebuilds in one open
              # (v10 first, which leaves the CHECK still short one value;
              # v11 second, which is what actually widens it), and a file
              # that already has `kind` from a previous open only needs
              # this one. Reading the stored DDL is what tells the two
              # apart; see `#merkle_roots_allows_checkpoint?`.
              if !merkle_roots_allows_checkpoint?(conn)
                step(span, "v11") { to_v11(conn) }
                migrated = true
              end
              # v12 (ADR-0022, ticket #116): the personal dictionary. One
              # empty table, so this is `#to_v4`'s and `#to_v6`'s shape
              # rather than a rebuild -- including the part that is easy to
              # read as pedantry and is not: an empty table still grows the
              # file, so it still sets `migrated` and ADR-0011's lean tail
              # is still rebuilt behind it.
              #
              # It hashes nothing and invalidates no tree, so its position
              # relative to the rehash below is free -- it sits above it
              # with everything else that touches the schema, which is the
              # rule the rehash's own comment states from the other side.
              if !table?(conn, "dictionary")
                step(span, "v12") { to_v12(conn) }
                migrated = true
              end
              # v13 (ADR-0023 section 1, ticket #121): the `shaders` table.
              #
              # Additive DDL, so v4's note applies to it unchanged --
              # including the part that matters: a new table grows the file,
              # so ADR-0011's lean tail has to be rebuilt and this still sets
              # `migrated` even though no row moved.
              #
              # Independent of everything around it: `shaders` is referenced
              # by nothing and references nothing (see its comment in
              # schema.sql for why `notes.icon` carries no foreign key), so
              # unlike v3/v5 there is no ordering constraint to get wrong.
              # It sits above the rehash rather than below it only to keep
              # that rule -- "the tree is built last" -- literally true.
              #
              # **This step arrived here reading `version < 7 && to_v7(conn)`,
              # and that is precisely the shape #162 exists to delete.** The
              # branch that wrote it was the *other* lineage in #160's
              # story: it stamped 7, master then took 7 through 12, and a
              # `.burl` any recent master has opened now reads 12. Left as
              # written, this line would test `12 < 7`, skip, and leave the
              # file with no `shaders` table and nothing saying so -- the
              # failure the number was blamed for, landing on the branch
              # that caused it. The probe lives inside `#to_v13`, which
              # returns false when the table is already there, so this is
              # `#to_v4`'s and `#to_v6`'s shape and true at every number --
              # including at 12, which some builds of this branch stamped
              # before `dictionary` took that number.
              migrated = true if step(span, "v13") { to_v13(conn) }
              # v14 (ticket #325): `notes.view`, which rendering a note
              # opens in.
              #
              # Guarded by asking `notes` for the column and by nothing
              # else, which is `#to_v9`'s shape one column over and the
              # rule every step here now keeps. It is above the rehash for
              # the reason `#to_v12` is: it touches the schema, and the
              # tree is built last.
              #
              # And it is *only* above the rehash for tidiness rather than
              # for correctness, which is the difference from step 9 worth
              # noticing. Step 9 had to run before the rebuild because
              # `burl-note-v3` hashes `extension`, so the serialiser would
              # have asked for a column that was not there yet. `view` is
              # deliberately outside the hash -- schema.sql's comment on
              # the column argues that at length -- so `Merkle` neither
              # reads it nor cares when it arrives.
              if !column?(conn, "notes", "view")
                step(span, "v14") { to_v14(conn) }
                migrated = true
              end
              # v15 (ticket #338): `write_conflicts`, where a
              # concurrent-write collision is queued instead of being
              # written into the body twice.
              #
              # `#to_v13`'s shape rather than `#to_v14`'s -- the step owns
              # its own probes and reports whether it wrote -- because
              # there are two things to probe for and one call site cannot
              # hold both guards without the `&&` #162 exists to delete.
              # Above the rehash for `#to_v12`'s reason: it touches the
              # schema, and the tree is built last. It could sit anywhere;
              # `write_conflicts` is outside the Merkle tree by
              # construction (it records what a merge decided, not what a
              # note says), so `Merkle` neither reads it nor is disturbed
              # by it arriving.
              migrated = true if step(span, "v15") { to_v15(conn) }
              # v16 (ticket #398): `file_chunks.size_raw` and the index
              # that makes reading it free, so a ranged read of a tier-2
              # attachment can seek to the chunk it wants instead of
              # inflating every chunk before it.
              #
              # `#to_v15`'s shape and for `#to_v15`'s reason: two things to
              # probe for, and one call site cannot hold both guards
              # without the `&&` #162 exists to delete. Also `#to_v15`'s
              # placement argument -- above the rehash because it touches
              # the schema, and free to sit anywhere because attachments
              # are outside the Merkle tree, so `Merkle` neither reads this
              # column nor notices it arriving.
              migrated = true if step(span, "v16") { to_v16(conn) }
              # v17 (ticket #447): `object_edges` becomes `WITHOUT ROWID`.
              # `#to_v16`'s shape and for the same reason -- one probe
              # inside the step rather than a version guard beside it
              # (#162) -- and free to sit here rather than anywhere in
              # particular: `object_edges` is data the tree rebuild below
              # reads (`Merkle::NOTE_TAG`'s reachability walk) but never
              # writes, so reordering this against the rehash changes
              # nothing either way.
              migrated = true if step(span, "v17") { to_v17(conn) }
              # v18 (ticket #49, ADR-0040): `file_settings`, a fourth
              # `objects.kind`, and the live root dropped so the rehash
              # below rebuilds it under `burl-tree-v2`. Three probes inside
              # the step (#162). It sits *directly above the rehash* and
              # that is load-bearing: the rebuild reads `file_settings`
              # (`Merkle#compute` folds the pins into the root), so the
              # table has to exist before it runs, and the drop has to
              # happen before `#live_tree_current?` is asked.
              migrated = true if step(span, "v18") { to_v18(conn) }
              # #500: `view` joins the format CHECK (a smart view is a note of
              # that format, hidden from every selection surface), and the
              # three FTS triggers stop indexing it. The CHECK is a snapshot
              # (see the comment on `to_v9`), so this is that rebuild again.
              # Above the rehash for the same reason `to_v18` is: nothing
              # here changes a hash, but a rebuilt `notes` must exist before
              # `#live_tree_current?` reads it.
              migrated = true if step(span, "v19") { to_v19(conn) }
              # v20 (#60, ADR-0042): `sqlar.content_hash`, so the note
              # rehash below can cover attachments without inflating one
              # on every edit. Above the rehash and not optional about
              # it: the rehash reads that column, so the step that fills
              # it has to have run.
              migrated = true if step(span, "v20") { to_v20(conn) }
              # v21 (#542): binary hashes everywhere and the v5/v3
              # serialisation. It empties the store the rehash refills,
              # and it must run after every step that rewrites a row the
              # hash covers.
              #
              # It used to say "last before the rehash" and is not any
              # more: #538's v22 sits between the two. That is safe for
              # the reason the sentence above is the operative one --
              # v22 adds a column and rewrites no row, so it cannot
              # invalidate anything v21 cleared.
              migrated = true if step(span, "v21") { to_v21(conn) }
              # v22 (#538): `notes.archived`. Above the rehash and not
              # optional about it -- `Merkle.serialize_note` reads
              # this column, so the step that adds it has to have run
              # before the tree is built, which is `#to_v9`'s reason for
              # sitting where it does rather than `#to_v14`'s.
              if !column?(conn, "notes", "archived")
                step(span, "v22") { to_v22(conn) }
                migrated = true
              end
              # ...and the trigger half of v22, with a probe of its own --
              # see `#to_v22_trigger` for why one guard cannot cover both.
              migrated = true if step(span, "v22_trigger") { to_v22_trigger(conn) }
              # v23 (#525): `guidance_blocks` and `'guidance'` in
              # `objects.kind`. Above the rehash for `to_v18`'s reason
              # exactly -- `Merkle#compute` reads `guidance_blocks` to
              # build a note's guidance object, so the table has to exist
              # before the tree is built. The note tag moves to
              # `burl-note-v7` in the same step, and that needs no drop of
              # its own: `#live_tree_current?` reads a *note's* tag, which
              # is the case it was written for.
              migrated = true if step(span, "v23") { to_v23(conn) }
              # v24 (#525): `merge_conflicts.block_set`. Below v23 because
              # the column exists to describe rows about the set v23 adds,
              # and **anywhere relative to the rehash**, unlike its two
              # neighbours: `merge_conflicts` is not a table
              # `Merkle.serialize_note` reads, so this step cannot
              # invalidate a tree or need one. It is here rather than lower
              # only so the version steps stay in one run.
              migrated = true if step(span, "v24") { to_v24(conn) }
              # v25 (#525): guidance acceptance and the cascade stop.
              # Neither table is hashed, so it sits anywhere before the
              # rehash without interacting with it.
              migrated = true if step(span, "v25") { to_v25(conn) }
              # v26 (ADR-0024, slice 7 of #250's plan): `bindings`, the
              # region-to-shader table. v25's placement argument word for
              # word -- nothing in it is hashed and it alters no existing
              # table, so it sits anywhere before the rehash without
              # interacting with it.
              migrated = true if step(span, "v26") { to_v26(conn) }
              # v27 (ADR-0052): annotations. Above the rehash for `#to_v23`'s
              # reason -- `Merkle` reads the table to build a note's
              # annotations object, so it has to exist before the tree is.
              migrated = true if step(span, "v27") { to_v27(conn) }
              migrated = true if step(span, "v28") { to_v28(conn) }
              migrated = true if step(span, "v29") { to_v29(conn) }
              # v30 (BUG FORGETFK): `imports` rebuilt without the key to
              # `published_copies`. Below v21, which rebuilds `imports`
              # from older files with the key still in it, and anywhere
              # relative to the rehash: `imports` is not hashed.
              migrated = true if step(span, "v30") { to_v30(conn) }
              # v31 (ADR-0054, plan 280 MR-SCHEMA; plan 1009 TABLE-RESOLVE):
              # the merge-request columns and `senders`. Below v30, whose
              # rebuild of `imports` would drop the columns this adds, and
              # anywhere relative to the rehash: nothing here is hashed.
              migrated = true if step(span, "v31") { to_v31(conn) }
              # v32 (plan 411 ID1-SCHEMA): the identity tables. New tables
              # only, none hashed, so anywhere relative to the rehash.
              migrated = true if step(span, "v32") { to_v32(conn) }
              # v33 (ADR-0055): attachment conflicts, a carried shortcut's
              # origin and an import's attachment mark. After v31, whose
              # rebuild of `merge_conflicts` this one supersedes; nothing
              # here is hashed, so anywhere relative to the rehash.
              migrated = true if step(span, "v33") { to_v33(conn) }
              # v34 (plan 430 slice 2): the recipe format. A rebuild of
              # `notes` that copies every row unchanged, so nothing hashed
              # moves and it may sit anywhere relative to the rehash.
              migrated = true if step(span, "v34") { to_v34(conn) }
              migrated = true if step(span, "v35") { to_v35(conn) }
              # v36 (plan 1509): the FTS update trigger's column list and
              # two indexes on `notes`. After every step that rebuilds
              # `notes` (v19, v22, v34), whose copies of the trigger are
              # the old one, and nothing here is hashed, so anywhere
              # relative to the rehash.
              migrated = true if step(span, "v36") { to_v36(conn) }
              # v37 (plan 1629, ADR-0059): the notebook id and the holder of a
              # served fork. Both outside the hash, so anywhere relative to
              # the rehash.
              migrated = true if step(span, "v37") { to_v37(conn) }
              # v38 (plan 411, F4b): `key_revocations`. A new table outside
              # the hash, so anywhere relative to the rehash.
              migrated = true if step(span, "v38") { to_v38(conn) }
              # v39 (ADR-0066): `notes.deleted`, and notes deleted by position
              # converted to it. Last before the rehash, because
              # `Merkle.serialize_note` reads the column and `notes` was rebuilt
              # by earlier steps (`#rebuild_notes_v34!`), which would drop a column added
              # above them.
              migrated = true if step(span, "v39") { to_v39(conn) }
              migrated = true if step(span, "v39_trigger") { to_v39_trigger(conn) }
              migrated = true if step(span, "v39_index") { to_v39_index(conn) }
              # v39 also carries the note log (ADR-0067, plan 285 F2): a table
              # outside the hash, so anywhere relative to the rehash. Probed
              # on the table and the index, not the number: a master build
              # stamped files 39 before it existed.
              migrated = true if step(span, "v39_note_log") { to_v39_note_log(conn) }
              # v40 (plan 411, REVIEW 2187): trust records, guidance
              # signatures and `line_attributions`' arrival column. Nothing
              # here is hashed, so anywhere relative to the rehash; after
              # `#to_v32`, which creates the identity tables a file lacks.
              migrated = true if step(span, "v40") { to_v40(conn) }
              # v41 (plan 411, REVIEW 2247): shader signatures, outside the
              # hash, so anywhere relative to the rehash; after v40 so its
              # identity neighbors are there.
              migrated = true if step(span, "v41") { to_v41(conn) }
              # v42 (plan 2320, ADR-0070): the write log and `note_log.via`,
              # outside the hash, so anywhere relative to the rehash; after
              # `#to_v39_note_log`, which creates the table `via` joins.
              migrated = true if step(span, "v42") { to_v42(conn) }
              # v43 (plan 280, MR-PANE): three `imports` columns for the
              # proposal pane, outside the hash.
              migrated = true if step(span, "v43") { to_v43(conn) }
              # v44 (plan 280, #418-b): `note_files.filename`, filled from
              # `files.name_hint`. Inside the hash (`LinkedEntry#name`), but
              # equal to what the hash already read, so before the rehash
              # step and changing nothing it computes.
              migrated = true if step(span, "v44") { to_v44(conn) }
              # v45 (plan 2542): `guidance_writes.counter`, outside the hash.
              migrated = true if step(span, "v45") { to_v45(conn, device) }
              # v46 (plan 2542): a signature on every accept. Outside the hash.
              migrated = true if step(span, "v46") { to_v46(conn) }
              # The `burl-note-v2` -> `burl-note-v3` rehash (ticket #169),
              # and **it has no version number at all** -- not even a
              # skipped one. See `#live_tree_current?` for why the tag on
              # the live tree is a better guard here than any number could
              # be, and `Merkle::NOTE_TAG` for why the tag is where the
              # serialisation version has always lived.
              #
              # **This is now the only thing in the file that builds the
              # tree**, and it is last for two reasons that turned out to
              # be the same reason. It hashes rows, so every step that
              # rewrites one has to have run first -- and since v3 the hash
              # covers `notes.extension`, so every step that *adds a column
              # it hashes* has to have run first too. Step 5 used to end
              # with the rebuild and now cannot: it would be asking
              # `Merkle` for a column step 9 has not added yet, and it
              # failed exactly that way. See `#to_v5`.
              #
              # So a 0.x file arrives here with no tree, and gets one. A
              # file already carrying a `burl-note-v2` tree gets it
              # replaced. A file already current is read, found current,
              # and left alone -- which is what makes this affordable to
              # run unconditionally on every open.
              migrated = true if settle_object_store!(span, conn, known_tags)
              conn.exec "PRAGMA user_version = #{CURRENT_VERSION}" if version < CURRENT_VERSION
              # Step 10 of SQLite's procedure, and it earns its place here
              # rather than being ceremony: foreign keys were off for the
              # whole rebuild, so nothing checked them, and this is the only
              # thing standing between a botched copy and a file whose links
              # point at rows that are not there.
              #
              # **And only when the transaction wrote something** (plan
              # 281, OPENFAST). With nothing changed there is no copy to
              # have botched, and the check is a full `foreign_key_check`
              # of the file under the write lock: 2.36 s of the ~3.1 s a
              # current burl.burl (334 MB) held it on every open, which a
              # lane's two burl-mcp, started together, queued behind. What
              # counts as "wrote" is asked of SQLite, not of the steps'
              # return values: `total_changes()` for any row, and the
              # schema cookie for any DDL, a `DROP TABLE` that dangles a key
              # included. A step that changes something and reports
              # `false` is still checked. A file written outside burl with
              # keys off is not this check's business; `burl-backend
              # stats` reports its dangling references
              # (`Stats#dangling_references`).
              check_foreign_keys(conn) if Writes.of(conn) != before # rule:fkwrote
              conn.exec "COMMIT"
            rescue ex
              begin
                conn.exec "ROLLBACK"
              rescue
                # A failure that already aborted the transaction leaves
                # nothing to roll back; the original exception is the
                # interesting one and must not be replaced by this.
              end
              raise ex
            end
          ensure
            conn.exec "PRAGMA foreign_keys = ON"
          end
        end
        # #563: the version the file arrived at, and whether anything was
        # written. #542's skew was invisible because nothing recorded it;
        # this is that record. Both are integers and a boolean -- ADR-0044
        # §3's permitted list -- and nothing here reads a row.
        # No `if span.recording?` around these two, unlike every other
        # attribute in this slice: both values are already computed, so
        # there is nothing to save by skipping them, and a disabled
        # span's `Attributes.discard` throws the writes away without
        # allocating. That guard is for values that cost something to
        # produce -- `ConnectionState`'s eight PRAGMAs, a `stat`.
        span.attributes["burl.db.migrate.to_version"] = CURRENT_VERSION
        span.attributes["burl.db.migrate.migrated"] = migrated
        migrated
      end
    end

    # One child span per ladder step (ADR-0044 §1's `burl.db.migrate`
    # row), parented on the `burl.db.migrate` span `run` opened.
    #
    # **Unconditional, not gated on whether the step wrote.** A step that
    # probes and declines is the overwhelmingly common case -- every open
    # of an up-to-date file runs the whole ladder -- and its duration is
    # the thing #542 would have been named by, since a probe that is
    # suddenly expensive is a schema that is suddenly not what it was.
    # `detect_external_change!` is ADR-0044's one conditional emitter and
    # it is conditional because it fires per *frame*; a ladder fires per
    # open.
    #
    # `name` is a version label burl invents, never a row and never a
    # column value.
    private def self.step(parent : Burl::OTel::Span, name : String, &)
      Trace.tracer.span("burl.db.migrate.step",
        Burl::OTel::Attributes{"burl.db.migrate.step" => name},
        parent: parent) do |_span|
        yield
      end
    end

    # A database restored from `Burl::SqlExport`'s output has the current
    # *schema* under a stamp that need not describe it. Without this
    # check the migration below would happily try to add a `stable_id`
    # column to a table that already has one, and the failure would land
    # on a file somebody had just recovered.
    #
    # ## What ticket #55 changed here, and what it deliberately did not
    #
    # Until #55 the export emitted **no** `PRAGMA user_version` at all --
    # it dumps `sqlite_schema`, and the stamp lives in the file header,
    # which that table does not describe -- so every restore arrived
    # reading 0 while holding a modern schema. That is the case this
    # guard and the four below it were written for, and it is the example
    # each of their comments reaches for. `Burl::SqlExport` now carries
    # the source file's own number, so a *newly written* dump restores to
    # the stamp it came from.
    #
    # **Not one of these guards may be relaxed on the strength of that,
    # and none of them changes behaviour because of it.** Three reasons,
    # in increasing order of how much they matter:
    #
    #   - Every `.sql` file written before #55 still exists and still
    #     restores to 0. An export is a file somebody keeps.
    #   - A hand-edited database, a dropped table, a lineage collision
    #     and an interrupted migration all produce the same disagreement
    #     with no export involved (ADR-0025: "migration became repair").
    #   - The decisive one: **no step reads the number**, so there is no
    #     mechanism by which a correct stamp could switch a guard off.
    #     The probes below run identically at 0 and at `CURRENT_VERSION`;
    #     the only line in `.run` that reads `version` is the forward-only
    #     stamp at the bottom, and #55 gives that line nothing to do
    #     rather than giving it something new to decide.
    #     `sql_export_spec.cr` asserts a restored dump still takes every
    #     guard, by replaying one and comparing its schema to a fresh
    #     database's.
    private def self.stable_id_column?(conn : DB::Connection) : Bool
      conn.scalar("SELECT COUNT(*) FROM pragma_table_info('notes') WHERE name = 'stable_id'")
        .as(Int64) > 0
    end

    # Same guard as `stable_id_column?` above, for a step that adds whole
    # tables rather than a column: a database recovered from
    # `Burl::SqlExport` carries the current schema whatever its stamp
    # says (see that method for what #55 changed about the stamp and why
    # it changes nothing here), and `CREATE TABLE objects` against a file
    # that already has one would fail on somebody's freshly recovered
    # notes.
    private def self.table?(conn : DB::Connection, name : String) : Bool
      conn.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'table' AND name = :name", name)
        .as(Int64) > 0
    end

    # `#stable_id_column?` generalised to any table and column, for step
    # 9's guard (ticket #160).
    #
    # A second function rather than a rewrite of `#stable_id_column?`
    # into a call to this one: that method is *v1's* guard, it has to
    # keep answering the question v1 asks even after this file moves on,
    # and routing a historical artifact through a helper written for a
    # later step is the coupling every other step in here avoids by
    # spelling its own DDL out.
    private def self.column?(conn : DB::Connection, table : String, name : String) : Bool
      conn.scalar(
        "SELECT COUNT(*) FROM pragma_table_info(:table) WHERE name = :name", table, name)
        .as(Int64) > 0
    end

    # Is `notes.body` still the place a note's text is *stored*, rather
    # than a column derived from `blocks`? The precondition for `#to_v2`
    # (ticket #162), and the one guard in this file that is not a probe
    # for something a step creates -- so it is worth being exact about
    # what it is instead.
    #
    # ## Why v2 needs one at all
    #
    # v2 has nothing structural to probe for. It binds a `stable_id` into
    # every `[[Title]]` that resolves, which changes no table, no column
    # and no index -- the same situation #169's rehash is in, and
    # `#live_tree_current?` works through the alternatives there. Here the
    # exact answer is cheap and already written: `#to_v2` computes the
    # complete set of links it would bind and returns false when that set
    # is empty. So "has this step already run?" is answered inside the
    # step, correctly, at every version.
    #
    # ## Why the step still cannot simply run
    #
    # Because `#to_v2` writes `UPDATE notes SET body = ...`, and from v5
    # onwards that column is not writable state. `blocks_materialise_ai`,
    # `_au` and `_ad` maintain `notes.body` as the newline join of
    # `blocks.text`, and `Merkle` hashes the blocks. An UPDATE straight
    # into the column leaves the two disagreeing, hashes covering the
    # unbound text, and the binding thrown away by the next block edit
    # that re-materialises the note -- silently, on somebody's prose.
    #
    # So this is not "has v2 run", it is "is this file still in the world
    # v2 was written for", and a migration step is a historical artifact
    # (`#to_v3` states that rule; `#to_v5` restates it). The blocks-era
    # answer to an unbound link is `Notes#bind_link_ids!`, which does the
    # identical rewrite through `Blocks#rewrite_texts` and runs on every
    # save -- so such a link is repaired by the app the next time that
    # note is written, not by a step from four versions ago.
    #
    # ## Why this one may sit to the left of an `&&`
    #
    # Because it is not a claim about a number. #162's whole failure is
    # `version < N` deciding on behalf of a probe it never reaches; the
    # thing that made that wrong is that the number is allocated by
    # whoever branches first and says nothing about the schema. This says
    # something about the schema, and it narrows in the safe direction:
    # the files it excludes are exactly the files the step would damage.
    private def self.bodies_are_stored_text?(conn : DB::Connection) : Bool
      !table?(conn, "blocks")
    end

    # Is the live Merkle tree already written in the current note
    # serialisation? The guard for the `burl-note-v3` rehash (ticket
    # #169), and the reason it is shaped like this is worth the paragraphs
    # because a rehash is the one migration step that has nothing
    # structural to probe for.
    #
    # ## Why not a version number
    #
    # #160 established the failure: `version < N && !probe` short-circuits
    # on the number, so a file some other lineage stamped higher reaches
    # the step and is skipped in silence. Two such lineages already exist.
    # A bare `version < 10` here would inherit that exactly, and the
    # symptom would be worse than #160's rather than better -- a missing
    # column fails loudly the first time something writes it, whereas
    # wrong hashes fail *silently* and only once a second device exists to
    # disagree with them, which is precisely the failure the Merkle tree
    # is there to make impossible.
    #
    # ## Why not recompute one note and compare
    #
    # That is a genuine probe and it self-corrects, but it answers the
    # wrong question. A hash that disagrees with the rows means either
    # "this tree is an older serialisation" or "some write path forgot to
    # hash", and those want different responses -- the second is a bug
    # `Merkle#consistent?` exists to name, and quietly rehashing over it
    # on every open would hide it. It also costs a note plus all its
    # blocks read and SHA-256'd on every single open, forever, to answer a
    # question that has a constant-time answer.
    #
    # ## Why not record the note-tag version in a new column
    #
    # Because it is already recorded, durably, in the only place that
    # cannot drift from the thing it describes: the tag is the **first
    # field inside the hashed bytes**, put there so that a format change
    # is a different hash rather than a silent reinterpretation of old
    # ones (`Merkle::NOTE_TAG`). A column beside it would be a second
    # source of truth for the same fact, and the interesting case is
    # exactly the one where the two disagree.
    #
    # So: read the tag. One indexed three-way join, one row, no parsing --
    # `Merkle.parse_note` would raise on the old object rather than
    # answering, which is correct for a reader and useless for a probe, so
    # this compares the netstring prefix and nothing else.
    #
    # ## Which objects get asked, and how many (#439)
    #
    # **Every note object the live root reaches, and the question is
    # whether a counterexample exists** -- not what one sampled note is
    # tagged. This used to read the first top-level note by `seq` and
    # conclude "current" from it, which cannot produce the finding the
    # method exists to rule out: a live root with a v3 note at `seq = 0`
    # and a v2 note anywhere else reported current and the rehash was
    # skipped. #387's object is exactly that shape -- a direct child of
    # 624 root objects, one of the positions this sampled.
    #
    # **The obvious narrowing is not enough either, and it is measured.**
    # On this repo's own `burl.burl`, 80 notes:
    #
    #     the old sample, one top-level note by seq        1 of 80
    #     an EXISTS over the live root's direct children  13 of 80
    #     every note the live root reaches                80 of 80
    #
    # "The live root's note children" is 13 of them, because a nested
    # note is a child of its parent *note*, not of the root. So the walk
    # is recursive or it is not an answer.
    #
    # **It descends through note objects only, and that is complete
    # rather than a heuristic.** Measured over the whole store, every
    # `object_edges` row is `note -> block`, `note -> note` or
    # `root -> note`; **no note object has a parent that is not a note
    # or a root**, and a block is never a parent of anything. So
    # following note edges reaches every note the full walk does, and
    # skipping block edges skips only leaves. On the same file the full
    # walk touches 14,451 objects in 26 ms and this touches 80 in 10 ms.
    #
    # Ten milliseconds once per open, one indexed walk, no parsing and
    # no hashing. That is the cost this comment's older half was
    # protecting against, and it is two orders off the thing it
    # rejected -- reading every note plus its blocks and SHA-256'ing
    # them.
    #
    # ## What "cannot tell" means
    #
    # False, i.e. rehash. The two directions are not symmetric:
    # rehashing a file that did not need it costs one idempotent
    # rebuild, and skipping one that did leaves wrong hashes nothing
    # will notice. So a file with notes whose live root reaches no note
    # objects at all -- a tree never built, or built and then lost --
    # gets rebuilt, which is the repair, and is the same answer the old
    # `body` being nil produced.
    #
    # A file with no notes has no note object to ask about and no hash
    # that could be stale: the root object is `burl-tree-v1` over an
    # empty child list in every serialisation. So it is current when it
    # has a live root at all. It has to be checked explicitly, or a
    # brand-new empty `.burl` would report itself migrated -- and a
    # migration is a write, so `Database.open` would save on every open
    # of a file nothing had touched.
    #
    # With no live root it is rebuilt, which publishes the empty tree's
    # root once. A pre-merkle file with no notes reaches here that way,
    # and without a root `Database#saved_root` is nil until the first
    # save, while the first edit publishes one. burl-ui's away keep diffs
    # the saved root against the live root, so a move in that window
    # kept none of the window's edits (plan 285, the stranded-frames
    # keep with no live root; `empty_v0_saved_root_spec.cr`).
    #
    # **This establishes only that the probe now answers its own
    # question.** It is not a claim about how #387's object came to be;
    # that would need a fixture reproducing the write, and #439 is
    # explicit that it does not rest on it.
    # The object store, brought to the state this build can read: the
    # live tree rebuilt if its tag has moved, then every superseded
    # object dropped. Says whether either wrote.
    #
    # **The two are one concept and the ORDER is the whole safety of
    # it**, which is why they are one method rather than two lines in
    # `.run`. The drop deletes every object whose tag is not the current
    # one for its kind; run before the rebuild, on a file whose live
    # tree is still written in the old tag, it would delete the live
    # tree. `#live_tree_current?` returning true is the only thing that
    # makes the drop safe, and putting them side by side is how that
    # stays visible to whoever reorders `.run` next.
    #
    # Extracted rather than inlined for `#to_v21`'s reason as well:
    # `checks.burl-lint` refused `.run` at 31 branches when the drop
    # was a line in it, and **the answer was splitting rather than
    # raising the baseline.** Raising it would have said "`.run` is
    # allowed to be this big"; this says what the last two steps are.
    private def self.settle_object_store!(span : Burl::OTel::Span,
                                          conn : DB::Connection,
                                          known_tags : Enumerable(String) = Merkle::ALL_TAGS) : Bool
      moved = false

      # **The refusal, and it comes before both writes** (#563, Paul's
      # ruling 2026-09-24).
      #
      # `#live_tree_current?` answers false for a tree that is older
      # than this build *and* for one that is newer, and the two want
      # opposite treatment. Rehashing the newer one rewrites somebody's
      # notebook backwards into a serialisation their own build cannot
      # read -- measured: a 1.53.0 `burl-mcp` merely *opening* a v7 file
      # turned 93 notes into `burl-note-v6`, with no tool call and
      # nothing on stderr, and the schema gate could not see it because
      # a tag bump carries no schema change.
      #
      # **The drop is skipped too, and that is not caution.** It sweeps
      # every object whose tag is not this build's current one -- which,
      # on a file from the future, is the file. Running it here would
      # delete the live tree it just declined to rewrite.
      if Merkle.new(conn).live_tree_from_the_future?(known_tags)
        TerminalText::ERROR.puts "burl: this file was written by a NEWER burl than this one. " \
                                 "Opening it read-only -- nothing here will modify it."
        TerminalText::ERROR.puts "burl: upgrade burl, or restart a long-running burl-mcp so it " \
                                 "picks up the current build, then reopen this file."
        return false
      end

      unless live_tree_current?(conn)
        # On `conn` for `#to_v5`'s reason: this is inside the
        # migration's `BEGIN IMMEDIATE` and a pooled checkout would be a
        # second connection outside it.
        step(span, "rebuild_tree") { Merkle.new(conn).rebuild! }
        moved = true
      end
      moved = true if step(span, "drop_superseded") { drop_superseded_objects!(conn) }
      moved
    end

    # ADR-0016 rule 4 at every bump: nothing in the store is readable by
    # a reader older or newer than the tag it was written in, so an
    # object in a superseded tag is not history -- it is a landmine
    # (#563).
    #
    # **Guarded on such objects being PRESENT, never on a
    # `user_version`**, because a tag bump deliberately carries no
    # version bump -- `Merkle::NOTE_TAG` and `#live_tree_current?` make
    # the same choice for the same reason. A number would not have fired
    # on the file this was written for: it was already at 25.
    #
    # ## What it is for
    #
    # Migration 21 emptied the store and rebuilt it, which made rule 4
    # true *at that moment*. The two `NOTE_TAG` bumps since -- v5 to v6
    # (#538) and v6 to v7 (#525) -- rely on the rehash above, which
    # reads the tag off the **live** tree and rewrites that. Nothing
    # dropped what the old tree left behind. So a file that has lived
    # through a bump carries objects `.parse_note` refuses, and any path
    # that reaches one raises `Merkle::Error` out of a reader that was
    # only trying to read history.
    #
    # Measured on the file that produced #563's crash: 94 `burl-note-v5`
    # objects beside 95 `burl-note-v7`, under two v5-era roots -- one
    # orphaned and **one still pinned as a checkpoint**.
    #
    # ## The closure is upward, and skipping it swaps one crash for
    # another
    #
    # Dropping only the old-tag objects is not enough and is worse than
    # doing nothing. A root object in the *current* root tag can name
    # note objects in a superseded note tag -- that is exactly what
    # `checkpoint:d14e269b` was -- so deleting the notes and keeping the
    # root leaves a root whose edges point at nothing. The reader that
    # used to raise *"is not a burl-note-v7 object"* would then raise
    # *"no object ..."*, from the same place, for the same person. So
    # anything that names a doomed object is doomed with it.
    #
    # Blocks are deliberately **not** swept: `burl-block-v1` is current,
    # so a block only a dropped root reached is ordinary garbage and
    # `Merkle#gc!` is what collects it. Widening this to "unreachable"
    # would be a second garbage collector with a different opinion.
    #
    # ## It announces, and the announcement is the point
    #
    # This destroys restore points -- migration 21's own rule, and its
    # voice. A checkpoint whose objects predate the current tags cannot
    # be restored to by any build that can read this file, so keeping
    # the row would preserve only the *offer* of a restore that fails.
    # Paul accepted losing history from before a bump (2026-09-24); he
    # did not accept losing it silently.
    private def self.drop_superseded_objects!(conn : DB::Connection) : Bool
      return false unless table?(conn, "objects")
      return false unless superseded_objects?(conn)

      conn.exec "DROP TABLE IF EXISTS temp.burl_doomed"
      conn.exec <<-SQL, args: current_tag_prefixes
        CREATE TEMP TABLE burl_doomed AS
        WITH RECURSIVE doomed(hash) AS (
            SELECT hash FROM objects WHERE #{SUPERSEDED_PREDICATE}
          UNION
            SELECT e.parent_hash
              FROM object_edges e
              JOIN doomed d ON e.child_hash = d.hash
        )
        SELECT hash FROM doomed
        SQL

      objects = conn.scalar("SELECT COUNT(*) FROM temp.burl_doomed").as(Int64)
      return false if objects.zero?

      # Gathered now, because the rows they name are deleted below, and
      # said only once the deletes have succeeded (plan 285, BUG: an open
      # reported history lost that the delete guard kept). When the guard
      # (`objects_keep_annotated`) aborts the delete, the migration's
      # transaction rolls back, nothing is dropped, and saying "went with
      # them" first would tell a person their checkpoints are gone.
      losses = superseded_losses(conn, objects)
      begin
        delete_doomed!(conn)
      rescue ex : SQLite3::Exception
        notices.puts "burl: kept #{objects} object(s) written in a tag this build does not read -- " \
                     "deleting them was rejected (#{ex.message}), so nothing was dropped"
        raise ex
      end
      losses.each { |line| notices.puts line }
      true
    end

    # Where the drop's notices go: stderr, or a spec's buffer.
    class_property notices : IO = TerminalText::ERROR

    # Called each time `#live_tree_current?` walks the live tree, so a
    # spec can count the walks an open makes. Nil outside specs.
    class_property on_live_walk : Proc(Nil)? = nil

    private def self.delete_doomed!(conn : DB::Connection) : Nil
      # Child rows before the objects they reference, so no foreign key
      # is left pointing at a row that has gone -- `#to_v21`'s ordering,
      # for its reason.
      conn.exec "DELETE FROM merge_conflicts WHERE base_hash IN (SELECT hash FROM temp.burl_doomed) " \
                "OR mine_hash IN (SELECT hash FROM temp.burl_doomed) " \
                "OR theirs_hash IN (SELECT hash FROM temp.burl_doomed)"
      conn.exec "DELETE FROM merkle_roots WHERE hash IN (SELECT hash FROM temp.burl_doomed)"
      conn.exec "DELETE FROM note_hashes WHERE hash IN (SELECT hash FROM temp.burl_doomed)"
      conn.exec "DELETE FROM object_edges WHERE parent_hash IN (SELECT hash FROM temp.burl_doomed) " \
                "OR child_hash IN (SELECT hash FROM temp.burl_doomed)"
      # A doomed delta's copied runs too: foreign keys are off here, so no
      # cascade removes them (ADR-0063). Absent on a file older than v38.
      if table?(conn, "edge_copies")
        conn.exec "DELETE FROM edge_copies WHERE parent_hash IN (SELECT hash FROM temp.burl_doomed)"
      end
      # A log row keeps its entry and loses the version (ADR-0067), so a
      # non-NULL `note_log.version` always names an object in the file.
      if table?(conn, "note_log")
        conn.exec "UPDATE note_log SET version = NULL WHERE version IN (SELECT hash FROM temp.burl_doomed)"
      end
      # Deletes objects, and edges by child, without telling
      # `Merkle#forget_garbage_memo!` (#573). Safe because migrations run
      # at open, before any handle has asked `#garbage_bytes`, so no memo
      # exists yet -- the assumption, written down. (It also deletes
      # edges by child, which the memo's "edges never change" premise
      # relies on not happening.) Were a memo to exist, the rowid anchor
      # would still catch this, because deleted rows at or below its max
      # lower the count it checks. The root guard fires too, when a doomed
      # hash was a root.
      conn.exec "DELETE FROM objects WHERE hash IN (SELECT hash FROM temp.burl_doomed)"
      conn.exec "DROP TABLE temp.burl_doomed"
    end

    # Is there anything to do? Asked with an `EXISTS` rather than a
    # count, because the overwhelmingly common answer is no and the
    # caller does not need the number to decide.
    private def self.superseded_objects?(conn : DB::Connection) : Bool
      !conn.query_one?("SELECT 1 FROM objects WHERE #{SUPERSEDED_PREDICATE} LIMIT 1",
        args: current_tag_prefixes, as: Int32).nil?
    end

    # The netstring prefix each kind's object must open with today, in
    # the order `SUPERSEDED_PREDICATE` binds them.
    #
    # Built from `Merkle`'s constants rather than spelled out here, so
    # the day a tag moves this moves with it. A literal would silently
    # stop matching -- and the failure mode of *this* caller is a
    # `DELETE` that drops nothing and reports success, which is the
    # hazard `Merkle.note_prefix` names in its own header.
    #
    # **Eight, not seven, since ADR-0052**: a note has two current tags,
    # and the second is the last value bound. Leaving `burl-note-v8` out
    # of this list is not a missed report, it is a DELETE of every
    # annotated note and, through the recursive CTE, of every ancestor
    # naming one.
    private def self.current_tag_prefixes : Array(DB::Any)
      # All eight note tags by name, never fewer (ADR-0056, burl-support's
      # T2; ADR-0066's four deleted twins): a prefix left unbound here is
      # every object in that tag DELETED at the next open.
      note, note8, note9, note10, note11, note12, note13, note14 = Merkle.tag_prefixes("note")
      remark, remark2 = Merkle.tag_prefixes("annotation")
      [note,
       Merkle.tag_prefix("root").not_nil!,
       Merkle.tag_prefix("block").not_nil!,
       Merkle.tag_prefix("settings").not_nil!,
       Merkle.tag_prefix("guidance").not_nil!,
       Merkle.tag_prefix("annotations").not_nil!,
       remark,
       note8,
       remark2,
       note9,
       note10,
       note11,
       note12,
       note13,
       note14] of DB::Any
    end

    # `Merkle#tag_mismatches`' predicate, which is the same question
    # asked to *report* rather than to delete. Kept as one string so the
    # two cannot drift into disagreeing about what "superseded" means --
    # and an unknown `kind` falls to `''`, which no body opens with, so
    # it is always swept rather than always kept.
    #
    # The second CASE is the other current tag of the two kinds that have
    # two: the annotated note (ADR-0052) and the acted-on remark (its
    # 2026-10-07 amendment). **Missing either is a DELETE** of every
    # object in that tag at the next open. Its `ELSE ''` is not
    # decoration: NULL there would make `NOT IN` NULL, and a NULL
    # predicate keeps every object -- the unknown-kind sweep above would
    # silently stop.
    SUPERSEDED_PREDICATE = <<-SQL
      substr(body, 1, instr(body, ',')) NOT IN (
        CASE kind
          WHEN 'note'        THEN ?
          WHEN 'root'        THEN ?
          WHEN 'block'       THEN ?
          WHEN 'settings'    THEN ?
          WHEN 'guidance'    THEN ?
          WHEN 'annotations' THEN ?
          WHEN 'annotation'  THEN ?
          ELSE ''
        END,
        CASE kind
          WHEN 'note'       THEN ?
          WHEN 'annotation' THEN ?
          ELSE ''
        END,
        CASE kind WHEN 'note' THEN ? ELSE '' END,
        CASE kind WHEN 'note' THEN ? ELSE '' END,
        CASE kind WHEN 'note' THEN ? ELSE '' END,
        CASE kind WHEN 'note' THEN ? ELSE '' END,
        CASE kind WHEN 'note' THEN ? ELSE '' END,
        CASE kind WHEN 'note' THEN ? ELSE '' END)
      OR instr(body, ',') = 0
      SQL

    # What the drop costs, as the lines `#drop_superseded_objects!` prints
    # once its deletes have succeeded. Read before them, since they delete
    # the rows named here.
    private def self.superseded_losses(conn : DB::Connection, objects : Int64) : Array(String)
      lines = [] of String
      lines << "burl: dropped #{objects} object(s) written in a superseded tag " \
               "(ADR-0016 rule 4) -- history from before the tag bump cannot be read by this build"

      conn.query(<<-SQL) do |rs|
        SELECT name, kind, created_at FROM merkle_roots
         WHERE hash IN (SELECT hash FROM temp.burl_doomed)
         ORDER BY created_at
        SQL
        rs.each do
          name = rs.read(String)
          kind = rs.read(String)
          at = rs.read(String)
          lines << "burl:   #{kind} '#{name}' (#{at}) went with them -- " \
                   "it named objects this build cannot parse, so restoring to it " \
                   "would have failed rather than worked"
        end
      end

      discarded = conn.scalar(<<-SQL).as(Int64)
        SELECT COUNT(*) FROM merge_conflicts
         WHERE resolved_at IS NULL
           AND (base_hash IN (SELECT hash FROM temp.burl_doomed)
                OR mine_hash IN (SELECT hash FROM temp.burl_doomed)
                OR theirs_hash IN (SELECT hash FROM temp.burl_doomed))
        SQL
      if discarded > 0
        lines << "burl:   #{discarded} unresolved merge conflict(s) went with them: " \
                 "their queued versions were objects in the superseded tag"
      end

      # `published_copies` and `imports` hold no foreign key to
      # `objects`, so nothing here deletes them -- but a record naming a
      # dropped root is a drain that will refuse, and a person is better
      # told now than when they try it.
      stranded = conn.scalar(<<-SQL).as(Int64)
        SELECT COUNT(*) FROM published_copies
         WHERE fork_root IN (SELECT hash FROM temp.burl_doomed)
            OR consumed_root IN (SELECT hash FROM temp.burl_doomed)
        SQL
      if stranded > 0
        lines << "burl:   #{stranded} published copy record(s) now name a root that is gone; " \
                 "a drain from them will reject rather than misbehave"
      end
      lines
    end

    private def self.live_tree_current?(conn : DB::Connection) : Bool
      # A file whose object store was never created has no tree to be
      # stale, and `Merkle#rebuild!` could not run against it anyway.
      return true unless table?(conn, "objects")
      unless conn.query_one?("SELECT 1 FROM notes LIMIT 1", as: Int32)
        # No notes: current once it has a live root (the comment above
        # `.settle_object_store!`). `Merkle#rebuild!` needs `merkle_roots`
        # to publish one, so a file without the table is left alone.
        return true unless table?(conn, "merkle_roots")
        return !conn.query_one?("SELECT 1 FROM merkle_roots WHERE name = ?", Merkle::LIVE_ROOT, as: Int32).nil?
      end
      # One walk, two facts: how many note objects the live tree reaches
      # at all, and how many of those are not in the current tag. Two
      # queries would walk it twice for no gain.
      tags = Merkle.tag_prefixes("note")
      # The walk below reaches a note only through the live root's own
      # list, which is never a delta, so this answers its `reached` alone.
      return false unless conn.query_one?(<<-SQL, Merkle::LIVE_ROOT, as: Int32)
        SELECT 1 FROM merkle_roots r
          JOIN object_edges e ON e.parent_hash = r.hash
          JOIN objects o ON o.hash = e.child_hash AND o.kind = 'note'
         WHERE r.name = ? LIMIT 1
        SQL
      # A stale live note is a superseded object (its tag is none of the
      # four, `SUPERSEDED_PREDICATE`'s note case), so with none in the
      # store the walk could only answer current, and it is not run. It is
      # dear on a file with list deltas (ADR-0063): it follows every edge,
      # a delta's base row too, so it walks each note's older versions and
      # theirs, up to 127 deep. Measured on the perf fixture: 81% of a
      # warm burl-mcp start, 1136 ms against 294 ms without it
      # (burl-deltaedges, 2026-11-29).
      return names_current?(conn, tags) unless superseded_objects?(conn)
      on_live_walk.try(&.call)
      walk_args = [Merkle::LIVE_ROOT] of DB::Any
      walk_args.concat(tags)
      reached, stale = conn.query_one(<<-SQL, args: walk_args, as: {Int64, Int64})
        WITH RECURSIVE live_notes(hash) AS (
            SELECT hash FROM merkle_roots WHERE name = :name
            UNION
            SELECT e.child_hash
              FROM object_edges e
              JOIN live_notes n ON e.parent_hash = n.hash
              JOIN objects o ON o.hash = e.child_hash AND o.kind = 'note'
        )
        SELECT count(*),
               -- Any current note tag is current (ADR-0052, ADR-0066).
               COALESCE(SUM(CASE WHEN substr(o.body, 1, instr(o.body, ',')) NOT IN (:note7, :note8, :note9, :note10,
                                                                                    :note11, :note12, :note13, :note14)
                                 THEN 1 ELSE 0 END), 0)
          FROM live_notes ln
          JOIN objects o ON o.hash = ln.hash AND o.kind = 'note'
        SQL
      return false if reached.zero?
      return false unless stale.zero?
      names_current?(conn, tags)
    end

    # Whether every live note is in the tag its row calls for, on the two
    # questions a tag answers beyond its version. Either mismatch means the
    # tree is rebuilt.
    #
    # ADR-0056's (burl-support's Q1): a note in a named tag (`-v9`, `-v10`,
    # `-v13`, `-v14`) with no `note_files` row, or in an unnamed one with
    # a row. It catches the first open of a file from before ADR-0056, a
    # large file attached by an older build, and any path that changes
    # `note_files` without rehashing the note.
    #
    # ADR-0066's: a note whose `notes.deleted` disagrees with whether its
    # tag is a deleted twin (`-v11` to `-v14`). It catches `#to_v39`'s
    # conversion of notes deleted by position, which sets the column and
    # leaves the rehash to this, and any path that changes `deleted`
    # without rehashing the note. Asked only once the column exists.
    private def self.names_current?(conn : DB::Connection, tags : Array(String)) : Bool
      return true unless table?(conn, "note_hashes")
      note7, note8, note9, note10, note11, note12, note13, note14 = tags
      if table?(conn, "note_files")
        named_wrong = conn.query_one?(<<-SQL, note7, note8, note11, note12, note9, note10, note13, note14, as: Int32)
          SELECT 1 FROM note_hashes h JOIN objects o ON o.hash = h.hash
           WHERE (substr(o.body, 1, instr(o.body, ',')) IN (?, ?, ?, ?)
                  AND EXISTS (SELECT 1 FROM note_files f WHERE f.note_id = h.note_id))
              OR (substr(o.body, 1, instr(o.body, ',')) IN (?, ?, ?, ?)
                  AND NOT EXISTS (SELECT 1 FROM note_files f WHERE f.note_id = h.note_id))
           LIMIT 1
          SQL
        return false if named_wrong
      end
      return true unless column?(conn, "notes", "deleted")
      conn.query_one?(<<-SQL, note11, note12, note13, note14, as: Int32).nil?
        SELECT 1 FROM note_hashes h
          JOIN objects o ON o.hash = h.hash
          JOIN notes n ON n.id = h.note_id
         WHERE (substr(o.body, 1, instr(o.body, ',')) IN (?, ?, ?, ?)) != (n.deleted = 1)
         LIMIT 1
        SQL
    end

    # Drops the `'live'` row from `merkle_roots`, which is how a step
    # says "the tree I found no longer describes this file".
    #
    # It exists because ticket #162 let steps run on files that already
    # have a tree, and `#live_tree_current?` cannot see the difference.
    # That guard asks one question -- what serialisation is the live tree
    # written in -- and answers it off a note object the live root
    # reaches. It is the right question for #169's rehash and blind to
    # everything else: a file whose `blocks` were reseeded, or whose
    # `note_hashes` was recreated empty, still has a live root pointing at
    # note objects tagged `burl-note-v3`, so the check passes and the
    # stale tree survives the open.
    #
    # Deleting the root makes the same guard answer "no live root", which
    # its own comment already defines as *rebuild* -- "a file with notes
    # and no live root ... gets rebuilt, which is the repair". So this is
    # not a second mechanism beside that one; it is how a step hands its
    # damage to it.
    #
    # Broadening `#live_tree_current?` instead was the alternative, and it
    # loses on both counts. Asking it to verify the tree means recomputing
    # hashes on every open of every file, which its comment rejects at
    # length; asking it to verify merely that `note_hashes` is populated
    # would catch one of the two cases and not the reseed. A step knows
    # what it just invalidated, and saying so costs one DELETE.
    #
    # Guarded on the table existing because the steps that call this can
    # run on a 0.x file, where `#to_v3` may not have created it yet.
    private def self.invalidate_live_tree(conn : DB::Connection) : Nil
      return unless table?(conn, "merkle_roots")
      conn.exec "DELETE FROM merkle_roots WHERE name = :name", Merkle::LIVE_ROOT
    end

    # The two counters SQLite keeps of what a connection has changed: rows
    # written (`total_changes()`) and the schema cookie, which DDL moves.
    # Equal before and after means the transaction between wrote nothing.
    private record Writes, rows : Int64, schema : Int64 do
      def self.of(conn : DB::Connection) : Writes
        new(conn.scalar("SELECT total_changes()").as(Int64),
          conn.scalar("PRAGMA schema_version").as(Int64))
      end
    end

    private def self.check_foreign_keys(conn : DB::Connection) : Nil
      violations = [] of String
      conn.query("PRAGMA foreign_key_check") do |rs|
        rs.each { violations << "#{rs.read} row #{rs.read} -> #{rs.read} (fk #{rs.read})" }
      end
      return if violations.empty?
      raise Error.new("migration left dangling references: #{violations.join("; ")}")
    end

    # 0 -> 1: `sort_key` REAL becomes a `Burl::SortKey` fractional index,
    # and every note gains a `stable_id` (tickets #44 and #48).
    #
    # Both are one table rebuild rather than two, because `sort_key`
    # changing type inside a `STRICT` table cannot be an `ALTER`. This is
    # SQLite's documented 12-step ALTER TABLE procedure
    # (sqlite.org/lang_altertable.html), and the two hazards specific to
    # *this* schema are called out where they bite:
    #
    #   - `notes` is the target of four `ON DELETE CASCADE` foreign keys,
    #     so step 6's `DROP TABLE` has to happen with `foreign_keys` off
    #     (handled by the caller, which is where a pragma outside a
    #     transaction has to live).
    #   - `notes_fts` is external-content FTS5 with three sync triggers,
    #     all of them `ON notes`. That means they are dropped along with
    #     the table in step 6 and recreated in step 8, and — usefully —
    #     that they do **not** fire during step 5, so `created_at` and
    #     `updated_at` are copied across untouched rather than being
    #     rewritten by `notes_set_updated_at`.
    private def self.to_v1(conn : DB::Connection, device : String) : Nil
      rows = read_v0_notes(conn)
      keys = fractional_keys(rows, device)

      # Step 4: the new table. Written out literally rather than sliced
      # out of `Database::SCHEMA_SQL`, because a migration is a historical
      # artifact: it has to keep producing *version 1* even after
      # schema.sql has moved on to version 2. `migrate_spec.cr` compares a
      # migrated database's `sqlite_schema` against a freshly created
      # one's, so the two agreeing is checked rather than trusted.
      #
      # The `CHECK (format IN (...))` below is a SNAPSHOT, NOT A
      # DUPLICATE (ticket #170), and this is the one place in the tree
      # where that distinction has teeth. `Burl::Note::FORMATS` is the
      # current set and every live site derives from it; this line
      # deliberately does not, and its four values are correct precisely
      # because they are *stale*. Widening it to include `'code'` — the
      # tidy-looking edit — would change what a v0 file migrates into:
      # step 5 below copies rows into this table, so v1 would silently
      # start meaning "v1 with #160's format", the v9 step would find
      # nothing left to do, and `migrate_spec.cr`'s schema comparison
      # would start passing for a version that never shipped. A missing
      # value here is history; a value added here is a lie about it.
      conn.exec <<-SQL
        CREATE TABLE notes_new (
            id            INTEGER PRIMARY KEY,
            parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
            sort_key      TEXT NOT NULL,
            title         TEXT NOT NULL,
            body          TEXT NOT NULL DEFAULT '',
            icon          TEXT,
            created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            format        TEXT NOT NULL DEFAULT 'markdown'
                          CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext')),
            rich_spans    TEXT,
            stable_id     TEXT NOT NULL UNIQUE
        ) STRICT
        SQL

      # Step 5: the content, with the two new values computed per row.
      # Ids are preserved exactly — `sqlar.name` is `notes/<id>/<filename>`
      # under a CHECK constraint, so a renumber here would invalidate
      # every attachment in the file.
      rows.each do |row|
        conn.exec(V1_INSERT,
          row.id, row.parent_id, keys[row.id], row.title, row.body, row.icon,
          row.created_at, row.updated_at, row.format, row.rich_spans,
          Notes.new_stable_id)
      end

      # Steps 6 and 7. `legacy_alter_table` is what the documented
      # procedure asks for around the rename, and the reason is that
      # modern SQLite's `ALTER TABLE ... RENAME` re-parses the whole
      # schema so it can rewrite references to the renamed table — at this
      # instant that schema is full of references to a `notes` which no
      # longer exists (four `REFERENCES notes(id)` clauses and
      # `notes_fts`'s `content='notes'`). Legacy mode makes the rename
      # what it says it is, a change of name and nothing else.
      #
      # Measured rather than assumed, and the honest answer is narrower
      # than the rule: SQLite 3.53 completes this rename with legacy mode
      # *off* too, and `migrate_spec.cr` passes either way. It stays on
      # because the tolerance is not promised, and because the first
      # trigger or view that names `notes` from outside the table — which
      # ADR-0016 part 3's `blocks` table would add — is where a re-parsing
      # rename stops being harmless.
      conn.exec "DROP TABLE notes"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE notes_new RENAME TO notes"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end

      # Step 8: the index and the four triggers that went with the table.
      conn.exec "CREATE INDEX notes_parent_id_idx ON notes (parent_id)"
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes BEGIN
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL

      # The index is rebuilt explicitly rather than left alone. Rowids and
      # text both survived the copy, so in principle the existing index
      # still describes the new table exactly — but "in principle" is a
      # bad basis for a search index nobody will look at until it is
      # wrong, and `notes_fts` spent this whole procedure pointed at a
      # table that was dropped and recreated underneath it. One rebuild
      # costs a scan of a few hundred rows.
      conn.exec "INSERT INTO notes_fts(notes_fts) VALUES('rebuild')"
    end

    # 1 -> 2: every `[[Title]]` that resolves gains its target's stable
    # id, becoming `[[Title::<32 hex>]]` (ticket #43).
    #
    # This is the last time title resolution is the *binding* mechanism.
    # From here on a link carries the answer, and `Notes#resolve_title`'s
    # "lowest rowid wins among duplicate titles" is a choice made once
    # and written down rather than re-guessed on every save -- so this
    # pass is where that choice gets made for everything already on
    # disk. Links that resolve to nothing are left exactly as they are:
    # a dangling link is still a dangling link, and inventing an id for
    # one would be inventing a target.
    #
    # No table rebuild, no schema change: bodies and `rich_spans` only.
    # Three things follow from that and are handled where they bite.
    #
    #   - `notes_set_updated_at` is live here (it was not during v1's
    #     rebuild, which dropped it with the table), so every rewritten
    #     row would come back reporting itself as modified today. It is
    #     put back explicitly, by an UPDATE of a column the trigger does
    #     not watch -- the same thing `Notes#bind_link_ids!` does, and
    #     for the same reason.
    #   - `links` needs no re-sync. A bound id resolves to the note its
    #     title resolved to a moment ago, by construction, so every edge
    #     in the table is still exactly right.
    #   - `notes_fts` reindexes itself through `notes_fts_au` on each
    #     UPDATE, which is how the embedded ids become searchable
    #     tokens. Cosmetic and accepted (ADR-0016 part 2): the index is
    #     external-content over the raw `body`, and the alternative is
    #     teaching FTS about a grammar it has never heard of.
    private def self.to_v2(conn : DB::Connection) : Bool
      rows = [] of {Int64, String, String?, String}
      # Buffered before anything is written, for the reason
      # `read_v0_notes` gives: one connection, one transaction, and a
      # cursor left open across writes is the sort of thing that works
      # until it does not.
      conn.query("SELECT id, body, rich_spans, updated_at FROM notes ORDER BY id") do |rs|
        rs.each { rows << {rs.read(Int64), rs.read(String), rs.read(String?), rs.read(String)} }
      end

      # Resolution memoised per distinct target text, and done in SQL
      # rather than by folding titles in Crystal: `Notes#resolve_title`
      # is `= :title COLLATE NOCASE ORDER BY id LIMIT 1`, and SQLite's
      # NOCASE folds ASCII only. A Crystal `#downcase` would agree with
      # it on every title anybody has, and disagree on the ones with
      # accents -- which is the wrong place to be approximately right,
      # because the answer is about to be written into prose.
      #
      # **The SQL below is a copy, on purpose (#279).** Title resolution
      # today lives in `Notes#resolve_title` and `Burl::LinkIdentity`, and
      # this query looks like a duplicate of theirs to unify. It is not:
      # a migration is a snapshot of how a shipped version resolved
      # titles when it ran, and calling the live function would make a
      # file migrated today come out differently from one migrated when
      # this step shipped. Leave it as it is, even if `LinkIdentity`
      # changes.
      resolved = {} of String => String?
      updates = [] of {Int64, String, String?, String}
      rows.each do |(id, body, spans, updated_at)|
        bound, insertions = WikiLinks.bind(body) do |ref|
          resolved.fetch(ref.target) do
            resolved[ref.target] = conn.query_one?(<<-SQL, ref.target, as: String)
              SELECT stable_id FROM notes WHERE title = :title COLLATE NOCASE ORDER BY id LIMIT 1
              SQL
          end
        end
        next if insertions.empty?
        updates << {id, bound, RichSpans.shift(spans, insertions), updated_at}
      end
      return false if updates.empty?

      updates.each do |(id, body, spans, updated_at)|
        conn.exec "UPDATE notes SET body = :body, rich_spans = :spans WHERE id = :id",
          body, spans, id
        conn.exec "UPDATE notes SET updated_at = :updated_at WHERE id = :id", updated_at, id
      end
      true
    end

    # 2 -> 3: the content-addressed object store and the Merkle tree over
    # the note tree (ticket #45).
    #
    # Numbered 3 rather than 2 because #43's link binding landed in the
    # same batch and took 2. The order is load-bearing and `#run` says
    # why: binding rewrites body text, and this hashes body text.
    #
    # Four new tables and one index, and nothing else — `notes` is
    # untouched, so this is not the 12-step procedure `to_v1` is and needs
    # none of its hazards. The DDL is written out literally rather than
    # sliced out of `Database::SCHEMA_SQL` for the reason step 4 above
    # gives: a migration is a historical artifact and has to keep
    # producing *this* version after schema.sql has moved on.
    # `migrate_spec.cr` compares a migrated database's `sqlite_schema`
    # against a freshly created one's, so the two agreeing is checked
    # rather than trusted.
    #
    # ## Five objects, five guards (ticket #162)
    #
    # Not one guard on `objects` standing for all five, which is what
    # this step had and what `#run`'s comment above records as a live
    # bug: `version < 3 && !table?(conn, "objects")` short-circuited on
    # the number, so a file missing the store but stamped 3 or higher by
    # another lineage was skipped in silence and reached the end of
    # `.run` with nothing to hash into.
    #
    # Splitting the guard rather than merely widening it is `#to_v5`'s
    # argument arriving here: one guard over several creations reads the
    # first answer and skips the rest, and these five genuinely do arrive
    # independently. A `Burl::SqlExport` restore has all of them under
    # whatever stamp it arrived with (`#stable_id_column?` has the whole
    # of that story). `merkle_spec.cr`'s migration example drops exactly
    # these four tables from a current file and reopens it, which is also
    # what a repair would do. And `objects_size_idx` is dropped and
    # recreated by `#widen_object_kinds` two steps later, so a file
    # interrupted between those two statements has the table without the
    # index.
    #
    # ## Creating a table is not the whole repair
    #
    # These five are not independent facts about a file, they are one
    # store split across five schema objects, and a file that lost some
    # of them is a file whose Merkle tree no longer exists -- however
    # many of its rows survived. Creating the missing table back gets the
    # schema right and leaves the tree wrong, which is the worse of the
    # two failures: `#live_tree_current?` reads the serialisation tag off
    # a note object the live root reaches, and an empty `note_hashes`
    # under a perfectly current-looking live root passes that check. The
    # file would open, report nothing to do, and hold a tree that
    # describes nothing.
    #
    # So a creation here also invalidates what the store described, in
    # one of two strengths:
    #
    #   - **`objects` itself was missing.** Then the store held no
    #     objects a moment ago and every hash in the other three names
    #     something that is gone. Two of those columns are declared
    #     `REFERENCES objects(hash)`, so `#check_foreign_keys` at the end
    #     of `.run` would refuse the whole migration over them --
    #     foreign keys are off during a migration precisely so a
    #     `DROP TABLE` does not cascade, which is also why nothing
    #     cleaned them up. All three are emptied, and the cost is stated
    #     rather than hidden: a *pinned* root (`Merkle#pin`, any name but
    #     `'live'`) is lost. It was already unrecoverable -- a pin is a
    #     hash, and the objects it named are gone.
    #   - **`objects` survived and something derived from it did not.**
    #     Then the objects are still good and a pin still resolves; only
    #     the live tree has to go, and `#invalidate_live_tree` drops
    #     exactly that one row.
    #
    # Either way the rebuild at the end of `.run` puts the live tree
    # back from the rows, which is the one source that cannot have gone
    # stale. On every path that is not this repair -- a 0.x file, a
    # `Burl::SqlExport` restore -- nothing above fired and none of this
    # runs.
    private def self.to_v3(conn : DB::Connection) : Bool
      changed = false
      # Both read before anything is created, because the creations below
      # are what would change the answers.
      lost_objects = !table?(conn, "objects")
      lost_any = lost_objects ||
                 !table?(conn, "object_edges") ||
                 !table?(conn, "note_hashes") ||
                 !table?(conn, "merkle_roots")

      unless table?(conn, "objects")
        conn.exec <<-SQL
          CREATE TABLE objects (
              hash #{hash_type(conn)} PRIMARY KEY,
              kind TEXT NOT NULL CHECK (kind IN ('note', 'root')),
              size INTEGER NOT NULL,
              body TEXT NOT NULL
          ) STRICT
          SQL
        changed = true
      end
      unless index?(conn, "objects_size_idx")
        conn.exec "CREATE INDEX objects_size_idx ON objects (size)"
        changed = true
      end
      unless table?(conn, "object_edges")
        conn.exec <<-SQL
          CREATE TABLE object_edges (
              parent_hash #{hash_type(conn)} NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
              seq         INTEGER NOT NULL,
              child_hash  #{hash_type(conn)} NOT NULL,
              PRIMARY KEY (parent_hash, seq)
          ) STRICT
          SQL
        changed = true
      end
      unless table?(conn, "note_hashes")
        conn.exec <<-SQL
          CREATE TABLE note_hashes (
              note_id INTEGER PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
              hash    #{hash_type(conn)} NOT NULL REFERENCES objects(hash)
          ) STRICT
          SQL
        changed = true
      end
      unless table?(conn, "merkle_roots")
        conn.exec <<-SQL
          CREATE TABLE merkle_roots (
              name       TEXT PRIMARY KEY,
              hash       #{hash_type(conn)} NOT NULL REFERENCES objects(hash),
              created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
          ) STRICT
          SQL
        changed = true
      end

      if lost_any
        # No accounting needed: `changed` is already true, because
        # `lost_any` is only set when one of the five creations above
        # fired. Nothing here can run on a healthy file.
        if lost_objects
          # Every hash in all three names an object that is gone.
          conn.exec "DELETE FROM object_edges"
          conn.exec "DELETE FROM edge_copies" if table?(conn, "edge_copies")
          conn.exec "DELETE FROM note_hashes"
          conn.exec "DELETE FROM merkle_roots"
        else
          # `objects` survived, so its contents are still good and any
          # pin still resolves. What did not survive is the tree those
          # tables *described*, and only the live root has to go for the
          # rebuild at the end of `.run` to put it back -- see
          # `#invalidate_live_tree`.
          invalidate_live_tree(conn)
        end
      end

      # The tree itself is **not** built here, and that moved with ticket
      # #40 rather than being an omission.
      #
      # A migration step is a historical artifact and has to keep
      # producing *its own* version -- but `Merkle` is not, and there is
      # only ever one of it in the binary. This step used to build a
      # `burl-note-v1` tree by calling whatever `Merkle` happened to be,
      # which was true exactly as long as `Merkle` stayed at v1. It is at
      # v3 now, and such a tree needs the `blocks` table v5 creates, the
      # widened `objects.kind` CHECK v5 installs and the `notes.extension`
      # column v9 adds, none of which exists at this point in the
      # sequence.
      #
      # So the rule is: **the tree is built once, by the last step that
      # changes the serialisation** -- which is now the rehash at the end
      # of `.run`. The end state is identical (a 0.x file arrives with a
      # complete tree in the current format, which is what
      # `migrate_spec.cr` asserts); what changed is that it is no longer
      # built twice, the first time in a format the code can no longer
      # produce.
      #
      # Ticket #169 adds that second builder and the rule survives
      # intact, because it asks what serialisation the live tree is
      # already in before doing anything. A file that arrives here with
      # its store rebuilt from nothing has no live root, which
      # `#live_tree_current?` reads as "not current", so the tree this
      # step declines to build is built there.
      changed
    end

    # 3 -> 4: an index on `title COLLATE NOCASE` (ticket #41).
    #
    # `Notes#resolve_title` is `WHERE title = :title COLLATE NOCASE ORDER
    # BY id LIMIT 1`, and until this step schema.sql declared exactly one
    # index on `notes` (`parent_id`) -- so every title lookup was a scan
    # of the whole table. That was affordable while the only caller was
    # `#bind_link_ids!` on save; ticket #41's `[[` dropdown asks the same
    # question once per query, while somebody is typing.
    #
    # **The collation has to be on the index, not only on the query.**
    # SQLite will only use an index whose collating sequence matches the
    # comparison's, so an index on plain `title` is invisible to a
    # `= ... COLLATE NOCASE` lookup and the planner keeps scanning.
    # Confirmed with EXPLAIN QUERY PLAN, which reports `SCAN notes`
    # before this and `SEARCH notes USING INDEX notes_title_nocase_idx
    # (title=?)` after it.
    #
    # Guarded by a lookup rather than by `IF NOT EXISTS`, for a reason
    # that is not style: `sqlite_schema.sql` stores the statement's
    # *original text*, so an `IF NOT EXISTS` here would leave a migrated
    # file's schema textually different from a fresh one's -- and
    # `migrate_spec.cr` compares exactly that, which is what makes
    # "migrated forward" and "created current" the same database rather
    # than two that merely behave alike. The guard is needed at all for
    # the case `#stable_id_column?` exists for one step up: a database
    # restored from `Burl::SqlExport` has the current schema whatever its
    # stamp says -- and until #55 said 0, because the export dumps
    # `sqlite_schema` and that carries no header pragma.
    private def self.to_v4(conn : DB::Connection) : Bool
      return false if index?(conn, "notes_title_nocase_idx")
      conn.exec "CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE)"
      true
    end

    # 4 -> 5: a note's content becomes rows in `blocks`, `notes.body`
    # becomes a trigger-maintained concatenation of them, and the Merkle
    # serialisation moves to `burl-note-v2` (ADR-0016 part 3, ticket #40).
    #
    # Four things in an order that is entirely load-bearing:
    #
    #   1. **The tables, then the rows, then the triggers.** Seeding
    #      before the triggers exist is not a micro-optimisation. It means
    #      the migration writes no `notes.body` at all -- the blocks are
    #      derived *from* the bodies, so materialising would rewrite each
    #      one to the bytes it already holds -- and therefore that
    #      `notes_set_updated_at` never fires, so nobody's file comes back
    #      claiming every note was modified the day they upgraded. It is
    #      also what keeps this affordable: materialising per row while
    #      inserting a thousand of them costs 716 ms for one note.
    #   2. **`objects.kind` gains `'block'`** before anything hashes,
    #      because a v2 note object names block objects and the v3 CHECK
    #      would reject them. A column type is not changing, but a CHECK
    #      constraint cannot be altered either, so this is the same table
    #      rebuild `to_v1` is -- in miniature, since `objects` is the
    #      target of no cascade and holds no rowid anybody references.
    #   3. **The tree is rebuilt** in the new serialisation -- which used
    #      to happen here and now happens at the end of `.run`; see below.
    #      Wherever it runs, every `burl-note-v1` object stays in the
    #      store, now unreachable, and `Merkle#gc!` frees it on the next
    #      compaction without ever having been able to parse one -- which
    #      is precisely the property `object_edges` was introduced to
    #      have, arriving at the first serialisation bump exactly as its
    #      comment predicted, and at the second one unchanged.
    #
    # A file whose notes are large pays for this once. On the shape of
    # database this is aimed at -- a few hundred notes of a few dozen
    # lines -- it is a few thousand inserts inside the migration's own
    # transaction.
    #
    # ## A guard per thing, not one guard per step
    #
    # Each piece is separately guarded by a structural check rather than
    # the whole step being guarded by one, and that is not
    # belt-and-braces. They arrive independently: a file restored from
    # `Burl::SqlExport` has all of them whatever its stamp says, and a file
    # whose object store was dropped and rebuilt (which is exactly what
    # `merkle_spec.cr`'s migration example does, and what a repair would
    # do) has the `blocks` table but a version-3 `objects`. One guard over
    # all of them would read the first answer and skip the rest, leaving a
    # database with no tree at all and nothing saying so.
    #
    # This step is where that pattern was first written down, and ticket
    # #162 generalised it: `#to_v3` is now built the same way, and
    # `.run`'s own guards read the schema rather than `PRAGMA
    # user_version` for exactly the same reason one level up.
    #
    # ## The rebuild used to be here, and ticket #169 moved it
    #
    # This step ended with an unguarded `Merkle.new(conn).rebuild!`, which
    # was right for as long as the serialisation covered only columns that
    # existed by step 5. `burl-note-v3` hashes `notes.extension`, and that
    # column arrives in step 9 -- so the rebuild ran here and failed with
    # `no such column: extension` on every 0.x file, which is how this was
    # found rather than reasoned about.
    #
    # The fix is not to move the column earlier. `#to_v3`'s comment
    # already states the rule this is a second instance of: **a migration
    # step is a historical artifact and `Merkle` is not.** There is one
    # `Merkle` in the binary, it speaks the current schema and the current
    # serialisation, and a step that calls it is asking for whatever
    # `Merkle` is *today* rather than for its own version. So the tree is
    # built exactly once, at the very end of `.run`, after every step that
    # can touch a row or a column it hashes -- and the next field to join
    # the hash cannot break this step, because this step no longer hashes.
    #
    # A 0.x file therefore arrives at the end with no tree at all, and
    # `#live_tree_current?` says so (no live root) and builds it. Same end
    # state, one rebuild instead of one-that-crashes.
    private def self.to_v5(conn : DB::Connection, device : String) : Bool
      changed = false
      # **Before `blocks`, not after**, and the order is load-bearing.
      # `#create_blocks` finishes by creating the three
      # `blocks_materialise_*` triggers, and every one of them reads
      # `blocks_deferred` -- so this table has to be there first, and
      # `#create_blocks` no longer creates it.
      #
      # Split out at all because the two arrive independently once a
      # guard is a probe (#162): a file with `blocks` and no
      # `blocks_deferred` raises `no such table` on the next line
      # anybody types, and that is one statement to make impossible.
      #
      # It is the *only* piece of v5 that can be split out. The table,
      # its seed and its triggers below stay one indivisible guard,
      # because `#create_blocks` seeds one block per line of every note
      # between creating the table and creating the triggers -- and
      # seeding a `blocks` that already has rows would double every
      # note's content. `UNIQUE (note_id, ordinal)` would not stop it,
      # because the ordinals are freshly generated `SortKey`s rather
      # than a transcription of anything.
      unless table?(conn, "blocks_deferred")
        conn.exec <<-SQL
          CREATE TABLE blocks_deferred (
              note_id INTEGER PRIMARY KEY
          ) STRICT
          SQL
        changed = true
      end
      unless table?(conn, "blocks")
        create_blocks(conn, device)
        # The seed mints fresh block `stable_id`s and fresh ordinals, and
        # both are inside `Merkle.serialize_note` -- so on a file that
        # already had a tree, every note's hash is now wrong. On a 0.x
        # file there is no tree yet and this deletes nothing; on a file
        # whose `blocks` were lost and rebuilt it is what stops a
        # current-*looking* tree surviving the open. See
        # `#invalidate_live_tree`.
        invalidate_live_tree(conn)
        changed = true
      end
      unless objects_allow_block?(conn)
        widen_object_kinds(conn)
        changed = true
      end
      # Reports what it actually did, now that the unconditional rebuild
      # is gone: with it there, "this step wrote something" was true by
      # construction. Under-reporting would be the dangerous direction --
      # ADR-0011's lean tail has to be rebuilt after any write -- and the
      # rehash at the end of `.run` sets the flag for anything this
      # skipped but still left stale.
      changed
    end

    # 5 -> 6: a covering index for `Attachments#list`'s tier-1 arm
    # (ticket #65).
    #
    # Bare DDL like `to_v4`, and additive: no row is read, no row is
    # rewritten, and a file that already has the index is left alone. What
    # it buys is not a faster lookup -- `sqlar_note_id_idx` already answers
    # `WHERE note_id = ?` -- but a row that never has to be fetched.
    #
    # `sqlar.created_at` is declared after `data BLOB`, and SQLite reaches
    # a column behind an oversized value by walking the blob's whole
    # overflow-page chain. Listing one 60 MB attachment cost 44 ms, 264% of
    # a 60 fps frame, against 5.87 us for a note with none; `schema.sql`
    # beside the index carries the full reading. Covering the arm removes
    # the fetch, and with it the walk.
    #
    # Every existing `.burl` pays one whole-file save for this, because
    # `Database.open` runs `database.save if Migrate.run(...)` under
    # ADR-0011's lean tail. That is the real price of an "additive" index
    # and it is worth stating rather than discovering: one save at first
    # open, against 44 ms on every frame that shows such a note.
    private def self.to_v6(conn : DB::Connection) : Bool
      return false if index?(conn, "sqlar_list_idx")
      conn.exec "CREATE INDEX sqlar_list_idx ON sqlar " \
                "(note_id, filename, mime_type, sz, created_at)"
      true
    end

    # 6 -> 9: `notes.format` admits `'code'`, and `notes` gains
    # `extension` (ticket #160).
    #
    # One step carrying both, because widening a CHECK constraint in
    # SQLite is a table rebuild and a rebuild is where a new column is
    # free. Splitting them would be two rebuilds of the same table for
    # one feature.
    #
    # ## Why there is no `to_v7` or `to_v8` above this
    #
    # Because those numbers were taken by work that was not in this tree
    # and was in somebody's files -- see `CURRENT_VERSION`. 7 was the
    # shader lineage's; 8 was this lineage's own, until it rebased past
    # master's 9 and its step became `#to_v10` below. This step is
    # written to be correct on a file arriving at 6, at 7 or at 8, which
    # is what the probe buys and is the only reason skipping numbers is
    # safe rather than merely tidy.
    #
    # **The shader lineage has since merged, and it did not reclaim 7.**
    # Its step is `#to_v13` at the bottom of this file. The gap stays a
    # gap: 7 is stamped into `.burl` files that have a `shaders` table
    # and nothing else of that branch, and reusing the number would make
    # two different schemas that `PRAGMA user_version` cannot tell
    # apart -- which is the whole reason the gap was opened. Nothing
    # reads the number anyway, so closing it would buy exactly nothing
    # and cost that.
    #
    # ## The rebuild
    #
    # SQLite's 12-step ALTER TABLE procedure again, and `#to_v1`'s two
    # hazards apply here unchanged -- `notes` is the target of five
    # `ON DELETE CASCADE` foreign keys so the drop needs `foreign_keys`
    # off (the caller's job), and the four triggers `ON notes` go with
    # the table and come back in step 8.
    #
    # What is different, and what `#to_v1`'s comment predicted in so many
    # words, is `PRAGMA legacy_alter_table`. It wrote that the tolerance
    # for leaving it off "is not promised, and the first trigger or view
    # that names `notes` from *outside* the table -- which ADR-0016 part
    # 3's `blocks` table would add -- is where a re-parsing rename stops
    # being harmless". That is now: `blocks_materialise_ai`/`_au`/`_ad`
    # are triggers on `blocks` whose bodies `UPDATE notes`, and
    # `notes_fts` is a virtual table declared `content = 'notes'`. At the
    # instant of the rename none of those can resolve. Legacy mode makes
    # the rename a change of name and nothing else, which is what it has
    # to be.
    #
    # ## What it deliberately does not touch
    #
    #   - **`updated_at`.** The copy is a plain `INSERT ... SELECT` into
    #     a table that has no triggers on it yet, so every timestamp
    #     crosses verbatim. A migration that made every note in
    #     somebody's file report itself as modified today would be a
    #     visible change made by an invisible one -- `migrate_spec.cr`
    #     asserts this for v1 and v5 and now for this step too.
    #   - **`Merkle`.** This step still does not touch it, and that is
    #     now a division of labour rather than the gap it was. #160 left
    #     `extension` outside `Merkle.serialize_note`; **ticket #169**
    #     put it in, as `burl-note-v3` plus the whole-file rehash at the
    #     end of `.run`. The two stayed separate steps because they are
    #     guarded by different questions -- this one asks the schema
    #     whether the column is there, that one asks the object store
    #     which serialisation the tree is in -- and a file can genuinely
    #     need either without the other.
    #   - **Every existing row's `extension`,** which stays NULL. There
    #     is nothing to infer it from: no note has ever been `'code'`.
    private def self.to_v9(conn : DB::Connection) : Nil
      # Step 4. Written out literally rather than sliced out of
      # `Database::SCHEMA_SQL`, for the reason `#to_v1` gives: a
      # migration is a historical artifact and has to keep producing
      # *version 9* after schema.sql moves on. `migrate_spec.cr` compares
      # a migrated database's `sqlite_schema` against a fresh one's, so
      # the two agreeing is checked rather than trusted.
      #
      # The `CHECK (format IN (...))` below is a SNAPSHOT, NOT A
      # DUPLICATE (ticket #170), the same as `#to_v1`'s — it happens to
      # agree with `Burl::Note::FORMATS` today only because v9 is the
      # current schema version, and the moment a tenth adds a format it
      # must stop agreeing and stay as it is. Do not rewrite it to read
      # from that constant "for consistency": this step's job is to
      # produce v9, and a step that produced whatever the constant says
      # today would produce a different database every time the set
      # changed, with the migration chain after it recorded as already
      # done.
      conn.exec <<-SQL
        CREATE TABLE notes_new (
            id            INTEGER PRIMARY KEY,
            parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
            sort_key      TEXT NOT NULL,
            title         TEXT NOT NULL,
            body          TEXT NOT NULL DEFAULT '',
            icon          TEXT,
            created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            format        TEXT NOT NULL DEFAULT 'markdown'
                          CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext', 'code')),
            rich_spans    TEXT,
            stable_id     TEXT NOT NULL UNIQUE,
            extension     TEXT
        ) STRICT
        SQL

      # Step 5, in SQL rather than through Crystal the way `#to_v1` does
      # it: nothing here is computed per row, so there is no reason to
      # pull a whole file's notes through the process. `extension` is
      # left to its default, which is the NULL the column means.
      conn.exec <<-SQL
        INSERT INTO notes_new
            (id, parent_id, sort_key, title, body, icon, created_at, updated_at,
             format, rich_spans, stable_id)
        SELECT id, parent_id, sort_key, title, body, icon, created_at, updated_at,
               format, rich_spans, stable_id
          FROM notes
        SQL

      # Steps 6 and 7. See the note above on why legacy mode is load
      # -bearing here and merely cautious in `#to_v1`.
      conn.exec "DROP TABLE notes"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE notes_new RENAME TO notes"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end

      # Step 8: the two indexes and the four triggers that went with the
      # table. `notes_title_nocase_idx` is v4's and is recreated here
      # rather than left to v4, which has already run (or has already
      # declined to, on a file that arrived above 4) by the time this
      # step drops the table out from under it.
      conn.exec "CREATE INDEX notes_parent_id_idx ON notes (parent_id)"
      conn.exec "CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE)"
      # `extension` joins the `UPDATE OF` list, which is the one
      # behavioural change in this DDL rather than a re-creation: giving
      # a note an extension is a change to the note, exactly as changing
      # its `format` is, and both should move `updated_at`.
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes BEGIN
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL

      # Rebuilt for `#to_v1`'s reason, which has not weakened: rowids and
      # text both survived the copy, so in principle the index still
      # describes the table -- and "in principle" is a bad basis for a
      # search index nobody looks at until it is wrong, on an
      # external-content table that spent this procedure pointed at a
      # table that was dropped and recreated underneath it.
      conn.exec "INSERT INTO notes_fts(notes_fts) VALUES('rebuild')"
    end

    # Does `objects.kind` already admit `'block'`? Read off the stored
    # DDL, which is the same place `#table?` and `#index?` look and the
    # only place the answer is written down -- SQLite exposes no
    # `pragma_check_constraints`.
    private def self.objects_allow_block?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'objects'", as: String?)
      !!sql.try(&.includes?("'block'"))
    end

    # Does `merkle_roots.kind` already admit `'checkpoint'`? Same
    # technique as `#objects_allow_block?` above and for the same reason:
    # a CHECK constraint has no `pragma_` to introspect it, so the stored
    # DDL text is the only place the answer lives. This is also why
    # `#to_v11` cannot be guarded the way `#to_v10` is (`!column?(...,
    # "kind")`) -- the column already exists by the time this step's
    # question is worth asking; what changed is which values it accepts.
    private def self.merkle_roots_allows_checkpoint?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'merkle_roots'", as: String?)
      !!sql.try(&.includes?("'checkpoint'"))
    end

    private def self.create_blocks(conn : DB::Connection, device : String) : Nil
      conn.exec <<-SQL
        CREATE TABLE blocks (
            id         INTEGER PRIMARY KEY,
            note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            ordinal    TEXT NOT NULL,
            text       TEXT NOT NULL DEFAULT '',
            rich_spans TEXT,
            stable_id  TEXT NOT NULL UNIQUE,
            UNIQUE (note_id, ordinal)
        ) STRICT
        SQL
      # `blocks_deferred` is **not** created here -- `#to_v5` guarantees
      # it exists before calling this, so that a file that lost only that
      # table gets it back without this seeding running again. See the
      # guard there.

      seed_blocks(conn, device)

      conn.exec <<-SQL
        CREATE TRIGGER blocks_materialise_ai AFTER INSERT ON blocks
            WHEN NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = NEW.note_id)
            BEGIN
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = NEW.note_id ORDER BY ordinal) b)
                WHERE id = NEW.note_id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER blocks_materialise_au AFTER UPDATE OF text, ordinal, note_id ON blocks
            BEGIN
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = OLD.note_id ORDER BY ordinal) b)
                WHERE id = OLD.note_id
                  AND NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = OLD.note_id);
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = NEW.note_id ORDER BY ordinal) b)
                WHERE id = NEW.note_id
                  AND NEW.note_id <> OLD.note_id
                  AND NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = NEW.note_id);
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER blocks_materialise_ad AFTER DELETE ON blocks
            WHEN NOT EXISTS (SELECT 1 FROM blocks_deferred WHERE note_id = OLD.note_id)
            BEGIN
                UPDATE notes
                SET body = (SELECT COALESCE(group_concat(b.text, char(10)), '')
                            FROM (SELECT text FROM blocks
                                  WHERE note_id = OLD.note_id ORDER BY ordinal) b)
                WHERE id = OLD.note_id;
            END
        SQL
    end

    # One block per line of every note, in the ordinal order the body
    # already reads in.
    #
    # `Burl::Blocks.split` rather than any spelling of "lines", and that
    # is the whole correctness of the step: a trailing newline and a run
    # of blank lines both have to survive as blocks with empty text, or
    # the migration silently reshapes prose somebody wrote. An empty body
    # becomes exactly one empty block, which is what `.split("")` says and
    # what makes the join its inverse.
    #
    # Keys come from `SortKey.after` walked up from nothing, the same way
    # `#fractional_keys` assigns sibling keys in `to_v1` -- the short,
    # evenly-spread sequence a note would have if its lines had been typed
    # in order, rather than a transcription of anything.
    private def self.seed_blocks(conn : DB::Connection, device : String) : Nil
      # Buffered before a single row is written, for the reason
      # `read_v0_notes` gives: one connection, one transaction, and a
      # cursor left open across writes is the sort of thing that works
      # until it does not.
      bodies = [] of {Int64, String}
      conn.query("SELECT id, body FROM notes ORDER BY id") do |rs|
        rs.each { bodies << {rs.read(Int64), rs.read(String)} }
      end

      bodies.each do |(note_id, body)|
        previous : String? = nil
        Blocks.split(body).each do |text|
          ordinal = SortKey.key_between(previous, nil, device)
          previous = ordinal
          conn.exec(<<-SQL, note_id, ordinal, text, Blocks.new_stable_id)
            INSERT INTO blocks (note_id, ordinal, text, stable_id)
            VALUES (:note_id, :ordinal, :text, :stable_id)
            SQL
        end
      end
    end

    # `objects.kind` gains `'block'`. A CHECK constraint cannot be
    # `ALTER`ed, so this is SQLite's table-rebuild procedure again --
    # short, this time, because `objects` is the target of no
    # `ON DELETE CASCADE` and carries no triggers of its own. What it does
    # carry is three inbound foreign keys (`object_edges.parent_hash`,
    # `note_hashes.hash`, `merkle_roots.hash`), which is why the rename
    # still needs `legacy_alter_table`: without it SQLite re-parses the
    # whole schema mid-rename, and at that instant those three clauses
    # name an `objects` that does not exist. `to_v1`'s comment predicted
    # the first trigger or view naming `notes` from outside would be where
    # a re-parsing rename stopped being harmless; this is the same shape,
    # arriving from the other direction.
    #
    # `kinds` is the list the rebuilt CHECK admits, and its default is
    # **`#to_v5`'s list, which must never change**: `migrate_spec.cr`
    # holds a migrated file's `sqlite_schema` against a freshly created
    # one's, and the DDL this method emits for a file arriving from
    # below v5 is part of what that comparison reads. The interpolation
    # below spells the default exactly as the literal it replaced --
    # `'note', 'root', 'block'`, one space after each comma -- so
    # `#to_v5`'s output is byte for byte what it was. `#to_v18` passes
    # the four-kind list (ADR-0040 §5) and is the reason this became a
    # parameter rather than a second copy of the twelve-step rebuild.
    private def self.widen_object_kinds(conn : DB::Connection,
                                        kinds : Array(String) = %w[note root block]) : Nil
      admitted = kinds.map { |kind| "'#{kind}'" }.join(", ")
      conn.exec <<-SQL
        CREATE TABLE objects_new (
            hash #{hash_type(conn)} PRIMARY KEY,
            kind TEXT NOT NULL CHECK (kind IN (#{admitted})),
            size INTEGER NOT NULL,
            body TEXT NOT NULL
        ) STRICT
        SQL
      conn.exec "INSERT INTO objects_new (hash, kind, size, body) SELECT hash, kind, size, body FROM objects"
      conn.exec "DROP TABLE objects"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE objects_new RENAME TO objects"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      # Dropped with the table it was on, so it comes back explicitly --
      # and it is not decoration: `Database#needs_compaction?` asks
      # `SUM(size)` on every autosave tick and this index is what keeps
      # that from reading every body (3.9 ms against 87 ms, measured in
      # `merkle_perf_bench.cr`).
      conn.exec "CREATE INDEX objects_size_idx ON objects (size)"
      # ADR-0052: the delete guard is a trigger ON `objects`, so the
      # rebuild above dropped it with the old table. Put back whenever
      # the file has the guard's table -- i.e. on every file this guard
      # was ever installed in -- or a later widen would silently disarm it.
      conn.exec OBJECTS_KEEP_ANNOTATED if table?(conn, "object_delete_allowed")
    end

    # 9 -> 10: ADR-0026. A `merkle_roots` row is a
    # named root with a *lifecycle*, and this step makes it explicit:
    # `kind` is `'live'` (the current tree, exactly one row), `'pin'` (a
    # sync fork point, retired by the apply that consumes it) or
    # `'history'` (a retention snapshot, pruned by policy in
    # `Database#compact!`). GC is deliberately untouched -- every row
    # keeps pinning whatever it reaches, whatever its kind.
    #
    # The three tables are reintegration's provenance (#149), created
    # here before their code exists because they and the `kind` column
    # are one design and one bump -- see ADR-0026 for why splitting the
    # migration was judged worse than shipping empty tables.
    private def self.to_v10(conn : DB::Connection) : Nil
      # `merkle_roots` gains `kind` and `reason` by rebuild rather than
      # `ADD COLUMN`: `migrate_spec.cr` holds a migrated file's
      # `sqlite_schema` against a freshly created one's, and SQLite
      # records an added column as a textual edit to the stored CREATE
      # that never normalises equal to schema.sql's spelling. No inbound
      # foreign keys, no triggers and no views name this table, so the
      # rename needs none of `widen_object_kinds`' precautions.
      conn.exec <<-SQL
        CREATE TABLE merkle_roots_new (
            name       TEXT PRIMARY KEY,
            hash       #{hash_type(conn)} NOT NULL REFERENCES objects(hash),
            kind       TEXT NOT NULL DEFAULT 'pin' CHECK (kind IN ('live', 'pin', 'history')),
            reason     TEXT,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
      # Every pre-`kind` row that is not the live root was put there by
      # `pin!`, which is exactly what `'pin'` names; there is nothing a
      # backfilled `reason` could truthfully say, so it stays NULL.
      conn.exec <<-SQL
        INSERT INTO merkle_roots_new (name, hash, kind, reason, created_at)
        SELECT name, hash,
               CASE WHEN name = 'live' THEN 'live' ELSE 'pin' END,
               NULL, created_at
        FROM merkle_roots
        SQL
      conn.exec "DROP TABLE merkle_roots"
      conn.exec "ALTER TABLE merkle_roots_new RENAME TO merkle_roots"
      conn.exec <<-SQL
        CREATE UNIQUE INDEX merkle_roots_one_live ON merkle_roots (kind) WHERE kind = 'live'
        SQL
      # Each table individually guarded, not because the step's own gate
      # is loose but because presence is not all-or-nothing here: a file
      # can arrive with these tables and still need the `kind` rebuild
      # above -- merkle_spec.cr's v1-rewind spec constructs exactly that
      # by dropping the four store tables from a current file, and a
      # recovered `SqlExport` can land anywhere in between. Individually
      # rather than one check for all three: "created together, so
      # present together" is a habit, not an invariant, and this file
      # does not trade on habits.
      unless table?(conn, "published_copies")
        conn.exec <<-SQL
          CREATE TABLE published_copies (
              copy_id       TEXT PRIMARY KEY,
              fork_root     TEXT NOT NULL,
              is_copy       INTEGER NOT NULL DEFAULT 0 CHECK (is_copy IN (0, 1)),
              consumed_at   TEXT,
              consumed_root TEXT,
              created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
          ) STRICT
          SQL
      end
      unless table?(conn, "imports")
        conn.exec <<-SQL
          CREATE TABLE imports (
              import_id       TEXT PRIMARY KEY,
              source_kind     TEXT NOT NULL CHECK (source_kind IN ('copy', 'git')),
              copy_id         TEXT REFERENCES published_copies(copy_id),
              fork_root       TEXT NOT NULL,
              theirs_root     TEXT NOT NULL,
              pre_import_root TEXT NOT NULL,
              merged_root     TEXT,
              started_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              finished_at     TEXT
          ) STRICT
          SQL
      end
      unless table?(conn, "merge_conflicts")
        conn.exec <<-SQL
          CREATE TABLE merge_conflicts (
              id              INTEGER PRIMARY KEY,
              import_id       TEXT NOT NULL REFERENCES imports(import_id) ON DELETE CASCADE,
              note_stable_id  TEXT NOT NULL,
              block_stable_id TEXT NOT NULL,
              base_hash       TEXT,
              mine_hash       TEXT,
              theirs_hash     TEXT NOT NULL,
              resolved_at     TEXT,
              resolution      TEXT,
              created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              UNIQUE (import_id, block_stable_id)
          ) STRICT
          SQL
      end
    end

    # 10 -> 11: ADR-0026's proposed fourth kind (ticket #195).
    # `merkle_roots.kind` widens to admit `'checkpoint'` -- a root named
    # on every save that moves the live tree, thinned by
    # `Merkle#prune_checkpoints!` instead of expired outright, so that a
    # `cp`'d file that only ever gets edited afterward still has
    # something for `Import.discover_base` to find on both sides.
    #
    # Same rebuild `#to_v10` used to add `kind` in the first place, run
    # again because SQLite cannot `ALTER` a CHECK constraint -- and short,
    # for the same reason `#to_v10`'s comment gives: no inbound foreign
    # keys, no triggers, no views name this table, so the rename needs
    # none of `#widen_object_kinds`' `legacy_alter_table` precautions.
    #
    # Every existing row's `kind` carries over unchanged; nothing here
    # invents a `'checkpoint'` for history a database wrote before this
    # step existed. The next save after this runs is what names the
    # first one, through `Merkle#publish_root!`.
    private def self.to_v11(conn : DB::Connection) : Nil
      conn.exec <<-SQL
        CREATE TABLE merkle_roots_new (
            name       TEXT PRIMARY KEY,
            hash       #{hash_type(conn)} NOT NULL REFERENCES objects(hash),
            kind       TEXT NOT NULL DEFAULT 'pin'
                       CHECK (kind IN ('live', 'pin', 'history', 'checkpoint')),
            reason     TEXT,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
      conn.exec <<-SQL
        INSERT INTO merkle_roots_new (name, hash, kind, reason, created_at)
        SELECT name, hash, kind, reason, created_at FROM merkle_roots
        SQL
      conn.exec "DROP TABLE merkle_roots"
      conn.exec "ALTER TABLE merkle_roots_new RENAME TO merkle_roots"
      conn.exec <<-SQL
        CREATE UNIQUE INDEX merkle_roots_one_live ON merkle_roots (kind) WHERE kind = 'live'
        SQL
    end

    # 11 -> 12: the personal dictionary (ADR-0022, ticket #116).
    #
    # One `CREATE TABLE` and nothing else -- no row is read, no row is
    # rewritten, and a file that already has the table is left alone by
    # the guard in `.run`. `schema.sql` beside this DDL carries the
    # design (why the words are in the file rather than in
    # `settings.json`, why the key is `COLLATE NOCASE`, and why they are
    # outside the Merkle tree); what belongs here is only that the two
    # spellings have to stay identical, because `migrate_spec.cr` holds
    # a migrated file's `sqlite_schema` against a fresh one's and SQLite
    # stores the statement's original text.
    #
    # Written out literally rather than sliced out of
    # `Database::SCHEMA_SQL`, for the reason every step above gives: a
    # migration is a historical artifact and has to keep producing
    # *version 12* after schema.sql moves on.
    #
    # Nothing backfills it. A file arriving here has never had a personal
    # dictionary, so the honest starting state is empty -- there is no
    # other place burl has ever kept these words to migrate them out of.
    private def self.to_v12(conn : DB::Connection) : Nil
      conn.exec <<-SQL
        CREATE TABLE dictionary (
            word       TEXT PRIMARY KEY COLLATE NOCASE,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
    end

    # 12 -> 13: the `shaders` table (ADR-0023 section 1, ticket #121).
    #
    # Additive, like `to_v4` and `to_v6`: no row is read and no row is
    # rewritten. Unlike those two it adds a *table*, so the guard is
    # `table?` rather than `index?` -- the same guard `to_v3` and `to_v5`
    # take, and needed for the same reason they need one. A database
    # recovered from `Burl::SqlExport` carries the current schema whatever
    # its stamp says, and `CREATE TABLE shaders` against a file that
    # already has one would fail on somebody's freshly recovered notes.
    #
    # **It was `#to_v7` for forty-two commits, then `#to_v12` for one
    # merge, and every rename was somebody else taking the number.**
    # Master took 7, 8 and 9 while this branch sat, so the step became 12
    # in August; master then shipped `dictionary` at 12 before this branch
    # merged again, so it is 13. The *guard* moved once and that is the
    # half that mattered: the caller's used to be
    # `version < 7 && to_v7(conn)`, and ticket #162 is the ruling that
    # such an `&&` is a bug however right the number looks -- the probe
    # never runs when the number short-circuits. The probe below was
    # always here and always correct; it simply had a version gate
    # standing in front of it, which is exactly the arrangement #160
    # found and #162 removed everywhere else. Two renames since have cost
    # nothing, which is the property #162 was bought for.
    #
    # **One guard covering both statements**, which is the opposite of
    # what `to_v5` does and not an inconsistency: the trigger cannot exist
    # without the table (SQLite drops a trigger with the table it is on,
    # and `Burl::SqlExport` emits the two together), so the table's
    # presence is a complete answer for both. `to_v5`'s three parts
    # genuinely do arrive independently, which is the whole reason it
    # spells out three separate checks.
    #
    # The DDL is written out literally rather than sliced out of
    # `Database::SCHEMA_SQL`, exactly as every step above it is and for
    # the same reason: a migration is a historical artifact and has to go
    # on producing *version 13* long after schema.sql has moved on.
    # `migrate_spec.cr` compares a migrated database's `sqlite_schema`
    # against a freshly created one's, so the copy still agreeing is
    # checked rather than trusted.
    #
    # Every existing `.burl` pays one whole-file save for this, precisely
    # as it did for v6: `Database.open` runs
    # `database.save if Migrate.run(...)` and ADR-0011's lean ZIP tail has
    # to be rebuilt by any write that grows the database. Two consecutive
    # releases charging that is called out in ADR-0023's consequences
    # rather than avoided, because there is no additive DDL that does not
    # -- the only way to dodge it would be to not add the table.
    private def self.to_v13(conn : DB::Connection) : Bool
      return false if table?(conn, "shaders")
      conn.exec <<-SQL
        CREATE TABLE shaders (
            name       TEXT PRIMARY KEY,
            source     TEXT NOT NULL,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER shaders_set_updated_at
            AFTER UPDATE OF source ON shaders
            FOR EACH ROW
            BEGIN
                UPDATE shaders SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE name = NEW.name;
            END
        SQL
      true
    end

    # 13 -> 14: `notes.view` (ticket #325).
    #
    # **The first step in this file that is a bare `ALTER TABLE ADD
    # COLUMN`, and the difference from `#to_v9` is the interesting
    # part.** Step 9 added `notes.extension` -- one nullable TEXT column
    # on the same table, which is word for word what this does -- and it
    # did it with SQLite's whole twelve-step rebuild: a `notes_new`, an
    # `INSERT ... SELECT`, a drop, a rename, four triggers and two
    # indexes re-created, and an FTS5 reindex. That was not ceremony. It
    # was doing three things at once, and only one of them is what the
    # step is named after:
    #
    #   1. the column, which `ALTER` can do;
    #   2. **`extension` joining `notes_set_updated_at`'s `UPDATE OF`
    #      list**, which needs the trigger dropped and rewritten;
    #   3. and, since `burl-note-v3` hashes `extension`, a column the
    #      merkle serialiser reads -- so the rebuild had to happen
    #      before the tree was built.
    #
    # This step does (1) and neither of the others, and that is a
    # decision rather than an omission. `view` is deliberately outside
    # the content hash and therefore outside that trigger's column list
    # -- schema.sql's comment on the column carries the argument, and
    # the short version is that a view preference is a fact about
    # somebody's screen rather than about the note, so there is nothing
    # for a drain to reconcile and nothing that should move
    # `updated_at`. With (2) and (3) gone, so is every reason to rewrite
    # the table: `ALTER TABLE ADD COLUMN` is O(1) here where the rebuild
    # is O(notes) plus a full FTS reindex, on every `.burl` anybody
    # opens with this build.
    #
    # **What it costs is one line of a spec, and it is worth naming
    # rather than leaving to be found.** `migrate_spec.cr` compares a
    # migrated database's `sqlite_schema` against a freshly created
    # one's, through a `normalize_sql` that already forgives comments
    # and quoting because "neither difference means anything". `ALTER`
    # splices the new column in immediately before the closing paren of
    # the stored DDL text -- `extension TEXT\n, view TEXT) STRICT`
    # against schema.sql's `extension TEXT,\n    view TEXT\n) STRICT` --
    # which is a third such difference, and the normaliser now forgives
    # whitespace around `,` and `)` for exactly that reason. Nothing
    # about a column's name, type or constraints is hidden by it.
    #
    # Guarded by asking `notes` for the column and by nothing else
    # (#162), which is what makes it right at every `user_version` --
    # including on a `Burl::SqlExport` restore, which carries the current
    # schema under a stamp that need not describe it (0, for every dump
    # written before #55) and would fail on a second `ADD COLUMN`.
    #
    # It returns `Nil` rather than `Bool` because its caller does the
    # probing, which is `#to_v9`'s and `#to_v10`'s shape rather than
    # `#to_v13`'s -- the two are equally correct and this one keeps the
    # guard visible at the call site, where the ordering argument is.
    private def self.to_v14(conn : DB::Connection) : Nil
      conn.exec "ALTER TABLE notes ADD COLUMN view TEXT"
    end

    # 14 -> 15: `write_conflicts` (ticket #338), the queue a concurrent
    # write leaves behind. schema.sql carries the argument for the shape
    # of the table; this only has to create it on a file that predates
    # it.
    #
    # **Two probes for two statements**, which is #162's rule taken at
    # its word rather than nearly. A file that met a build between the
    # `CREATE TABLE` and the `CREATE INDEX` -- a crash, a full disk, an
    # older build of this branch -- has the table and no index, and one
    # guard over both would read "table exists" and leave it that way
    # permanently. The index is not decoration: it is what makes the
    # gutter's per-line question and the footer's per-frame count free,
    # and its absence is invisible until the file is large.
    #
    # Returns whether it wrote anything, `#to_v13`'s shape, because its
    # caller cannot hold two guards in one condition without the `&&`
    # that #160 got wrong.
    private def self.to_v15(conn : DB::Connection) : Bool
      wrote = false
      unless table?(conn, "write_conflicts")
        conn.exec <<-SQL
          CREATE TABLE write_conflicts (
              id              INTEGER PRIMARY KEY,
              note_stable_id  TEXT NOT NULL,
              block_stable_id TEXT NOT NULL,
              base_text       TEXT,
              theirs_text     TEXT NOT NULL,
              origin          TEXT NOT NULL DEFAULT 'submitted'
                              CHECK (origin IN ('submitted', 'stored')),
              resolved_at     TEXT,
              resolution      TEXT,
              created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
          ) STRICT
          SQL
        wrote = true
      end
      unless index?(conn, "write_conflicts_unresolved")
        conn.exec <<-SQL
          CREATE INDEX write_conflicts_unresolved
              ON write_conflicts (block_stable_id, id) WHERE resolved_at IS NULL
          SQL
        wrote = true
      end
      wrote
    end

    # 15 -> 16: `file_chunks.size_raw` and `file_chunks_map_idx`
    # (ticket #398) -- what a chunk inflates to, and the index that makes
    # asking cheap. schema.sql carries the argument for both; this only
    # has to add them to a file that predates them.
    #
    # **Nothing is backfilled, and that is the decision rather than the
    # omission it looks like.** The obvious backfill is free-looking:
    # for `files.codec = 'stored'` the stored length *is* the original
    # length, so `UPDATE file_chunks SET size_raw = length(data)` would
    # be exact. It is also an UPDATE, and an UPDATE rewrites the whole
    # row -- which here is a megabyte of `data` -- so it would copy every
    # byte of every tier-2 attachment on the disk, at open, to write an
    # integer that `Attachments#chunk_start?` can read straight off
    # `length(data)` for nothing. The column stays NULL on every existing
    # row; a file written from here on has it, a `stored` file from
    # before it is seekable anyway, and a `deflate` file from before it
    # walks exactly as it always did.
    #
    # The index is created regardless, because it is the thing that
    # makes the column readable at all: `size_raw` sits behind a 1 MiB
    # blob in the record, so reading it off the table walks that
    # overflow chain -- 68 ms against 0.2 ms over 300 chunks, measured.
    # It also costs nothing on a file whose rows are all NULL.
    #
    # **Two probes for two statements**, `#to_v15`'s rule taken at its
    # word: a file that met a build between the `ALTER` and the
    # `CREATE INDEX` has the column and no index, and one guard over
    # both would read "column exists" and leave it that way for good.
    #
    # `ALTER TABLE ADD COLUMN` rather than `#to_v9`'s twelve-step
    # rebuild, for `#to_v14`'s reason and much more sharply: a rebuild of
    # `file_chunks` is a full copy of every attachment byte in the file.
    # What it costs is where the column *sits* -- SQLite splices it in
    # before the table constraint, so the stored DDL reads
    # `data BLOB NOT NULL, size_raw INTEGER,` on one line where
    # schema.sql writes them on two, and `migrate_spec.cr`'s
    # `normalize_sql` already forgives exactly that whitespace because
    # #325 taught it to.
    private def self.to_v16(conn : DB::Connection) : Bool
      wrote = false
      unless column?(conn, "file_chunks", "size_raw")
        conn.exec "ALTER TABLE file_chunks ADD COLUMN size_raw INTEGER"
        wrote = true
      end
      unless index?(conn, "file_chunks_map_idx")
        conn.exec "CREATE INDEX file_chunks_map_idx ON file_chunks (file_id, seq, size_raw)"
        wrote = true
      end
      wrote
    end

    # v17 (ticket #447): `object_edges` becomes `WITHOUT ROWID`. Its
    # composite primary key `(parent_hash, seq)` already forced SQLite
    # to keep `sqlite_autoindex_object_edges_1` as a second B-tree
    # duplicating both key columns; `WITHOUT ROWID` makes the primary
    # key *be* the table and the separate index stops existing.
    # Measured on 178,212 real rows: 42.1 MB -> 29.0 MB, -31% --
    # `object_edges` plus its index is the single largest thing in a
    # real `.burl`.
    #
    # A table option cannot be `ALTER`ed, so this is SQLite's
    # twelve-step rebuild again -- `#widen_object_kinds`'s shape,
    # shorter, because `object_edges` has no *inbound* foreign key from
    # anywhere else in the schema (checked: schema.sql names it exactly
    # once, its own `CREATE TABLE`), so none of `legacy_alter_table`'s
    # re-parse hazard applies here. Its own *outbound* FK
    # (`parent_hash REFERENCES objects(hash) ON DELETE CASCADE`) is part
    # of the table's own DDL and moves with the rename unchanged;
    # `#check_foreign_keys` at the end of `#run` verifies the copy, the
    # same way it verifies every other rebuild in this file.
    private def self.to_v17(conn : DB::Connection) : Bool
      return false if object_edges_without_rowid?(conn)
      conn.exec <<-SQL
        CREATE TABLE object_edges_new (
            parent_hash #{hash_type(conn)} NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
            seq         INTEGER NOT NULL,
            child_hash  #{hash_type(conn)} NOT NULL,
            PRIMARY KEY (parent_hash, seq)
        ) STRICT, WITHOUT ROWID
        SQL
      conn.exec "INSERT INTO object_edges_new (parent_hash, seq, child_hash) " \
                "SELECT parent_hash, seq, child_hash FROM object_edges"
      conn.exec "DROP TABLE object_edges"
      conn.exec "ALTER TABLE object_edges_new RENAME TO object_edges"
      true
    end

    # Does `object_edges` already carry `WITHOUT ROWID`? Same technique
    # as `#objects_allow_block?`: SQLite exposes no `pragma_` for a
    # table option, so the stored DDL text is the only place the answer
    # is written down.
    private def self.object_edges_without_rowid?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'object_edges'", as: String?)
      !!sql.try(&.includes?("WITHOUT ROWID"))
    end

    private def self.index?(conn : DB::Connection, name : String) : Bool
      conn.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'index' AND name = :name", name)
        .as(Int64) > 0
    end

    # One row of the pre-migration `notes` table.
    record V0Note,
      id : Int64,
      parent_id : Int64?,
      sort_key : Float64,
      title : String,
      body : String,
      icon : String?,
      created_at : String,
      updated_at : String,
      format : String,
      rich_spans : String?

    # Every note, buffered before a single row is written. The whole
    # rebuild runs on one connection inside one transaction, and reading a
    # cursor while writing through the same connection is exactly the sort
    # of thing that works until it does not.
    #
    # `CAST(sort_key AS REAL)` for the reason the old
    # `Notes::RETURNING_NOTE` carried the same cast: crystal-sqlite3 reads
    # the driver's reported column type, and a whole-number value in a
    # REAL column can come back reported as an integer.
    private def self.read_v0_notes(conn : DB::Connection) : Array(V0Note)
      rows = [] of V0Note
      conn.query(<<-SQL) do |rs|
        SELECT id, parent_id, CAST(sort_key AS REAL), title, body, icon,
               created_at, updated_at, format, rich_spans
        FROM notes
        ORDER BY id
        SQL
        rs.each do
          rows << V0Note.new(
            id: rs.read(Int64),
            parent_id: rs.read(Int64?),
            sort_key: rs.read(Float64),
            title: rs.read(String),
            body: rs.read(String),
            icon: rs.read(String?),
            created_at: rs.read(String),
            updated_at: rs.read(String),
            format: rs.read(String),
            rich_spans: rs.read(String?),
          )
        end
      end
      rows
    end

    # New fractional keys for every note, by rowid.
    #
    # Sibling groups are rebuilt one at a time in their *existing* order —
    # the old REAL key, ties broken by id, which is what
    # `Notes#children`'s `ORDER BY sort_key` produced before this ran (its
    # tie-break was undefined; id is the one that matches
    # `#resolve_title`'s "oldest wins" convention elsewhere). Keys are then
    # assigned by walking `SortKey.after` up from nothing, so the result is
    # the same short, evenly-spread sequence a fresh database would have
    # if the notes had been created in that order — not a transcription of
    # the numbers, which would have carried the old spacing's exhaustion
    # into the new encoding for no benefit.
    private def self.fractional_keys(rows : Array(V0Note), device : String) : Hash(Int64, String)
      keys = {} of Int64 => String
      groups = rows.group_by(&.parent_id)
      groups.each_value do |siblings|
        previous : String? = nil
        siblings.sort_by! { |row| {row.sort_key, row.id} }
        siblings.each do |row|
          key = SortKey.key_between(previous, nil, device)
          keys[row.id] = key
          previous = key
        end
      end
      keys
    end

    # 17 -> 18: portable per-file settings (ADR-0040, ticket #49).
    #
    # Three things, three probes (0025, rule 2), and the third is the
    # one ADR-0016's 2026-08-25 addendum said would not be needed and
    # is: the root's serialisation moves from `burl-tree-v1` to
    # `burl-tree-v2` (a settings field in front of the children), and
    # `#live_tree_current?` reads the first *note's* tag and never the
    # root's, so a bumped root tag alone would leave every existing
    # file carrying a v1 root under a binary reading v2. Dropping the
    # live root is 0025's rule 4: the guard's "no live root" branch
    # already means *rebuild*, and the rebuild at the end of `.run`
    # writes a v2 root with the pins folded in.
    #
    # Placed directly above that rebuild in `.run`, and not free to move:
    # `Merkle#compute` reads `file_settings`, so the table must exist
    # before the tree is built, and the drop must precede the guard.
    private def self.to_v18(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "file_settings")
        conn.exec <<-SQL
          CREATE TABLE file_settings (
              key        TEXT PRIMARY KEY,
              value      TEXT NOT NULL,
              updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              device     TEXT NOT NULL
          ) STRICT
          SQL
        changed = true
      end
      unless objects_allow_settings?(conn)
        widen_object_kinds(conn, %w[note root block settings])
        changed = true
      end
      unless live_root_tag_current?(conn)
        invalidate_live_tree(conn)
        changed = true
      end
      changed
    end

    # Does `objects.kind` already admit `'settings'`? `#objects_allow_block?`'s
    # technique, for its reason: a CHECK has no `pragma_` to introspect
    # it, so the stored DDL is the only place the answer is written.

    # #500: a smart view is a note of `format = 'view'`. The CHECK on
    # `notes.format` is a snapshot of the set at the time the table was
    # last created (`to_v9` says why), so admitting a sixth value is the
    # same rebuild `to_v9` did for `code`: copy every column into a new
    # table, drop, rename, recreate the two indexes and the four
    # triggers. The FTS triggers come back with a guard so a view is
    # never a Find hit -- Find is a selection surface, and a view is
    # hidden from all of them (`Notes#all`). Idempotent on the CHECK, so
    # a file already carrying `'view'` pays nothing.
    private def self.to_v19(conn : DB::Connection) : Bool
      return false if format_check_allows?(conn, "view")
      conn.exec <<-SQL
        CREATE TABLE notes_new (
            id            INTEGER PRIMARY KEY,
            parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
            sort_key      TEXT NOT NULL,
            title         TEXT NOT NULL,
            body          TEXT NOT NULL DEFAULT '',
            icon          TEXT,
            created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            format        TEXT NOT NULL DEFAULT 'markdown'
                          CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext', 'code', 'view')),
            rich_spans    TEXT,
            stable_id     TEXT NOT NULL UNIQUE,
            extension     TEXT,
            view          TEXT
        ) STRICT
        SQL
      conn.exec <<-SQL
        INSERT INTO notes_new
            (id, parent_id, sort_key, title, body, icon, created_at, updated_at,
             format, rich_spans, stable_id, extension, view)
        SELECT id, parent_id, sort_key, title, body, icon, created_at, updated_at,
               format, rich_spans, stable_id, extension, view
          FROM notes
        SQL
      conn.exec "DROP TABLE notes"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE notes_new RENAME TO notes"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec "CREATE INDEX notes_parent_id_idx ON notes (parent_id)"
      conn.exec "CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE)"
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes WHEN new.format != 'view' BEGIN
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes WHEN old.format != 'view' BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            SELECT 'delete', old.id, old.title, old.body WHERE old.format != 'view';
            INSERT INTO notes_fts(rowid, title, body)
            SELECT new.id, new.title, new.body WHERE new.format != 'view';
        END
        SQL
      # The external-content index is rebuilt from `notes` rather than
      # trusted: the rows it held were inserted by the unguarded triggers,
      # and 'rebuild' is the one FTS5 command that re-reads the content
      # table wholesale.
      conn.exec "INSERT INTO notes_fts(notes_fts) VALUES ('rebuild')"
      true
    end

    # v20 (ticket #60, ADR-0042): `sqlar.content_hash`, so a note's hash
    # can cover its attachments without inflating one on every edit.
    #
    # ## Why a rebuild rather than `ALTER TABLE ADD COLUMN`
    #
    # Two reasons and either alone is enough. The column is `NOT NULL`
    # with no default, which `ALTER` cannot add. And
    # `migrate_spec.cr`'s `schema_of` compares the raw `sql` text of a
    # migrated file against a fresh one, so **every migration here has to
    # produce textually identical schema** -- a standing property of how
    # migrations work in this file, not a quirk of this step.
    #
    # ## The hash cannot be computed in SQL
    #
    # `data` is deflate output and the hash is over what it inflates to,
    # so the copy runs through Crystal a row at a time rather than as one
    # `INSERT ... SELECT`. `Attachments.stored_digest` streams the
    # inflate, so a 32 MiB attachment is hashed 64 KiB at a time rather
    # than materialised.
    #
    # ## What this costs, beyond the time
    #
    # A rebuild writes every blob again and the old table's pages go to
    # the freelist rather than back to the filesystem, so **the file
    # grows by roughly the size of its attachments until something
    # reclaims them**. Nothing vacuums on open -- `VACUUM INTO` appears
    # only in the publish and copy paths -- so the space shows up in
    # `Database#reclaimable_bytes`, is reported by `burl stats`, and
    # comes back on the next `#compact!`. That is the existing
    # machinery rather than a new obligation, and ADR-0042 records it
    # beside the rehash because "one slower open" and "the file may grow"
    # are different things to have accepted.
    #
    # ## The indexes are recreated, and one of them is load-bearing
    #
    # A rebuild drops both. `sqlar_list_idx`'s own comment in
    # `schema.sql` says it is not tuning: a `sqlar` row is mostly `data`,
    # SQLite reaches an oversized value through a chain of overflow
    # pages, and a query that has to visit the row pays that chain.
    # **Its column order is part of the fact**, so it is recreated
    # exactly rather than approximately -- a rebuild that quietly lost a
    # covering index would be a regression no test names.
    private def self.to_v20(conn : DB::Connection) : Bool
      return false if column?(conn, "sqlar", "content_hash")
      conn.exec <<-SQL
        CREATE TABLE sqlar_new (
            name       TEXT PRIMARY KEY,
            note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            filename   TEXT NOT NULL,
            mime_type  TEXT,
            mode       INTEGER NOT NULL DEFAULT 33188,
            mtime      INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER)),
            sz         INTEGER NOT NULL,
            data       BLOB NOT NULL,
            content_hash TEXT NOT NULL,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            CHECK (sz <= 67108864),
            CHECK (name = 'notes/' || note_id || '/' || filename)
        ) STRICT
        SQL

      rows = [] of {String, Int64, String, String?, Int64, Int64, Int64, Bytes, String}
      conn.query(<<-SQL) do |rs|
        SELECT name, note_id, filename, mime_type, mode, mtime, sz, data, created_at
          FROM sqlar ORDER BY name
        SQL
        rs.each do
          rows << {rs.read(String), rs.read(Int64), rs.read(String), rs.read(String?),
                   rs.read(Int64), rs.read(Int64), rs.read(Int64), rs.read(Bytes), rs.read(String)}
        end
      end
      rows.each do |(name, note_id, filename, mime_type, mode, mtime, sz, data, created_at)|
        conn.exec(<<-SQL, name, note_id, filename, mime_type, mode, mtime, sz, data,
          INSERT INTO sqlar_new
              (name, note_id, filename, mime_type, mode, mtime, sz, data, content_hash, created_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          SQL
          Attachments.stored_digest(data, sz), created_at)
      end

      conn.exec "DROP TABLE sqlar"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE sqlar_new RENAME TO sqlar"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec "CREATE INDEX sqlar_note_id_idx ON sqlar (note_id)"
      conn.exec "CREATE INDEX sqlar_list_idx ON sqlar (note_id, filename, mime_type, sz, created_at)"
      true
    end

    # ## 21: every hash becomes 32 bytes, and the store is rebuilt rather
    # than converted (#542)
    #
    # Two changes in one step because they are one change: **a 32-byte
    # BLOB in every hash column**, and **`burl-note-v5`/`burl-tree-v3`,
    # where an object's body no longer carries the hashes it names.**
    # Measured on the author's own notebook before this ran: `objects`
    # plus `object_edges` plus their indexes were **93.5 MiB of a
    # 115.7 MiB file**, and a note object averaged **13,477 bytes of
    # which 319 was the note.**
    #
    # ## Why rebuild rather than convert
    #
    # Paul's decision, in his words: *"this is essentially alpha
    # software so cross version is meaningless"*, *"pick rebuild and
    # drop"*. Converting would mean re-serialising every historical
    # object under the new tag, which changes every hash, which changes
    # every edge and every root that names it -- a whole-store rewrite
    # that ends with the same live tree and a history nobody can verify
    # against anything. The `notes` and `blocks` tables are the source
    # of truth for live content; the rebuild at the end of `.run` builds
    # the tree from them and hashes every object as it goes.
    #
    # **So this step is honest about what it destroys.** Every
    # checkpoint, every retention snapshot and every fork pin is gone
    # the moment it runs. A published copy not yet drained loses its
    # merge base and must be re-published: a drain attempted across the
    # boundary is refused with the existing *"no common root to merge
    # from"*, which is the correct answer and is asserted in
    # `import_spec` rather than tolerated.
    #
    # `imports` and `published_copies` are **kept**, hashes converted in
    # Crystal rather than through SQLite's `unhex()`. They are a
    # provenance log with no foreign key into `objects`, so their rows
    # stay readable as a record of what happened even though the trees
    # they name are gone -- and keeping them is what lets `Import`
    # refuse a stale copy by name instead of by silence.
    #
    # `write_conflicts` is untouched by all of this and that asymmetry
    # is deliberate (#338, #361): it stores `theirs_text` as TEXT and
    # names no object, because the write that lost was never applied and
    # there was no object to name.
    # ## Split into three, because the limit was right (#542)
    #
    # `checks.burl-shape` refused this def at over sixty branching code
    # lines, and **the answer was splitting rather than raising the
    # baseline.** Raising it would have said "this def is allowed to be
    # this big"; the split says what the three parts are, and two of
    # them turn out to have no branches at all.
    #
    # - **this method** is the decision: has it run, what is destroyed,
    #   in what order.
    # - **`.carry_v21_provenance`/`.restore_v21_provenance!`** are one
    #   concept read apart -- *provenance survives the rebuild* -- and
    #   they have to be two calls because the rows must be in memory
    #   across the `DROP`.
    # - **`.create_v21_tables!`** is DDL and nothing else.
    private def self.to_v21(conn : DB::Connection) : Bool
      return false if hash_columns_are_binary?(conn)

      # Read before the drop, while the old text columns still exist.
      copies, imports = carry_v21_provenance(conn)

      # `merge_conflicts` cannot come with them, and this is the one
      # thing this migration destroys that somebody might have wanted.
      # A queued row names its three sides by object hash (#361) and the
      # store is about to be emptied, so the sides would name nothing;
      # keeping the objects alive would only keep *unreadable* objects
      # alive, because a v4 body is not readable after this step by
      # rule 4. So the queue goes, and it goes **counted** rather than
      # silently -- the number is what a person needs to know they are
      # owed a decision they will now never be asked for.
      discarded = conn.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE resolved_at IS NULL").as(Int64)
      if discarded > 0
        TerminalText::ERROR.puts "burl: migration 21 discarded #{discarded} unresolved merge conflict(s): " \
                                 "their queued versions lived in the object store, which this migration rebuilds"
      end

      # Child before parent, so no foreign key is left pointing at a
      # table that has gone.
      conn.exec "DROP TABLE merge_conflicts"
      conn.exec "DROP TABLE imports"
      conn.exec "DROP TABLE published_copies"
      conn.exec "DROP TABLE merkle_roots"
      conn.exec "DROP TABLE note_hashes"
      conn.exec "DROP TABLE object_edges"
      conn.exec "DROP TABLE objects"

      create_v21_tables!(conn)
      restore_v21_provenance!(conn, copies, imports)
      true
    end

    # 21 -> 22: `notes.archived` (#538), the flag that decides whether a
    # note may be written to.
    #
    # `#to_v14`'s shape one column over -- ask `notes` for the column and
    # nothing else (ADR-0025, #162) -- and `#to_v14`'s `ALTER TABLE`
    # rather than a table rebuild, because the CHECK it adds is on the
    # new column alone. A rebuild is what a CHECK over an *existing*
    # column costs (see `#to_v9` and `#to_v19`), and there is none here.
    #
    # `NOT NULL DEFAULT 0` is what makes the ALTER legal on a populated
    # table and is also the right answer: nothing is archived on a file
    # that predates the feature.
    private def self.to_v22(conn : DB::Connection) : Nil
      conn.exec "ALTER TABLE notes ADD COLUMN archived INTEGER NOT NULL DEFAULT 0 " \
                "CHECK (archived IN (0, 1))"
    end

    # The same version's second half, with its own probe (#to_v15's
    # shape, and #162's rule taken at its word): `archived` joins
    # `notes_set_updated_at`'s `UPDATE OF` list, because it is inside
    # `Merkle.serialize_note` and that list and the serialisation name
    # the same columns -- schema.sql's comment on `view` relies on the
    # agreement in so many words.
    #
    # A separate probe rather than one guard over both statements,
    # because a file migrated by a build that had the column and not the
    # trigger change -- which is every file a mid-#538 build touched --
    # has the column, so a column probe would read "done" and leave the
    # trigger blind permanently. That is the exact failure `#to_v15`'s
    # comment describes one table over.
    #
    # Probed by reading the stored DDL rather than by version, since
    # that is the only thing that says which list the trigger carries.
    private def self.to_v22_trigger(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'trigger' AND name = 'notes_set_updated_at'",
        as: String?)
      return false if sql.nil? || sql.includes?("archived")
      conn.exec "DROP TRIGGER notes_set_updated_at"
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension, archived ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      true
    end

    # One `published_copies` row, hashes as hex, carried across the
    # rebuild. A record rather than a tuple because the two helpers'
    # signatures are the readable half of the split above.
    private record V21Copy,
      copy_id : String,
      fork_root : String,
      is_copy : Int64,
      consumed_at : String?,
      consumed_root : String?,
      created_at : String

    private record V21Import,
      import_id : String,
      source_kind : String,
      copy_id : String?,
      fork_root : String,
      theirs_root : String,
      pre_import_root : String,
      merged_root : String?,
      started_at : String,
      finished_at : String?

    # The provenance log, read out before the drop. `imports` and
    # `published_copies` are **kept** across migration 21: they have no
    # foreign key into `objects`, so their rows stay readable as a
    # record of what happened even though the trees they name are gone
    # -- and keeping them is what lets `Import` refuse a stale copy by
    # name instead of by silence.
    private def self.carry_v21_provenance(conn : DB::Connection) : {Array(V21Copy), Array(V21Import)}
      copies = [] of V21Copy
      conn.query(<<-SQL) do |rs|
        SELECT copy_id, fork_root, is_copy, consumed_at, consumed_root, created_at
          FROM published_copies ORDER BY rowid
        SQL
        rs.each do
          copies << V21Copy.new(rs.read(String), hex_of(rs.read).not_nil!, rs.read(Int64),
            rs.read(String?), hex_of(rs.read), rs.read(String))
        end
      end
      imports = [] of V21Import
      conn.query(<<-SQL) do |rs|
        SELECT import_id, source_kind, copy_id, fork_root, theirs_root,
               pre_import_root, merged_root, started_at, finished_at
          FROM imports ORDER BY rowid
        SQL
        rs.each do
          imports << V21Import.new(rs.read(String), rs.read(String), rs.read(String?),
            hex_of(rs.read).not_nil!, hex_of(rs.read).not_nil!, hex_of(rs.read).not_nil!,
            hex_of(rs.read), rs.read(String), rs.read(String?))
        end
      end
      {copies, imports}
    end

    # The same rows back, hashes binary. Parents before children, for
    # `imports.copy_id`'s foreign key.
    private def self.restore_v21_provenance!(conn : DB::Connection,
                                             copies : Array(V21Copy),
                                             imports : Array(V21Import)) : Nil
      copies.each do |row|
        conn.exec(<<-SQL, row.copy_id, Merkle.bin(row.fork_root), row.is_copy, row.consumed_at, Merkle.bin?(row.consumed_root), row.created_at)
          INSERT INTO published_copies
              (copy_id, fork_root, is_copy, consumed_at, consumed_root, created_at)
          VALUES (?, ?, ?, ?, ?, ?)
          SQL
      end
      imports.each do |row|
        conn.exec(<<-SQL, row.import_id, row.source_kind, row.copy_id, Merkle.bin(row.fork_root), Merkle.bin(row.theirs_root), Merkle.bin(row.pre_import_root), Merkle.bin?(row.merged_root), row.started_at, row.finished_at)
          INSERT INTO imports
              (import_id, source_kind, copy_id, fork_root, theirs_root,
               pre_import_root, merged_root, started_at, finished_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
          SQL
      end
    end

    # The seven tables and their two indexes, spelled to match
    # `schema.sql` exactly -- `migrate_spec`'s fresh-versus-migrated
    # `sqlite_schema` comparison is what holds the two together, and it
    # is the reason this is DDL and nothing else. No branches: this
    # method is under the shape limit by construction rather than by
    # counting.
    private def self.create_v21_tables!(conn : DB::Connection) : Nil
      conn.exec <<-SQL
        CREATE TABLE objects (
            hash BLOB PRIMARY KEY,
            kind TEXT NOT NULL CHECK (kind IN ('note', 'root', 'block', 'settings')),
            size INTEGER NOT NULL,
            body TEXT NOT NULL
        ) STRICT
        SQL
      conn.exec "CREATE INDEX objects_size_idx ON objects (size)"
      conn.exec <<-SQL
        CREATE TABLE object_edges (
            parent_hash BLOB NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
            seq         INTEGER NOT NULL,
            child_hash  BLOB NOT NULL,
            PRIMARY KEY (parent_hash, seq)
        ) STRICT, WITHOUT ROWID
        SQL
      conn.exec <<-SQL
        CREATE TABLE note_hashes (
            note_id INTEGER PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
            hash    BLOB NOT NULL REFERENCES objects(hash)
        ) STRICT
        SQL
      conn.exec <<-SQL
        CREATE TABLE merkle_roots (
            name       TEXT PRIMARY KEY,
            hash       BLOB NOT NULL REFERENCES objects(hash),
            kind       TEXT NOT NULL DEFAULT 'pin'
                       CHECK (kind IN ('live', 'pin', 'history', 'checkpoint')),
            reason     TEXT,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
      conn.exec "CREATE UNIQUE INDEX merkle_roots_one_live ON merkle_roots (kind) WHERE kind = 'live'"
      conn.exec <<-SQL
        CREATE TABLE published_copies (
            copy_id       TEXT PRIMARY KEY,
            fork_root     BLOB NOT NULL,
            is_copy       INTEGER NOT NULL DEFAULT 0 CHECK (is_copy IN (0, 1)),
            consumed_at   TEXT,
            consumed_root BLOB,
            created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
      # v21's table, key included. The key differs from schema.sql on
      # purpose: `#to_v30` removes it later in the same run.
      conn.exec <<-SQL
        CREATE TABLE imports (
            import_id       TEXT PRIMARY KEY,
            source_kind     TEXT NOT NULL CHECK (source_kind IN ('copy', 'git')),
            copy_id         TEXT REFERENCES published_copies(copy_id),
            fork_root       BLOB NOT NULL,
            theirs_root     BLOB NOT NULL,
            pre_import_root BLOB NOT NULL,
            merged_root     BLOB,
            started_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            finished_at     TEXT
        ) STRICT
        SQL
      conn.exec <<-SQL
        CREATE TABLE merge_conflicts (
            id              INTEGER PRIMARY KEY,
            import_id       TEXT NOT NULL REFERENCES imports(import_id) ON DELETE CASCADE,
            note_stable_id  TEXT NOT NULL,
            block_stable_id TEXT NOT NULL,
            base_hash       BLOB,
            mine_hash       BLOB,
            theirs_hash     BLOB NOT NULL,
            resolved_at     TEXT,
            resolution      TEXT,
            created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            UNIQUE (import_id, block_stable_id)
        ) STRICT
        SQL
    end

    # A hash column read back as hex, whichever way round the column
    # happens to be declared (#542).
    #
    # `#to_v21` reads `published_copies` and `imports` before it drops
    # them, and it can meet either: a pre-21 file holds TEXT, and a file
    # this step is re-entering -- because `#to_v3` recreated a store
    # table as TEXT beside binary `objects` -- holds BLOB in the columns
    # that were already converted. Typing the read `String` is right for
    # exactly one of those and raises a `TypeCastError` on the other,
    # which is a failure this step could only have in the repair case it
    # exists to cover.
    private def self.hex_of(value : DB::Any) : String?
      case value
      when Bytes  then value.hexstring
      when String then value
      else             nil
      end
    end

    # Has 21 already run? Read off the declared column types rather than
    # off `user_version`, the same technique
    # `#object_edges_without_rowid?` uses one step down and for the same
    # reason: a file can arrive here having been rebuilt by something
    # that did not stamp a number, and the column is the fact.
    #
    # **Every one of the seven, not just `objects`.** `#to_v3` recreates
    # a missing store table, and it creates it with whatever
    # `.hash_type` says -- so a file that lost `note_hashes` and got it
    # back could hold binary `objects` beside a text `note_hashes`.
    # Asking `objects` alone would call that migrated and leave the
    # mismatch in place, where the next write raises
    # "cannot store BLOB value in TEXT column". A table that is absent
    # does not vote: `#to_v3` runs before this and will have created it.
    HASH_TABLES = %w[objects object_edges note_hashes merkle_roots
      published_copies imports merge_conflicts]

    private def self.hash_columns_are_binary?(conn : DB::Connection) : Bool
      HASH_TABLES.all? do |table|
        sql = conn.query_one?(
          "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = :n", table, as: String?)
        sql.nil? || !sql.matches?(/(?:^|\W)(?:hash|parent_hash|child_hash|base_hash|mine_hash|theirs_hash|fork_root|theirs_root|pre_import_root|merged_root|consumed_root)\s+TEXT\b/i)
      end
    end

    # The type a hash column should be declared with **in this file**,
    # for the steps below that create or rebuild one (#542).
    #
    # A step older than 21 must not hard-code `TEXT`: it runs on a
    # genuine pre-21 file, where TEXT is right, *and* on a file another
    # lineage stamped low whose schema is already current, where it is
    # not -- `#to_v11`'s own examples are exactly that shape, and the
    # rebuild died copying a BLOB into the TEXT column it had just
    # declared. Reading the type off `objects` answers for both
    # populations with one line, and defaults to TEXT for a file with no
    # store at all, which is the state `#to_v3` creates one from and
    # which `#to_v21` then converts.
    private def self.hash_type(conn : DB::Connection) : String
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'objects'", as: String?)
      sql && sql.matches?(/\bhash\s+BLOB\b/i) ? "BLOB" : "TEXT"
    end

    # Does `notes.format`'s CHECK already admit `value`? Read off the
    # table's own DDL, which is the one place the snapshot lives.
    private def self.format_check_allows?(conn : DB::Connection, value : String) : Bool
      sql = conn.query_one?("SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'notes'", as: String)
      return false unless sql
      !!(sql =~ /CHECK\s*\(\s*format\s+IN\s*\(([^)]*)\)/) && $1.includes?("'#{value}'")
    end

    private def self.objects_allow_settings?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'objects'", as: String?)
      !!sql.try(&.includes?("'settings'"))
    end

    # #525, for the guidance kind.
    #
    # `objects_allow_settings?`' technique for its reason: a CHECK has
    # no `pragma_` to introspect it, so the stored DDL is the only place
    # the answer is written.
    private def self.objects_allow_guidance?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'objects'", as: String?)
      !!sql.try(&.includes?("'guidance'"))
    end

    # 22 -> 23: a note's guidance, as an object of its own kind hung off
    # the note by a named field (#525, option D).
    #
    # ## Why the table is `blocks`' shape exactly, `rich_spans` included
    #
    # Nothing writes guidance spans yet and the UI is outside this
    # slice, so the column is dead weight on its own terms. It is here
    # because the question this shape had to answer is *can a second
    # block-structured thing merge*, and `Import`'s block merge has
    # **four text tiers and a rich-spans carve-out**. A guidance row
    # that could not carry a span would route around the carve-out, and
    # the answer would be about a narrower question than the one asked
    # while looking like it had answered this one. The shapes being
    # identical is what lets the merge be the *same code* rather than a
    # second copy of it.
    #
    # ## What this does NOT do
    #
    # No acceptance table, no `enable` pin, no cascade, no MCP tool, no
    # UI. Those are the rest of #525; this slice is storage, drain and
    # revert, and its question was only whether the shape merges and
    # reverts.
    private def self.to_v23(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "guidance_blocks")
        conn.exec <<-SQL
          CREATE TABLE guidance_blocks (
              id         INTEGER PRIMARY KEY,
              note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
              ordinal    TEXT NOT NULL,
              text       TEXT NOT NULL DEFAULT '',
              rich_spans TEXT,
              stable_id  TEXT NOT NULL UNIQUE,
              UNIQUE (note_id, ordinal)
          ) STRICT
          SQL
        changed = true
      end
      unless objects_allow_guidance?(conn)
        widen_object_kinds(conn, %w[note root block settings guidance])
        changed = true
      end
      changed
    end

    # 23 -> 24: which block set a queued conflict names (#525).
    #
    # A guidance line and a body block are both `BLOCK_TAG` objects, so
    # `Import.assert_conflict_kinds!` finds a guidance row **well-formed**
    # -- it checks `objects.kind` and the kind genuinely is `block`. What
    # the row could not say is which table `Conflicts.resolve!` should
    # write, and `Blocks#set_text` is `blocks` only. Read off
    # `Blocks#note_id_of`, getting that wrong is not a bad row: `Theirs`
    # and `Edited` raise `no block <id>` on a person's click -- past every
    # rescue list in the app and the CLI both -- while `Mine` takes no
    # write path and silently stamps the row resolved.
    #
    # Paul ruled a column on this table over a second queue table
    # (2026-09-21): one queue, one resolver, one gutter surface. A second
    # table is #365's trap a third time -- `merge_conflicts` and
    # `write_conflicts` already each answer `count: 0` about the other's
    # rows.
    #
    # ## `ALTER`, not a rebuild, and the UNIQUE is why somebody will ask
    #
    # `UNIQUE (import_id, block_stable_id)` does not name the set, so two
    # rows of one import could in principle collide across the two
    # tables. Widening it would cost the twelve-step rebuild, and it buys
    # nothing: that constraint **already** spans more than one id
    # namespace -- a note-scalar row parks the *note's* stable id in that
    # column -- so global uniqueness of a minted id is an assumption this
    # table makes today, and `guidance_blocks.stable_id` is a third
    # member of it rather than a new one.
    #
    # ## The column name is not free
    #
    # `.hash_columns_are_binary?` decides whether v21 has run by regex
    # over this table's stored DDL, matching
    # `(hash|parent_hash|child_hash|base_hash|mine_hash|theirs_hash|...)
    # \s+TEXT`. A new TEXT column whose name lands in that alternation
    # would make every migrated file read as **unmigrated** and re-run
    # the whole store rebuild, silently. `block_set` does not match.
    #
    # Probed on the column rather than on the version, for the reason
    # migrate.cr's own #162 comment gives above: a file stamped by
    # another lineage's build arrives here with a number that decides
    # nothing, and the column is the fact.
    private def self.to_v24(conn : DB::Connection) : Bool
      return false if column?(conn, "merge_conflicts", "block_set")
      conn.exec "ALTER TABLE merge_conflicts ADD COLUMN block_set TEXT NOT NULL " \
                "DEFAULT 'body' CHECK (block_set IN ('body', 'guidance'))"
      true
    end

    # **A SCHEMA CHANGE IS A PAINTED BYTE IN THIS PROJECT, AND THAT IS
    # THE THING TO KNOW BEFORE RUNNING A CHECK.**
    #
    # burl draws the database's own file size in the window title, so
    # adding a table moves a number that 450 render goldens have a
    # picture of. Two tables here and every fixture grew: 441 of 450
    # scenarios went red on `278.1 KB` becoming `294.1 KB`, and **29
    # `.rules` pin that string as literal text**, which no golden
    # re-record can reach -- `just goldens` refuses them rather than
    # writing a golden that contradicts its own rules.
    #
    # The standing rule is "record goldens last, after the final
    # rebase", and that is not the operative one. **The operative
    # question is whether your change moves a byte somebody painted**,
    # and most changes do not. Nothing tells you which kind you are.
    # A migration is always the kind that does.
    #
    # So: after any step here, `just goldens` then `just render`, and
    # repair a refused `.rules` from the harness's own
    # `expected "X", got "Y"` lines rather than by hand -- most
    # `N.N KB` literals under `ui/spec/render/expect/` are attachment
    # sizes that do not move, so a global replace corrupts them. The
    # self-check is that the number of files changed equals the number
    # of refusals.
    # 24 -> 25: guidance acceptance and the cascade stop (#525).
    #
    # Two tables and no column, which keeps this step out of
    # `migrate.cr`'s three-copies-of-each-DDL problem entirely: nothing
    # here alters `notes`, so no historical `CREATE TABLE` in this file
    # has to learn anything.
    #
    # Probe-guarded on its own two artefacts, like every step here.
    # Neither table is in the merkle hash, so there is nothing to
    # rehash and no tag moves.
    private def self.to_v25(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "guidance_acceptance")
        conn.exec <<-SQL
          CREATE TABLE guidance_acceptance (
              note_stable_id TEXT NOT NULL,
              device         TEXT NOT NULL,
              guidance_hash  BLOB NOT NULL,
              accepted_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              PRIMARY KEY (note_stable_id, device)
          ) STRICT
          SQL
        changed = true
      end
      unless table?(conn, "guidance_stops")
        conn.exec <<-SQL
          CREATE TABLE guidance_stops (
              note_stable_id TEXT PRIMARY KEY,
              set_at         TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
          ) STRICT
          SQL
        changed = true
      end
      changed
    end

    # 25 -> 26: `bindings`, ADR-0024's binding table (slice 7 of #250's
    # plan).
    #
    # `#to_v13`'s shape and for `#to_v13`'s reasons, one table over: two
    # statements under one guard, because the trigger cannot exist
    # without the table (SQLite drops a trigger with the table it is on,
    # and `Burl::SqlExport` emits the two together), so the table's
    # presence is a complete answer for both.
    #
    # **The number was taken on the day this was written, and the guard
    # is the probe alone.** ADR-0024 said "schema v8" when it was filed
    # and amended itself on 2026-09-02 to say that the number was
    # already taken and that whoever built this should take
    # `CURRENT_VERSION` plus one on the day and guard the step with a
    # probe for the table rather than with the number -- which is
    # ADR-0025 and ticket #162 stated for this particular step in
    # advance. `CURRENT_VERSION` was 25 when this was written; if the
    # step has been renumbered since, the guard below did not have to
    # change, which is the property #162 was bought for and which
    # `#to_v13`'s header records costing two renames and nothing else.
    #
    # Independent of everything around it, exactly as `shaders` is:
    # `bindings` is referenced by nothing and references nothing (see
    # schema.sql for why there is no foreign key to `shaders`), and no
    # column of it is inside `Merkle.serialize_note` or
    # `.serialize_root` -- the argument for that is in schema.sql too,
    # beside the table. So it sits above the rehash only to keep "the
    # tree is built last" literally true, and could sit anywhere.
    #
    # Every existing `.burl` pays one whole-file save for this at its
    # first open under this build, as it did for `shaders` and for
    # `dictionary`: `Database.open` runs `database.save if
    # Migrate.run(...)` and ADR-0011's lean ZIP tail has to be rebuilt
    # by any write that grows the database. Measured on a fresh
    # `sqlite3` database built from schema.sql: 69 pages before, 72
    # after, page_size 4096 both times.
    private def self.to_v26(conn : DB::Connection) : Bool
      return false if table?(conn, "bindings")
      conn.exec <<-SQL
        CREATE TABLE bindings (
            region     TEXT PRIMARY KEY,
            shader     TEXT NOT NULL,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ) STRICT
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER bindings_set_updated_at
            AFTER UPDATE OF shader ON bindings
            FOR EACH ROW
            BEGIN
                UPDATE bindings SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE region = NEW.region;
            END
        SQL
      true
    end

    # ADR-0052, for the annotation kinds. `objects_allow_guidance?`'
    # technique, for its reason.
    private def self.objects_allow_annotations?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'objects'", as: String?)
      !!sql.try(&.includes?("'annotation'"))
    end

    private def self.trigger?(conn : DB::Connection, name : String) : Bool
      conn.scalar("SELECT COUNT(*) FROM sqlite_schema WHERE type = 'trigger' AND name = :name", name)
        .as(Int64) > 0
    end

    # 26 -> 27: annotations (ADR-0052, plan 185 slice 1). One probe per
    # statement, `#to_v15`'s lesson: a file that met a build between two
    # of them has the table and not the trigger, and presence of one is
    # not proof of another.
    #
    # **No rows are written and nothing rehashes.** The table arrives
    # empty, so no note is annotated, so every note still serialises as
    # the `burl-note-v7` it already is.
    private def self.to_v27(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "annotations")
        conn.exec <<-SQL
          CREATE TABLE annotations (
              id             INTEGER PRIMARY KEY,
              stable_id      TEXT NOT NULL UNIQUE,
              note_stable_id TEXT NOT NULL,
              line_stable_id TEXT NOT NULL,
              author         TEXT NOT NULL,
              at             TEXT NOT NULL,
              line_text      TEXT NOT NULL,
              text           TEXT NOT NULL,
              retired_at     TEXT
          ) STRICT
          SQL
        changed = true
      end
      {"annotations_note_idx" => "note_stable_id", "annotations_line_idx" => "line_stable_id"}.each do |name, column|
        next if index?(conn, name)
        conn.exec "CREATE INDEX #{name} ON annotations (#{column})"
        changed = true
      end
      ANNOTATION_TRIGGERS.each do |name, ddl|
        next if trigger?(conn, name)
        conn.exec ddl
        changed = true
      end
      # The widen FIRST: it rebuilds `objects`, and a rebuilt table has
      # lost its triggers -- the guard below would go with it.
      unless objects_allow_annotations?(conn)
        widen_object_kinds(conn, %w[note root block settings guidance annotations annotation])
        changed = true
      end
      unless table?(conn, "object_delete_allowed")
        conn.exec <<-SQL
          CREATE TABLE object_delete_allowed (
              id INTEGER PRIMARY KEY
          ) STRICT
          SQL
        changed = true
      end
      # ADR-0056 widened the guard to `-v9` and `-v10` and reworded it, so a
      # file holding the older guard has it replaced, whatever its
      # `user_version`: the guard is what an older build obeys, so a stale
      # one is history lost to that build.
      #
      # **Never a newer one** (plan 285 F1b, ADR-0066): a guard listing a
      # kind or a tag this build does not is a newer build's, and is left
      # as it is. 1.80.2 compared the text alone and narrowed v39's guard
      # on every open (`.guard_replaceable?`).
      current = conn.query_one?("SELECT sql FROM sqlite_schema WHERE type = 'trigger' AND name = 'objects_keep_annotated'",
        as: String?)
      if guard_replaceable?(current)
        conn.exec "DROP TRIGGER IF EXISTS objects_keep_annotated"
        conn.exec OBJECTS_KEEP_ANNOTATED
        changed = true
      end
      changed
    end

    # ADR-0052's amendment of 2026-10-07: a remark's removal state.
    # `#to_v22`'s shape -- `ADD COLUMN`, rewriting no row -- and guarded
    # per column by asking the table, and by nothing else (#162), so it is
    # right at every `user_version`. Every existing row arrives at
    # `removed_seq` 0, which serialises as the `burl-annotation-v1` it
    # already was: nothing rehashes.
    private def self.to_v28(conn : DB::Connection) : Bool
      return false unless table?(conn, "annotations")
      changed = false
      {
        "removed"     => "INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0, 1))",
        "removed_seq" => "INTEGER NOT NULL DEFAULT 0 CHECK (removed_seq >= 0)",
        "removed_at"  => "TEXT",
      }.each do |name, decl|
        next if column?(conn, "annotations", name)
        conn.exec "ALTER TABLE annotations ADD COLUMN #{name} #{decl}"
        changed = true
      end
      changed
    end

    # ADR-0053's `note_seen`: what this machine last looked at in each
    # note. One table outside the merkle hash, altering nothing, so no
    # rehash -- `#to_v25`'s shape, guarded by the table and by nothing
    # else (ADR-0025). Spelled as schema.sql spells it, for `migrate_spec`'s
    # fresh-against-migrated comparison.
    #
    # And `note_seen_baseline`, which switch-on those rows belong to (Q11),
    # guarded by its own table: each of the two is created when absent.
    private def self.to_v29(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "note_seen")
        conn.exec <<-SQL
          CREATE TABLE note_seen (
              note_stable_id TEXT NOT NULL,
              device         TEXT NOT NULL,
              seen_hash      BLOB NOT NULL,
              seen_at        TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
              PRIMARY KEY (note_stable_id, device)
          ) STRICT
          SQL
        changed = true
      end
      unless table?(conn, "note_seen_baseline")
        conn.exec <<-SQL
          CREATE TABLE note_seen_baseline (
              device TEXT NOT NULL PRIMARY KEY,
              switch TEXT NOT NULL
          ) STRICT, WITHOUT ROWID
          SQL
        changed = true
      end
      changed
    end

    # BUG FORGETFK (plan 280): `imports.copy_id` stops referencing
    # `published_copies`. Each drain writes an `imports` row naming the
    # copy it came from, and `audit-drains` reads that name. While the key
    # stood, `Database#forget_copy!` could not delete the record of any
    # copy that had been drained. Paul ruled on 2026-10-31 that a drain's
    # record keeps the copy's id after the copy is forgotten.
    #
    # The rebuild is `#widen_object_kinds`' shape. `merge_conflicts`
    # references `imports(import_id)`, and that reference is kept:
    # `#run`'s `#check_foreign_keys` verifies it after the copy. `#run`
    # has turned `foreign_keys` off, so dropping the old table does not
    # cascade into `merge_conflicts`. `legacy_alter_table` is set around
    # the rename as `#widen_object_kinds` sets it, as a precaution: with
    # it removed, every spec here stays green on the SQLite this tree
    # builds with (measured 2026-10-31).
    #
    # The probe asks the table itself, so the step is right at every
    # `user_version`. The hash columns are BLOB because `#to_v21` has run.
    # The DDL is spelled as schema.sql spells it, for `migrate_spec`'s
    # fresh-against-migrated comparison.
    private def self.to_v30(conn : DB::Connection) : Bool
      return false unless table?(conn, "imports")
      keyed = conn.scalar(
        "SELECT COUNT(*) FROM pragma_foreign_key_list('imports') WHERE \"table\" = 'published_copies'")
        .as(Int64) > 0
      return false unless keyed
      conn.exec <<-SQL
        CREATE TABLE imports_new (
            import_id       TEXT PRIMARY KEY,
            source_kind     TEXT NOT NULL CHECK (source_kind IN ('copy', 'git')),
            copy_id         TEXT,
            fork_root       BLOB NOT NULL,
            theirs_root     BLOB NOT NULL,
            pre_import_root BLOB NOT NULL,
            merged_root     BLOB,
            started_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            finished_at     TEXT
        ) STRICT
        SQL
      conn.exec <<-SQL
        INSERT INTO imports_new
            (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root,
             merged_root, started_at, finished_at)
        SELECT import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root,
               merged_root, started_at, finished_at
          FROM imports
        SQL
      conn.exec "DROP TABLE imports"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE imports_new RENAME TO imports"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      true
    end

    # ADR-0054 (plan 280, MR-SCHEMA) and TABLE-RESOLVE (plan 1009, slice
    # 10), one format change because Paul batched them: *"Batch with the
    # merge-request change"*. Three parts, each probed on what it adds,
    # so the step is right at every `user_version` and a file that has
    # some of them gets the rest. schema.sql argues each column beside its
    # table; the DDL here is spelled as there.
    #
    # A finished drain with no `state` becomes a proposal by Paul's rule
    # (REVIEW 1070, Q2: *"Each drain with questions waiting becomes an open
    # proposal, in the pane like a new one"*): `open` while any row it
    # queued is unanswered, otherwise `accepted`. That is the only write
    # into an existing row, and `Import.apply!` writes the same rule when a
    # drain finishes.
    #
    # It runs on every open, not only when the column is added, because an
    # older build can still drain into a v31 file: v1.69.0 does, and knows
    # nothing of `state`, so its row lands NULL (measured by lane-importspec's
    # compat rig). v1.69.1 refuses that drain, but a file can meet an older
    # build anywhere. A drain that never finished keeps NULL: it is neither
    # open nor accepted, and `audit-drains` reports it as unfinished.
    private def self.to_v31(conn : DB::Connection) : Bool
      changed = false
      unless column?(conn, "imports", "state")
        # `#to_v24`'s shape: `ALTER ... ADD COLUMN` on a populated STRICT
        # table, rewriting no row. Both columns are nullable, so neither
        # needs a default.
        conn.exec "ALTER TABLE imports ADD COLUMN state TEXT " \
                  "CHECK (state IN ('open', 'accepted', 'declined', 'superseded'))"
        conn.exec "ALTER TABLE imports ADD COLUMN superseded_by TEXT REFERENCES imports(import_id)"
        changed = true
      end
      # Asked before it is written, as every step here is: a file opened
      # read-only (an import's source) refuses even an UPDATE that touches
      # no row.
      stateless = conn.scalar("SELECT COUNT(*) FROM imports " \
                              "WHERE state IS NULL AND finished_at IS NOT NULL").as(Int64)
      if stateless > 0 && table?(conn, "merge_conflicts")
        conn.exec <<-SQL
          UPDATE imports SET state = CASE
              WHEN EXISTS (SELECT 1 FROM merge_conflicts m
                            WHERE m.import_id = imports.import_id AND m.resolved_at IS NULL)
              THEN 'open' ELSE 'accepted' END
           WHERE state IS NULL AND finished_at IS NOT NULL
          SQL
        changed = true
      end
      changed = true if merge_conflicts_by_cell!(conn)
      unless table?(conn, "senders")
        conn.exec SENDERS_DDL
        conn.exec SENDERS_ONE_PRIMARY
        changed = true
      end
      changed
    end

    # Plan 411, SLICE ID1-SCHEMA: the six identity tables. `#to_v29`'s
    # shape: new tables, none hashed and none altering an existing one, so
    # nothing rehashes and no existing row is touched. Each is probed on
    # its own, so a file holding some of them gets the rest. schema.sql
    # argues each table; the DDL is spelled as there. The index that keys
    # `attribution_writes` has its own probe, `#to_v27`'s rule that one
    # object's presence is not proof of another's.
    private def self.to_v32(conn : DB::Connection) : Bool
      changed = false
      IDENTITY_DDL.each do |name, ddl|
        next if table?(conn, name)
        conn.exec ddl
        changed = true
      end
      unless index?(conn, "attribution_writes_one_statement")
        conn.exec ATTRIBUTION_WRITES_ONE_STATEMENT
        changed = true
      end
      changed
    end

    # ADR-0055: what a drain that carries attachments records. Two columns
    # by `#to_v31`'s `ALTER` shape and one rebuild by
    # `.merge_conflicts_by_cell!`'s, each probed on its own. Nothing here
    # is hashed, so no rehash.
    private def self.to_v33(conn : DB::Connection) : Bool
      changed = false
      if table?(conn, "shortcuts") && !column?(conn, "shortcuts", "origin")
        conn.exec "ALTER TABLE shortcuts ADD COLUMN origin TEXT"
        changed = true
      end
      if table?(conn, "imports") && !column?(conn, "imports", "carried_attachments")
        # Every existing drain gets 0, which is the point: none of them
        # carried an attachment, so every tree they consumed is blind.
        conn.exec "ALTER TABLE imports ADD COLUMN carried_attachments INTEGER NOT NULL DEFAULT 0 " \
                  "CHECK (carried_attachments IN (0, 1))"
        changed = true
      end
      if table?(conn, "imports") && !column?(conn, "imports", "skipped_attachments")
        conn.exec "ALTER TABLE imports ADD COLUMN skipped_attachments TEXT"
        changed = true
      end
      changed = true if merge_conflicts_with_attachments!(conn)
      changed
    end

    # v34 (plan 430, slice 2): a recipe is a note of `format = 'recipe'`.
    # The CHECK on `notes.format` is a snapshot (`to_v9` says why), so
    # admitting a seventh value is `#to_v19`'s rebuild again, with the
    # columns and triggers the table has gained since: `archived` (v22)
    # and the `updated_at` trigger that watches it (v22_trigger). Every
    # row is copied unchanged and nothing hashed moves, so it may sit
    # anywhere relative to the rehash. The FTS index is not rebuilt: its
    # rowids are the notes' ids, which the copy keeps, and the triggers
    # come back exactly as they were. Each half is guarded on its own (the
    # CHECK, the acceptance table), so a file
    # already carrying both pays nothing.
    private def self.to_v34(conn : DB::Connection) : Bool
      rebuilt = !format_check_allows?(conn, "recipe")
      rebuild_notes_v34!(conn) if rebuilt
      accepting = !table?(conn, "recipe_acceptance")
      create_recipe_acceptance!(conn) if accepting
      rebuilt || accepting
    end

    # v35 (plan 430, slice 4a): acceptance covers the verb notes a recipe
    # reaches (Paul, REVIEW 1528 item 2: "Per recipe: accepted for the
    # recipe you read it with"). `reach` is JSON, each reached verb note's
    # stable id to the hash it was accepted at, written by
    # `Recipe::Acceptance#accept!` and only ever read whole for one recipe
    # on one device, so a column rather than a table (burl-coordinator,
    # 2026-11-18): a column adds no page to a fresh file, where a table
    # would have moved every golden's size footer. A v34 row has none; it
    # reads as reaching no verb, so a recipe that calls a verb note must
    # be accepted again, and one that calls none stays accepted.
    private def self.to_v35(conn : DB::Connection) : Bool
      return false unless table?(conn, "recipe_acceptance")
      return false if column?(conn, "recipe_acceptance", "reach")
      conn.exec "ALTER TABLE recipe_acceptance ADD COLUMN reach TEXT"
      true
    end

    # v36 (plan 1509; Paul, 2026-11-20: "v36 carries all three"). Each
    # part is guarded on its own, `#to_v15`'s lesson, so a file that met a
    # build between them gains only what it lacks.
    #
    # - `notes_fts_au` restricted to `UPDATE OF id, title, body, format`,
    #   the columns its body reads. Unrestricted it ran on every UPDATE of
    #   a note, and every edit updates `notes` twice (the body, then
    #   `updated_at`), so the second run re-indexed the whole body for a
    #   column the index does not hold: about 7 ms of each block edit on a
    #   3,000-line note. The index's contents are unchanged, since what it
    #   indexes is exactly what the list names.
    # - `notes_updated_at_idx`, for `MAX(updated_at)` on every save.
    # - `notes_archived_idx (archived, id, stable_id)`, covering the
    #   bell's two reads by `archived` (burl-droid, plan 1509 item (i)).
    #
    # The DDL is `schema.sql`'s, literally, as every step's is: the
    # migrated file must land on exactly the schema a fresh one has
    # (migrate_spec, "lands on exactly the schema a fresh database has").
    # The guard on the trigger is the OLD shape, an `AFTER UPDATE` with no
    # column list, so a v35 file, and one an older step rebuilt with the
    # old trigger, both get the new one -- and a newer build's trigger,
    # whatever list it names, is left alone. This runs on every open,
    # whatever the stamp (ADR-0025), so a probe for this build's exact
    # text would rewrite a v37 file's trigger on open (burl-support2; the
    # #563 shape, and `#to_v22_trigger` probes for a feature for the same
    # reason).
    private def self.to_v36(conn : DB::Connection) : Bool
      changed = false
      if fts_au_unrestricted?(conn)
        conn.exec "DROP TRIGGER IF EXISTS notes_fts_au"
        conn.exec <<-SQL
          CREATE TRIGGER notes_fts_au AFTER UPDATE OF id, title, body, format ON notes BEGIN
              INSERT INTO notes_fts(notes_fts, rowid, title, body)
              SELECT 'delete', old.id, old.title, old.body WHERE old.format != 'view';
              INSERT INTO notes_fts(rowid, title, body)
              SELECT new.id, new.title, new.body WHERE new.format != 'view';
          END
          SQL
        changed = true
      end
      unless index?(conn, "notes_updated_at_idx")
        conn.exec "CREATE INDEX notes_updated_at_idx ON notes (updated_at)"
        changed = true
      end
      unless index?(conn, "notes_archived_idx")
        conn.exec "CREATE INDEX notes_archived_idx ON notes (archived, id, stable_id)"
        changed = true
      end
      changed
    end

    # The update trigger is missing, or fires on every UPDATE: it names no
    # column list. Any list at all is this build's or a newer one's.
    private def self.fts_au_unrestricted?(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'trigger' AND name = 'notes_fts_au'", as: String?)
      sql.nil? || !sql.includes?("UPDATE OF")
    end

    # v37 (plan 1629, ADR-0059; Paul's D12 and D13). Each part is guarded on
    # its own, `#to_v15`'s lesson, so a file that met a build between them
    # gains only what it lacks:
    #
    # - `notebook_identity`, one row on one page (`WITHOUT ROWID`), outside the Merkle tree: which
    #   notebook this is, for links and for nothing else. The DDL is
    #   `schema.sql`'s, literally.
    # - `published_copies.holder`, by `ALTER TABLE ADD COLUMN`, so it is the
    #   last column, as `schema.sql` has it. NULL on every row that exists:
    #   a served fork a v36 build made has no holder, and `Fork.retire!`
    #   keeps today's rule for it (any admitted caller, once it has
    #   drained), so a migrated file keeps every fork it holds.
    # - the id, minted once from `Random::Secure`: sixteen bytes, lowercase
    #   hex. Never minted again for a file that has one, so two opens of the
    #   same file agree, and two copies made before this step each mint
    #   their own (Paul's D13: they are different notebooks to links).
    private def self.to_v37(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "notebook_identity")
        conn.exec <<-SQL
          CREATE TABLE notebook_identity (
              one INTEGER NOT NULL PRIMARY KEY DEFAULT 1 CHECK (one = 1),
              id  TEXT NOT NULL CHECK (length(id) = 32)
          ) STRICT, WITHOUT ROWID
          SQL
        changed = true
      end
      if table?(conn, "published_copies") && !column?(conn, "published_copies", "holder")
        conn.exec "ALTER TABLE published_copies ADD COLUMN holder TEXT"
        changed = true
      end
      if conn.scalar("SELECT count(*) FROM notebook_identity").as(Int64).zero?
        conn.exec "INSERT INTO notebook_identity (id) VALUES (?)", Random::Secure.hex(16)
        changed = true
      end
      changed
    end

    # Plan 411, SLICE F4b: `key_revocations`, created empty when absent
    # and nothing else. The DDL is `IDENTITY_DDL`'s, so a migrated file and
    # a fresh one store the same text, which is what a drain compares. The
    # guard asks the schema, not the number (ADR-0025).
    private def self.to_v38(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "key_revocations")
        conn.exec IDENTITY_DDL["key_revocations"]
        changed = true
      end
      # Plan 430, slice 6 (ADR-0061): `recipe_runs`, one row per run of one
      # occurrence of a scheduled recipe, created empty when absent. Outside
      # the hash, and carried by a drain as an identity table (`IDENTITY_KEYS`
      # says which columns make a row).
      unless table?(conn, "recipe_runs")
        conn.exec IDENTITY_DDL["recipe_runs"]
        changed = true
      end
      # Plan 1857, STAMPS (ADR-0062, design F): `stamps` and `stamp_removals`,
      # new and empty, outside the hash, carried by a drain as identity
      # tables (`IDENTITY_KEYS`). A stamp is a spot on a note's page (`x`, `y`), not a line,
      # so nothing in `Blocks` touches these tables.
      changed = true if stamps_to_page_spots!(conn)
      unless table?(conn, "stamps")
        conn.exec IDENTITY_DDL["stamps"]
        changed = true
      end
      unless table?(conn, "stamp_removals")
        conn.exec IDENTITY_DDL["stamp_removals"]
        changed = true
      end
      # Each index is probed on its own, and not created with the table:
      # `#to_v32` creates every `IDENTITY_DDL` table in an older file, so a
      # file that reaches this step may already hold `stamps` and still lack
      # its indexes (`#to_v27`'s rule: one object's presence is not proof of
      # another's). The tables are created first, so the indexes have
      # something to index.
      STAMPS_INDEXES.each do |name, sql|
        next if index?(conn, name)
        conn.exec sql
        changed = true
      end
      # Plan 247, slice B: the sync record, created empty when absent. Paul
      # ruled it rides v38 (2026-11-28), and files a master build already
      # stamped 38 lack it, so the guard is the table, not the number.
      # `sync_peers` first, since `sync_peer_roots` references it.
      SYNC_DDL.each do |name, sql|
        next if table?(conn, name)
        conn.exec sql
        changed = true
      end
      changed = true if delta_edges!(conn)
      changed
    end

    # 38 -> 39 (ADR-0066): `notes.deleted`, the field a note in Deleted
    # carries, and the conversion of every note deleted by position before
    # it existed. Runs once, in the step that adds the column: afterwards
    # a note in Deleted may be archived as well, and nothing may clear it.
    #
    # D1 marked a deleted note by `archived` and its place under the
    # Deleted section. So the section and every note under it get
    # `deleted = 1`, and every note under it gets `archived = 0`. A note
    # that was archived before D1 deleted it cannot be told apart: D1 kept
    # that only in the session's undo step. It comes back un-archived on
    # Restore, which is the loss D1's own Restore already has.
    #
    # It rehashes nothing itself. `#names_current?` then finds those rows
    # out of step with their tags, and `#settle_object_store!` rebuilds
    # the tree, which changes the bytes of the notes in Deleted only.
    private def self.to_v39(conn : DB::Connection) : Bool
      return false if column?(conn, "notes", "deleted")
      conn.exec "ALTER TABLE notes ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0 " \
                "CHECK (deleted IN (0, 1))"
      conn.exec <<-SQL, Deleted::SECTION_STABLE_ID
        WITH RECURSIVE under(id, depth) AS (
            SELECT id, 0 FROM notes WHERE stable_id = :section
            UNION ALL
            SELECT n.id, u.depth + 1 FROM notes n JOIN under u ON n.parent_id = u.id
        )
        UPDATE notes
           SET deleted = 1,
               archived = CASE WHEN (SELECT depth FROM under WHERE under.id = notes.id) = 0
                               THEN archived ELSE 0 END
         WHERE id IN (SELECT id FROM under)
        SQL
      true
    end

    # The index half of v39, probed on its own (`#to_v27`'s rule: a column's
    # presence is not proof of its index): `notes_deleted_idx`, which
    # `RemarkNews::LIVE_SQL`'s second read uses.
    private def self.to_v39_index(conn : DB::Connection) : Bool
      return false if index?(conn, "notes_deleted_idx")
      conn.exec "CREATE INDEX notes_deleted_idx ON notes (id, stable_id) WHERE deleted = 1"
      true
    end

    # The trigger half of v39, with a probe of its own, on `#to_v22_trigger`'s
    # reasoning: `notes_set_updated_at` lists every column a note's hash
    # covers, and `deleted` joins it.
    private def self.to_v39_trigger(conn : DB::Connection) : Bool
      sql = conn.query_one?(
        "SELECT sql FROM sqlite_schema WHERE type = 'trigger' AND name = 'notes_set_updated_at'",
        as: String?)
      return false if sql.nil? || sql.includes?("deleted")
      conn.exec "DROP TRIGGER notes_set_updated_at"
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension, archived, deleted ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      true
    end

    # The note log (ADR-0067, plan 285 DELETEGUARD F2): `note_log` and its
    # index, created empty when absent, each probed on its own (`#to_v27`'s
    # rule). Rides v39 because no release carries v39 yet, so a file a
    # master build already stamped 39 gains it here.
    private def self.to_v39_note_log(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "note_log")
        conn.exec NOTE_LOG_DDL["note_log"]
        changed = true
      end
      unless index?(conn, "note_log_note_idx")
        conn.exec NOTE_LOG_DDL["note_log_note_idx"]
        changed = true
      end
      changed
    end

    # 39 -> 40 (plan 411, REVIEW 2187): **every v40 step, in one place.**
    # Paul ruled that format bumps ship together, so a later change that
    # rides v40 before it is released adds its own probe here rather than a
    # new number. Each part is probed on its own (`#to_v27`'s rule), on the
    # schema, not the number (ADR-0025).
    #
    # - `trust_records` and `guidance_writes`, created empty when absent.
    #   Identity tables (`IDENTITY_DDL`), so a drain carries them.
    # - `line_attributions` gains `arrival` (`#line_attributions_arrival!`).
    private def self.to_v40(conn : DB::Connection) : Bool
      changed = false
      {"trust_records", "guidance_writes"}.each do |name|
        next if table?(conn, name)
        conn.exec IDENTITY_DDL[name]
        changed = true
      end
      changed = true if line_attributions_arrival!(conn)
      changed
    end

    # 40 -> 41 (plan 411, REVIEW 2247, SHADER-TRUST): `shader_writes`,
    # created empty when absent. An identity table (`IDENTITY_DDL`), so a
    # drain carries it and a fork copies it; LAN sync does not, as it does
    # not carry shaders. Probed on the schema, not the number (ADR-0025).
    private def self.to_v41(conn : DB::Connection) : Bool
      return false if table?(conn, "shader_writes")
      conn.exec IDENTITY_DDL["shader_writes"]
      true
    end

    # 41 -> 42 (plan 2320, ADR-0070, WLOG-1): the write log. Each part is
    # probed on its own, on the schema, not the number (ADR-0025):
    #
    # - `write_log`, created empty when absent, from `WRITE_LOG_DDL`. Not an
    #   identity table: its rows are this file's own refused writes, and a
    #   copy carries none (ADR-0070 section 4).
    # - `note_log.via`, added when absent, NULL on every existing row: those
    #   were all written directly. `ALTER TABLE` puts it last, which is
    #   where `schema.sql` declares it.
    private def self.to_v42(conn : DB::Connection) : Bool
      changed = false
      unless table?(conn, "write_log")
        conn.exec WRITE_LOG_DDL
        changed = true
      end
      if table?(conn, "note_log") && !column?(conn, "note_log", "via")
        conn.exec "ALTER TABLE note_log ADD COLUMN via TEXT"
        changed = true
      end
      changed
    end

    # 42 -> 43 (plan 280, MR-PANE, note 1068): `imports.source_name`, the
    # copy's file name or the device a network arrival came from, which
    # the pane's header shows (Paul approved it in REVIEW 1045's frames);
    # and `imports.applied_notes` and `applied_blocks`, the clean changes
    # that landed on arrival, counted as the preview counts them ("3 note
    # change(s), 4 block change(s)"), so the pane still counts them once
    # `pre_import_root` is pruned.
    # Both NULL on an arrival an older build made. Probed on the schema,
    # not the number (ADR-0025).
    private def self.to_v43(conn : DB::Connection) : Bool
      return false unless table?(conn, "imports")
      changed = false
      {"source_name" => "TEXT", "applied_notes" => "INTEGER", "applied_blocks" => "INTEGER"}.each do |name, type|
        next if column?(conn, "imports", name)
        conn.exec "ALTER TABLE imports ADD COLUMN #{name} #{type}"
        changed = true
      end
      changed
    end

    # 43 -> 44 (plan 280, #418-b): `note_files.filename`, the name a note
    # shows a tier-2 file under. Until now that was `files.name_hint`, one
    # per file, so two notes holding the same bytes showed one name, a
    # strip renamed one of them (#418), and renaming the file on one note
    # renamed it on every note holding it.
    #
    # By rebuild, for NOT NULL with no default, in
    # `#line_attributions_arrival!`'s shape: the old table renamed aside,
    # the new one created from `NOTE_FILES_DDL`, never renamed into place.
    # The index and both GC triggers are dropped first, so dropping the old
    # table deletes no `files` row, and created again after.
    #
    # Each row's filename is its file's `name_hint`, which is exactly what
    # `Merkle` hashed as `LinkedEntry#name` until now, so no note object
    # changes and nothing rehashes (`migrate_v44_spec`). Read by subquery,
    # not by join, so no row is dropped: one whose `files` row is missing (a
    # dangling reference, which `stats` reports) is carried with an empty
    # name rather than failing the NOT NULL. `#check_foreign_keys` then
    # refuses the open, as it refuses every migrating open of a file with a
    # dangling reference, and the file is left as it was.
    private def self.to_v44(conn : DB::Connection) : Bool
      return false unless table?(conn, "note_files")
      return false if column?(conn, "note_files", "filename")
      conn.exec "DROP TRIGGER IF EXISTS note_files_gc_delete"
      conn.exec "DROP TRIGGER IF EXISTS note_files_gc_update"
      conn.exec "DROP INDEX IF EXISTS note_files_file_id_idx"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE note_files RENAME TO note_files_v43"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec NOTE_FILES_DDL["note_files"]
      conn.exec <<-SQL
        INSERT INTO note_files (note_id, file_id, role, filename, created_at)
        SELECT note_id, file_id, role,
               COALESCE((SELECT f.name_hint FROM files f WHERE f.id = nf.file_id), ''), created_at
          FROM note_files_v43 nf ORDER BY rowid
        SQL
      conn.exec "DROP TABLE note_files_v43"
      NOTE_FILES_DDL.each { |name, ddl| conn.exec ddl unless name == "note_files" }
      true
    end

    # 44 -> 45 (plan 2542, REVIEW 2559 item 7): `guidance_writes` gains
    # `counter`, the order of a note's signed guidance writes, and the
    # counter joins the primary key, so the same key signing the same text
    # again is a new row.
    #
    # By rebuild, because a primary key cannot be changed by `ALTER`, in
    # `#line_attributions_arrival!`'s shape: the old table renamed aside and
    # the new one created from `IDENTITY_DDL`, never renamed into place.
    # Every row is carried with counter 0, in the order it arrived, so
    # "the row that arrived last" names the same writer after as before. No
    # signature is made or changed, so no key is asked for. A row with
    # counter 0 is read under the statement it was signed under
    # (`GuidanceWrites`), so guidance in force before is in force after.
    #
    # The table is in no note object, so no hash moves (`migrate_v45_spec`).
    # Nothing references it and it has no triggers or indexes of its own.
    # Probed on the schema, not the number (ADR-0025): `#to_v32` and
    # `#to_v40` create it from `IDENTITY_DDL`, so an older file that never
    # had it arrives here with the column.
    #
    # And `guidance_acceptance` gains `at_counter`, the note's highest
    # counter when this machine pressed, so a press has a place in that
    # order. NULL on every existing row: a press from before v45 is older
    # than every signature. This machine's own table, in no hash and
    # carried by no drain or sync. Each half is probed on its own.
    #
    # The step that adds the column also settles the removals made before
    # it (Paul, REVIEW 2592): a note that holds no guidance, and that a
    # press of this machine or any signed row names, gets this machine's
    # press for the removal at counter 0. So nothing waits on the day of
    # the update, and a text pressed or signed after it and then removed
    # waits as any removal does. Which keys count is not asked: a press
    # nothing was waiting for changes nothing a note without guidance
    # reads. It is a press all the same, so a text an old signature names
    # that reaches such a note later takes this machine's press
    # (`GuidanceWrites.in_force`). Once, with the column, so a later
    # removal is never settled.
    private def self.to_v45(conn : DB::Connection, device : String) : Bool
      changed = guidance_writes_counter!(conn)
      if table?(conn, "guidance_acceptance") && !column?(conn, "guidance_acceptance", "at_counter")
        conn.exec "ALTER TABLE guidance_acceptance ADD COLUMN at_counter INTEGER"
        settle_removals_v45!(conn, device)
        changed = true
      end
      changed
    end

    # **v46: a signature on every accept.** An accept counts only when this
    # computer's host key signed it (`AcceptSignature`), so each of the two
    # acceptance tables gains a `signature`, and a row that was there keeps
    # NULL: nobody at this computer has put the key to it. The step signs
    # nothing and reads no key, in any program, because whoever handed a
    # file over wrote its rows. Each table is probed on its own.
    private def self.to_v46(conn : DB::Connection) : Bool
      changed = false
      {"guidance_acceptance", "recipe_acceptance"}.each do |table|
        next if !table?(conn, table) || column?(conn, table, "signature")
        conn.exec "ALTER TABLE #{table} ADD COLUMN signature BLOB CHECK (length(signature) = 64)"
        changed = true
      end
      changed
    end

    # `GuidanceWrites::REMOVED` as v45 spelled it, kept here so the step
    # writes what it wrote the day it shipped.
    GUIDANCE_REMOVED_V45 = OpenSSL::Digest.new("SHA256").update("burl guidance removed v1").final

    private def self.settle_removals_v45!(conn : DB::Connection, device : String) : Nil
      return unless table?(conn, "guidance_writes") && table?(conn, "guidance_blocks")
      conn.exec(<<-SQL, device, GUIDANCE_REMOVED_V45, device)
        INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, at_counter)
        SELECT named.note_stable_id, ?, ?, 0
          FROM (SELECT note_stable_id FROM guidance_acceptance WHERE device = ?
                UNION
                SELECT note_stable_id FROM guidance_writes WHERE key_fingerprint <> '') named
         WHERE NOT EXISTS (SELECT 1 FROM guidance_blocks g JOIN notes n ON n.id = g.note_id
                            WHERE n.stable_id = named.note_stable_id)
        ON CONFLICT(note_stable_id, device)
          DO UPDATE SET guidance_hash = excluded.guidance_hash, at_counter = excluded.at_counter
        SQL
    end

    private def self.guidance_writes_counter!(conn : DB::Connection) : Bool
      return false unless table?(conn, "guidance_writes")
      return false if column?(conn, "guidance_writes", "counter")
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE guidance_writes RENAME TO guidance_writes_v44"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec IDENTITY_DDL["guidance_writes"]
      conn.exec <<-SQL
        INSERT INTO guidance_writes
          (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, at, counter)
        SELECT note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, at, 0
          FROM guidance_writes_v44 ORDER BY rowid
        SQL
      conn.exec "DROP TABLE guidance_writes_v44"
      true
    end

    # `note_files`, its index and its two GC triggers, for `#to_v44`.
    # Spelled as `schema.sql` spells them, because `migrate_spec` holds a
    # migrated file's `sqlite_schema` against a fresh one's. Ordered: the
    # table first.
    NOTE_FILES_DDL = {
      "note_files" => <<-SQL,
        CREATE TABLE note_files (
            note_id    INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
            file_id    INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
            role       TEXT NOT NULL DEFAULT 'embedded',
            filename   TEXT NOT NULL,
            created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (note_id, file_id, role)
        ) STRICT
        SQL
      "note_files_file_id_idx" => "CREATE INDEX note_files_file_id_idx ON note_files (file_id)",
      "note_files_gc_delete"   => <<-SQL,
        CREATE TRIGGER note_files_gc_delete AFTER DELETE ON note_files BEGIN
            DELETE FROM files
            WHERE id = OLD.file_id
              AND NOT EXISTS (SELECT 1 FROM note_files WHERE file_id = OLD.file_id);
        END
        SQL
      "note_files_gc_update" => <<-SQL,
        CREATE TRIGGER note_files_gc_update AFTER UPDATE OF file_id ON note_files
            WHEN OLD.file_id IS NOT NEW.file_id
        BEGIN
            DELETE FROM files
            WHERE id = OLD.file_id
              AND NOT EXISTS (SELECT 1 FROM note_files WHERE file_id = OLD.file_id);
        END
        SQL
    }

    # `write_log` as `schema.sql` declares it, for `#to_v42`. **Frozen**
    # (ADR-0070 section 3): an older build appends to this table in a file
    # newer than itself, so its shape never changes. A new log format is a
    # new table beside it.
    WRITE_LOG_DDL = <<-SQL
      CREATE TABLE write_log (
          seq           INTEGER PRIMARY KEY,
          at            TEXT    NOT NULL,
          note          TEXT    NOT NULL,
          kind          TEXT    NOT NULL,
          base          TEXT,
          change        TEXT    NOT NULL,
          from_parent   TEXT,
          from_sort_key TEXT,
          by            TEXT,
          writer        TEXT    NOT NULL
      ) STRICT
      SQL

    # `line_attributions` rebuilt with `arrival INTEGER PRIMARY KEY` (plan
    # 411's durable arrival key). The author card names the writer whose row
    # arrived in this file last (`Attribution.line_author`, Paul 2026-11-06:
    # "You first, else last arrived"), and that order is the rowid. A table
    # with no INTEGER PRIMARY KEY has no promise its rowids survive VACUUM;
    # naming the rowid as a column makes it one SQLite keeps.
    #
    # Each row's `arrival` is its rowid as it was, so every card names the
    # same writer after as before. The old key becomes a UNIQUE constraint:
    # the same index, so every read that went through the key still does,
    # and a duplicate is still refused.
    #
    # `stamps_to_page_spots!`'s shape: the old table is renamed aside and the
    # new one created from `IDENTITY_DDL` itself, never renamed into place,
    # because a drain compares the stored text with a fresh file's and a
    # rename rewrites the name in it. Nothing references `line_attributions`
    # and it has no triggers or indexes of its own; dropping the old table
    # drops its autoindex.
    private def self.line_attributions_arrival!(conn : DB::Connection) : Bool
      return false unless table?(conn, "line_attributions")
      return false if column?(conn, "line_attributions", "arrival")
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE line_attributions RENAME TO line_attributions_v39"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec IDENTITY_DDL["line_attributions"]
      conn.exec <<-SQL
        INSERT INTO line_attributions (arrival, line_stable_id, content_hash, seq, write_id)
        SELECT rowid, line_stable_id, content_hash, seq, write_id
          FROM line_attributions_v39 ORDER BY rowid
        SQL
      conn.exec "DROP TABLE line_attributions_v39"
      true
    end

    # `note_log` as `schema.sql` declares it, for `#to_v39_note_log`.
    NOTE_LOG_DDL = {
      "note_log" => <<-SQL,
        CREATE TABLE note_log (
            seq           INTEGER PRIMARY KEY,
            at            TEXT    NOT NULL,
            note          TEXT    NOT NULL,
            kind          TEXT    NOT NULL CHECK (kind IN
                            ('save', 'create', 'rename', 'move', 'delete', 'restore', 'purge', 'rollback')),
            version       BLOB,
            from_parent   TEXT,
            from_sort_key TEXT,
            by            TEXT
        ) STRICT
        SQL
      "note_log_note_idx" => "CREATE INDEX note_log_note_idx ON note_log (note, seq)",
    }

    # Plan 247, slice C (ADR-0063): `edge_copies`, created empty when absent.
    # Every existing `object_edges` row is then a full list, so nothing is
    # rewritten. Absent with a delta's base row (`seq = -1`) present means
    # the table was lost, and creating it empty would make every delta's
    # copied children vanish without an error, so the file is refused and
    # left as it was. The probe scans `object_edges` once, on the open that
    # creates the table; a file that has it never asks.
    private def self.delta_edges!(conn : DB::Connection) : Bool
      return false if table?(conn, "edge_copies")
      if table?(conn, "object_edges") &&
         conn.query_one?("SELECT 1 FROM object_edges WHERE seq = -1 LIMIT 1", as: Int64)
        raise Error.new("this notebook is damaged: its object_edges table holds delta rows " \
                        "but its edge_copies table is missing, so some versions cannot be read; " \
                        "nothing was changed")
      end
      conn.exec EDGE_COPIES_DDL
      true
    end

    # Spelled as `schema.sql` spells it, because `migrate_spec` holds a
    # migrated file's `sqlite_schema` against a fresh one's.
    EDGE_COPIES_DDL = <<-SQL
      CREATE TABLE edge_copies (
          parent_hash BLOB NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
          seq         INTEGER NOT NULL,
          base_seq    INTEGER NOT NULL,
          len         INTEGER NOT NULL,
          PRIMARY KEY (parent_hash, seq)
      ) STRICT, WITHOUT ROWID
      SQL

    # The sync record (plan 247, slice B; schema.sql says what each column
    # is). Local to the file: not in `IDENTITY_DDL`, so no drain unions it
    # and no fork copies it. Spelled as `schema.sql` spells it, because
    # `migrate_spec` holds a migrated file's `sqlite_schema` against a fresh
    # one's. Ordered: the referenced table first.
    SYNC_DDL = {
      "sync_peers" => <<-SQL,
        CREATE TABLE sync_peers (
            peer      TEXT NOT NULL,
            scope     TEXT NOT NULL,
            sync_id   TEXT NOT NULL,
            synced_at TEXT NOT NULL,
            PRIMARY KEY (peer, scope)
        ) STRICT, WITHOUT ROWID
        SQL
      "sync_peer_roots" => <<-SQL,
        CREATE TABLE sync_peer_roots (
            peer      TEXT NOT NULL,
            scope     TEXT NOT NULL,
            root_name TEXT NOT NULL,
            PRIMARY KEY (peer, scope, root_name),
            FOREIGN KEY (peer, scope) REFERENCES sync_peers (peer, scope) ON DELETE CASCADE
        ) STRICT, WITHOUT ROWID
        SQL
    }

    # `stamps` rebuilt from the line shape to the page shape. v38 first
    # anchored a stamp to a line (`block_stable_id`, `dx_cells`, `dy_rows`,
    # indexed by `stamps_block_idx`) and now places it at a spot on the page
    # (`x`, `y`, in eighths of a cell), and master builds stamped files 38 in
    # between (plan 1857 STAMPS). The old columns are structure this build
    # does not declare, so without this every write to such a file is
    # refused (`SchemaKnowledge`). The guard asks the schema, not the number.
    #
    # **The positions are approximate.** A faithful spot needs the line's
    # drawn row, which depends on wrapping, headings and the window, and the
    # backend has no layout. Each line is taken as one row: `x` is
    # `dx_cells` cells, `y` is the line's index in the note plus `dy_rows`,
    # and a stamp whose line is gone goes to the top. No build wrote a stamp
    # in the line shape, so a real file reaches here with the table empty;
    # the rule exists so a hand-made row is kept rather than dropped. Every
    # other column is copied as it was.
    #
    # The old table is renamed aside and `stamps` is created from
    # `IDENTITY_DDL` itself, not renamed into place: a drain compares the
    # stored text with a fresh file's, and a rename rewrites the name in it.
    # Nothing references `stamps` and it has no triggers; dropping the old
    # table drops both old indexes, and `STAMPS_INDEXES` gives
    # `stamps_note_idx` back after.
    private def self.stamps_to_page_spots!(conn : DB::Connection) : Bool
      return false unless table?(conn, "stamps") && column?(conn, "stamps", "block_stable_id")
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE stamps RENAME TO stamps_line_shape"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec IDENTITY_DDL["stamps"]
      conn.exec <<-SQL
        INSERT INTO stamps
            (stable_id, lineage, note_stable_id, shader, animation, x, y, size_cells, image_hash, caption, at)
        SELECT s.stable_id, s.lineage, s.note_stable_id, s.shader, s.animation, s.dx_cells * 8,
               CASE WHEN line.ordinal IS NULL THEN 0
                    ELSE 8 * (s.dy_rows + (SELECT count(*) FROM blocks b JOIN notes n ON n.id = b.note_id
                                            WHERE n.stable_id = s.note_stable_id AND b.ordinal < line.ordinal))
               END,
               s.size_cells, s.image_hash, s.caption, s.at
          FROM stamps_line_shape s
          LEFT JOIN blocks line ON line.stable_id = s.block_stable_id
        SQL
      conn.exec "DROP TABLE stamps_line_shape"
      true
    end

    # The lookups `stamps` is read through: a note's stamps when it is drawn,
    # and a sticker's picture by hash on `sqlar`. Spelled as `schema.sql`
    # spells them, because `migrate_spec` holds a migrated file's
    # `sqlite_schema` against a fresh one's.
    STAMPS_INDEXES = {
      "stamps_note_idx" => "CREATE INDEX stamps_note_idx ON stamps (note_stable_id)",
      # A sticker names its picture by content hash (`stamps.image_hash`); the
      # lookup is on `sqlar`, which has no index on the column (schema.sql).
      "sqlar_content_hash_idx" => "CREATE INDEX sqlar_content_hash_idx ON sqlar (content_hash)",
    }

    # A recipe runs only once a person on this machine has accepted its
    # text (Paul, 2026-10-11: "Yes, per machine, as guidance is"). The
    # table is `guidance_acceptance`'s shape and follows its travel rule:
    # outside the merkle hash, carried by every copy and merged by no drain,
    # so each machine's rows say what that machine agreed to. It is not in
    # `IDENTITY_DDL`, as `guidance_acceptance` is not. Part of v34 (plan 430
    # slice 3, burl-coordinator 2026-11-18): it shares the unreleased bump
    # with the recipe format, guarded on its own, so a file v34 already
    # reached without it gains it on the next open.
    private def self.create_recipe_acceptance!(conn : DB::Connection) : Nil
      conn.exec <<-SQL
        CREATE TABLE recipe_acceptance (
            note_stable_id TEXT NOT NULL,
            device         TEXT NOT NULL,
            recipe_hash    BLOB NOT NULL,
            accepted_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (note_stable_id, device)
        ) STRICT
        SQL
    end

    # `#to_v34`'s rebuild, apart from its guard so that the guard is the
    # one branch: create, copy, drop, rename, and put back the indexes
    # and triggers.
    private def self.rebuild_notes_v34!(conn : DB::Connection) : Nil
      conn.exec <<-SQL
        CREATE TABLE notes_new (
            id            INTEGER PRIMARY KEY,
            parent_id     INTEGER REFERENCES notes(id) ON DELETE CASCADE,
            sort_key      TEXT NOT NULL,
            title         TEXT NOT NULL,
            body          TEXT NOT NULL DEFAULT '',
            icon          TEXT,
            created_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            updated_at    TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            format        TEXT NOT NULL DEFAULT 'markdown'
                          CHECK (format IN ('plain', 'markdown', 'todotxt', 'richtext', 'code', 'view', 'recipe')),
            rich_spans    TEXT,
            stable_id     TEXT NOT NULL UNIQUE,
            extension     TEXT,
            view          TEXT,
            archived      INTEGER NOT NULL DEFAULT 0 CHECK (archived IN (0, 1))
        ) STRICT
        SQL
      conn.exec <<-SQL
        INSERT INTO notes_new
            (id, parent_id, sort_key, title, body, icon, created_at, updated_at,
             format, rich_spans, stable_id, extension, view, archived)
        SELECT id, parent_id, sort_key, title, body, icon, created_at, updated_at,
               format, rich_spans, stable_id, extension, view, archived
          FROM notes
        SQL
      conn.exec "DROP TABLE notes"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE notes_new RENAME TO notes"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec "CREATE INDEX notes_parent_id_idx ON notes (parent_id)"
      conn.exec "CREATE INDEX notes_title_nocase_idx ON notes (title COLLATE NOCASE)"
      conn.exec <<-SQL
        CREATE TRIGGER notes_set_updated_at
            AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension, archived ON notes
            FOR EACH ROW
            BEGIN
                UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE id = NEW.id;
            END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ai AFTER INSERT ON notes WHEN new.format != 'view' BEGIN
            INSERT INTO notes_fts(rowid, title, body) VALUES (new.id, new.title, new.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_ad AFTER DELETE ON notes WHEN old.format != 'view' BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            VALUES ('delete', old.id, old.title, old.body);
        END
        SQL
      conn.exec <<-SQL
        CREATE TRIGGER notes_fts_au AFTER UPDATE ON notes BEGIN
            INSERT INTO notes_fts(notes_fts, rowid, title, body)
            SELECT 'delete', old.id, old.title, old.body WHERE old.format != 'view';
            INSERT INTO notes_fts(rowid, title, body)
            SELECT new.id, new.title, new.body WHERE new.format != 'view';
        END
        SQL
    end

    # `merge_conflicts` rebuilt for the `kind` its CHECK has to admit,
    # which `ALTER` cannot widen. `.merge_conflicts_by_cell!`'s shape, with
    # every column it kept.
    private def self.merge_conflicts_with_attachments!(conn : DB::Connection) : Bool
      return false unless table?(conn, "merge_conflicts")
      return false if column?(conn, "merge_conflicts", "attachment")
      conn.exec MERGE_CONFLICTS_V33.sub("CREATE TABLE merge_conflicts (", "CREATE TABLE merge_conflicts_new (")
      conn.exec <<-SQL
        INSERT INTO merge_conflicts_new
            (id, import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash,
             resolved_at, resolution, created_at, block_set, cell, kind, decided_by, undo_root)
        SELECT id, import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash,
               resolved_at, resolution, created_at, block_set, cell, kind, decided_by, undo_root
          FROM merge_conflicts
        SQL
      conn.exec "DROP TABLE merge_conflicts"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE merge_conflicts_new RENAME TO merge_conflicts"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec MERGE_CONFLICTS_ONE_PER_CELL
      true
    end

    ATTRIBUTION_WRITES_ONE_STATEMENT = <<-SQL
      CREATE UNIQUE INDEX attribution_writes_one_statement
          ON attribution_writes (write_id, author, client, host, IFNULL(key_fingerprint, ''), IFNULL(signature, x''))
      SQL

    # In schema.sql's order, and spelled as schema.sql spells them, for
    # `migrate_spec`'s fresh-against-migrated comparison.
    #
    # **A migration that alters an identity table changes this, and
    # schema.sql, in the same commit.** A drain refuses any source whose
    # stored DDL is not exactly this text (`Import.refuse_foreign_identity!`),
    # so a step that ALTERs one of these tables and leaves this as it was
    # makes every drain of a file it migrated refuse. That failure is loud:
    # each drain example in `identity_schema_spec` goes red (mutant g5,
    # ID1-SCHEMA-GUARD; burl-support's design note).
    IDENTITY_DDL = {
      "attribution_writes" => <<-SQL,
        CREATE TABLE attribution_writes (
            write_id        TEXT NOT NULL,
            author          TEXT NOT NULL,
            client          TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
            host            TEXT NOT NULL CHECK (host <> ''),
            key_fingerprint TEXT,
            signature       BLOB,
            at              TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            CHECK ((key_fingerprint IS NULL) = (signature IS NULL)),
            CHECK (key_fingerprint IS NULL OR (key_fingerprint <> '' AND length(signature) > 0))
        ) STRICT
        SQL
      "line_attributions" => <<-SQL,
        CREATE TABLE line_attributions (
            arrival        INTEGER PRIMARY KEY,
            line_stable_id TEXT NOT NULL,
            content_hash   BLOB NOT NULL CHECK (length(content_hash) = 32),
            seq            INTEGER NOT NULL CHECK (seq >= 0),
            write_id       TEXT NOT NULL,
            UNIQUE (line_stable_id, content_hash, seq, write_id)
        ) STRICT
        SQL
      "identity_keys" => <<-SQL,
        CREATE TABLE identity_keys (
            fingerprint TEXT NOT NULL,
            public_key  BLOB NOT NULL CHECK (length(public_key) = 32),
            name        TEXT NOT NULL,
            kind        TEXT NOT NULL CHECK (kind IN ('root', 'alias')),
            created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (fingerprint, public_key, name, kind)
        ) STRICT
        SQL
      "alias_certificates" => <<-SQL,
        CREATE TABLE alias_certificates (
            alias_fingerprint TEXT NOT NULL,
            root_fingerprint  TEXT NOT NULL,
            alias_name        TEXT NOT NULL,
            signature         BLOB NOT NULL,
            created_at        TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (alias_fingerprint, root_fingerprint, alias_name, signature)
        ) STRICT
        SQL
      "cross_signatures" => <<-SQL,
        CREATE TABLE cross_signatures (
            signer_fingerprint TEXT NOT NULL,
            signed_fingerprint TEXT NOT NULL,
            signature          BLOB NOT NULL,
            created_at         TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (signer_fingerprint, signed_fingerprint, signature),
            CHECK (signer_fingerprint <> signed_fingerprint)
        ) STRICT
        SQL
      "root_signatures" => <<-SQL,
        CREATE TABLE root_signatures (
            root_hash       BLOB NOT NULL CHECK (length(root_hash) = 32),
            key_fingerprint TEXT NOT NULL,
            signature       BLOB NOT NULL,
            created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (root_hash, key_fingerprint, signature)
        ) STRICT
        SQL
      "key_revocations" => <<-SQL,
        CREATE TABLE key_revocations (
            revoker_fingerprint TEXT NOT NULL,
            revoked_fingerprint TEXT NOT NULL,
            signature           BLOB NOT NULL CHECK (length(signature) = 64),
            created_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (revoker_fingerprint, revoked_fingerprint, signature),
            CHECK (revoker_fingerprint <> revoked_fingerprint)
        ) STRICT
        SQL
      "trust_records" => <<-SQL,
        CREATE TABLE trust_records (
            signer_fingerprint  TEXT NOT NULL,
            subject_fingerprint TEXT NOT NULL,
            level               TEXT NOT NULL CHECK (level IN ('none', 'verified', 'trusted', 'guidance')),
            counter             INTEGER NOT NULL CHECK (counter >= 1),
            signature           BLOB NOT NULL CHECK (length(signature) = 64),
            created_at          TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (signer_fingerprint, subject_fingerprint, level, counter, signature),
            CHECK (signer_fingerprint <> subject_fingerprint)
        ) STRICT
        SQL
      "guidance_writes" => <<-SQL,
        CREATE TABLE guidance_writes (
        note_stable_id TEXT NOT NULL,
        guidance_hash BLOB NOT NULL CHECK (length(guidance_hash) = 32),
        author TEXT NOT NULL,
        client TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
        host TEXT NOT NULL CHECK (host <> ''),
        key_fingerprint TEXT NOT NULL DEFAULT '',
        signature BLOB NOT NULL DEFAULT x'',
        at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        counter INTEGER NOT NULL DEFAULT 0 CHECK (counter >= 0),
        PRIMARY KEY (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, counter),
        CHECK ((key_fingerprint = '') = (length(signature) = 0)),
        CHECK (key_fingerprint = '' OR length(signature) = 64),
        CHECK (key_fingerprint <> '' OR counter = 0)
        ) STRICT
        SQL
      "shader_writes" => <<-SQL,
        CREATE TABLE shader_writes (
            source_hash     BLOB NOT NULL CHECK (length(source_hash) = 32),
            author          TEXT NOT NULL,
            client          TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
            host            TEXT NOT NULL CHECK (host <> ''),
            key_fingerprint TEXT NOT NULL DEFAULT '',
            signature       BLOB NOT NULL DEFAULT x'',
            at              TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
            PRIMARY KEY (source_hash, author, client, host, key_fingerprint, signature),
            CHECK ((key_fingerprint = '') = (length(signature) = 0)),
            CHECK (key_fingerprint = '' OR length(signature) = 64)
        ) STRICT
        SQL
      "recipe_runs" => <<-SQL,
        CREATE TABLE recipe_runs (
            recipe_stable_id TEXT NOT NULL,
            scheduled_for    TEXT NOT NULL,
            device           TEXT NOT NULL,
            outcome          TEXT NOT NULL CHECK (outcome IN ('ran', 'skipped', 'failed')),
            ran_at           TEXT NOT NULL,
            recipe_hash      BLOB NOT NULL,
            detail           TEXT NOT NULL DEFAULT '{}',
            PRIMARY KEY (recipe_stable_id, scheduled_for, device)
        ) STRICT
        SQL
      "stamps" => <<-SQL,
        CREATE TABLE stamps (
            stable_id       TEXT NOT NULL,
            lineage         TEXT NOT NULL,
            note_stable_id  TEXT NOT NULL,
            shader          TEXT NOT NULL,
            animation       TEXT NOT NULL CHECK (animation IN ('once', 'perpetual')),
            x               INTEGER NOT NULL CHECK (x >= 0),
            y               INTEGER NOT NULL CHECK (y >= 0),
            size_cells      INTEGER NOT NULL DEFAULT 2 CHECK (size_cells >= 1),
            image_hash      TEXT CHECK (image_hash IS NULL OR length(image_hash) = 64),
            caption         TEXT CHECK (caption IS NULL OR length(caption) BETWEEN 1 AND 60),
            at              TEXT NOT NULL,
            PRIMARY KEY (stable_id)
        ) STRICT
        SQL
      "stamp_removals" => <<-SQL,
        CREATE TABLE stamp_removals (
            lineage TEXT NOT NULL,
            at      TEXT NOT NULL,
            PRIMARY KEY (lineage)
        ) STRICT
        SQL
    }

    # A table whose rows are the same row when this key matches, whatever
    # its other columns say (`Identity::Rows.missing`). A table not
    # named here is keyed on every column but `at` and `created_at`, which
    # is what every identity table before `recipe_runs` is. `recipe_runs`
    # (plan 430 slice 6, ADR-0061): two machines' rows for one occurrence
    # are two rows, and one machine's row is one row, whatever its `detail`
    # or clock says.
    IDENTITY_KEYS = {
      "recipe_runs" => %w[recipe_stable_id scheduled_for device],
      # Plan 1857 (ADR-0062): a stamp is one row by its own id, whatever
      # another machine's copy of the row says about `at`; a removal is one
      # row by the stamp's lineage, so one machine's removal hides every
      # row of that stamp on the other.
      "stamps"         => %w[stable_id],
      "stamp_removals" => %w[lineage],
      # v40: `arrival` is this file's own numbering (`LOCAL_COLUMNS`), so a
      # row is the same row by the key it had before the column existed.
      "line_attributions" => %w[line_stable_id content_hash seq write_id],
    }

    # Identity columns that belong to one file and never travel. Every path
    # that copies identity rows to another file (a drain, a fork, a sync, an
    # upload) reads `.carried_columns` and so leaves these out, and
    # `Identity::Rows.union!` drops them again on the way in.
    #
    # `line_attributions.arrival` (v40) is the order rows reached *this*
    # file, which is what the author card means by "arrived last". The
    # receiving file numbers what it is given as it lands. Carried, it would
    # be worse than wrong: `INSERT OR IGNORE` with another file's number
    # that a different row here already holds drops the row without a word.
    LOCAL_COLUMNS = {
      "line_attributions" => %w[arrival],
    }

    # `table`'s columns in `schema` ("main", or an attached name such as
    # "theirs"), in declared order, less its `LOCAL_COLUMNS`.
    def self.carried_columns(db : DB::Database | DB::Connection, table : String, schema : String = "main") : Array(String)
      local = LOCAL_COLUMNS[table]? || [] of String
      db.query_all("SELECT name FROM pragma_table_info(?, ?) ORDER BY cid", table, schema, as: String)
        .reject { |c| local.includes?(c) }
    end

    # **What each format added to a carried identity table, for a peer that
    # is older** (plan 2622's trace of a v1.83.0 peer against a v45 home;
    # Paul, 2026-12-21). A peer before a format gets the table without that
    # format's columns, and only the rows that can do without them, those
    # at the column's default: a v43 file's `guidance_writes` has no
    # `counter`, and a counted row is signed under a statement it cannot
    # verify, so it would only come back up as a counter-0 row with a v2
    # signature (security-coordinator). A format that adds a carried column
    # adds one line here.
    record PeerOmission, columns : Array(String), rows : String

    PEER_OMISSIONS = {
      45 => {"guidance_writes" => PeerOmission.new(%w[counter], "counter = 0")},
    }

    # The format of a peer that says none: every burl before 1.84.
    PEER_FORMAT_UNSAID = 43

    # The format a sync request says its peer writes, as a payload reads it:
    # none is `PEER_FORMAT_UNSAID`, one past this build's is this build's.
    # It decides a payload's columns and rows (`.carried_for_peer`) and
    # nothing else: no trust, key or refusal reads it.
    def self.peer_format(said : Int32?) : Int32
      Math.min(said || PEER_FORMAT_UNSAID, CURRENT_VERSION)
    end

    # `.carried_columns` for a peer at `peer_format`, and the rows it can
    # hold as a WHERE clause, nil for all of them.
    def self.carried_for_peer(db : DB::Database | DB::Connection, table : String, peer_format : Int32) : {Array(String), String?}
      columns = carried_columns(db, table)
      rows = [] of String
      PEER_OMISSIONS.each do |format, tables|
        next if peer_format >= format
        omission = tables[table]? || next
        columns -= omission.columns
        rows << omission.rows
      end
      {columns, rows.empty? ? nil : rows.join(" AND ")}
    end

    # `line_attributions` as every build from v32 to v39 spells it. A drain
    # compares a source's identity DDL with this build's before it opens the
    # source (`Import.refuse_foreign_identity!`), and every released file up
    # to v39 holds this text, so it is accepted beside `IDENTITY_DDL`'s; the
    # open that follows migrates the source's copy to v40.
    LINE_ATTRIBUTIONS_V39 = <<-SQL
      CREATE TABLE line_attributions (
          line_stable_id TEXT NOT NULL,
          content_hash   BLOB NOT NULL CHECK (length(content_hash) = 32),
          seq            INTEGER NOT NULL CHECK (seq >= 0),
          write_id       TEXT NOT NULL,
          PRIMARY KEY (line_stable_id, content_hash, seq, write_id)
      ) STRICT
      SQL

    # `guidance_writes` as every build from v40 to v44 spells it, accepted by
    # a drain beside `IDENTITY_DDL`'s for `LINE_ATTRIBUTIONS_V39`'s reason:
    # every released file up to v44 holds this text, and the open that
    # follows migrates the source's copy to v45.
    GUIDANCE_WRITES_V44 = <<-SQL
      CREATE TABLE guidance_writes (
          note_stable_id  TEXT NOT NULL,
          guidance_hash   BLOB NOT NULL CHECK (length(guidance_hash) = 32),
          author          TEXT NOT NULL,
          client          TEXT NOT NULL CHECK (client IN ('ui', 'cli', 'mcp', 'import')),
          host            TEXT NOT NULL CHECK (host <> ''),
          key_fingerprint TEXT NOT NULL DEFAULT '',
          signature       BLOB NOT NULL DEFAULT x'',
          at              TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
          PRIMARY KEY (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature),
          CHECK ((key_fingerprint = '') = (length(signature) = 0)),
          CHECK (key_fingerprint = '' OR length(signature) = 64)
      ) STRICT
      SQL

    # `merge_conflicts` rebuilt, because its UNIQUE has to take the cell
    # and a table constraint cannot be changed by `ALTER`. `#to_v30`'s
    # shape: copy every row, ids included, drop, rename. Nothing
    # references this table, so the drop cascades nowhere, and its own key
    # to `imports` is checked by `#run`'s `#check_foreign_keys` after.
    private def self.merge_conflicts_by_cell!(conn : DB::Connection) : Bool
      return false unless table?(conn, "merge_conflicts")
      return false if column?(conn, "merge_conflicts", "cell")
      conn.exec MERGE_CONFLICTS_V31.sub("CREATE TABLE merge_conflicts (", "CREATE TABLE merge_conflicts_new (")
      conn.exec <<-SQL
        INSERT INTO merge_conflicts_new
            (id, import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash,
             resolved_at, resolution, created_at, block_set)
        SELECT id, import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash,
               resolved_at, resolution, created_at, block_set
          FROM merge_conflicts
        SQL
      conn.exec "DROP TABLE merge_conflicts"
      conn.exec "PRAGMA legacy_alter_table = ON"
      begin
        conn.exec "ALTER TABLE merge_conflicts_new RENAME TO merge_conflicts"
      ensure
        conn.exec "PRAGMA legacy_alter_table = OFF"
      end
      conn.exec MERGE_CONFLICTS_ONE_PER_CELL
      true
    end

    # Spelled as schema.sql spells them, for `migrate_spec`'s
    # fresh-against-migrated comparison.
    MERGE_CONFLICTS_V31 = <<-SQL
      CREATE TABLE merge_conflicts (
          id              INTEGER PRIMARY KEY,
          import_id       TEXT NOT NULL REFERENCES imports(import_id) ON DELETE CASCADE,
          note_stable_id  TEXT NOT NULL,
          block_stable_id TEXT NOT NULL,
          base_hash       BLOB,
          mine_hash       BLOB,
          theirs_hash     BLOB NOT NULL,
          resolved_at     TEXT,
          resolution      TEXT,
          created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
          block_set       TEXT NOT NULL DEFAULT 'body' CHECK (block_set IN ('body', 'guidance')),
          cell            INTEGER CHECK (cell >= 0),
          kind            TEXT CHECK (kind IN ('order', 'delete', 'archived_edit')),
          decided_by      TEXT CHECK (decided_by IN ('person', 'agent', 'sender_wins', 'home_wins', 'primary')),
          undo_root       TEXT
      ) STRICT
      SQL

    # :ditto:, for `#to_v33`.
    MERGE_CONFLICTS_V33 = <<-SQL
      CREATE TABLE merge_conflicts (
          id              INTEGER PRIMARY KEY,
          import_id       TEXT NOT NULL REFERENCES imports(import_id) ON DELETE CASCADE,
          note_stable_id  TEXT NOT NULL,
          block_stable_id TEXT NOT NULL,
          base_hash       BLOB,
          mine_hash       BLOB,
          theirs_hash     BLOB NOT NULL,
          resolved_at     TEXT,
          resolution      TEXT,
          created_at      TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
          block_set       TEXT NOT NULL DEFAULT 'body' CHECK (block_set IN ('body', 'guidance')),
          cell            INTEGER CHECK (cell >= 0),
          kind            TEXT CHECK (kind IN ('order', 'delete', 'archived_edit', 'attachment')),
          decided_by      TEXT CHECK (decided_by IN ('person', 'agent', 'sender_wins', 'home_wins', 'primary')),
          undo_root       TEXT,
          attachment      TEXT
      ) STRICT
      SQL

    MERGE_CONFLICTS_ONE_PER_CELL = <<-SQL
      CREATE UNIQUE INDEX merge_conflicts_one_per_cell
          ON merge_conflicts (import_id, block_stable_id, IFNULL(cell, -1))
      SQL

    SENDERS_DDL = <<-SQL
      CREATE TABLE senders (
          token      TEXT PRIMARY KEY,
          alias      TEXT,
          trusted    INTEGER NOT NULL DEFAULT 0 CHECK (trusted IN (0, 1)),
          policy     TEXT NOT NULL DEFAULT 'guarded'
                     CHECK (policy IN ('guarded', 'sender_wins', 'home_wins', 'primary')),
          is_primary INTEGER NOT NULL DEFAULT 0 CHECK (is_primary IN (0, 1)),
          created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
          CHECK (trusted = 1 OR (policy = 'guarded' AND is_primary = 0))
      ) STRICT
      SQL

    SENDERS_ONE_PRIMARY = <<-SQL
      CREATE UNIQUE INDEX senders_one_primary ON senders (is_primary) WHERE is_primary = 1
      SQL

    # ADR-0052's delete guard; schema.sql argues it. Spelled as there.
    # The object kinds and the note-tag prefixes a stored
    # `objects_keep_annotated` protects, read off its SQL.
    def self.guard_lists(sql : String) : {Set(String), Set(String)}
      tags = sql.scan(/'\d+:(burl-[a-z]+-v\d+),'/).map(&.[1]).to_set
      listed = sql.match(/OLD\.kind IN \(([^)]*)\)/).try(&.[1]) || ""
      kinds = listed.scan(/'([a-z_]+)'/).map(&.[1]).to_set
      {kinds, tags}
    end

    # Whether the stored guard is to be replaced by this build's: it is
    # absent, or it differs and lists only kinds and tags this build's
    # lists too, compared by what it lists and not by its text. A guard
    # that lists one this build does not was written by a newer burl, and
    # replacing it would narrow what protects that burl's history: 1.80.2
    # did that to every v39 file it opened (ADR-0066). Equal lists with
    # other words are replaced, as ADR-0056's rewording was.
    def self.guard_replaceable?(stored : String?) : Bool
      return true unless stored
      return false if stored.strip == OBJECTS_KEEP_ANNOTATED.strip
      kinds, tags = guard_lists(stored)
      ours_kinds, ours_tags = guard_lists(OBJECTS_KEEP_ANNOTATED)
      kinds.subset_of?(ours_kinds) && tags.subset_of?(ours_tags)
    end

    OBJECTS_KEEP_ANNOTATED = <<-SQL
      CREATE TRIGGER objects_keep_annotated BEFORE DELETE ON objects
          WHEN (OLD.kind IN ('annotations', 'annotation')
                OR substr(OLD.body, 1, 16) IN ('12:burl-note-v8,', '12:burl-note-v9,')
                OR substr(OLD.body, 1, 17) IN ('13:burl-note-v10,', '13:burl-note-v11,', '13:burl-note-v12,',
                                               '13:burl-note-v13,', '13:burl-note-v14,'))
           AND NOT EXISTS (SELECT 1 FROM object_delete_allowed)
          BEGIN
              SELECT RAISE(ABORT, 'burl: this file holds history written by a NEWER burl than this one; upgrade burl to open it');
          END
      SQL

    # Spelled as schema.sql spells them, because `migrate_spec` holds a
    # migrated file's `sqlite_schema` against a fresh one's.
    ANNOTATION_TRIGGERS = {
      "annotations_follow_au" => <<-SQL,
        CREATE TRIGGER annotations_follow_au AFTER UPDATE OF stable_id ON blocks
            BEGIN
                UPDATE annotations SET line_stable_id = NEW.stable_id
                WHERE line_stable_id = OLD.stable_id AND retired_at IS NULL;
            END
        SQL
      "annotations_retire_ad" => <<-SQL,
        CREATE TRIGGER annotations_retire_ad AFTER DELETE ON blocks
            BEGIN
                UPDATE annotations SET retired_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
                WHERE line_stable_id = OLD.stable_id AND retired_at IS NULL;
            END
        SQL
      "annotations_revive_ai" => <<-SQL,
        CREATE TRIGGER annotations_revive_ai AFTER INSERT ON blocks
            BEGIN
                UPDATE annotations SET retired_at = NULL
                WHERE line_stable_id = NEW.stable_id AND retired_at IS NOT NULL;
            END
        SQL
    }

    # Is the live root object itself written in the current root
    # serialisation (`Merkle::ROOT_TAG`)?
    #
    # **This is not `#live_tree_current?`, and the two are separate
    # questions on purpose.** That guard asks what serialisation the
    # *notes* under the live root are written in, and answers it off
    # the first note child -- which is the right question for a
    # `NOTE_TAG` bump and blind to a `ROOT_TAG` one, because the root's
    # own bytes are never read. This asks about the root object and
    # nothing under it. A file whose notes are all `burl-note-v3` and
    # whose root is `burl-tree-v1` answers *true* to that guard and
    # *false* here, and the second answer is the one `#to_v18` needs.
    #
    # Written once, here, as the primitive for both askers. `#to_v18`
    # is the migration-idempotency probe; ticket #439 is folding the
    # same fact into the open-time guard, and it should call this
    # rather than spell the prefix comparison a second time -- two
    # spellings of one fact is what #387 is about, and
    # `.current_tag_prefixes` above already says so of itself.
    #
    # A file with no live root answers true: there is nothing to
    # invalidate, and the "no live root" branch below the steps builds
    # one under the current tag regardless.
    private def self.live_root_tag_current?(conn : DB::Connection) : Bool
      return true unless table?(conn, "merkle_roots")
      body = conn.query_one?(<<-SQL, Merkle::LIVE_ROOT, as: String)
        SELECT o.body
          FROM merkle_roots r
          JOIN objects o ON o.hash = r.hash
         WHERE r.name = :name
        SQL
      return true unless body
      body.starts_with?(Merkle.tag_prefix("root").not_nil!)
    end
  end
end
