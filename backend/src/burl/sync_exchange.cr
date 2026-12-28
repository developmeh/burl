require "json"
require "base64"
require "./outside_ids"

module Burl
  # The diff sync's exchange (plan 247, slice B; design note 1930): what one
  # side holds of a note's history that a peer lacks, as objects, and how the
  # peer stores it. Home to phone only so far. The phone's own changes going
  # up wait on Paul's answer to the diff sync review, item 5.
  #
  # Every read of a child list goes through `Merkle#edges_of` and every write
  # of an object through `Merkle#ingest!`, the storage seam slice C relies on
  # (note 1930). Nothing here runs SQL on `object_edges`.
  module SyncExchange
    # Root kinds whose versions travel. `live` is the moment's tree and is
    # always also the newest checkpoint; pins are bases and copies, not
    # history.
    HISTORY_KINDS = {"checkpoint", "history"}

    # A list entry naming a run of the base list instead of a hash:
    # `=<start>:<count>`.
    COPY_PREFIX = '='

    # One root of the sender's, seen through the scope note: the root's
    # name, kind and time, and the hash of the scope note's version in it.
    record Version, name : String, kind : String, created_at : String, note : String do
      include JSON::Serializable
    end

    # One object as it travels. `list` is the full child list when `base` is
    # nil; otherwise each entry is a child hash or a `=start:count` run of
    # `base`'s list, which the receiver holds.
    record WireObject, hash : String, kind : String, body : String,
      list : Array(String), base : String? = nil do
      include JSON::Serializable
    end

    # An attachment a note carries, as the switch needs it: the bytes are
    # found by `content_hash`, locally or by asking the sender.
    record AttachmentRow, filename : String, mime : String?, content_hash : String do
      include JSON::Serializable
    end

    # A note's rows outside the tree: its times and view, which no hash
    # covers, and its attachments, which the note's hash covers but no
    # checkout writes.
    record NoteRow, stable_id : String, created_at : String, updated_at : String,
      view : String?, attachments : Array(AttachmentRow) do
      include JSON::Serializable
    end

    # A remark's `retired_at`, each file's own fact and outside the hash.
    record RetiredRow, stable_id : String, retired_at : String do
      include JSON::Serializable
    end

    # One identity table as the fork carries it. A BLOB cell travels as
    # `{"b64": ...}`.
    record IdentityTable, table : String, columns : Array(String), rows : Array(Array(JSON::Any)) do
      include JSON::Serializable
    end

    # One unanswered write conflict on a carried line (plan 2052 PHONEQUEUE
    # P2), as home holds it. Outside the tree, like the rows above.
    record ConflictRow, note_stable_id : String, block_stable_id : String, base_text : String?,
      theirs_text : String, origin : String, created_at : String do
      include JSON::Serializable
    end

    # The peer's new live tree: a fork home built, as the objects the peer
    # lacks plus the rows a checkout does not write. `root` is pinned on
    # the peer as `fork:<copy_id>` and checked out.
    #
    # `write_conflicts` is home's pending queue for the carried lines (plan
    # 2052 PHONEQUEUE P2). It defaults to empty, so a payload from a home
    # that predates it reads as "nothing owed", which is what that home
    # could say.
    record Live, copy_id : String, root : String, objects : Array(WireObject),
      notes : Array(NoteRow), retired : Array(RetiredRow), identity : Array(IdentityTable),
      write_conflicts : Array(ConflictRow) = [] of ConflictRow do
      include JSON::Serializable
    end

    record Payload, versions : Array(Version), objects : Array(WireObject), live : Live? = nil do
      include JSON::Serializable
    end

    class Error < Exception
    end

    # A tree naming a file that the list beside it leaves out, as a home
    # before `rule:unfilledwhole` sends for a file it lists by name alone.
    class Unlisted < Error
    end

    # Every checkpoint and history root `db` holds, oldest first, with the
    # version of `scope` (a note's stable id) in it. A root in which the
    # scope note sits under other parents than today is skipped: the path is
    # walked by stable id from the top, as the note's ancestors are now.
    def self.versions(db : Database, scope : String) : Array(Version)
      path = scope_path(db, scope)
      merkle = db.merkle
      merkle.roots.select { |r| HISTORY_KINDS.includes?(r.kind) }
        .sort_by! { |r| {r.created_at, r.name} }
        .compact_map do |root|
          note = locate(merkle, root.hash, path)
          Version.new(root.name, root.kind, root.created_at, note) if note
        end
    end

    # What `peer` lacks of `db`'s history of `scope`: the versions not named
    # in `db`'s sync record for that peer, with the objects they need that
    # `held_roots` (hashes the caller knows the peer holds, such as its
    # current fork's root) do not reach. Objects come oldest version first
    # and children before parents, so every list delta's base reaches the
    # peer before the object that uses it.
    #
    # The record says which versions were delivered, never which the peer
    # still holds: a phone's compaction thins home's history roots and
    # collects what only they named (plan 247 slice B2), and those are
    # never sent back. So a recorded version's objects are not taken as
    # held, and are not delta bases: a base the phone collected fails its
    # apply, and an object it collected is missing from the tree that
    # names it, as when home reverts to a version the phone thinned. The
    # peer's live root is never collected. What that costs is an object a
    # fresh version shares with an older recorded one but not with the
    # live tree, sent again. When home no longer holds that root either
    # (its own compaction pruned the fork's root for a phone long away),
    # `held_roots` is empty and the whole tree travels: more, never less.
    #
    # With `fork`, a fresh fork of the scope note home has just built and
    # pinned as `copy_id`, the payload also carries the peer's new live
    # tree: the fork's objects the peer lacks, after the history ones, and
    # the fork's rows outside the tree (see `Live`).
    def self.down(db : Database, peer : String, scope : String,
                  held_roots : Array(String) = [] of String,
                  fork : Database? = nil, copy_id : String? = nil,
                  peer_format : Int32 = Migrate::CURRENT_VERSION) : Payload
      merkle = db.merkle
      recorded = recorded_roots(db, peer, scope)
      all = versions(db, scope)
      held = Set(String).new
      bases = Bases.new
      held_roots.each { |h| walk(merkle, h, held, bases) { } }
      fresh = all.reject { |v| recorded.includes?(v.name) }
      objects = [] of WireObject
      fresh.each do |version|
        walk(merkle, version.note, held, bases) { |object| objects << object }
      end
      live = nil.as(Live?)
      if fork && copy_id
        root = fork.merkle.root_hash
        live_objects = [] of WireObject
        walk(fork.merkle, root, held, bases) { |object| live_objects << object }
        live = Live.new(copy_id, root, live_objects, note_rows(fork), retired_rows(fork), identity_rows(fork, peer_format),
          conflict_rows(fork))
      end
      Payload.new(fresh, objects, live)
    end

    # Stores `payload` in `db`, the receiving side: every object through
    # `Merkle#ingest!`, then one root per version, under the sender's name,
    # pointing at a one-note tree that wraps the sender's version of the
    # scope note. The wrapper is built here and never travels. In one write
    # transaction, so a payload lands whole or not at all.
    def self.apply!(db : Database, payload : Payload) : Nil
      WriteTransaction.open(db.db) do |conn|
        merkle = Merkle.new(conn)
        payload.objects.each do |object|
          merkle.ingest!(object.hash, object.kind, object.body, expand(merkle, object), base: object.base)
        end
        payload.versions.each do |version|
          raise Error.new("version #{version.name} names #{version.note}, which did not arrive") unless merkle.object_kind(version.note)
          wrapper = Merkle::Blob.of("root", Merkle.serialize_root(1, false), [version.note])
          merkle.ingest!(wrapper.hash, wrapper.kind, wrapper.text, wrapper.children)
          merkle.adopt_root!(version.name, wrapper.hash, version.kind, version.created_at)
        end
      end
    end

    # Makes `live` the receiving side's live tree, keeping its file and its
    # history. The objects land and the root is pinned as the side's fork
    # (replacing the previous one, in `published_copies` too); then
    # `Checkout.revert!` rewrites the rows to that root. Inside that window,
    # before the rebuild, each note's attachments are made to match, with
    # bytes reused by content hash where this side holds them and asked of
    # `fetch` where it does not, and the rows outside the tree are copied.
    #
    # The revert retains the tree it replaces as a history root, and that
    # root is kept only when no other root here names the same tree, so an
    # edit made here is never lost and nothing is held twice. Two cases
    # drop it (burl-phonecompact's finding in note 1930: a week of hourly
    # syncs kept 168 of them, and the phone's file grew to 3.06x home's):
    # - a copy nobody wrote in is its old fork, held by the old fork pin
    #   this switch replaces; home holds that tree, and the note's versions
    #   arrived as home's history (`.apply!`);
    # - a copy written in is held by the checkpoint every save names
    #   (`Merkle#checkpoint!`), which stays, as item 5 (a) has the phone's
    #   own states do.
    # Returns the retained root's name, or nil when another root held it.
    #
    # The identity rows' tables and columns are checked before anything
    # else (`#check_identity_names!`), so a payload that names any other
    # table or column raises `Error` with nothing ingested, pinned or
    # copied. `#copy_rows!` checks again for `SyncTree.rebuild!`.
    def self.switch!(db : Database, live : Live, & : String -> Bytes) : String?
      check_identity_names!(db.db, live.identity)
      replaced = db.merkle.root_hash
      held = !db.merkle.root_names_for(replaced).empty? # rule:switchheld
      wanted = live.notes.flat_map(&.attachments).map(&.content_hash).to_set
      bytes = {} of String => Bytes
      wanted.each do |hash|
        found = local_bytes(db, hash)
        unless found
          found = yield hash
          got = Attachments.content_digest(found)
          raise Error.new("attachment #{hash} arrived as #{got}") unless got == hash
        end
        bytes[hash] = found
      end
      pin = "fork:#{live.copy_id}"
      # The checkout needs a name for the new root, so the new pin is made
      # first, beside the old one. Which fork this copy is changes only
      # inside the checkout's own transaction, below: the old pin goes and
      # the copy's record is replaced there, so a checkout that stops
      # leaves both as they were.
      pinned_before = db.merkle.root_hash_named(pin)
      WriteTransaction.open(db.db) do |conn|
        merkle = Merkle.new(conn)
        live.objects.each do |object|
          merkle.ingest!(object.hash, object.kind, object.body, expand(merkle, object), base: object.base)
        end
        merkle.pin!(pin, live.root)
      end
      retained = begin
        Checkout.revert!(db, pin, DeviceId.current) do |conn|
          match_attachments!(conn, live, ->(hash : String) { bytes[hash] })
          Import.refuse_outside_ids!(conn) # rule:switchids
          copy_rows!(conn, live)
          # Only here, the phone's diff pull: `SyncTree.rebuild!` shares
          # `#copy_rows!` and must keep its snapshot's queue.
          replace_write_conflicts!(conn, live)
          Merkle.new(conn).drop_pins!("fork:", except: pin)
          Copies.forget_own!(conn)
          Copies.record!(conn, live.copy_id, live.root, is_copy: true)
        end
      rescue ex
        # The new pin is outside the checkout's transaction, so it is put
        # back by hand: gone, or naming the root it named before.
        begin
          pinned_before ? db.merkle.pin!(pin, pinned_before) : db.merkle.unpin!(pin)
        rescue
          # The checkout's failure is the one to report.
        end
        raise ex
      end
      return retained unless held
      db.merkle.unpin!(retained)
      nil
    end

    # Records that `peer` now holds the roots `names` as well as those it was
    # recorded holding, after the sync `sync_id`. Called once the peer has
    # them, never before.
    def self.record!(db : Database, peer : String, scope : String, sync_id : String,
                     names : Enumerable(String)) : Nil
      WriteTransaction.open(db.db) { |conn| SyncPeers.record!(conn, peer, scope, sync_id, names) }
    end

    # Where a sent payload's root names wait until the peer says it applied
    # it: a record under the scope `pending:<sync_id>:<scope>`. One per peer
    # and scope; a newer send replaces it. A peer that never confirms only
    # costs a resend, since applying a payload twice changes nothing.
    PENDING = "pending:"

    def self.pending!(db : Database, peer : String, scope : String, sync_id : String,
                      names : Enumerable(String)) : Nil
      SyncPeers.forget_like!(db.db, peer, "#{PENDING}%:#{scope}")
      record!(db, peer, "#{PENDING}#{sync_id}:#{scope}", sync_id, names)
    end

    # The peer applied the payload sent as `sync_id`: its roots join the
    # peer's record. False when no such send is waiting.
    def self.confirm!(db : Database, peer : String, scope : String, sync_id : String) : Bool
      pending = "#{PENDING}#{sync_id}:#{scope}"
      return false unless SyncPeers.holds?(db.db, peer, pending)
      record!(db, peer, scope, sync_id, recorded_roots(db, peer, pending))
      SyncPeers.forget!(db.db, peer, pending)
      true
    end

    # The root names `db` has recorded `peer` holding for `scope`.
    def self.recorded_roots(db : Database, peer : String, scope : String) : Set(String)
      SyncPeers.roots(db.db, peer, scope)
    end

    # A fork's notes, by stable id, with their times, view and attachments.
    private def self.note_rows(fork : Database) : Array(NoteRow)
      attachments = Attachments.new(fork.db)
      Notes.time_rows(fork.db).map do |(id, sid, created, updated, view)|
        carried = attachments.list(id).reject { |a| a.kind.shortcut? || a.absent? }.map do |a|
          AttachmentRow.new(a.filename, a.mime, stored_hash(fork.db, a))
        end
        NoteRow.new(sid, created, updated, view, carried)
      end
    end

    # The fork's pending write conflicts, which `Fork#copy_note` copied from
    # home for the carried lines (P1).
    private def self.conflict_rows(fork : Database) : Array(ConflictRow)
      WriteConflicts.carried_rows(fork.db).map { |r| ConflictRow.new(*r) }
    end

    private def self.retired_rows(fork : Database) : Array(RetiredRow)
      Annotations.retired(fork.db).map { |(sid, at)| RetiredRow.new(sid, at) }
    end

    # An older phone's identity rows leave out what its file cannot hold
    # (`Migrate.carried_for_peer`, plan 2622's trace).
    private def self.identity_rows(fork : Database, peer_format : Int32) : Array(IdentityTable)
      Identity::Rows::CARRIED.to_a.map do |table|
        columns, kept = Migrate.carried_for_peer(fork.db, table, peer_format)
        rows = [] of Array(JSON::Any)
        Identity::Rows.each(fork.db, table, columns, where: kept) { |cells| rows << cells.map { |cell| to_json_any(cell) } }
        IdentityTable.new(table, columns, rows)
      end
    end

    private def self.to_json_any(value) : JSON::Any
      case value
      when Nil     then JSON::Any.new(nil)
      when Bytes   then JSON::Any.new({"b64" => JSON::Any.new(Base64.strict_encode(value))})
      when String  then JSON::Any.new(value)
      when Int64   then JSON::Any.new(value)
      when Int32   then JSON::Any.new(value.to_i64)
      when Float64 then JSON::Any.new(value)
      when Bool    then JSON::Any.new(value)
      else              raise Error.new("cannot carry a #{value.class} cell")
      end
    end

    private def self.from_json_any(value : JSON::Any) : DB::Any
      raw = value.raw
      case raw
      when Hash                       then Base64.decode(raw["b64"].as_s)
      when Int64                      then raw
      when Float64, String, Bool, Nil then raw
      else                                 raise Error.new("cannot store a #{raw.class} cell")
      end
    end

    # The bytes of any attachment on this side whose content hash is `hash`.
    private def self.local_bytes(db : Database, hash : String) : Bytes?
      Attachments.local_bytes(db.db, hash)
    end

    # An attachment's content hash as stored: `sqlar.content_hash` for a
    # tier-1 row, `files.content_hash` for a chunked one. Both are the
    # SHA-256 of the bytes, which is what a note's hash covers.
    def self.stored_hash(db, a : Attachment) : String
      hash = if a.kind.sqlar?
               a.sqlar_name.try { |name| Attachments.sqlar_digest(db, name) }
             elsif file_id = a.file_id
               Attachments.digest_of_file(db, file_id)
             end
      hash || raise Error.new("no content hash for #{a.filename} on note #{a.note_id}")
    end

    # Each note's attachments made to match `live`'s list: rows it does not
    # list are deleted, and the ones it lists that are missing are added
    # by filename, mime and content hash, with the bytes `bytes` gives for
    # the hash. It is asked only for a row added here, one at a time.
    #
    # Each row takes the format the tree at `live.root` lists it in. Its
    # size does not say which: a rehydrated copy holds small files in the
    # large format, and the note's hash differs between the two.
    private def self.match_attachments!(conn : DB::Connection, live : Live, bytes : String -> Bytes) : Nil
      attachments = Attachments.new(conn)
      linked = linked_entries(Merkle.new(conn), live)
      live.notes.each do |row|
        id = Notes.id_by_stable_id(conn, row.stable_id)
        next unless id
        wanted = row.attachments.map { |a| {a.filename, a.mime, a.content_hash} }
        entries = linked[row.stable_id]?
        large = ->(key : {String, String?, String}) do
          !!entries.try(&.any? { |e| e.content_hash == key[2] && (e.name || key[0]) == key[0] }) # rule:pulllarge
        end
        have = attachments.list(id).reject(&.kind.shortcut?)
        kept = Set({String, String?, String}).new
        have.each do |a|
          key = {a.filename, a.mime, stored_hash(conn, a)}
          next if wanted.includes?(key) && a.kind.chunked? == large.call(key) && kept.add?(key) # rule:pullreformat
          if a.kind.sqlar?
            a.sqlar_name.try { |name| Attachments.drop_sqlar!(conn, name) }
          else
            a.file_id.try { |file_id| Attachments.unlink_file_any_role!(conn, id, file_id) }
          end
        end
        row.attachments.each do |a|
          key = {a.filename, a.mime, a.content_hash}
          next if kept.includes?(key)
          attachments.insert_unhashed(conn, id, a.filename, bytes.call(a.content_hash), a.mime, large.call(key))
          kept << key
        end
      end
    end

    # Raises when the tree at `live.root` names a large-format file that the
    # list of files sent beside it does not: nothing here could build it.
    private def self.refuse_unlisted!(merkle : Merkle, live : Live) : Nil
      listed = live.notes.to_h { |n| {n.stable_id, n.attachments.map(&.content_hash)} }
      linked_entries(merkle, live, always: true).each do |sid, entries|
        next if entries.all? { |e| listed[sid]?.try(&.includes?(e.content_hash)) }
        raise Unlisted.new("the tree names a file on note #{sid} that was not listed") # rule:unlisted
      end
    end

    # The large-format entries of each note in the tree at `live.root`, by
    # the note's stable id. Empty, with no walk, when `live` lists no
    # attachment.
    private def self.linked_entries(merkle : Merkle, live : Live, always : Bool = false) : Hash(String, Array(Merkle::LinkedEntry))
      found = {} of String => Array(Merkle::LinkedEntry)
      return found if !always && live.notes.all?(&.attachments.empty?)
      pending = merkle.root_children(live.root)
      while hash = pending.pop?
        note = merkle.note_object(hash)
        found[note.stable_id] = note.attached.linked unless note.attached.linked.empty?
        pending.concat(note.children)
      end
      found
    end

    # Every identity table's name and columns, against the file they are
    # about to be written to: each table must be one of the format's
    # identity tables, and each column one that table has in `db`, named
    # once. `Identity::Rows` pastes these names into its SQL, so every
    # identity row that arrives from another machine passes here first:
    # an upload (`#validate_identity!`) and a pull (`#copy_rows!`).
    private def self.check_identity_names!(db : DB::Database | DB::Connection, tables : Array(IdentityTable)) : Nil
      columns_of = Hash(String, Set(String)).new # rule:uppragmaonce
      tables.each do |t|
        unless Migrate::IDENTITY_DDL.has_key?(t.table) # rule:upidtable
          raise Error.new("the sync names #{t.table.inspect} as an identity table, which it is not")
        end
        here = columns_of[t.table] ||= db.query_all("SELECT name FROM pragma_table_info(?)", t.table, as: String).to_set
        if (stray = t.columns.find { |c| !here.includes?(c) }) || t.columns.uniq.size != t.columns.size # rule:upidcolumns
          raise Error.new("the sync's #{t.table} rows name the column #{(stray || "a column twice").inspect}, which that table here does not have")
        end
      end
    end

    # The rows outside the tree: each note's times and view, each remark's
    # retirement, and the identity rows, unioned as a drain unions them.
    #
    # The identity tables' names and columns are checked first, by the
    # rule an upload's are (`#check_identity_names!`), so a payload that
    # names any other table or column raises `Error` before this writes.
    private def self.copy_rows!(conn : DB::Connection, live : Live) : Nil
      check_identity_names!(conn, live.identity)
      live.notes.each do |row|
        Notes.set_times_and_view!(conn, row.stable_id, row.created_at, row.updated_at, row.view)
      end
      live.retired.each do |row|
        Annotations.retire!(conn, row.stable_id, row.retired_at)
      end
      rows = Import::IdentityRows.new
      live.identity.each do |t|
        rows[t.table] = {t.columns, t.rows.map { |r| r.map { |v| from_json_any(v).as(DB::Any) } }}
      end
      Identity::Rows.union!(conn, rows)
    end

    # The phone takes home's pending queue for its lines (P2): its own
    # pending rows go, and home's come in. A pull is refused while answers
    # are unsent (`PhoneEngine#sync`, rule:pullguard), so nothing pending
    # here is the phone's own work. A row that names a note or a line by an
    # id of another shape than burl makes is left out (`OutsideIds`).
    private def self.replace_write_conflicts!(conn : DB::Connection, live : Live) : Nil
      kept = live.write_conflicts.select do |row|
        OutsideIds.valid?(row.note_stable_id) && OutsideIds.valid?(row.block_stable_id) # rule:conflictids
      end
      WriteConflicts.replace_carried!(conn, kept.map do |row|
        {row.note_stable_id, row.block_stable_id, row.base_text, row.theirs_text, row.origin, row.created_at}
      end)
    end

    # The stable ids from a top-level note down to `scope`, by today's
    # parents.
    private def self.scope_path(db : Database, scope : String) : Array(String)
      path = Notes.path_to(db.db, scope)
      raise Error.new("no note #{scope}") if path.empty?
      path
    end

    # The hash of the note at the end of `path` in the tree `root`, or nil
    # when a step of the path is not there.
    private def self.locate(merkle : Merkle, root : String, path : Array(String)) : String?
      current = merkle.root_children(root)
      found = nil.as(String?)
      path.each do |stable_id|
        found = current.find { |child| note_stable_id(merkle.object(child)) == stable_id }
        return nil unless found
        current = merkle.note_object(found).children
      end
      found
    end

    # The stable id a note object's body opens with (after its tag), or nil
    # for any other object.
    private def self.note_stable_id(body : String?) : String?
      return nil unless body
      match = body.match(/\A\d+:burl-note-v\d+,32:([0-9a-f]{32}),/)
      match && match[1]
    end

    # Every version of each note the peer holds or this payload has sent,
    # by stable id: its hash and its child list. These are the candidates
    # for a new version's list-delta base.
    alias Bases = Hash(String, Array({String, Array(String)}))

    # Walks the closure of `hash` children first, skipping what `held`
    # already has, yielding each new object as it travels, and adding it to
    # `held` and, for a note, to `bases`.
    private def self.walk(merkle : Merkle, hash : String, held : Set(String),
                          bases : Bases, &block : WireObject ->) : Nil
      return if held.includes?(hash)
      children = merkle.edges_of(hash)
      children.each { |child| walk(merkle, child, held, bases, &block) }
      return if held.includes?(hash)
      body = merkle.object(hash) || raise Error.new("no object #{hash}")
      kind = merkle.object_kind(hash) || raise Error.new("no kind for #{hash}")
      stable_id = kind == "note" ? note_stable_id(body) : nil
      base = stable_id ? base_for(bases[stable_id]?, children) : nil
      list = base ? encode(base[1], children) : children
      block.call(WireObject.new(hash, kind, body, list, base.try(&.[0])))
      held << hash
      (bases[stable_id] ||= [] of {String, Array(String)}) << {hash, children} if stable_id
    end

    # The version of a note to send `children` as a delta of: the
    # candidate sharing the most entries with it, or nil when none shares
    # one. Chosen by content, never by when the versions were made. The
    # store records no version's predecessor (a root is a name, a hash
    # and a time; a note object is its body and its children), and
    # `created_at` is a device's clock: a phone's can be skewed, and a
    # root that came by drain keeps the clock of the device that made it.
    # Walk order follows `created_at`, so the last version walked is not
    # the newest whenever the clocks disagree, and a delta of an old
    # version is as long as the list (burl-phonecompact's week spec stored
    # 156 of 176 note versions in full that way, measured 2026-11-28).
    # Ties go to fewer entries the new list drops, then to the hash, so
    # the order of the walk never decides.
    private def self.base_for(candidates : Array({String, Array(String)})?,
                              children : Array(String)) : {String, Array(String)}?
      return nil if candidates.nil? || candidates.empty? || children.empty?
      wanted = children.to_set
      scored = candidates.map do |candidate|
        shared = candidate[1].count { |h| wanted.includes?(h) }
        { {shared, shared - candidate[1].size, candidate[0]}, candidate }
      end
      best = scored.max_by(&.[0])
      best[0][0] > 0 ? best[1] : nil
    end

    # `children` as runs of `base` and literal hashes. A run is taken
    # wherever consecutive children sit at consecutive places in `base`.
    def self.encode(base : Array(String), children : Array(String)) : Array(String)
      index = {} of String => Int32
      base.each_with_index { |h, i| index[h] = i unless index.has_key?(h) }
      entries = [] of String
      run_start = -1
      run_length = 0
      flush = -> do
        entries << "#{COPY_PREFIX}#{run_start}:#{run_length}" if run_length > 0
        run_length = 0
      end
      children.each do |child|
        at = index[child]?
        if at && run_length > 0 && at == run_start + run_length
          run_length += 1
        else
          flush.call
          if at
            run_start = at
            run_length = 1
          else
            entries << child
          end
        end
      end
      flush.call
      entries
    end

    # The full child list of a wire object.
    private def self.expand(merkle : Merkle, object : WireObject) : Array(String)
      base = object.base
      return object.list unless base
      base_list = merkle.edges_of(base)
      raise Error.new("#{object.hash}: its delta base #{base} is not here") if base_list.empty? && !merkle.object_kind(base)
      # A list `.encode` wrote has runs that never overlap, so it expands to
      # at most its own entries plus its base's. A longer one is refused
      # before it is built: runs repeating a whole base allocate their count
      # times its length (the third break pass on 3ac53a8a7). Both
      # directions read lists through here. A list naming one child twice
      # cannot use the bound to grow either: a block's hash covers its
      # stable id, so no note lists the same block twice (the fourth pass,
      # NIT 3).
      bound = object.list.size + base_list.size
      children = [] of String
      object.list.each do |entry|
        if entry.starts_with?(COPY_PREFIX)
          start, count = begin
            parts = entry[1..].split(':').map(&.to_i)
            raise Error.new("#{object.hash}: run #{entry} is not two numbers") unless parts.size == 2
            # Checked as a sum here, so an overflow is the run's error.
            raise Error.new("#{object.hash}: run #{entry} is outside its base") if parts[0] < 0 || parts[1] < 1 || parts[0] + parts[1] > base_list.size
            {parts[0], parts[1]}
          rescue ex : ArgumentError | OverflowError # rule:runparse
            raise Error.new("#{object.hash}: run #{entry} is not two numbers: #{ex.message}")
          end
          if children.size + count > bound # rule:runbound
            raise Error.new("#{object.hash}: its list would be longer than its #{object.list.size} entries and its base's #{base_list.size}")
          end
          children.concat(base_list[start, count])
        else
          children << entry
        end
      end
      children
    end
  end
end
