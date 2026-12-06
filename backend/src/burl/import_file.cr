require "./import"
require "./import_attachments"
require "./merkle_stored"

module Burl
  # The file drain, reading the copy through its own `Database` (plan 2184
  # STORE-1). Until STORE-1 a drain attached the copy's scratch to home as
  # `theirs` and read its tables by name from home's connection, so every
  # change to the notebook format was a change to those reads too. Now the
  # scratch is opened as a notebook of its own, which migrates it to this
  # build's format, and read with the same code that reads home: its own
  # rows through the readers `.source_rows` shares with the old drain, and
  # its objects through `Merkle`'s store verbs (`merkle_stored.cr`). What
  # comes out is the same `Source`, and everything after it is `.drain!`,
  # as for a drain from objects.
  #
  # Every check the old drain made is made here, in its order and with its
  # sentences: the file's own (`.source_checks!`), the lineage
  # (`.file_claims`, `.source_claims`'s gates), the ordinals, and the
  # objects home lacks (`.validate_file_objects!`, `.validate_adoption!`'s
  # four). `drain_by_verbs_spec.cr` drains every example both ways.
  module Import
    # The drain that attaches the copy, kept until STORE-1b with no
    # production caller, for `drain_by_verbs_spec.cr` to drain beside the
    # one that replaced it.
    module Attached
      def self.apply!(db : Database, source_path : String,
                      device : String = DeviceId.current, origin : String? = nil,
                      from_network : Bool = false) : Result
        Import.apply!(db, source_path, device, origin, from_network, attached: true)
      end

      def self.report(home : Database, source_path : String,
                      device : String = DeviceId.current) : Report
        Import.report(home, source_path, device, attached: true)
      end
    end

    # `.prepare` for a copy read through its own `Database`: the copy taken
    # at rest, judged as a file, opened, its lineage proven, its objects
    # checked and adopted, its rows read. The open copy travels in the
    # result, for the drain's attachment bytes (`TheirsStore`), and
    # `.release` closes it.
    private def self.prepare_file(db : Database, source_path : String, from_network : Bool = false) : Prepared
      scratch = PrivateTemp.create("burl-import", ".burl")
      theirs = nil.as(Database?)
      begin
        copy_source_at_rest(source_path, scratch)
        source_checks!(scratch, from_network)
        # Read-only, as attaching it was: `.source_checks!`'s open has
        # migrated it already, and nothing here may change it after. A
        # writing open would not leave it as that open did: one finding no
        # live root writes one, where the sweep had dropped it
        # (`import_validation_spec.cr`, the block relabelled as settings).
        opened = Database.open_reader(scratch, read_only: true)
        theirs = opened
        source = read_file(db, opened)
        base =
          if copy_id = source.copy_id
            stamped_base(db, source_path, source, copy_id)
          else
            source.discovered_base.not_nil!
          end
        # One sentence for both branches, as `.prepare` says it (#453).
        detail = source.theirs_root == base ? "import successful, no changes" : nil
        Prepared.new(source, base, detail, scratch, TheirsStore.new(opened), theirs: opened)
      rescue ex
        theirs.try(&.close)
        discard_scratch(scratch)
        raise ex
      end
    end

    # `.read_source`, over two connections: home's and the copy's own.
    private def self.read_file(db : Database, theirs : Database) : Source
      db.db.using_connection do |conn|
        theirs.db.using_connection do |tconn|
          claims = file_claims(conn, tconn)
          refuse_bad_ordinals!(tconn, "main") # rule:fileordinals

          # `WriteTransaction.open`'s refusals, before the first write on
          # home's connection, as `.read_source` asks them (plan 285,
          # UNKNOWNSCHEMA).
          WriteTransaction.refuse_unwritable!(db.db)
          home = Merkle.new(conn)
          store = Merkle.new(tconn)
          checked = validate_file_objects!(home, store, claims.theirs_root)
          adopt_file!(conn, home, store, claims.theirs_root, checked)

          source_rows(tconn, claims, "main", conn)
        end
      end
    end

    # `.source_claims` with theirs' rows read off the copy's connection,
    # `tconn`, and home's off `conn`. Its comments carry the argument for
    # each gate; this asks the same questions in the same order.
    private def self.file_claims(conn : DB::Connection, tconn : DB::Connection) : Claims
      # The lineage: theirs' `is_copy = 1` claims joined against home's
      # `is_copy = 0` rows, newest by home's clock, then by id (#218,
      # #219).
      claims = tconn.query_all("SELECT copy_id, fork_root FROM published_copies WHERE is_copy = 1",
        as: {String, Bytes})
      joined = claims.compact_map do |(id, root)|
        at = conn.query_one?(<<-SQL, id, as: String?)
          SELECT COALESCE(consumed_at, created_at) FROM main.published_copies
          WHERE copy_id = ? AND is_copy = 0
          SQL
        at.nil? ? nil : { {at, id}, Merkle.hex(root) }
      end
      chosen = joined.max_by?(&.[0])
      copy_id = chosen.try(&.[0][1])
      claimed = chosen.try(&.[1])

      rows = Merkle.new(tconn).named_rows
      theirs_root = rows.find { |row| row[0] == "live" }.try(&.[1]) ||
                    raise Refused.new("the source has no live merkle root to drain")

      # The two gates on a stamp (#224): theirs is not provably a
      # descendant of the copy, and names the tree home recorded as this
      # lineage's base.
      if id = copy_id
        recorded = recorded_base(conn, id)
        descendant = claims.any? do |(claim, _)|
          conn.query_one?("SELECT 1 FROM main.published_copies WHERE copy_id = ?", claim, as: Int64).nil?
        end
        if recorded.nil? || descendant || rows.none? { |row| row[1] == recorded }
          copy_id = nil
          claimed = nil
        end
      end

      discovered = copy_id ? nil : discover_base(conn, theirs_root, rows.map { |(name, hash, at, _)| {name, hash, at} })
      pin = copy_id.try { |lineage| rows.find { |row| row[0] == "fork:#{lineage}" }.try(&.[1]) }

      # ADR-0055: an unreadable `skipped_attachments` record refuses here,
      # before anything is adopted.
      Import.recorded_skips(conn, "main", "")
      Import.recorded_skips(tconn, "main", "", theirs: true)
      Claims.new(copy_id, claimed, theirs_root, discovered, pin)
    end

    # `.validate_adoption!`'s four checks over the copy's store and home's:
    # the scope (theirs' live tree minus what home holds), every edge of a
    # scoped object naming an object one of the two holds, every object
    # the copy holds and home lacks well formed, and no note named twice.
    # Returns the scope it checked, for `.adopt_file!`.
    private def self.validate_file_objects!(home : Merkle, store : Merkle, theirs_root : String) : Set(Bytes)
      scope = store.closure(theirs_root).reject { |hash| home.holds?(hash) }.to_set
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

    # `.check_new_objects!`: every object the copy holds and home lacks,
    # in hash order, its edges numbered from 0 and each child's kind
    # home's when home holds it. A delta is checked after the stream, from
    # its resolved list.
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

    # `.check_one!` for the copy's store.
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

    # `.refuse_twice_named_notes!`, reading each object as the drain will
    # see it after adoption: home's when home holds it, the copy's
    # otherwise.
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

    # `.source_object` for two stores.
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

    # `.adopt!` for two stores: in one `BEGIN IMMEDIATE` on home's
    # connection, the scope found again under the write lock, less what
    # home holds now, what is new to it checked, then every object's row
    # and after them their edge rows, as the copy stored them.
    private def self.adopt_file!(conn : DB::Connection, home : Merkle, store : Merkle,
                                 theirs_root : String, checked : Set(Bytes)) : Nil
      conn.exec "BEGIN IMMEDIATE"
      begin
        scope = store.closure(theirs_root).reject { |hash| home.holds?(hash) }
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
