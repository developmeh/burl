require "./identity"
require "./identity_link"
require "./copies"
require "./attribution"

module Burl
  module Identity
    # A copy's root, signed by the machine that holds it (plan 411, SLICE
    # ID1-SENDER, note 1108), so a drain can name the copy's sender by that
    # machine's key rather than the copy's lineage token. The only module
    # that reads or writes `root_signatures`.
    #
    # The machine signs its live root best-effort, off the frame thread,
    # once the copy has been idle a few seconds after a save, at close, and
    # before a network send home (burl-coordinator, 2026-12-08: never on
    # every save, for the agent-write budgets). A refused or silent agent
    # leaves that root unsigned, and the copy comes home under its lineage
    # token, as every copy did before.
    module RootSign
      TAG = "burl root signature v1"

      # What a root signature covers: the tag, the notebook (ADR-0059's id,
      # so a row copied into another notebook signs nothing there), and the
      # root, as SSH wire strings.
      def self.statement(notebook : String, root : String) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG)
          w.string(notebook)
          w.string(root)
        end
      end

      # Signs `db`'s live root with this machine's root key, when `db` is a
      # copy, identity is on for it, and the root is not already signed by
      # that key. True when it wrote a signature; false, and nothing
      # written, otherwise, a refused signature included.
      def self.sign_live!(db : Database) : Bool
        # Read, then sign with no connection and no lock held: the agent's
        # round trip must not hold the write lock, then write in one window.
        store = Attribution.identity || return false
        return false unless Copies.own_copy_id(db.db)
        notebook = Link.notebook_of(db.db) || return false
        file = db.db.using_connection { |conn| Attribution.file_of(conn) }
        root = store.for_file(file) || return false
        live = db.merkle.root_hash
        return false if signed_by?(db.db, live, root.fingerprint)
        signature = begin
          store.signer(root).sign(statement(notebook, live))
        rescue SignRefused
          return false
        end
        WriteTransaction.open(db.db) do |tx|
          Identity.record_root!(tx, root)
          insert!(tx, live, root.fingerprint, signature)
        end
        true
      end

      # The fingerprint of a machine root whose signature over `root` holds
      # in `sigs`, checked against `keys` (the copy's own rows, as a drain
      # reads them), or nil. Each signature is checked when it is read: a
      # row is only a claim until its key, held under its fingerprint,
      # verifies it.
      def self.verified_signer(sigs : Array({Bytes, String, Bytes}), keys : Array({String, Bytes, String}),
                               notebook : String, root : String) : String?
        wanted = Merkle.bin(root)
        sigs.each do |(hash, fingerprint, signature)|
          next unless hash == wanted
          keys.each do |(key_fp, public_key, kind)|
            next unless key_fp == fingerprint && kind == "root" && Identity.fingerprint(public_key) == fingerprint
            return fingerprint if Identity.verify?(public_key, statement(notebook, root), signature)
          end
        end
        nil
      end

      # The verified signer of `root` among this file's own rows, or nil.
      def self.signer_of(session : DB::Database | DB::Connection, root : String) : String?
        notebook = Link.notebook_of(session) || return nil
        sigs = session.query_all("SELECT root_hash, key_fingerprint, signature FROM root_signatures WHERE root_hash = ?",
          Merkle.bin(root), as: {Bytes, String, Bytes})
        return nil if sigs.empty?
        keys = session.query_all("SELECT fingerprint, public_key, kind FROM identity_keys", as: {String, Bytes, String})
        verified_signer(sigs, keys, notebook, root)
      end

      # The name machine root `fingerprint` gave itself ("pauls-mbp"), from
      # this file's keys, or nil when it holds none under that fingerprint.
      def self.machine_name(session : DB::Database | DB::Connection, fingerprint : String) : String?
        session.query_one?("SELECT name FROM identity_keys WHERE fingerprint = ? AND kind = 'root' ORDER BY rowid LIMIT 1",
          fingerprint, as: String)
      end

      # The name a machine gave its root key, read from a source's carried
      # rows rather than this file: a drain names its sender before those
      # rows are unioned into home (`Import.shortcut_origin`). Nil when the
      # rows hold no root key with that fingerprint.
      def self.name_in_rows(rows : Hash(String, {Array(String), Array(Array(DB::Any))}), fingerprint : String) : String?
        cols, key_rows = rows["identity_keys"]? || return nil
        kf, kn, kk = cols.index("fingerprint"), cols.index("name"), cols.index("kind")
        return nil unless kf && kn && kk
        key_rows.each do |r|
          name = r[kn]
          return name if r[kf] == fingerprint && r[kk] == "root" && name.is_a?(String)
        end
        nil
      end

      # Records a signature this file has checked, keyed as the table is.
      def self.insert!(conn : DB::Connection, root : String, fingerprint : String, signature : Bytes) : Nil
        conn.exec "INSERT OR IGNORE INTO root_signatures (root_hash, key_fingerprint, signature) VALUES (?, ?, ?)",
          Merkle.bin(root), fingerprint, signature
      end

      private def self.signed_by?(session : DB::Database | DB::Connection, root : String, fingerprint : String) : Bool
        !session.query_one?("SELECT 1 FROM root_signatures WHERE root_hash = ? AND key_fingerprint = ?",
          Merkle.bin(root), fingerprint, as: Int64).nil?
      end
    end
  end
end

module Burl
  module Identity
    module RootSign
      # The verified signer of a drain's incoming root among the copy's own
      # rows (`Import::Source#identity`), with the signature that held, or
      # nil when none does.
      def self.from_rows(rows : Hash(String, {Array(String), Array(Array(DB::Any))}), notebook : String,
                         root : String) : {String, Bytes}?
        sig_cols, sig_rows = rows["root_signatures"]? || return nil
        key_cols, key_rows = rows["identity_keys"]? || return nil
        h, f, s = sig_cols.index("root_hash"), sig_cols.index("key_fingerprint"), sig_cols.index("signature")
        kf, kp, kk = key_cols.index("fingerprint"), key_cols.index("public_key"), key_cols.index("kind")
        return nil unless h && f && s && kf && kp && kk
        sigs = sig_rows.compact_map do |r|
          hash, fp, sig = r[h], r[f], r[s]
          {hash, fp, sig} if hash.is_a?(Bytes) && fp.is_a?(String) && sig.is_a?(Bytes)
        end
        keys = key_rows.compact_map do |r|
          fp, pk, kind = r[kf], r[kp], r[kk]
          {fp, pk, kind} if fp.is_a?(String) && pk.is_a?(Bytes) && kind.is_a?(String)
        end
        signer = verified_signer(sigs, keys, notebook, root) || return nil
        wanted = Merkle.bin(root)
        sigs.each do |(hash, fp, sig)|
          return {signer, sig} if hash == wanted && fp == signer &&
                                  keys.any? { |(kfp, pk, _)| kfp == fp && Identity.verify?(pk, statement(notebook, root), sig) }
        end
        nil
      end
    end
  end
end
