require "./identity"
require "./identity_device_signer"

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
      TAG = "burl cross-signature v2"

      # What a half signed before a link belonged to one notebook (plan
      # 1629, D12; ADR-0059): the two fingerprints and no notebook. Kept
      # for one reason, to *recognise* such a half (`.legacy_linked?`) so a
      # person is told to pair again; **nothing admits on it**, because a
      # v1 half is valid in every notebook that holds the row, which is
      # the hole this closes. A grandfather rule was rejected: the
      # migration cannot tell a row written here from one copied here, so
      # every copy made before it would keep the machine.
      TAG_V1 = "burl cross-signature v1"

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

      # What one half signs: the notebook it is for, the signer's
      # fingerprint and the fingerprint it vouches for, as SSH wire
      # strings, so none can run into another. The notebook is
      # `notebook_identity`'s id (ADR-0059), so a row copied into another
      # notebook is a signature over a statement that notebook never makes.
      def self.statement(notebook : String, signer : String, signed : String) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG)
          w.string(notebook)
          w.string(signer)
          w.string(signed)
        end
      end

      # The v1 statement. Nothing here signs it: it is read by `.legacy_linked?`,
      # and a client pairing with a home old enough to name no notebook signs it
      # (`Serve::Client.pair_request`, ADR-0059 section 5).
      def self.legacy_statement(signer : String, signed : String) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG_V1)
          w.string(signer)
          w.string(signed)
        end
      end

      # The id of the notebook `db` is, or nil for a file with none (a
      # file no build at 37 or later has opened). Read from the file on
      # every call: it is one row, and a copy of the file is the same
      # notebook only because it carries the same id.
      def self.notebook_of(db : DB::Database | DB::Connection) : String?
        db.query_one?("SELECT id FROM notebook_identity", as: String)
      end

      # Whether this file holds a half by `signer` over `signed`, for
      # **this notebook**, that verifies. Rows that do not verify are
      # skipped, so a junk row under the same two fingerprints changes
      # nothing, and so is a row signed for another notebook, or before
      # links named one (v1): a signature over another statement.
      #
      # **Remembered, because it is asked for every line a linked machine
      # wrote** (`yours?` → `linked?`), and a copy carrying many junk rows
      # under one pair would otherwise cost an Ed25519 verify per row per
      # line (burl-support2's L3 on the LINK break pass). Whether a
      # signature verifies depends on (notebook, signer, signed,
      # signature): `Identity.keys_for` answers only the key that hashes to
      # `signer`, so there is one key, and the statement names the
      # notebook. **The notebook is in every key of the memory, on purpose:**
      # one process can read many notebooks (a router serves several), and a
      # memory keyed without it would answer "good" for a row copied from
      # notebook A into B, which is the hole this closes. So each signature
      # is verified once per process per notebook, and a pair whose good
      # signature is known for this notebook is answered by one
      # primary-key lookup.
      def self.half?(db : DB::Database | DB::Connection, signer : String, signed : String) : Bool
        return false if signer == signed
        notebook = notebook_of(db) || return false
        if good = VERDICTS.good(notebook, signer, signed)
          return true if db.query_one?(<<-SQL, signer, signed, good, as: Int64)
            SELECT 1 FROM cross_signatures
            WHERE signer_fingerprint = ? AND signed_fingerprint = ? AND signature = ?
            SQL
        end
        keys = Identity.keys_for(db, signer)
        return false if keys.empty?
        bytes = statement(notebook, signer, signed)
        db.query_all(<<-SQL, signer, signed, as: Bytes).any? do |sig|
          SELECT signature FROM cross_signatures
          WHERE signer_fingerprint = ? AND signed_fingerprint = ?
          SQL
          VERDICTS.verdict(notebook, signer, signed, sig) { keys.any? { |key| Identity.verify?(key, bytes, sig) } }
        end
      end

      # Whether both halves of a link with `other` are here and verify as
      # **v1** halves, the kind signed before a link named a notebook.
      # Nothing admits on this: it says only that this machine was linked
      # before this version and must pair again (ADR-0059 section 4).
      def self.legacy_linked?(db : DB::Database | DB::Connection, home : String, other : String) : Bool
        return false if home == other
        legacy_half?(db, home, other) && legacy_half?(db, other, home)
      end

      private def self.legacy_half?(db : DB::Database | DB::Connection, signer : String, signed : String) : Bool
        keys = Identity.keys_for(db, signer)
        return false if keys.empty?
        bytes = legacy_statement(signer, signed)
        db.query_all(<<-SQL, signer, signed, as: Bytes).any? do |sig|
          SELECT signature FROM cross_signatures
          WHERE signer_fingerprint = ? AND signed_fingerprint = ?
          SQL
          keys.any? { |key| Identity.verify?(key, bytes, sig) }
        end
      end

      # The verdicts `half?` remembers. Bounded: past `CAP` it starts over,
      # which costs verifies again and never a wrong answer. Every key
      # names the notebook (see `.half?`).
      class Verdicts
        CAP = 100_000

        def initialize
          @verdicts = {} of {String, String, String, String} => Bool
          @good = {} of {String, String, String} => Bytes
          @computed = 0_i64
          @mutex = Mutex.new
        end

        def good(notebook : String, signer : String, signed : String) : Bytes?
          @mutex.synchronize { @good[{notebook, signer, signed}]? }
        end

        def verdict(notebook : String, signer : String, signed : String, signature : Bytes, & : -> Bool) : Bool
          key = {notebook, signer, signed, signature.hexstring}
          known = @mutex.synchronize { @verdicts[key]? }
          return known unless known.nil?
          valid = yield
          @mutex.synchronize { @computed += 1 }
          @mutex.synchronize do
            @verdicts.clear if @verdicts.size >= CAP
            @verdicts[key] = valid
            @good[{notebook, signer, signed}] = signature.dup if valid
          end
          valid
        end

        # How many signatures were actually verified, for the spec that
        # checks a second read verifies none.
        def computed : Int64
          @mutex.synchronize { @computed }
        end
      end

      VERDICTS = Verdicts.new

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
          machines << Machine.new(fingerprint, display_name(name), home ? state(db, home, fingerprint) : State::None)
        end
        machines.sort_by { |m| {m.name, m.fingerprint} }
      end

      # The longest name a machine shows, in characters.
      NAME_MAX = 64

      # A machine's name as it may be drawn. Names arrive unchecked, from
      # any copy this file drained (`Import.union_identity!` verifies
      # nothing), so a hostile one could be 64 KB long, which the picker's
      # truncation measures again every frame, or could hold a newline that
      # draws over the line below (burl-support2's M2 on the LINK break
      # pass). Cut to `NAME_MAX` before anything else, so nothing after
      # this ever touches the long string. Control, format and line or
      # paragraph separator characters become spaces, and so do bidi
      # overrides, which are format characters. An empty result reads
      # "(no name)". The name is never evidence of anything: the words are.
      def self.display_name(name : String) : String
        # `scrub` first: a name drained in from a copy can hold bytes that are
        # not UTF-8 (a STRICT TEXT column stores them), and the regex below
        # raises on those (burl-support2's re-break of 880abd5d).
        name = name.scrub
        cut = name.size > NAME_MAX ? name[0, NAME_MAX - 1] + "…" : name
        clean = cut.gsub(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/, " ").strip
        clean.empty? ? "(no name)" : clean
      end

      # Signs this machine's half of a link with `other` **for this
      # notebook** (its id is in the statement), through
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
      def self.sign_half!(db : DB::Database, signer : Signs, other : String) : Nil
        home = signer.root
        raise ArgumentError.new("a machine cannot link itself") if other == home.fingerprint
        raise ArgumentError.new("this file holds no key for #{other}") if Identity.keys_for(db, other).empty?
        notebook = notebook_of(db) || raise ArgumentError.new("this file has no notebook id, so a link cannot name it; open it with this version of burl first")
        signature = signer.sign(statement(notebook, home.fingerprint, other))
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
