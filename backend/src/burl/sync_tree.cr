require "json"
require "./sync_exchange"

module Burl
  # The diff sync for a whole notebook: `pull`, the desk's and the Mac's
  # (plan 247, slice B; design note 1930, "Pull and send by diff"). The
  # phone's exchange syncs one note; this one syncs the whole tree, so a
  # version is a root itself and needs no wrapper.
  #
  # A pull still writes a file and never merges: home's state is rebuilt
  # locally at the destination from the objects the desk holds plus the ones
  # home sent, and `merge` drains it as it drains a whole snapshot. Home's
  # history reaches the desk's notebook only after that merge
  # (`.keep_pulled!`), never at the pull: see that method for why.
  #
  # Nothing written here names the home. Anything in a `.burl` is inherited
  # by every `cp` of it, so a record of which machine a file pulled from
  # would be a claim every copy made about a machine most of them never met
  # (ADR-0034; serve_spec's "records nothing about the host"). The records
  # below hold root names instead, which are random and name one root of
  # one notebook wherever it came from.
  module SyncExchange
    # The `sync_peers` key of a pull's records, in place of a peer.
    PULL_PEER = "pull"

    # The scope of the desk's record: the names of home roots this file has
    # held, so a root it held and has since thinned is never asked for
    # again.
    TREE_SCOPE = "*"

    # A pulled file's marker: its `sync_peer_roots` under this scope name
    # the home roots the file carries and the ones the desk already held.
    PULLED_SCOPE = "pulled:*"

    # The temporary pin a rebuilt file checks home's live tree out from.
    PULLED_LIVE = "pulled:live"

    # One of home's root rows, as `/roots` lists it. A drain finds the base
    # of a plain copy by name, hash and time together, so all three travel
    # as home wrote them.
    record RootRow, name : String, hash : String, kind : String, created_at : String do
      include JSON::Serializable
    end

    # Home's own `published_copies` row when home is itself a published
    # copy. A whole snapshot carries it, and the drain then advances that
    # copy's lineage instead of discovering a base (#224), so the rebuilt
    # file carries it too. Hashes in hex.
    record CopyRow, copy_id : String, fork_root : String, consumed_at : String?,
      consumed_root : String?, created_at : String, holder : String? do
      include JSON::Serializable
    end

    # One of home's shortcuts, by its note's stable id. A note's hash covers
    # its shortcuts' filenames (`Merkle#serialize_note`), so the rebuilt
    # file holds home's, as a whole snapshot does, and the drain then
    # copies them as it copies a snapshot's.
    record ShortcutRow, stable_id : String, filename : String, external_path : String,
      origin : String? do
      include JSON::Serializable
    end

    # What home answers a pull with: its live root, the wanted roots' rows,
    # the objects of both that the desk lacks, its rows outside the tree,
    # its shortcuts, and its copy row, if it has one.
    record Tree, live : String, roots : Array(RootRow), objects : Array(WireObject),
      notes : Array(NoteRow), retired : Array(RetiredRow), identity : Array(IdentityTable),
      shortcuts : Array(ShortcutRow), copies : Array(CopyRow) do
      include JSON::Serializable
    end

    # What a pull asks home for, worked out on the desk from home's `/roots`:
    # `want`, the names of home's history to send; `held`, the hashes of
    # home's roots the desk already names; `carried`, the held rows the
    # rebuilt file needs so a drain picks the base a whole snapshot gives;
    # `held_names`, the names of home's history the desk already holds,
    # which its record lists after the merge whether or not they were
    # carried, so one the desk thins later is not asked for again; `home`,
    # the key home signs with, when known (`Meetings`).
    record PullPlan, want : Array(String), held : Array(String), carried : Array(RootRow),
      held_names : Array(String), home : String? = nil

    # The plan for pulling into `db` from a home with root rows `theirs`. A
    # home root is wanted unless `db` names its hash, or `db`'s record
    # lists its name. Home's pins are its bases for its own copies, never
    # wanted.
    def self.plan_pull(db : Database, theirs : Array(RootRow), home : String? = nil) : PullPlan
      mine = db.merkle.roots
      named = mine.map(&.hash).to_set
      recorded = recorded_roots(db, PULL_PEER, TREE_SCOPE)
      want = theirs.select do |row|
        HISTORY_KINDS.includes?(row.kind) && !named.includes?(row.hash) && !recorded.includes?(row.name) # rule:wantthinned
      end
      # This side's merge results too: home may hold one under a name, and a
      # drain needs that row to find where the two last met (OLDBASE).
      results = Drains.merged_names(db.db).map(&.[1]).to_set
      shared = theirs.select do |row|
        next false if row.kind == Merkle::LIVE_ROOT
        named.includes?(row.hash) || results.includes?(row.hash) || # rule:sharedresults
          (Meetings.exchange?(row.name) && db.merkle.object_kind(row.hash) == "root")
      end
      held_names = shared.compact_map { |row| row.name if HISTORY_KINDS.includes?(row.kind) && named.includes?(row.hash) }
      PullPlan.new(want.map(&.name), shared.map(&.hash).uniq!, carried_rows(mine, shared), held_names, home)
    end

    # The held rows a drain can use. For the base of a plain copy
    # (`Import.discover_base`): the newest row both files hold with the same
    # name, hash and time (a merge-base pin not voting), and every shared
    # row after it; older rows cannot change its answer, and with no such
    # row it ranks every shared tree, so every one is carried. For a copy's
    # lineage: every shared pin, since the drain checks that theirs names
    # the tree the lineage stands at. `sync_tree_spec.cr` compares the base
    # this gives with a whole snapshot's.
    #
    # `created_at` counts milliseconds, so two checkpoints can share one.
    # A checkpoint tied with the newest one but named before it is left
    # out, as it would be on a machine slow enough not to tie: checkpoint
    # names order as they were made (`Merkle.checkpoint_name`), so it is
    # the older, and the drain, which breaks a tie by the order rows were
    # written, never picks it over the newest (SYNC-TIE, plan 2184). Other
    # kinds' names say nothing about order, so a tie with one is carried.
    private def self.carried_rows(mine : Array(Merkle::Root), shared : Array(RootRow)) : Array(RootRow)
      verbatim = mine.map { |r| {r.name, r.hash, r.created_at} }.to_set
      both = shared.select { |r| verbatim.includes?({r.name, r.hash, r.created_at}) }
      voters = both.reject { |r| Merkle.merge_base_pin?(r.name) }
      voters = both if voters.empty?
      return shared if voters.empty?
      newest = voters.max_by { |r| {r.created_at, r.name} }
      shared.select do |r|
        next true if r.kind == "pin" # rule:carrypins
        next r.created_at > newest.created_at unless r.created_at == newest.created_at
        !(r.kind == "checkpoint" && newest.kind == "checkpoint" && r.name < newest.name) # rule:checkpointtie
      end
    end

    # Home's side of a pull: the rows named in `want`, oldest first, and
    # the objects of those roots and of the live tree that the roots in
    # `held` do not reach. A held hash home does not hold is ignored, so a
    # wrong list sends more, never less.
    #
    # `peer_format` is the notebook format the asking desk writes
    # (`Migrate.peer_format`): an older desk's identity rows leave out what
    # its file cannot hold (`Migrate.carried_for_peer`).
    def self.tree_down(db : Database, want : Array(String), held : Array(String),
                       peer_format : Int32 = Migrate::CURRENT_VERSION) : Tree
      merkle = db.merkle
      wanted = want.to_set
      rows = merkle.roots.select { |r| HISTORY_KINDS.includes?(r.kind) && wanted.includes?(r.name) }
        .sort_by! { |r| {r.created_at, r.name} }
      reached = Set(String).new
      bases = Bases.new
      held.each { |hash| walk(merkle, hash, reached, bases) { } if merkle.object_kind(hash) } # rule:heldtrusted
      objects = [] of WireObject
      rows.each { |r| walk(merkle, r.hash, reached, bases) { |object| objects << object } }
      live = merkle.root_hash
      walk(merkle, live, reached, bases) { |object| objects << object }
      history = rows.map { |r| RootRow.new(r.name, r.hash, r.kind, r.created_at) }
      on_tree_read.try(&.call("notes"))
      notes = note_rows(db)
      on_tree_read.try(&.call("retired"))
      retired = retired_rows(db)
      on_tree_read.try(&.call("identity"))
      identity = tree_identity(db, objects, peer_format)
      on_tree_read.try(&.call("shortcuts"))
      shortcuts = shortcut_rows(db)
      on_tree_read.try(&.call("copies"))
      Tree.new(live, history, objects, notes, retired, identity, shortcuts, copy_rows(db))
    end

    # For specs only: called before each of `.tree_down`'s reads that
    # follow its tree, with the read's name. Nil outside specs.
    class_property on_tree_read : Proc(String, Nil)? = nil

    private def self.shortcut_rows(db : Database) : Array(ShortcutRow)
      Attachments.shortcut_rows(db.db).map { |(sid, filename, path, origin)| ShortcutRow.new(sid, filename, path, origin) }
    end

    private def self.copy_rows(db : Database) : Array(CopyRow)
      Copies.own_rows(db.db).map { |(id, root, at, consumed, created, holder)| CopyRow.new(id, root, at, consumed, created, holder) }
    end

    # The identity tables, with the attribution rows cut to the lines this
    # payload carries. An attribution names its line's block object by hash
    # (`Attribution.content_hash`), so the rows for new lines are exactly
    # those naming a block sent here, and the writes they name. Sent whole,
    # burl.burl's would be 48,689 rows in 5.3 MB of pages on every pull
    # (measured 2026-11-28 on a `.backup` copy, v37).
    private def self.tree_identity(db : Database, objects : Array(WireObject), peer_format : Int32) : Array(IdentityTable)
      blocks = objects.compact_map { |o| o.hash if o.kind == "block" }.to_set
      writes = Set(String).new
      Identity::Rows::CARRIED.to_a.map do |table|
        columns, kept = Migrate.carried_for_peer(db.db, table, peer_format)
        rows = [] of Array(JSON::Any)
        Identity::Rows.each(db.db, table, columns, where: kept) do |cells|
          next unless carried_identity?(table, columns, cells, blocks, writes)
          rows << cells.map { |cell| to_json_any(cell) }
        end
        IdentityTable.new(table, columns, rows)
      end
    end

    # Whether one identity row travels. `writes` collects the write ids of
    # the attributions kept, which `Identity::Rows::CARRIED` lists before
    # `attribution_writes`.
    private def self.carried_identity?(table : String, columns : Array(String), cells : Array(DB::Any),
                                       blocks : Set(String), writes : Set(String)) : Bool
      case table
      when "line_attributions"
        hash = cells[columns.index!("content_hash")]
        keep = hash.is_a?(Bytes) && blocks.includes?(hash.hexstring) # rule:attrscope
        writes << cells[columns.index!("write_id")].as(String) if keep
        keep
      when "attribution_writes"
        writes.includes?(cells[columns.index!("write_id")].as(String))
      else
        true
      end
    end

    # Rebuilds home at `destination` from `tree` and `source`, so `merge`
    # can drain it as it drains a whole snapshot. The file starts as a
    # snapshot of `source`, which already holds every object home did not
    # send, and is checked out to home's live tree, which rewrites only the
    # notes that differ. Its root rows are then exactly the wanted roots
    # and the plan's carried rows, under home's own names and times, and
    # its live row; it carries home's copy row and a marker naming the
    # home roots it carries. Returns the file's size. A failure leaves no
    # file behind.
    #
    # Attachment bytes are read only for a row the file lacks, one at a
    # time, and are written to it before the next is read. They come from
    # `source` by content hash, from the file itself when an earlier row
    # brought them, or else from `fetch`. `source` goes first because this
    # pass deletes a note's old rows before adding its new ones, so a file
    # home renamed is already gone from the file being built. A row the
    # snapshot already holds costs nothing. Read up front for every
    # attachment in home's tree, a pull that added none grew the heap by
    # the size of them all, 220 MB for 200 MB of attachments (SYNCREFETCH,
    # plan 280, 2026-12-09).
    #
    # Built fresh instead, object by object, the file took 104 s on a
    # `.backup` copy of burl.burl, against 3 s for home to answer (measured
    # 2026-11-28, release build of be8054e4e, laptop).
    def self.rebuild!(source : Database, tree : Tree, plan : PullPlan, destination : String,
                      &fetch : String -> Bytes) : Int64
      raise Error.new("#{destination} already exists") if File.exists?(destination)
      source.publish_snapshot_to(destination)
      dest = Database.open(destination)
      begin
        fill!(dest, tree, plan)
        live = Live.new("", tree.live, [] of WireObject, tree.notes, tree.retired, tree.identity)
        Checkout.revert!(dest, PULLED_LIVE, DeviceId.current) do |conn|
          bytes = ->(hash : String) do
            found = local_bytes(source, hash) || Attachments.local_bytes(conn, hash) # rule:lazybytes
            found || fetch.call(hash).tap do |fetched|
              got = Attachments.content_digest(fetched)
              raise Error.new("attachment #{hash} arrived as #{got}") unless got == hash
            end
          end
          Import.refuse_outside_ids!(conn) # rule:pullids
          match_attachments!(conn, live, bytes)
          copy_rows!(conn, live)
          place_shortcuts!(conn, tree.shortcuts)
        end
        only_home_rows!(dest, plan.carried + tree.roots)
        plan.home.try { |key| dest.merkle.pin!(Meetings::PULLED_PREFIX + key, tree.live) } # rule:sayshome
        dest.save
      rescue ex
        dest.close
        {"", "-wal", "-shm"}.each { |suffix| File.delete?("#{destination}#{suffix}") }
        raise ex
      end
      dest.close
      File.size(destination)
    end

    # Drops every root row a rebuilt file wrote for itself: the checkout's
    # pin, the history row naming the tree it replaced, and the checkpoint
    # naming the new live tree, so its rows are home's and its live row.
    # The replaced tree is the desk's own live tree, under the file's clock:
    # left in, the drain's base search could take it as a tree both sides
    # converged on, and the desk's edits would read as never made
    # (`sync_tree_spec.cr`, "base").
    private def self.only_home_rows!(dest : Database, rows : Array(RootRow)) : Nil
      keep = rows.map(&.name).to_set
      WriteTransaction.open(dest.db) do |conn|
        merkle = Merkle.new(conn)
        merkle.drop_roots_except!(keep) # rule:onlyhome
        # The checkout took back the merges this side made since, and with
        # them home's rows about those trees (`Meetings.untook!`).
        rows.each { |row| merkle.adopt_root!(row.name, row.hash, row.kind, row.created_at) } # rule:homerows
      end
    end

    # The objects, root rows, copy row and marker of a rebuilt file, in one
    # write. The file starts as the desk's snapshot, so its own roots,
    # copy rows, sync records and shortcuts go first. Home's shortcuts take
    # the desk's place inside the checkout (`.place_shortcuts!`): a drain
    # copies theirs onto every note it brings in, so the desk's own would
    # come back as duplicates.
    private def self.fill!(dest : Database, tree : Tree, plan : PullPlan) : Nil
      WriteTransaction.open(dest.db) do |conn|
        merkle = Merkle.new(conn)
        merkle.drop_roots_except!
        Copies.forget_all!(conn)
        SyncPeers.forget_all!(conn)
        Attachments.drop_all_shortcuts!(conn)
        # In the order home walked them: a list delta's base and an
        # object's children always come earlier, or are in the snapshot.
        tree.objects.each do |object|
          children = expand(merkle, object)
          children.each do |child|
            raise Error.new("#{child} neither arrived nor is held here") unless merkle.object_kind(child)
          end
          merkle.ingest!(object.hash, object.kind, object.body, children, base: object.base)
        end
        rows = plan.carried + tree.roots
        rows.each { |row| merkle.adopt_root!(row.name, row.hash, row.kind, row.created_at) }
        tree.copies.each do |c|
          Copies.carry_in!(conn, c.copy_id, c.fork_root, c.consumed_at, c.consumed_root, c.created_at, c.holder)
        end
        merkle.pin!(PULLED_LIVE, tree.live)
        SyncPeers.record!(conn, PULL_PEER, PULLED_SCOPE, tree.live, rows.map(&.name) + plan.held_names)
      end
    end

    # Home's shortcuts on the rebuilt file's notes, by stable id. Run
    # inside the checkout, before the rebuilt tree is hashed, since a
    # note's hash covers its shortcuts' filenames.
    private def self.place_shortcuts!(conn : DB::Connection, shortcuts : Array(ShortcutRow)) : Nil
      Attachments.drop_all_shortcuts!(conn)
      shortcuts.each do |s|
        id = Notes.id_by_stable_id(conn, s.stable_id) || next
        Attachments.insert_shortcut!(conn, id, s.filename, s.external_path, s.origin) # rule:shortcuts
      end
    end

    # Copies `hash` and everything under it from `from` into `merkle`,
    # stopping wherever `merkle` already has an object.
    private def self.copy_held!(merkle : Merkle, from : Merkle, hash : String) : Nil
      return if merkle.object_kind(hash)
      body = from.object(hash) || raise Error.new("#{hash} neither arrived nor is held here")
      kind = from.object_kind(hash) || raise Error.new("no kind for #{hash}")
      children = from.edges_of(hash)
      children.each { |child| copy_held!(merkle, from, child) }
      merkle.ingest!(hash, kind, body, children)
    end

    # After a merge of the pulled file at `copy`: home's history it carried
    # joins `db` under home's names and times, and `db`'s record lists
    # every home root the file names, carried or already held. Returns how
    # many root rows were added; 0 for a file that is not a pull.
    #
    # Only after the merge. A drain takes the base of a plain copy from the
    # newest root row both files hold with the same name, hash and time,
    # and home's newest checkpoint is its live tree. Added at the pull,
    # these rows would make the next merge take home's live tree as its
    # base, so none of home's edits since the last merge would land, and a
    # send would then undo them at home (`sync_tree_spec.cr`, "base").
    # Added now, they name the state just merged.
    def self.keep_pulled!(db : Database, copy : String) : Int32
      theirs = Database.open_reader(copy, query_only: false, checkpoint_on_close: false, read_only: true)
      begin
        return 0 unless SyncPeers.holds?(theirs.db, PULL_PEER, PULLED_SCOPE)
        names = recorded_roots(theirs, PULL_PEER, PULLED_SCOPE)
        rows = theirs.merkle.roots.select { |r| HISTORY_KINDS.includes?(r.kind) && names.includes?(r.name) }
        added = 0
        WriteTransaction.open(db.db) do |conn|
          merkle = Merkle.new(conn)
          rows.each do |row|
            copy_held!(merkle, theirs.merkle, row.hash)
            added += 1 if merkle.adopt_root!(row.name, row.hash, row.kind, row.created_at)
          end
          SyncPeers.record!(conn, PULL_PEER, TREE_SCOPE, theirs.merkle.root_hash, names) # rule:recordheld
        end
        added
      ensure
        theirs.close
      end
    end
  end
end
