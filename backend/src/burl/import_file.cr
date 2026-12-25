require "./import"
require "./import_attachments"
require "./merkle_stored"

module Burl
  # The file drain, reading the copy through its own `Database` (plan 2184
  # STORE-1). A drain used to attach the copy's scratch to home as
  # `theirs` and read its tables by name from home's connection, so every
  # change to the notebook format was a change to those reads too. Now the
  # scratch is opened as a notebook of its own, after `.source_checks!`'s
  # open has migrated it to this build's format, and read with the code
  # that reads home: its rows through `.source_rows`' readers on its own
  # connection, and its objects through `Merkle`'s store verbs
  # (`merkle_stored.cr`). What comes out is a `Source`, and everything
  # after it is `.drain!`, as for a drain from objects.
  #
  # STORE-1 kept the attaching drain beside this one and drained every
  # example of `drain_by_verbs_spec.cr` both ways, and nine real copies,
  # with no difference (plan 2184, note 2235). STORE-1b deleted it; the
  # spec now holds this drain to a baseline recorded while both ran.
  module Import
    # What an import says of a copy whose rows are not what its own tree
    # records, on every surface: the preview, `burl-backend merge` and
    # `report`, and `/receive`'s reply.
    RECORD_MISMATCH = "This copy does not match its own record of its notes. Nothing was merged."

    # Holds the copy's rows to the copy's own record of them, before a row
    # is merged or an object adopted (plan 2542). The import picks the
    # notes to merge from the tree under the copy's live root and reads
    # their text from the rows, so the two have to agree: the tree is
    # hashed again from the rows (`Merkle#compute`, which writes nothing)
    # and its root compared with the live root the copy holds. Every write
    # through burl moves both in one transaction, so a copy burl wrote
    # passes.
    #
    # The root alone, where `Merkle#consistent?` also compares
    # `note_hashes`: that table is rows as well, and the root is what a
    # base and a signature name.
    #
    # Asked in `.read_file` as the last gate before an object is adopted:
    # after the copy's claims, its keys and its object store are judged,
    # so a copy with no live root, no lineage, a key in the wrong shape
    # or a damaged store is still told so in those words. What the tree
    # does not cover is not judged here: a file setting's time and device
    # (ADR-0040, section 3), shaders and bindings.
    #
    # The refusal says whether the person can be offered the rebuild
    # (`import_rebuild.cr`): a whole copy, on its first read. The fork is
    # told apart here, on the file as it arrived, stamp and all.
    private def self.record_checks!(conn : DB::Connection, tconn : DB::Connection, claims : Claims,
                                    unstamped : Bool) : Nil
      return if Merkle.new(tconn).compute.root_hash == claims.theirs_root
      raise RecordMismatch.new(way_through: !unstamped && !fork_claimed?(conn, tconn, claims))
    end

    # The copy taken at rest, judged as a file, opened, its lineage proven,
    # its objects checked and adopted, its rows read. `db` is home for
    # `.apply!` and a mirror of it for `.report`, which is why every gate
    # here asks the database and none of them asks the path.
    #
    # The open copy travels in the result, for the drain's attachment
    # bytes (`TheirsStore`), and `.release` closes it and deletes the
    # scratch, on every path.
    #
    # ## No decision reads `PRAGMA user_version` (#388)
    #
    # This was the last place a schema decision was made off the header
    # integer, which is the shape ADR-0025's 2026-09-06 amendment forbids
    # for *any* decision about a file's schema. Both halves failed, in
    # opposite directions, on files ADR-0025's own context table names as
    # real: **the refusal fired on a file that was not ahead** (a copy
    # stamped above `CURRENT_VERSION` by a branch whose schema
    # `Migrate.run`'s probes had already brought current), **and the
    # migrate was skipped on a file that was behind** (stamped above it
    # but genuinely missing steps, then adopted with whatever schema it
    # had: #160/#162's silent skip).
    #
    # So `.source_checks!` opens the scratch unconditionally and lets
    # `Migrate.run`'s probes decide, then asks the schema, not the number.
    # The order is `Database.open`'s own: `Migrate.run` first,
    # `SchemaKnowledge.remember!` after. So what it reads back is the
    # schema *after* the probes have repaired everything they know how to
    # repair, and anything still extra is structure this build has never
    # seen. Missing is `Migrate`'s business, extra is this one's.
    private def self.prepare_file(db : Database, source_path : String, from_network : Bool = false,
                                  rebuild_record : Bool = false) : Prepared
      scratch = PrivateTemp.create("burl-import", ".burl")
      theirs = nil.as(Database?)
      begin
        copy_source_at_rest(source_path, scratch)
        source_checks!(scratch, from_network)
        # Read-only: `.source_checks!`'s open has migrated it already, and
        # nothing here may change it after. A writing open would not leave
        # it as that open did: one finding no live root writes one, where
        # the sweep had dropped it (`import_validation_spec.cr`, the block
        # relabelled as settings).
        opened, source, rebuilt = read_or_rebuild(db, scratch, rebuild_record)
        theirs = opened
        base =
          if source.vouched
            # No home record to read yet: the drain writes it.
            source.pin.not_nil!
          elsif copy_id = source.copy_id
            stamped_base(db, source_path, source, copy_id)
          else
            # Discovered in `.file_claims`, before adoption and from root
            # hashes alone. Nothing else is asked of it here: the stamped
            # gates are all *about* the stamp, and there is no weaker
            # version of them a shared root has not already answered.
            source.discovered_base.not_nil!
          end
        # One sentence for both branches, on Paul's own correction (#453):
        # which import consumed a stamped copy and when, or that no tree is
        # shared, read to a person as two flavors of one outcome, and the
        # flavor is engine business a click on Import never asked about.
        # `nothing_to_do` is not a refusal: the import ran and correctly
        # found nothing to move, and the UI draws it as a success
        # (`App#preview_copy!`).
        detail = source.theirs_root == base ? "import successful, no changes" : nil
        Prepared.new(source, base, detail, scratch, TheirsStore.new(opened), theirs: opened, rebuilt: rebuilt,
          peer: Meetings.pulled_from(opened.merkle.named_rows.map { |(name, hash, at, _)| {name, hash, at} }), # rule:pulledfrom
          theirs_rows: opened.merkle.named_rows.map { |(name, hash, at, _)| {name, hash, at} } + opened.db.using_connection { |c| Drains.merged_names(c) })
      rescue ex
        theirs.try(&.close)
        discard_scratch(scratch)
        raise ex
      end
    end

    # The copy's lineage proven, its objects checked and adopted, its rows
    # read: on two connections, home's (`conn`) and the copy's own
    # (`tconn`).
    #
    # `unstamped` reads it as a file burl never stamped, whatever lineage
    # it claims (`.read_or_rebuild`).
    private def self.read_file(db : Database, theirs : Database, unstamped : Bool = false) : Source
      db.db.using_connection do |conn|
        theirs.db.using_connection do |tconn|
          claims = file_claims(conn, tconn, unstamped)
          refuse_bad_ordinals!(tconn, "main") # rule:fileordinals
          refuse_outside_ids!(tconn)          # rule:fileids

          # `WriteTransaction.open`'s refusals, asked by hand before the
          # first write on home's connection (plan 285, UNKNOWNSCHEMA):
          # `.adopt_file!`'s `BEGIN IMMEDIATE`. On a replaced or moved-away
          # home, `Replacement`'s commit hook refuses its commit as a bare
          # `constraint failed` (`drain_write_guard_spec.cr` caught it).
          #
          # On a drain `db` is home. On a dry run (`report`) it is a
          # temporary copy of home, which carries home's schema and live
          # tree, so a preview of an import that would be refused is
          # refused too. The copy carries no pool state: a held, replaced
          # or moved-away home still previews, and the drain itself
          # refuses those.
          WriteTransaction.refuse_unwritable!(db.db)
          home = Merkle.new(conn)
          store = Merkle.new(tconn)
          checked = validate_file_objects!(home, store, claims.theirs_root)
          record_checks!(conn, tconn, claims, unstamped)
          adopt_file!(conn, home, store, claims.theirs_root, checked)
          # A vouched base is the fork's tree, and this copy lacks its note
          # and root objects, so `.require_base!` would refuse it. It is
          # adopted under the same checks, and the drain pins it.
          if claims.vouched && (base = claims.pin)
            adopt_file!(conn, home, store, base, validate_file_objects!(home, store, base)) # rule:adoptvouched
          end

          source_rows(tconn, claims, "main", conn)
        end
      end
    end

    # Raises `OutsideId` when the file open on `conn` holds an id of another
    # shape than burl makes (`OutsideIds`). Asked of the rows: a file whose rows
    # are not what its tree records is refused before anything is adopted
    # (`RECORD_MISMATCH`), so the live tree's ids are these.
    def self.refuse_outside_ids!(conn : DB::Connection) : Nil
      Notes.outside_id_title(conn).try { |title| raise OutsideId.new(OutsideIds.sentence(title)) }
    end

    # What theirs claims, read off the copy's connection, `tconn`, against
    # home's rows on `conn`, before a byte is adopted: the lineage home
    # published, theirs' live root, the base discovered when there is no
    # lineage, and theirs' fork pin.
    #
    # **Lineage before adoption, and the order is the whole point.**
    #
    # `.stamped_base` asks the stamped half of this question again and
    # raises the same refusal, so as a *gate* that half is redundant. What
    # it is not redundant about is when it runs. The adoption copies
    # objects out of the source into this store, and until this check ran
    # first, a `.burl` that is a published copy of somebody *else's*
    # database would clear the `is_copy` gate, have its notes adopted, and
    # only then be refused for having no common root, leaving another
    # database's note text inside this one.
    #
    # It is collectable (nothing roots it, so `garbage_count` reports it
    # and `#gc!` frees it), which is what makes this hygiene rather than a
    # leak. But collectable is not gone: until somebody compacts, those
    # bytes are in the file and they travel with the next
    # `publish_copy_to` or export. **A refusal must not be a write.**
    #
    # #195 widened what counts as proof and did not move it: the discovery
    # here reads theirs' root hashes and nothing else (no note, no block,
    # no body), and it still runs before a byte is adopted.
    # `burl_merge_report` is the surface that depends on that, and
    # `import_spec.cr` asserts it by counting objects *and* grepping for
    # the stranger's text.
    #
    # ## Which lineage, out of everything theirs claims (#218, #219)
    #
    # `published_copies` carries two different facts under one primary
    # key: `is_copy = 0` is "I published this copy", `is_copy = 1` is "I
    # *am* this copy". A `.burl` copy is a `VACUUM INTO` of its source and
    # `Database.mark_as_copy` flips only the newly-minted id, so a copy
    # inherits every `is_copy = 1` row its source already carried. A
    # generation-2 copy therefore claims two lineages, its grandparent's
    # and its parent's, and **both claims are true**.
    #
    # The question is home's (*which of the lineages you claim did I
    # publish*), and the answer is the join: theirs' `is_copy = 1` rows
    # against **home's `is_copy = 0`** ones. Scoping that second half is
    # #219. A row home holds at `is_copy = 1` is the record of home being
    # somebody else's copy; it is not home's to drain against, and
    # resolving it here made a sibling's drain advance home's own
    # `fork:<copy_id>` pin and stamp `consumed_root` on home's own
    # copy-side row, severing home from the database that published *it*.
    #
    # The newest by home's `COALESCE(consumed_at, created_at)`, then by id,
    # is totality, not policy. At most one claim can ever match: a file's
    # `is_copy = 1` set is one id per generation of its own copy chain, so
    # two of them being ids *home* minted would put home on two branches at
    # once. It keys on home's clock because that is the clock beside the
    # state that becomes the base (`consumed_root || fork_root`, see
    # `.stamped_base`), the same reason `.discover_base` orders on home's
    # `created_at`. There is no ancestry to order by instead:
    # `merkle_roots` is a set of named trees with no parent links.
    #
    # ## Which *file*, once the lineage is settled (#224)
    #
    # The join answers a question about lineages. It does not answer the
    # one the stamped fast path rests on, which is about a **file**: is
    # this the copy home published, or merely a file that inherited that
    # copy's row? Every descendant of the copy carries the row, the
    # `fork:<copy_id>` pin, and after a drain the `consumed_root` home
    # wrote back, so **home cannot prove which file it published**. Two
    # byte-identical `.burl` files are the same file, and `cp` makes two of
    # them.
    #
    # What home *can* prove is which trees a file holds, and that is
    # enough, because the stamp only ever mattered as a claim about trees.
    # So the fast path keeps two gates, one per claim the stamp makes, and
    # failing either is not a refusal: it drops `copy_id` and the drain
    # becomes a discovery, the mechanism #195 built for a file home did
    # not stamp. A `cp` sibling has to keep draining (#195); what must stop
    # is what it does to home's bookkeeping on the way past.
    #
    # **Gate one: theirs must not be provably a descendant of the copy.**
    # Only a copy-out mints a `published_copies` row, and
    # `Database.mark_as_copy` flips exactly the newly-minted id to
    # `is_copy = 1`. So a file claiming to be the copy in a lineage home
    # holds no row for at all was written by a copy-out *downstream* of
    # home: a grandchild, not the child. Home's rows count whatever their
    # `is_copy`, since the real copy of a home that is itself somebody's
    # copy carries home's own `is_copy = 1` rows and must not trip this.
    # True is proof; false is not, since `cp` mints nothing.
    #
    # **Gate two: theirs must *name* the tree home recorded as this
    # lineage's base.** This is `.discover_base`'s test with a single
    # candidate, and sound for the same reason: a tree both files name is
    # a tree both files held. Since #218 a lineage is a *set* of files, so
    # a root one of them drained from is not a root the others ever held,
    # and using it as their base reads everything the first one
    # contributed as a theirs-side deletion and reverts it, silently. That
    # is #224. Named and not merely present in `objects`: a store holds a
    # root for every state it passed *through*.
    #
    # `unstamped` is a copy whose record this import rebuilt
    # (`import_rebuild.cr`): it claims no lineage and no fork vouches for
    # it, so its base is discovered or the import stops.
    private def self.file_claims(conn : DB::Connection, tconn : DB::Connection, unstamped : Bool = false) : Claims
      claims = Copies.own_claims(tconn)
      joined = claims.compact_map do |(id, root)|
        at = Copies.claimed_at(conn, id)
        at.nil? ? nil : { {at, id}, root }
      end
      chosen = joined.max_by?(&.[0])
      copy_id = chosen.try(&.[0][1])
      claimed = chosen.try(&.[1])

      rows = Merkle.new(tconn).named_rows
      theirs_root = rows.find { |row| row[0] == "live" }.try(&.[1]) ||
                    raise Refused.new("the source has no live merkle root to drain")

      if unstamped # rule:rebuildunstamped
        copy_id = nil
        claimed = nil
      elsif id = copy_id
        recorded = recorded_base(conn, id)
        descendant = claims.any? do |(claim, _)|
          !Copies.known?(conn, claim)
        end
        if recorded.nil? || descendant || rows.none? { |row| row[1] == recorded }
          copy_id = nil
          claimed = nil
        end
      end

      # No lineage home published, so the roots have to answer instead: a
      # copy of a stranger's database, a copy of a copy whose only claims
      # are lineages somebody else published, and bytes copied with `cp`
      # are all judged the same way, as is a file carrying a lineage home
      # *did* publish that cannot stand where home recorded it (#224).
      # Since #195 that is the general mechanism, not a last resort.
      #
      # A fork this copy did not make shares no named tree with it, so the
      # discovery refuses, and the fork's own base is tried instead
      # (`.vouched_base`). Like the discovery, it reads and adopts nothing.
      discovered = nil
      vouched = nil.as(Vouched?)
      unless copy_id
        begin
          discovered = discover_base(conn, theirs_root, rows.map { |(name, hash, at, _)| {name, hash, at} },
            theirs_unsettled: Import.unsettled_old_drains(tconn, "main", ""),
            # A pulled file is rebuilt from this notebook, imports rows and
            # all: they say nothing of what home had. Home's come as rows.
            theirs_results: Meetings.pulled_from(rows.map { |(name, hash, at, _)| {name, hash, at} }) ? [] of {String, String, String} : Drains.result_names(tconn)) # rule:theirsresults
        rescue ex : NoCommonRoot
          raise ex if unstamped
          pins = rows.to_h { |row| {row[0], row[1]} }
          vouched = vouched_base(conn, Merkle.new(tconn), theirs_root, claims, pins, ex) # rule:filevouch
          copy_id = vouched.copy_id
        end
      end
      pin = vouched.try(&.tree) || copy_id.try { |lineage| rows.find { |row| row[0] == "fork:#{lineage}" }.try(&.[1]) }

      # ADR-0055: an unreadable `skipped_attachments` record refuses the
      # drain here, before anything is adopted (burl-coordinator,
      # 2026-11-04).
      Import.recorded_skips(conn, "main", "")
      Import.recorded_skips(tconn, "main", "", theirs: true)
      Claims.new(copy_id, claimed, theirs_root, discovered, pin, !vouched.nil?)
    end

    # Everything the adoption would write, checked before it writes any of
    # it (#432). Raises `Refused`, naming the first thing wrong; nothing is
    # written either way. Returns the scope it checked, for `.adopt_file!`.
    #
    # **The scope is only the tree being drained** (plan 247,
    # FORKCLOSURE): the objects theirs' live root reaches
    # (`Merkle#closure`) that home lacks, not every object theirs holds. A
    # drain copies none of theirs' `merkle_roots` into home, so an object
    # only theirs' checkpoints, history or garbage reach would be
    # unreachable at home the moment it landed. Adopting the whole store
    # did exactly that: one phone drain after a compaction brought back
    # 911,521 edge rows, every one unreachable (measured on a copy of
    # burl.burl, 2026-11-27). The base is in home already, and a queued
    # conflict's theirs side is in this tree. On a drain the scope is what
    # the copy wrote since the two last met: 50 objects of 192,642 in plan
    # 1509's measurement.
    #
    # Adoption never overwrites a row home holds, so what lands is exactly
    # the objects home does not hold. Each one's hash must be the digest of
    # its body and edges, and its kind's parser must read it whole
    # (`Merkle.check_object!`). Every reader after this looks objects up
    # by hash and trusts what comes back, and `Merkle::Diff.between_roots`
    # decides the whole merge that way, so the key is checked here or
    # nowhere. Each edge one names must be an object one of the two files
    # holds. A list stored as a delta is resolved first
    # (`Merkle#resolved`), so the digest is over the list the object
    # hashes over, and a delta that breaks a writer's rule is refused as
    # damage before it is read.
    #
    # Edges under an object home holds are never compared with home's: two
    # files can store one hash in different forms, a full list in one and
    # a delta in the other (ADR-0063). Instead home never takes the
    # source's rows for an object home holds, which `.adopt_file!` makes
    # true under the write lock, and `.file_object` reads home's rows for
    # such an object.
    #
    # Then the tree being drained must name each note once
    # (`.refuse_file_twice_named!`).
    #
    # Public for the specs that drive the scope and the adoption apart
    # (`import_adoption_scope_spec.cr`, `import_delta_forms_spec.cr`).
    def self.validate_file_objects!(home : Merkle, store : Merkle, theirs_root : String) : Set(Bytes)
      scope = file_scope(home, store, theirs_root)
      scope.each do |hash|
        stored = store.stored(hash) || next
        stored.edges.each do |(seq, child)|
          next if store.holds?(child) || home.holds?(child)
          damaged!("object #{Merkle.hex(hash)} names #{Merkle.hex(child)} at edge #{seq}, " \
                   "which neither file holds")
        end
      end
      check_file_objects!(home, store)
      refuse_file_twice_named!(home, store, theirs_root)
      scope
    end

    # The objects of the copy's tree at `theirs_root` that home lacks:
    # what a drain adopts. **Empty at once when their root is one of
    # home's roots** (SENDINGEST, plan 411): a whole-file Send that
    # changed nothing used to walk the copy's whole tree here, 8-9 s on a
    # 331 MB copy, and again under the write lock in `.adopt_file!`.
    #
    # Why that is sound: everything reachable from home's roots
    # (`Merkle::REACHABLE_CTE`, which starts from `merkle_roots`) is held
    # with every object under it, because every path that deletes an
    # object deletes only unreachable ones -- `Merkle#gc!`,
    # `#squash_note!` and the migrations' `delete_doomed!` -- and
    # `EdgeLists.flatten!` rewrites a list only to children it already
    # reached. `reachable_closed_spec.cr` holds that after each of them.
    #
    # Why only a root, and not any object home holds: an object home
    # holds that nothing reaches need not have its children.
    # `#squash_note!` deletes a note's unreachable versions and leaves an
    # older version of its parent that still names one
    # (`reachable_closed_spec.cr`'s counterexample). A walk that stopped
    # there would merge a tree naming an object home lacks.
    #
    # Asked again under the lock by `.adopt_file!`, since a root can be
    # unpinned between the checks and the adoption.
    def self.file_scope(home : Merkle, store : Merkle, theirs_root : String) : Set(Bytes)
      return Set(Bytes).new if home.rooted?(Merkle.bin(theirs_root))
      store.closure(theirs_root).reject { |hash| home.holds?(hash) }.to_set
    end

    # Every object the copy holds and home lacks, one at a time in hash
    # order, its edges beside it in `seq` order, so memory holds one
    # object rather than the copy's whole store. A child's kind is home's
    # when home holds it: adoption keeps home's row, and the source's row
    # for that hash is never checked. A list stored as a delta starts with
    # its base row (`seq = -1`); its rows are not its list, so it is set
    # aside and checked after the stream, from its resolved list
    # (`.check_file_one!`).
    private def self.check_file_objects!(home : Merkle, store : Merkle) : Nil
      deltas = [] of Bytes
      store.each_stored do |object|
        next if home.holds?(object.hash)
        if object.edges.any? { |(seq, _)| seq == -1 }
          deltas << object.hash
          next
        end
        edges = [] of String
        kinds = [] of String?
        object.edges.each do |(seq, child)|
          unless seq == edges.size
            damaged!("object #{Merkle.hex(object.hash)}'s edges are numbered #{seq} where #{edges.size} belongs")
          end
          edges << Merkle.hex(child)
          kinds << (home.kind_of(child) || store.kind_of(child))
        end
        check_adopted!({Merkle.hex(object.hash), object.kind, object.size, object.body}, edges, kinds)
      end
      deltas.each { |hash| check_file_one!(home, store, hash) }
    end

    # One object the copy holds and home lacks, checked as
    # `.check_file_objects!` checks each: its list resolved from the copy,
    # each child's kind home's when home holds it.
    private def self.check_file_one!(home : Merkle, store : Merkle, hash : Bytes) : Nil
      object = store.stored(hash) || damaged!("its tree names #{Merkle.hex(hash)}, which neither file holds")
      list = begin
        store.resolved(hash)
      rescue ex : EdgeLists::Damaged
        damaged!(ex.message.to_s)
      end
      kinds = list.map { |child| home.kind_of(child) || store.kind_of(child) }
      check_adopted!({Merkle.hex(hash), object.kind, object.size, object.body}, list.map { |b| Merkle.hex(b) }, kinds)
    end

    # A copy's tree that names one note twice (at the top and under another
    # note, say) with every object valid on its own. burl's writer never
    # makes one; a damaged or forged upload can. Before this (plan 280,
    # lane-twicenamed) such a copy drained with no error and no conflict:
    # `Merkle::Diff` paired the first placement it met and dropped the
    # other, so which one survived was a property of the walk (measured on
    # 0bb3d6fe). Refused here, before adoption, naming the note by title
    # and stable id, since a copy's note ids are not home's.
    #
    # It walks the whole tree, because a note can be named twice by a new
    # object and a held one, reading each object as the drain will see it
    # after adoption: home's when home holds it, the copy's otherwise. Run
    # after the per-object checks, so every object it parses is either
    # checked or home's own. A home object that does not parse is named as
    # `Merkle#note_object` names it (`Merkle::UnreadableNote`), because
    # this walk meets it before `Merkle::Diff` does (burl-support's break
    # pass).
    private def self.refuse_file_twice_named!(home : Merkle, store : Merkle, theirs_root : String) : Nil
      body, edges = file_object(home, store, theirs_root)
      queue = Merkle.parse_root_object(body, edges).children
      seen = Set(String).new
      while hash = queue.pop?
        body, edges = file_object(home, store, hash)
        note = begin
          Merkle.parse_note(hash, body, edges)
        rescue ex : Merkle::Error
          raise home.unreadable_note(hash) || ex
        end
        unless seen.add?(note.stable_id)
          damaged!("its tree names note #{note.title.inspect} (#{note.stable_id}) twice")
        end
        queue.concat(note.children)
      end
    end

    # An object's body and list as the drain will see them after
    # adoption: home's when home holds it, since adoption keeps home's row,
    # and the copy's otherwise.
    private def self.file_object(home : Merkle, store : Merkle, hash : String) : {String, Array(String)}
      key = Merkle.bin(hash)
      {home, store}.each do |side|
        body = side.object(hash) || next
        list = begin
          side.resolved(key)
        rescue ex : EdgeLists::Damaged
          damaged!(ex.message.to_s)
        end
        return {body, list.map { |b| Merkle.hex(b) }}
      end
      damaged!("its tree names #{hash}, which neither file holds")
    end

    # Copies the scope into home in one `BEGIN IMMEDIATE`: every object's
    # row, then their edge rows, as the copy stored them, so
    # `object_edges.parent_hash`'s foreign key always has its target.
    # Content-addressed, so `OR IGNORE` is exact.
    #
    # **The scope is found again first, under the write lock.** It was
    # found before the checks, seconds earlier on a large store, and
    # nothing serializes a drain against another process's `Merkle#gc!` or
    # `#squash_note!` but SQLite's own lock. An object home held then,
    # unreachable, can be collected in between, and the copy's tree may
    # name it (a note edited back to old text). The scope has to see that
    # home no longer holds it, or the merged tree names an object home
    # lacks (burl-support2, read off source).
    #
    # **Every hash home holds now leaves the scope.** Home may have stored
    # one in the gap, and its form can differ from the copy's: a full list
    # at home, a delta in the copy (ADR-0063). Copying the copy's rows
    # beside home's would leave home's object reading as a broken delta.
    #
    # **And what the scope gained is checked here** (`checked` is the
    # scope `.validate_file_objects!` saw). Home held those objects during
    # the checks, so they were never checked, and home's collection removed
    # them since. They are checked the same way, inside the lock.
    def self.adopt_file!(conn : DB::Connection, home : Merkle, store : Merkle,
                         theirs_root : String, checked : Set(Bytes)) : Nil
      WriteTransaction.begin!(conn)
      begin
        scope = file_scope(home, store, theirs_root)
        scope.each { |hash| check_file_one!(home, store, hash) unless checked.includes?(hash) }
        objects = scope.compact_map { |hash| store.stored(hash) }
        objects.each { |object| home.adopt!(object) }
        objects.each { |object| home.adopt_edges!(object) }
        conn.exec "COMMIT"
      rescue ex
        begin
          conn.exec "ROLLBACK"
        rescue
        end
        raise ex
      end
    end
  end
end
