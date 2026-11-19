require "./identity"

module Burl
  module Identity
    # Linking your own machines (plan 411, SLICE ID1-LINK, note 1107):
    # each machine's root signs the other's fingerprint, saying "same
    # person". A link has two halves, each made on its own machine
    # whenever that machine likes. They travel in `cross_signatures` with
    # any copy, fork or drain, and the link is complete wherever both
    # halves meet in one file, whichever arrives first (Product guidance,
    # *Everyone else is offline*).
    #
    # **Trust comes from this machine's own half.** A half that arrives
    # names whoever signed it, and nothing more. This machine counts
    # another as linked only when this file also holds a half that this
    # machine's root signed over that machine's fingerprint, and no copy
    # can forge that half (1103's AC). So an arrived half with no home half
    # beside it grants nothing (1107's AC). Linked trust is computed here
    # on every read and never stored, in `senders` or anywhere else
    # (burl-coordinator, 2026-11-01).
    #
    # **Every half is checked when it is read.** Each identity table is
    # keyed on the whole statement, so junk rows can sit under the same
    # names as true ones. A half counts only if its signature verifies
    # against a key this file holds under the signer's fingerprint, and
    # `Identity.keys_for` checks that key against the fingerprint. A junk
    # half neither completes a link nor blocks one.
    module Link
      # The first field of what a half's signature covers. A cross-signature
      # can then never be read as an attribution, which starts with
      # "burl attribution v1", even though both use one SSHSIG namespace.
      TAG = "burl cross-signature v1"

      # Where this machine stands with another machine's root, read from
      # this file alone:
      # - `Linked`: both halves are here, and both verify.
      # - `Pending`: this machine signed its half, and the other machine's
      #   half has not reached this file yet (j2-identity-aliases mark 2).
      # - `Theirs`: only the other machine's half is here. It grants
      #   nothing until this machine signs its own half.
      # - `None`: neither half is here.
      enum State
        None
        Pending
        Theirs
        Linked
      end

      # A machine root in this file other than this machine's own: its
      # fingerprint, the name it gave itself, and where this machine
      # stands with it.
      record Machine, fingerprint : String, name : String, state : State

      # What one half signs: the signer's fingerprint and the fingerprint
      # it vouches for, as SSH wire strings, so neither can run into the
      # other.
      def self.statement(signer : String, signed : String) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG)
          w.string(signer)
          w.string(signed)
        end
      end

      # Whether this file holds a half by `signer` over `signed` that
      # verifies. Rows that do not verify are skipped, so a junk row under
      # the same two fingerprints changes nothing.
      def self.half?(db : DB::Database | DB::Connection, signer : String, signed : String) : Bool
        return false if signer == signed
        keys = Identity.keys_for(db, signer)
        return false if keys.empty?
        bytes = statement(signer, signed)
        db.query_all(<<-SQL, signer, signed, as: Bytes).any? { |sig| keys.any? { |key| Identity.verify?(key, bytes, sig) } }
          SELECT signature FROM cross_signatures
          WHERE signer_fingerprint = ? AND signed_fingerprint = ?
          SQL
      end

      def self.state(db : DB::Database | DB::Connection, home : String, other : String) : State
        return State::None if home == other
        mine = half?(db, home, other)
        theirs = half?(db, other, home)
        if mine && theirs
          State::Linked
        elsif mine
          State::Pending
        elsif theirs
          State::Theirs
        else
          State::None
        end
      end

      def self.linked?(db : DB::Database | DB::Connection, home : String, other : String) : Bool
        state(db, home, other).linked?
      end

      # Every machine root this file holds other than `home`, ordered by
      # name, then by fingerprint. Only keys that really have their
      # fingerprint are listed. When several rows give one key different
      # names, as a junk row can, the name that sorts first is shown, so
      # the answer does not depend on the order the rows arrived in.
      def self.machines(db : DB::Database | DB::Connection, home : String?) : Array(Machine)
        rows = db.query_all(<<-SQL, as: {String, Bytes, String})
          SELECT fingerprint, public_key, name FROM identity_keys
          WHERE kind = 'root' ORDER BY name, fingerprint
          SQL
        seen = Set(String).new
        machines = [] of Machine
        rows.each do |(fingerprint, key, name)|
          next if fingerprint == home || seen.includes?(fingerprint)
          next unless key.size == 32 && Identity.fingerprint(key) == fingerprint
          seen << fingerprint
          machines << Machine.new(fingerprint, name, home ? state(db, home, fingerprint) : State::None)
        end
        machines.sort_by { |m| {m.name, m.fingerprint} }
      end

      # Signs this machine's half of a link with `other`, through
      # ssh-agent, and writes it into `db` along with this machine's
      # public key, so any copy can verify it. The agent is asked before
      # the write transaction opens, because the statement depends on
      # nothing in the file and the write lock should not wait on a
      # passphrase prompt. Ed25519 signatures are deterministic, so
      # linking the same machine twice leaves one row.
      #
      # Refuses, writing nothing, when `other` is this machine's own key,
      # or when this file holds no key that really has `other`'s
      # fingerprint. The person confirmed `other` by comparing what the
      # file shows for that key, so a fingerprint with no key behind it
      # has not been confirmed. A refused signature raises `SignRefused`,
      # as a refused write does.
      def self.sign_half!(db : DB::Database, signer : Signer, other : String) : Nil
        home = signer.root
        raise ArgumentError.new("a machine cannot link itself") if other == home.fingerprint
        raise ArgumentError.new("this file holds no key for #{other}") if Identity.keys_for(db, other).empty?
        signature = signer.sign(statement(home.fingerprint, other))
        WriteTransaction.open(db) do |conn|
          Identity.record_root!(conn, home)
          conn.exec(<<-SQL, home.fingerprint, other, signature)
            INSERT OR IGNORE INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature)
            VALUES (?, ?, ?)
            SQL
        end
      end
    end
  end
end
