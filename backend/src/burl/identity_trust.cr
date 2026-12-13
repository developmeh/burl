require "base64"
require "./identity"
require "./identity_alias"
require "./identity_link"
require "./identity_words"
require "./write_transaction"

module Burl
  module Identity
    # Trusting another person's key (plan 411, REVIEW 2187, slice
    # TRUST-RECORDS). A trust record is one machine's signed statement, in
    # one notebook, of how far it trusts one key: `verified` (their writes
    # show as theirs), `trusted` (their guidance edits count and their
    # shaders run, both read by later slices), or `none` to take either
    # back. For one of your own agent aliases the levels are `guidance` and
    # `none`, the per-alias box of REVIEW 2187 item 2, which GUIDE-SIGN reads.
    #
    # Paul's rulings, applied here:
    # - Kept in the notebook, so it follows your linked machines (item 1).
    # - Only a machine's own key signs one; an agent's `--as` key is never
    #   offered, so no agent can trust anyone.
    # - Records signed by a machine whose key is later ended stop counting
    #   (item 3), and a key that is ended cannot be trusted at all.
    # - Trust reaches the aliases a trusted key certified, never its linked
    #   siblings (note 639, Q4 and Q6): a level is read for one exact key.
    #
    # **Latest wins, by a count, never a clock.** Each record carries a
    # `counter` one above the highest that counts for its subject in this
    # file when it is written. Of the records that count, the highest counter
    # wins; on a tie, the lower level. So a removal on one machine and a
    # raise on another while apart settle the same way in every copy that
    # holds both rows, whichever arrived first.
    module Trust
      # The first field of what a record signs, so it can never be read as
      # a half, a revocation or an attribution.
      TAG = "burl trust v1"

      PERSON_LEVELS = {"none", "verified", "trusted"}
      ALIAS_LEVELS  = {"none", "guidance"}

      # How much each level grants, for the tie rule.
      RANK = {"none" => 0, "verified" => 1, "guidance" => 1, "trusted" => 2}

      # One person this file trusts: their key, the name the file has for
      # it, the level that counts, and the machine whose record set it.
      record Person, fingerprint : String, name : String, level : String, signer : String, signer_name : String

      # A refusal, in the words the frames give it (trust-t2-add-key mark 5,
      # cli-c1-trust). Nothing is written when one is raised.
      class Refused < Exception
      end

      NOT_A_KEY = "that is not an ssh-ed25519 public key."

      # `ssh-ed25519 AAAA... comment`, as Copy key puts it on the clipboard
      # and as a `.pub` file holds it: the raw key and the comment. Shared
      # by `burl-backend trust add` and Add a person's key (TRUST-DIALOG).
      def self.parse_key_line(line : String) : {Bytes, String}
        fields = line.strip.split
        raise Refused.new(NOT_A_KEY) unless fields[0]? == SshAgent::ED25519 && (encoded = fields[1]?)
        identity = SshAgent::Identity.new(Base64.decode(encoded), fields[2..].join(" "))
        {identity.public_key, identity.comment}
      rescue Base64::Error | SshAgent::Error | IndexError
        raise Refused.new(NOT_A_KEY)
      end

      # The one line Copy key puts on the clipboard for `root`, which
      # `.parse_key_line` reads back: the key and the machine's name.
      def self.key_line(public_key : Bytes, name : String) : String
        blob = SshAgent::Identity.ed25519(public_key).blob
        "#{SshAgent::ED25519} #{Base64.strict_encode(blob)} #{name}"
      end

      # What a record signs: the notebook (`notebook_identity`'s id), the
      # signer, the subject, the level and the counter, as SSH wire strings.
      def self.statement(notebook : String, signer : String, subject : String, level : String, counter : Int64) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG)
          w.string(notebook)
          w.string(signer)
          w.string(subject)
          w.string(level)
          w.string(counter.to_s)
        end
      end

      # Remembered as `Link::VERDICTS` is: a level is read for every line a
      # trusted key wrote.
      VERDICTS = Link::Verdicts.new

      # The level `home` (this machine's root for the file) reads for
      # `subject`, or nil when no record that counts gives it one, when the
      # winning record says `none`, or when `subject`'s key is ended.
      def self.level_of(db : DB::Database | DB::Connection, subject : String, home : String) : String?
        return nil if Link.revoked?(db, subject)
        winner(db, subject, home).try { |(level, _, _)| level unless level == "none" }
      end

      # Every person this file trusts at `verified` or `trusted`, as `home`
      # reads it, by name. Agent aliases are not people and are not listed.
      def self.people(db : DB::Database | DB::Connection, home : String) : Array(Person)
        subjects = db.query_all("SELECT DISTINCT subject_fingerprint FROM trust_records ORDER BY subject_fingerprint", as: String)
        people = subjects.compact_map do |subject|
          next if Link.revoked?(db, subject)
          level, _, signer = winner(db, subject, home) || next
          next unless level == "verified" || level == "trusted"
          Person.new(subject, Link.display_name(Identity.root_name(db, subject) || ""), level, signer,
            Link.display_name(Identity.root_name(db, signer) || ""))
        end
        people.sort_by { |p| {p.name, p.fingerprint} }
      end

      # Writes `signer`'s record that it trusts `subject` at `level`, signed
      # through ssh-agent before the write opens, as `Link.sign_half!` does.
      # `key` is the subject's public key when it is new to this file (a
      # pasted key, or one a pairing brought); it is recorded under `name`
      # in the same write. Raises `Refused` with the frame's sentence, and
      # `SignRefused` as any refused sign does; nothing is written either way.
      def self.record!(db : DB::Database, signer : Signs, subject : String, level : String,
                       key : Bytes? = nil, name : String? = nil) : Nil
        raise Refused.new("an agent's key cannot trust anyone; only a machine's own key can") if signer.is_a?(Alias::Signer)
        home = signer.root
        check!(db, home, subject, level, key)
        notebook = Link.notebook_of(db) || raise Refused.new(
          "this file has no notebook id, so a trust record cannot name it; open it with this version of burl first")
        counter = next_counter(winner_counter(db, subject, home.fingerprint))
        signature = signer.sign(statement(notebook, home.fingerprint, subject, level, counter))
        WriteTransaction.open(db) do |conn|
          Identity.record_root!(conn, home)
          if key
            conn.exec("INSERT OR IGNORE INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'root')",
              subject, key, name || "")
          end
          conn.exec(<<-SQL, home.fingerprint, subject, level, counter, signature)
            INSERT OR IGNORE INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature)
            VALUES (?, ?, ?, ?, ?)
            SQL
        end
      end

      # The refusals, each in the frames' words, asked before any sign.
      def self.check!(db : DB::Database, home : Root, subject : String, level : String, key : Bytes?) : Nil
        raise Refused.new("that key is this machine's.") if subject == home.fingerprint
        if key && Identity.fingerprint(key) != subject
          raise ArgumentError.new("the key given does not have the fingerprint #{subject}")
        end
        if by = Link.ended_by(db, subject)
          raise Refused.new("that key was ended by #{Link.display_name(Identity.root_name(db, by) || by)}; it cannot be trusted.")
        end
        alias_subject = alias?(db, subject)
        allowed = alias_subject ? ALIAS_LEVELS : PERSON_LEVELS
        raise ArgumentError.new("#{level.inspect} is not a level for this key; it takes #{allowed.join(", ")}") unless allowed.includes?(level)
        if !alias_subject && Link.linked?(db, home.fingerprint, subject)
          raise Refused.new("#{Link.display_name(Identity.root_name(db, subject) || subject)} is one of your linked machines. Nothing to add.")
        end
        raise Refused.new("this file holds no key for #{subject}") if key.nil? && Identity.keys_for(db, subject).empty?
      end

      # Whether `fingerprint` is an agent alias's key in this file.
      private def self.alias?(db : DB::Database | DB::Connection, fingerprint : String) : Bool
        !db.query_one?("SELECT 1 FROM identity_keys WHERE fingerprint = ? AND kind = 'alias' LIMIT 1", fingerprint, as: Int64).nil?
      end

      # The record that counts for `subject` as `home` reads it: its level,
      # counter and signer. The highest counter wins, and on a tie the lower
      # level, then the lower signer fingerprint so every copy agrees.
      private def self.winner(db : DB::Database | DB::Connection, subject : String, home : String) : {String, Int64, String}?
        counting(db, subject, home).min_by? { |(level, counter, signer)| {-counter, RANK[level]? || 0, signer} }
      end

      # The counter a new record takes: one above `highest`, the highest that
      # counts for its subject. A signer chooses its own counter, so `highest`
      # can be the largest Int64; the new record then takes that value too,
      # and the tie rule settles it, so a removal still wins there.
      private def self.next_counter(highest : Int64?) : Int64
        return 1_i64 unless highest
        highest == Int64::MAX ? highest : highest + 1
      end

      private def self.winner_counter(db : DB::Database | DB::Connection, subject : String, home : String) : Int64?
        counting(db, subject, home).max_of?(&.[1])
      end

      # The records for `subject` that count for `home`: signed by `home` or
      # a machine linked with it, by a key that is not ended, with a
      # signature that verifies for this notebook.
      private def self.counting(db : DB::Database | DB::Connection, subject : String, home : String) : Array({String, Int64, String})
        notebook = Link.notebook_of(db) || return [] of {String, Int64, String}
        rows = db.query_all(<<-SQL, subject, as: {String, String, Int64, Bytes})
          SELECT signer_fingerprint, level, counter, signature FROM trust_records WHERE subject_fingerprint = ?
          SQL
        rows.compact_map do |(signer, level, counter, signature)|
          next unless counts?(db, notebook, home, signer, subject, level, counter, signature)
          {level, counter, signer}
        end
      end

      private def self.counts?(db : DB::Database | DB::Connection, notebook : String, home : String, signer : String,
                               subject : String, level : String, counter : Int64, signature : Bytes) : Bool
        return false if signer == subject || !RANK.has_key?(level)
        return false unless signer == home || Link.linked?(db, home, signer)
        return false if Link.revoked?(db, signer) # rule:trustendedsigner
        keys = Identity.keys_for(db, signer)
        return false if keys.empty?
        bytes = statement(notebook, signer, subject, level, counter)
        VERDICTS.verdict(notebook, signer, "#{subject} #{level} #{counter}", signature) do
          keys.any? { |key| Identity.verify?(key, bytes, signature) }
        end
      end
    end
  end
end
