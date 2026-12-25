require "base64"
require "json"
require "./identity"
require "./identity_agent"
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
    # - A record signed by a machine whose key is later ended no longer
    #   grants anything (item 3). It can still lower a level and never raise
    #   one (REVIEW 2559 item 3), so a removal outlives the machine that
    #   made it. A key that is ended cannot be trusted at all.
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
        winner(db, subject, home).try { |(level, _, _)| read_as(db, subject, home, level) }
      end

      # A winning record's level as a reader gets it: nil for `none`, and
      # nil for `guidance` unless `subject` is an agent of `home` or of a
      # machine linked with it now (`Agent.agent?`). An agent's key file is
      # on the machine that certified it, so its guidance counts only while
      # that machine is yours.
      private def self.read_as(db : DB::Database | DB::Connection, subject : String, home : String, level : String) : String?
        return nil if level == "none"
        return nil if level == "guidance" && !Agent.agent?(db, subject, home) # rule:trustagentstanding
        level
      end

      # `.level_of` for each of `subjects`, and the machine whose record
      # decides it (a record of `none` included, nil when none counts), with their
      # records read in one pass: a copy can hold very many, and the table is
      # keyed by signer, so asking one key at a time reads it all each time.
      def self.standings(db : DB::Database | DB::Connection, subjects : Array(String),
                         home : String) : Hash(String, {String?, String?})
        found = subjects.to_h { |subject| {subject, {nil.as(String?), nil.as(String?)}} }
        notebook = Link.notebook_of(db) || return found
        return found if Link.revoked?(db, home)
        rows = Hash(String, Array({String, String, Int64, Bytes})).new
        db.query_all(<<-SQL, subjects.to_json, as: {String, String, String, Int64, Bytes}).each do |(subject, signer, level, counter, signature)|
          SELECT subject_fingerprint, signer_fingerprint, level, counter, signature FROM trust_records
          WHERE subject_fingerprint IN (SELECT value FROM json_each(?))
          SQL
          (rows[subject] ||= [] of {String, String, Int64, Bytes}) << {signer, level, counter, signature}
        end
        rows.each do |subject, records|
          held, ended = sorted(db, notebook, subject, home, records)
          level, _, signer = winner_of(held, ended) || next
          found[subject] = {Link.revoked?(db, subject) ? nil : read_as(db, subject, home, level), signer}
        end
        found
      end

      # Whether some record `home` reads, a record by a machine ended since
      # included, put `subject` at a level whose guidance counts: `trusted`
      # for a person, `guidance` for an agent. True after the level was taken
      # back, which is what `GuidanceWrites` asks: a key that counted before.
      def self.granted_before?(db : DB::Database | DB::Connection, subject : String, home : String) : Bool
        held, ended = counting(db, subject, home)
        (held + ended).any? { |(level, _, _)| level == "trusted" || level == "guidance" }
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
        alias_subject = Agent.agent?(db, subject, home.fingerprint)
        allowed = alias_subject ? ALIAS_LEVELS : PERSON_LEVELS
        raise ArgumentError.new("#{level.inspect} is not a level for this key; it takes #{allowed.join(", ")}") unless allowed.includes?(level)
        if !alias_subject && Link.linked?(db, home.fingerprint, subject)
          raise Refused.new("#{Link.display_name(Identity.root_name(db, subject) || subject)} is one of your linked machines. Nothing to add.")
        end
        raise Refused.new("this file holds no key for #{subject}") if key.nil? && Identity.keys_for(db, subject).empty?
      end

      # The record that decides `subject`'s level as `home` reads it: its
      # level, counter and signer.
      #
      # Among the records of machines still held, the highest counter wins,
      # and on a tie the lower level, then the lower signer fingerprint so
      # every copy agrees. A record signed by a machine whose key was ended
      # since can lower that level and never raise it (Paul, REVIEW 2559
      # item 3): when its counter is above the winner's and its level is
      # lower, the level is cut to its rank, `none` or `verified`. So a
      # person an ended machine removed stays removed until a machine still
      # held adds them again, with a counter that is not below the removal's.
      private def self.winner(db : DB::Database | DB::Connection, subject : String, home : String) : {String, Int64, String}?
        held, ended = counting(db, subject, home)
        winner_of(held, ended)
      end

      # `.winner`'s rule, over the records that count.
      private def self.winner_of(held : Array(Counted), ended : Array(Counted)) : Counted?
        best = held.min_by? { |(level, counter, signer)| {-counter, RANK[level], signer} } || return nil
        cut = ended.select { |(_, counter, _)| counter > best[1] }
          .min_by? { |(level, counter, signer)| {RANK[level], -counter, signer} } # rule:trustendedlowers
        return best unless cut && RANK[cut[0]] < RANK[best[0]]
        {RANK[cut[0]] == 0 ? "none" : "verified", cut[1], cut[2]}
      end

      # The counter a new record takes: one above `highest`, the highest that
      # counts for its subject. A signer chooses its own counter, so `highest`
      # can be the largest Int64; the new record then takes that value too,
      # and the tie rule settles it, so a removal still wins there.
      private def self.next_counter(highest : Int64?) : Int64
        return 1_i64 unless highest
        highest == Int64::MAX ? highest : highest + 1
      end

      # The highest counter any record for `subject` holds, an ended
      # machine's included, so a new record is never below one that could
      # still lower it.
      private def self.winner_counter(db : DB::Database | DB::Connection, subject : String, home : String) : Int64?
        held, ended = counting(db, subject, home)
        (held + ended).max_of?(&.[1])
      end

      alias Counted = {String, Int64, String}

      # The records for `subject` that `home` reads, as level, counter and
      # signer, in two lists: those signed by `home` or a machine linked
      # with it, and those signed by a machine that was linked with `home`
      # and whose key was ended since. Each has a signature that verifies
      # for this notebook.
      private def self.counting(db : DB::Database | DB::Connection, subject : String, home : String) : {Array(Counted), Array(Counted)}
        held, ended = [] of Counted, [] of Counted
        notebook = Link.notebook_of(db) || return {held, ended}
        # This machine's own key ended: nothing counts for it, its own
        # records included.
        return {held, ended} if Link.revoked?(db, home)
        rows = db.query_all(<<-SQL, subject, as: {String, String, Int64, Bytes})
          SELECT signer_fingerprint, level, counter, signature FROM trust_records WHERE subject_fingerprint = ?
          SQL
        sorted(db, notebook, subject, home, rows)
      end

      # `rows` (signer, level, counter and signature of records for
      # `subject`) as `.counting`'s two lists.
      private def self.sorted(db : DB::Database | DB::Connection, notebook : String, subject : String, home : String,
                              rows : Array({String, String, Int64, Bytes})) : {Array(Counted), Array(Counted)}
        held, ended = [] of Counted, [] of Counted
        rows.each do |(signer, level, counter, signature)|
          next if signer == subject || !RANK.has_key?(level)
          into = if Link.revoked?(db, signer) # rule:trustendedsigner
                   # Linked before it was ended: both halves are still here.
                   ended if Link.half?(db, home, signer) && Link.half?(db, signer, home)
                 elsif signer == home || Link.linked?(db, home, signer)
                   held
                 end
          next unless into && verifies?(db, notebook, signer, subject, level, counter, signature)
          into << {level, counter, signer}
        end
        {held, ended}
      end

      private def self.verifies?(db : DB::Database | DB::Connection, notebook : String, signer : String,
                                 subject : String, level : String, counter : Int64, signature : Bytes) : Bool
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
