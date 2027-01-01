require "./identity"
require "./meetings"
require "./joiners"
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
      # - `None`: neither half is here. It is also what every machine reads
      #   when this machine's own key was ended (`.revoked?`).
      # - `Revoked`: the other machine's key was ended (F4b, note 1862).
      #   Checked first, so no pair of halves can outvote it.
      enum State
        None
        Pending
        Theirs
        Linked
        Revoked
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

      # The first field of what a revocation signs, so it can never be read
      # as a half or an attribution (see `TAG`).
      TAG_REVOKE = "burl cross-revocation v1"

      # What a revocation signs: the notebook, the revoker's fingerprint and
      # the fingerprint of the key it ends, as SSH wire strings in that
      # order. The notebook is in it for the reason it is in a half.
      def self.revocation_statement(notebook : String, revoker : String, revoked : String) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG_REVOKE)
          w.string(notebook)
          w.string(revoker)
          w.string(revoked)
        end
      end

      # Remembered the way `VERDICTS` is, because `state` asks it once per
      # line a linked machine wrote.
      REVOCATION_VERDICTS = Verdicts.new

      # The machine that ended `fingerprint`'s key in this notebook, as its
      # fingerprint, or nil when no valid revocation of it is in this file.
      # A revocation counts when its signature verifies against a key this
      # file holds for its revoker **and the revoker holds a complete pair
      # with the key it ends**, both halves present and verifying. "Complete
      # pair" is read from the halves alone (`.half?` both ways), never from
      # `.linked?`: `.linked?` depends on revocations, so reading it here
      # would make the answer depend on which of two machines that ended
      # each other a reader met first, and nothing in a file says which was
      # first. With halves only, the set of counting revocations only grows
      # as rows arrive, in any order, and every copy holding the same rows
      # agrees. The earliest row by revoker fingerprint is named, so the
      # name does not depend on arrival order either.
      def self.ended_by(db : DB::Database | DB::Connection, fingerprint : String) : String?
        rows = db.query_all(<<-SQL, fingerprint, as: {String, Bytes})
          SELECT revoker_fingerprint, signature FROM key_revocations
          WHERE revoked_fingerprint = ? ORDER BY revoker_fingerprint
          SQL
        rows.each do |(revoker, signature)|
          return revoker if valid_revocation?(db, revoker, fingerprint, signature)
        end
        nil
      end

      # Whether one row of `key_revocations` counts: `.ended_by`'s test,
      # asked of a row on its own, so a drain's preview names the rows that
      # would end a key.
      def self.valid_revocation?(db : DB::Database | DB::Connection, revoker : String, revoked : String, signature : Bytes) : Bool
        return false if revoker == revoked
        notebook = notebook_of(db) || return false
        return false unless half?(db, revoker, revoked) && half?(db, revoked, revoker)
        keys = Identity.keys_for(db, revoker)
        return false if keys.empty?
        bytes = revocation_statement(notebook, revoker, revoked)
        REVOCATION_VERDICTS.verdict(notebook, revoker, revoked, signature) do
          keys.any? { |key| Identity.verify?(key, bytes, signature) }
        end
      end

      # Whether `fingerprint`'s key is ended in this notebook.
      def self.revoked?(db : DB::Database | DB::Connection, fingerprint : String) : Bool
        !ended_by(db, fingerprint).nil?
      end

      def self.state(db : DB::Database | DB::Connection, home : String, other : String) : State
        return State::None if home == other
        # This machine's own key ended: nobody is linked with it, whatever
        # halves are here. Lines it wrote itself still read as its own
        # (`Attribution.yours?` has that arm before it asks about links).
        return State::None if revoked?(db, home)
        return State::Revoked if revoked?(db, other)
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
      # any copy this file drained (`Identity::Rows.union!` verifies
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
        clean = Joiners.tidy(cut).gsub(/(?![\x{200C}\x{200D}])[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/, " ").strip
        clean.empty? ? "(no name)" : clean
      end

      # The characters that read as a quote mark, the straight one among
      # them: guillemets, the curly and low ones, double primes, the
      # ornament and CJK ones, and the fullwidth one.
      QUOTE_MARKS = Set{'"', '\u00AB', '\u00BB', '\u02BA', '\u02EE', '\u05F4', '\u2018', '\u2019', '\u201A', '\u201B',
                        '\u201C', '\u201D', '\u201E', '\u201F', '\u2033', '\u2036', '\u2039', '\u203A', '\u275D',
                        '\u275E', '\u2E42', '\u301D', '\u301E', '\u301F', '\uFF02'}

      # A name as it stands inside quotes in a sentence: `.display_name`'s
      # form between two straight quotes, with every quote mark inside it
      # drawn as ' and every space other than the plain one, and every
      # private-use character, which a font may draw as anything, drawn as a
      # plain space. A name is its holder's own choice, so the quotes say
      # where it starts and ends, and nothing in the name can end them. A
      # name with none of these characters is drawn as it is.
      def self.quoted_name(name : String) : String
        shown = display_name(name).gsub do |char|
          if QUOTE_MARKS.includes?(char)
            '\''
          else
            char.whitespace? || private_use?(char) ? ' ' : char
          end
        end
        %("#{shown}")
      end

      private def self.private_use?(char : Char) : Bool
        (0xE000..0xF8FF).includes?(char.ord) || char.ord >= 0xF0000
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
        [home.fingerprint, other].each do |fingerprint|
          if by = ended_by(db, fingerprint)
            raise ArgumentError.new("#{ended_name(db, fingerprint)}'s key was ended by #{ended_name(db, by)}, so it cannot link. Set up a new key for this file.")
          end
        end
        notebook = notebook_of(db) || raise ArgumentError.new("this file has no notebook id, so a link cannot name it; open it with this version of burl first")
        signature = signer.sign(statement(notebook, home.fingerprint, other))
        WriteTransaction.open(db) do |conn|
          Identity.record_root!(conn, home)
          store_half!(conn, home.fingerprint, other, signature)
        end
      end

      # The name this file shows for a machine's key, for a sentence.
      private def self.ended_name(db : DB::Database, fingerprint : String) : String
        display_name(Identity.root_name(db, fingerprint) || fingerprint)
      end

      # Ends `revoked`'s key in this notebook: signs a revocation through
      # `signer` (ssh-agent, or the key file) and writes it with this
      # machine's public key. Refuses, writing nothing, when `revoked` is
      # this machine's own key, when the file holds no key for it, or when
      # this machine and `revoked` do not hold a complete pair (both halves,
      # verifying): a revoker without one would not count when read, and a
      # row that counts for nothing is not worth a write. The agent is asked
      # before the write transaction opens, as `.sign_half!` does. Ed25519 is
      # deterministic, so ending the same key twice leaves one row.
      def self.revoke_key!(db : DB::Database, signer : Signs, revoked : String) : Nil
        home = signer.root
        raise ArgumentError.new("a machine cannot end its own key here") if revoked == home.fingerprint
        raise ArgumentError.new("this file holds no key for #{revoked}") if Identity.keys_for(db, revoked).empty?
        unless half?(db, home.fingerprint, revoked) && half?(db, revoked, home.fingerprint)
          raise ArgumentError.new("#{ended_name(db, revoked)} is not a complete link with this machine, so its key cannot be ended from here")
        end
        notebook = notebook_of(db) || raise ArgumentError.new("this file has no notebook id, so a revocation cannot name it; open it with this version of burl first")
        signature = signer.sign(revocation_statement(notebook, home.fingerprint, revoked))
        WriteTransaction.open(db) do |conn|
          Identity.record_root!(conn, home)
          store_revocation!(conn, home.fingerprint, revoked, signature)
        end
      end

      # Writes `signer`'s half over `signed`, as signed elsewhere: this
      # machine's (`.sign_half!`), or one a pairing brought (the server's
      # accept, the client's record). Checks nothing. A half already here
      # is one row. Answers the rows written.
      def self.store_half!(conn : DB::Connection, signer : String, signed : String, signature : Bytes) : Int64
        conn.exec(<<-SQL, signer, signed, signature).rows_affected
          INSERT OR IGNORE INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature)
          VALUES (?, ?, ?)
          SQL
      end

      # Writes `revoker`'s revocation of `revoked`, as signed elsewhere
      # (`.revoke_key!`, or the server's revoke), and drops what this file
      # kept of its syncs with `revoked` (`Meetings`). Checks nothing. Answers
      # the rows written.
      def self.store_revocation!(conn : DB::Connection, revoker : String, revoked : String, signature : Bytes) : Int64
        Meetings.forget!(conn, revoked) # rule:endedmeetings
        conn.exec(<<-SQL, revoker, revoked, signature).rows_affected
          INSERT OR IGNORE INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature)
          VALUES (?, ?, ?)
          SQL
      end

      # The name a root key under `fingerprint` is held by, the first by
      # name, verified or not: a drain's preview names a half's signer by
      # it (`Import.identity_links`).
      def self.root_name_held(db : DB::Database | DB::Connection, fingerprint : String) : String?
        db.query_one?("SELECT name FROM identity_keys WHERE fingerprint = ? AND kind = 'root' ORDER BY name LIMIT 1",
          fingerprint, as: String)
      end

      # Whether a half by `signer` over `signed` is held, verified or not:
      # a drain's preview asks it of the reciprocal half.
      def self.half_held?(db : DB::Database | DB::Connection, signer : String, signed : String) : Bool
        !db.query_one?(
          "SELECT 1 FROM cross_signatures WHERE signer_fingerprint = ? AND signed_fingerprint = ? LIMIT 1",
          signer, signed, as: Int64).nil?
      end
    end
  end
end
