require "./identity"
require "./identity_link"
require "./identity_alias"
require "./write_transaction"

module Burl
  module Identity
    # Dropping the identity rows that verify against nothing (REVIEW 1989,
    # I1, as Paul ruled on review 2000 item 1: *"Prune at compaction: drop
    # keys, signatures, revocations and certificates that verify against
    # nothing."*). `Database#compact!` runs it beside its other prunes.
    #
    # **Why there is anything to drop.** A drain copies every identity row
    # home lacks without checking it (`Import.union_identity!`), and each
    # table's primary key is the whole statement, so a device you admitted
    # could pad home with any number of junk rows. Every reader already
    # skips them (`Identity.keys_for`, `Link.half?`, `Link.ended_by`,
    # `Alias.certified_roots`), so they change no answer; they cost disk,
    # and a signature check each time they are read.
    #
    # **What counts as verifying against nothing**, table by table, which is
    # exactly the test the readers apply:
    # - `identity_keys`: the key does not hash to its fingerprint.
    # - `cross_signatures`: the signature verifies against no key this file
    #   holds for the signer, over this notebook's statement or the v1
    #   statement (`Link.legacy_linked?` still reads v1 halves, to tell a
    #   person to pair again). A half signed for another notebook goes too:
    #   no reader of this notebook can count it.
    # - `key_revocations`: the signature verifies against no key for the
    #   revoker, over this notebook's revocation statement. Whether the
    #   revoker holds a complete pair is **not** asked: a pair can arrive
    #   later, and the row counts from then (`Link.ended_by`).
    # - `alias_certificates`: no key for the root and no key for the alias
    #   verify the signature together.
    #
    # `line_attributions` and `attribution_writes` are never touched. Honest
    # use fills them (52,352 and 9,678 rows in burl.burl on 2026-11-30), and
    # whether an attribution verifies is the reader's question to answer.
    #
    # **A file with no notebook id keeps every half and revocation**, since
    # neither can be checked there; its keys are still checked, because a
    # key's test needs only the key.
    #
    # **Checked with no write lock held, deleted under one.** The signature
    # checks are the slow part and run on the pool, so another writer never
    # waits on them. A half's, revocation's or certificate's verdict depends
    # only on the row, the notebook id and the keys in the file, so each
    # batch of those deletes first checks, inside its write transaction,
    # that the notebook id is the same and that `identity_keys` has the same
    # row count and highest rowid as when the plan read it, and deletes
    # nothing if not: a drain that brought a signer's key in between would
    # otherwise lose the half it was bringing it for. The next compaction
    # prunes what this one left. Only a prune deletes from `identity_keys`,
    # and the junk keys are deleted last, so until then an added key always
    # changes the count. A junk key's verdict depends on nothing else, so
    # those deletes need no check.
    #
    # The check is two aggregates rather than the set of valid keys,
    # because re-hashing every key per batch was quadratic: with 100,000
    # junk keys it took 108 s to delete them (measured 2026-11-30 on a copy
    # of burl.burl).
    module Prune
      # The rows found to verify against nothing, each as its whole primary
      # key, and the shape of `identity_keys` they were judged against.
      record Plan,
        notebook : String?,
        key_rows : {Int64, Int64},
        keys : Array({String, Bytes, String, String}),
        halves : Array({String, String, Bytes}),
        revocations : Array({String, String, Bytes}),
        certificates : Array({String, String, String, Bytes}) do
        def empty? : Bool
          keys.empty? && halves.empty? && revocations.empty? && certificates.empty?
        end
      end

      # Rows deleted per write transaction, so a large prune never holds the
      # write lock for long at a stretch.
      BATCH = 500

      # Checks every row and deletes the junk; the number of rows deleted.
      def self.run!(db : DB::Database) : Int64
        plan = plan(db)
        plan.empty? ? 0_i64 : apply!(db, plan)
      end

      # Every row that verifies against nothing, read and checked without a
      # write lock.
      def self.plan(db : DB::Database | DB::Connection) : Plan
        # The shape first: a key added after it changes it, so `.apply!`
        # deletes nothing that key might have verified.
        shape = key_shape(db)
        notebook = Link.notebook_of(db)
        by_fingerprint = Hash(String, Array(Bytes)).new { |h, k| h[k] = [] of Bytes }
        keys = [] of {String, Bytes, String, String}
        db.query_all("SELECT fingerprint, public_key, name, kind FROM identity_keys",
          as: {String, Bytes, String, String}).each do |row|
          if key_valid?(row[0], row[1])
            by_fingerprint[row[0]] << row[1] unless by_fingerprint[row[0]].includes?(row[1])
          else
            keys << row
          end
        end

        halves = [] of {String, String, Bytes}
        revocations = [] of {String, String, Bytes}
        if notebook
          db.query_all("SELECT signer_fingerprint, signed_fingerprint, signature FROM cross_signatures",
            as: {String, String, Bytes}).each do |(signer, signed, signature)|
            signer_keys = by_fingerprint.fetch(signer) { [] of Bytes }
            statements = {Link.statement(notebook, signer, signed), Link.legacy_statement(signer, signed)}
            next if signer_keys.any? { |key| statements.any? { |s| Identity.verify?(key, s, signature) } }
            halves << {signer, signed, signature}
          end
          db.query_all("SELECT revoker_fingerprint, revoked_fingerprint, signature FROM key_revocations",
            as: {String, String, Bytes}).each do |(revoker, revoked, signature)|
            statement = Link.revocation_statement(notebook, revoker, revoked)
            next if by_fingerprint.fetch(revoker) { [] of Bytes }.any? { |key| Identity.verify?(key, statement, signature) }
            revocations << {revoker, revoked, signature}
          end
        end

        certificates = db.query_all("SELECT alias_fingerprint, root_fingerprint, alias_name, signature FROM alias_certificates",
          as: {String, String, String, Bytes}).reject do |(alias_fp, root_fp, name, signature)|
          roots = by_fingerprint.fetch(root_fp) { [] of Bytes }
          by_fingerprint.fetch(alias_fp) { [] of Bytes }.any? do |alias_key|
            statement = Alias.statement(root_fp, alias_key, name)
            roots.any? { |root_key| Identity.verify?(root_key, statement, signature) }
          end
        end

        Plan.new(notebook, shape, keys, halves, revocations, certificates)
      end

      # Deletes what `plan` found, in batches. Halves, revocations and
      # certificates go first, each batch only while the notebook id and
      # `identity_keys`' shape are what the plan judged against; junk keys
      # go last, unchecked. The number of rows deleted.
      def self.apply!(db : DB::Database, plan : Plan) : Int64
        checked = [] of {String, Array(DB::Any)}
        plan.halves.each do |(signer, signed, signature)|
          checked << {"DELETE FROM cross_signatures WHERE signer_fingerprint = ? AND signed_fingerprint = ? AND signature = ?", [signer, signed, signature] of DB::Any}
        end
        plan.revocations.each do |(revoker, revoked, signature)|
          checked << {"DELETE FROM key_revocations WHERE revoker_fingerprint = ? AND revoked_fingerprint = ? AND signature = ?", [revoker, revoked, signature] of DB::Any}
        end
        plan.certificates.each do |(alias_fp, root_fp, name, signature)|
          checked << {"DELETE FROM alias_certificates WHERE alias_fingerprint = ? AND root_fingerprint = ? AND alias_name = ? AND signature = ?", [alias_fp, root_fp, name, signature] of DB::Any}
        end
        deleted = 0_i64
        checked.each_slice(BATCH) do |batch|
          stale = false
          WriteTransaction.open(db) do |conn|
            if Link.notebook_of(conn) != plan.notebook || key_shape(conn) != plan.key_rows
              stale = true
            else
              batch.each { |(sql, args)| deleted += conn.exec(sql, args: args).rows_affected }
            end
          end
          return deleted if stale
        end
        plan.keys.each_slice(BATCH) do |batch|
          WriteTransaction.open(db) do |conn|
            batch.each do |(fp, key, name, kind)|
              deleted += conn.exec("DELETE FROM identity_keys WHERE fingerprint = ? AND public_key = ? AND name = ? AND kind = ?",
                fp, key, name, kind).rows_affected
            end
          end
        end
        deleted
      end

      # `identity_keys`' row count and highest rowid: changed by any key a
      # drain adds, which is what `.apply!` asks.
      private def self.key_shape(db : DB::Database | DB::Connection) : {Int64, Int64}
        db.query_one("SELECT count(*), coalesce(max(rowid), 0) FROM identity_keys", as: {Int64, Int64})
      end

      private def self.key_valid?(fingerprint : String, key : Bytes) : Bool
        key.size == 32 && Identity.fingerprint(key) == fingerprint
      end
    end
  end
end
