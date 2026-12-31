require "json"
require "./identity"
require "./identity_alias"
require "./identity_link"
require "./identity_rows"
require "./identity_trust"

module Burl
  module Identity
    # Whose trust level is different after identity rows land than before
    # (REVIEW 3054): one `Change` for each person or agent, in the words
    # the import window's rows, `burl-backend report` and the footer's
    # sync line use.
    #
    # The level is asked by the rule every reader goes by (`Trust.standings`,
    # which is `Trust.level_of` for many keys in one pass),
    # before the rows land and after. So a record that does not count
    # here makes no change, and neither does one that leaves the level as
    # it is. A link half that completes a link and a revocation are
    # covered too: the records the computer concerned signed are asked
    # about as well.
    module TrustChanges
      # One person or agent whose level changed. `name` is cleaned and cut
      # (`Link.display_name`); `key` is the short form of their key.
      # `quoted`: no signature covers the name, so it is drawn in quotes
      # (a person this file had no name for before, or an agent
      # with no certificate by this computer or one linked with it).
      # `before` and `after` are levels, nil for none. `by` is the name of
      # the computer whose record decides the level now, `ended` is
      # whose key ended when that is why the level fell ("studio-mac's"), and
      # `person_words` is a key that was at `guidance` and is now at a
      # level that is a person's:
      # named as the agent it is, in a person's words. `subject` is the whole key.
      record Change,
        name : String,
        key : String,
        quoted : Bool,
        agent : Bool,
        before : String?,
        after : String?,
        by : String?,
        ended : String? = nil,
        person_words : Bool = false,
        subject : String = "" do
        # `Dana 1YRW...8LM`, `"Dana" 1YRW...8LM`, `lane-a (agent)` or
        # `"lane-a" 1YRW...8LM (agent)`.
        def who : String
          if agent
            quoted ? "#{Link.quoted_name(name)} #{key} (agent)" : "#{name} (agent)"
          else
            "#{quoted ? Link.quoted_name(name) : name} #{key}"
          end
        end

        # `trusted by studio-mac`, `raised to trusted by studio-mac`,
        # `removed, studio-mac's key ended`, `its guidance counts, by
        # studio-mac`.
        def what : String
          if whose = ended
            "#{change_words}, #{whose} key ended"
          elsif computer = by
            agent && !person_words ? "#{change_words}, by #{computer}" : "#{change_words} by #{computer}"
          else
            change_words
          end
        end

        # What changed, without the computer: `raised to trusted`.
        def change_words : String
          if agent && !person_words
            after ? "its guidance counts" : "its guidance stops counting"
          elsif (now = after).nil?
            "removed"
          elsif (was = before).nil?
            now
          elsif Trust::RANK[now] > Trust::RANK[was]
            "raised to #{now}"
          else
            "lowered to #{now}"
          end
        end

        # The row's words after `trust  `.
        def row_text : String
          "#{who}: #{what}"
        end

        # The words after `Trust: ` in the footer's sync line: `Dana trusted
        # by studio-mac`, and for a name in quotes the key too. `named`
        # false leaves the quoted name out and keeps the key, for a footer
        # that cannot hold both.
        def sync_text(named : Bool = true) : String
          return row_text if agent
          return "#{name} #{what}" unless quoted
          named ? "#{Link.quoted_name(name)} #{key} #{what}" : "#{key} #{what}"
        end

        # The words fitted to `room`, as `measure` measures them, between
        # `lead` and `tail`: `#sync_text`'s, or `#row_text`'s with `row`. A
        # name is chosen by whoever made the key, so it gives way first,
        # cut with `..`; then the computer's name; then `tail` goes, then
        # the computer, then the name. The key part, when the words have
        # one, and what changed are always there, so the narrowest form
        # is answered even when it is wider than `room`.
        def fitted(room : Int32, lead : String = "", tail : String = "", row : Bool = false, & : String -> Int32) : String
          cut = fit_computer.try(&.size) || 0
          all = Int32::MAX
          build = ->(kept : Int32?, by_kept : Int32?, tailed : Bool) do
            "#{lead}#{fit_who(kept, row)}#{fit_what(by_kept)}#{tailed ? tail : ""}"
          end
          whole = build.call(name.size, all, true)
          return whole if yield(whole) <= room
          kept = Change.longest(name.size) { |n| yield(build.call(n, all, true)) <= room }
          return build.call(kept, all, true) if kept
          kept = Change.longest(cut) { |n| yield(build.call(1, n, true)) <= room }
          return build.call(1, kept, true) if kept
          steps = [build.call(1, 1, false), build.call(1, nil, false)]
          steps.find { |text| yield(text) <= room } || build.call(nil, nil, false)
        end

        protected def self.longest(size : Int32, & : Int32 -> Bool) : Int32?
          # The most of `size` characters, at least one and fewer than all,
          # that the block takes; nil when it takes not even one.
          return nil if size < 2 || !yield(1)
          fits, over = 1, size
          while over - fits > 1
            middle = (fits + over) // 2
            yield(middle) ? (fits = middle) : (over = middle)
          end
          fits
        end

        private def fit_cut(text : String, kept : Int32) : String
          kept >= text.size ? text : "#{text[0, kept]}.."
        end

        private def fit_who(kept : Int32?, row : Bool) : String
          # `#who` with the name cut to `kept` characters, or left out at
          # nil, and what joins it to the change. Without `row` a person
          # already known has no key part, as in `#sync_text`.
          shown = kept.try { |n| fit_cut(name, n) }
          shown = shown.try { |cut| Link.quoted_name(cut) } if quoted
          parts = [shown]
          parts << key if quoted || (row && !agent)
          parts << "(agent)" if agent
          said = parts.compact.join(" ")
          return said if said.empty?
          row || agent ? "#{said}: " : "#{said} "
        end

        private def fit_computer : String?
          # The computer's name in `#what`, when it has one that can be cut:
          # not `their`, `its` or `this computer's`, which are burl's words.
          whose = ended || return by
          whose.ends_with?("'s") && whose != "this computer's" ? whose.rchop("'s") : nil
        end

        private def fit_what(kept : Int32?) : String
          # `#what` with the computer's name cut to `kept` characters, or
          # whose key ended and the computer left out at nil.
          return change_words if kept.nil?
          shown = fit_computer.try { |computer| fit_cut(computer, kept) }
          if whose = ended
            "#{change_words}, #{shown ? "#{shown}'s" : whose} key ended"
          elsif shown
            agent && !person_words ? "#{change_words}, by #{shown}" : "#{change_words} by #{shown}"
          else
            change_words
          end
        end

        # A person added or raised to trusted: the window says what that
        # gives.
        def gains_trusted? : Bool
          after == "trusted"
        end
      end

      # `1YRW...8LM`: the key's fingerprint without its `SHA256:`, cut to
      # its first four and last three characters.
      def self.short_key(fingerprint : String) : String
        body = fingerprint.lchop("SHA256:")
        body.size <= 10 ? body : "#{body[0, 4]}...#{body[-3..]}"
      end

      # The count line, nil at zero: `2 trust change(s)`.
      def self.count_line(changes : Array(Change)) : String?
        changes.empty? ? nil : "#{changes.size} trust change(s)"
      end

      # What one key read as, before or after: its level, the computer
      # whose record decides it, whether that computer's key was ended, and
      # the name this file has for the key. `certified`, for a key at
      # `guidance`: each computer of yours that certifies it, with the name
      # it certifies.
      private record Seen, level : String?, decider : String?, decider_ended : Bool, name : String?,
        certified : Array({String, String})

      # One key's level as it was seen: the computer whose record decided
      # it, and for an agent a computer of yours that certified it.
      record Kept, subject : String, level : String, decider : String?, certifier : String?

      # Every key that has a level as `home` reads it now, by key.
      def self.standing(conn : DB::Connection, home : String) : Array(Kept)
        found = seen(conn, recorded(conn), home).compact_map do |subject, now|
          now.level.try { |level| Kept.new(subject, level, now.decider, now.certified.first?.try(&.[0])) }
        end
        found.sort_by!(&.subject)
      end

      # `subject` as it would be kept now, nil with no level.
      def self.standing_of(conn : DB::Connection, home : String, subject : String) : Kept?
        now = seen(conn, [subject], home)[subject]
        now.level.try { |level| Kept.new(subject, level, now.decider, now.certified.first?.try(&.[0])) }
      end

      # Each level `home` reads differently now than `kept` holds, by name,
      # in `.around`'s words. A key `kept` holds is one the person has
      # seen, so its name is drawn plain; any other person is new and
      # quoted.
      def self.since(conn : DB::Connection, home : String, kept : Array(Kept)) : Array(Change)
        was = kept.to_h { |each| {each.subject, each} }
        asked = (was.keys + recorded(conn)).uniq!.sort!
        now = seen(conn, asked, home)
        changes = asked.compact_map do |subject|
          held = was[subject]?
          before = Seen.new(held.try(&.level), held.try(&.decider), false,
            held ? Identity.root_name(conn, subject).presence : nil, certified_then(conn, subject, held))
          change(conn, subject, home, before, now[subject])
        end
        changes.sort_by { |c| {c.name, c.key} }
      end

      private def self.recorded(conn : DB::Connection) : Array(String)
        conn.query_all("SELECT DISTINCT subject_fingerprint FROM trust_records", as: String)
      end

      # The computer kept as an agent's certifier, with the name its
      # certificate gives the key.
      private def self.certified_then(conn : DB::Connection, subject : String, held : Kept?) : Array({String, String})
        none = [] of {String, String}
        root = held.try(&.certifier) || return none
        name = conn.query_one?(<<-SQL, subject, root, as: String) || return none
          SELECT alias_name FROM alias_certificates
          WHERE alias_fingerprint = ? AND root_fingerprint = ? ORDER BY alias_name LIMIT 1
          SQL
        [{root, name}]
      end

      # The preview's trust line when levels could not be read: they are read
      # as this computer's key for the notebook, and there is none.
      NOT_ASKED = "Trust: not asked. This computer has no key for this notebook."

      # The tables whose rows can change a level.
      LEVEL_TABLES = {"trust_records", "cross_signatures", "key_revocations", "alias_certificates"}

      # Whether `arriving` (the rows this file lacks) could change a level
      # that `.around` cannot read, `home` being nil.
      def self.unasked?(arriving : Rows::Tables, home : String?) : Bool
        home.nil? && LEVEL_TABLES.any? { |table| arriving.has_key?(table) }
      end

      # Runs the block, which adds `arriving` (the rows this file lacks) to
      # `conn`, and answers each level `home` reads differently afterwards,
      # by name. With `home` nil, identity off, nothing is read.
      def self.around(conn : DB::Connection, arriving : Rows::Tables, home : String?, & : ->) : Array(Change)
        unless home
          yield
          return [] of Change
        end
        asked = subjects(conn, arriving, home)
        before = seen(conn, asked, home)
        yield
        after = seen(conn, asked, home)
        changes = asked.compact_map { |subject| change(conn, subject, home, before[subject], after[subject]) }
        changes.sort_by { |c| {c.name, c.key} }
      end

      # What each of `asked` reads as now, their records read in one pass
      # (`Trust.standings`).
      private def self.seen(conn : DB::Connection, asked : Array(String), home : String) : Hash(String, Seen)
        ended = {} of String => Bool
        Trust.standings(conn, asked, home).to_h do |subject, (level, decider)|
          decider_ended = false
          if decider
            ended[decider] = Link.revoked?(conn, decider) unless ended.has_key?(decider)
            decider_ended = ended[decider]
          end
          certified = level == "guidance" ? yours_certified(conn, subject, home) : [] of {String, String}
          {subject, Seen.new(level, decider, decider_ended, Identity.root_name(conn, subject).presence, certified)}
        end
      end

      # The agent's words are used when the level now is `guidance`, or is
      # gone and was `guidance`; any other change reads as a person's. A
      # person's name is the one this file had before the rows landed;
      # when it had none, the name is the arriving rows' and is quoted.
      private def self.change(conn : DB::Connection, subject : String, home : String, was : Seen, now : Seen) : Change?
        return nil if was.level == now.level
        words = now.level == "guidance" || (now.level.nil? && was.level == "guidance")
        agent = words || was.level == "guidance"
        name, quoted = if agent
                         agent_name(conn, subject, home, was)
                       elsif held = was.name
                         {held, false}
                       else
                         {now.name, true}
                       end
        Change.new(Link.display_name(name || ""), short_key(subject), quoted, agent, was.level, now.level,
          now.decider.try { |signer| computer_name(conn, signer) },
          fell?(was.level, now.level) ? ended(conn, subject, home, agent, was) : nil, agent && !words, subject)
      end

      private def self.fell?(was : String?, now : String?) : Bool
        Trust::RANK[now || "none"] < Trust::RANK[was || "none"]
      end

      # Whose key ended, when that is why a level fell: the key itself,
      # this computer's, the computer's whose record gave the level, or for an
      # agent the computer's that certified it.
      private def self.ended(conn : DB::Connection, subject : String, home : String, agent : Bool, was : Seen) : String?
        return agent ? "its" : "their" if Link.revoked?(conn, subject)
        return "this computer's" if Link.revoked?(conn, home)
        if (decider = was.decider) && !was.decider_ended && Link.revoked?(conn, decider)
          return "#{computer_name(conn, decider)}'s"
        end
        certifier_ended(conn, subject, home, was) if agent
      end

      # The computer of yours that certified the agent `subject` before the
      # rows landed and whose key is ended now, by name. Only when no
      # computer of yours certifies the key any more: while one does, an
      # end is not why the level fell.
      private def self.certifier_ended(conn : DB::Connection, subject : String, home : String, was : Seen) : String?
        return nil if Agent.agent?(conn, subject, home)
        gone = was.certified.find { |(root, _)| Link.revoked?(conn, root) }
        gone.try { |(root, _)| "#{computer_name(conn, root)}'s" }
      end

      private def self.computer_name(conn : DB::Connection, fingerprint : String) : String
        Link.display_name(Identity.root_name(conn, fingerprint) || "")
      end

      # An agent's name and whether it is drawn in quotes. A certificate
      # signs the name with the agent's key, so a name certified by this
      # computer or one linked with it, now or before the rows landed, is
      # drawn plain; any other is the file's own word for the key.
      private def self.agent_name(conn : DB::Connection, subject : String, home : String, was : Seen) : {String?, Bool}
        certified = yours_certified(conn, subject, home).first? || was.certified.first?
        return {certified[1], false} if certified
        held = conn.query_one?(
          "SELECT name FROM identity_keys WHERE fingerprint = ? AND kind = 'alias' ORDER BY rowid LIMIT 1",
          subject, as: String)
        {held, true}
      end

      # Each certificate of `subject` that verifies and is signed by `home`
      # or a computer linked with it: the computer and the name, ordered by
      # name.
      private def self.yours_certified(conn : DB::Connection, subject : String, home : String) : Array({String, String})
        names = conn.query_all(
          "SELECT DISTINCT alias_name FROM alias_certificates WHERE alias_fingerprint = ? ORDER BY alias_name",
          subject, as: String)
        names.flat_map do |name|
          roots = Alias.certified_roots(conn, subject, name).select { |root| root == home || Link.linked?(conn, home, root) }
          roots.sort!.map { |root| {root, name} }
        end
      end

      # The keys to ask about. Those an arriving trust record names, when
      # its signer is this computer or shares a link half with it, held or
      # arriving. And, when a link half, a revocation or a key arrives
      # (a held row can start to count when the key that verifies it
      # comes), those the computers concerned have signed a record for,
      # and those computers themselves. When this file holds or gets a
      # revocation of this computer's own key and any such row arrives,
      # every key with a record.
      private def self.subjects(conn : DB::Connection, arriving : Rows::Tables, home : String) : Array(String)
        concerned = Set(String).new
        near = Set{home}
        each_value(arriving, "cross_signatures", "signer_fingerprint", "signed_fingerprint") do |(signer, signed)|
          concerned << signer << signed
          near << signer << signed if signer == home || signed == home
        end
        ended = Set(String).new
        each_value(arriving, "key_revocations", "revoked_fingerprint") { |values| ended << values[0] }
        concerned.concat(ended)
        each_value(arriving, "identity_keys", "fingerprint") { |values| concerned << values[0] }
        # A held revocation can start to count when its revoker's key or a
        # half arrives, so the key it names is concerned too.
        unless concerned.empty?
          named = concerned.to_a.to_json
          conn.query_all(<<-SQL, named, named, as: String).each { |revoked| concerned << revoked }
            SELECT revoked_fingerprint FROM key_revocations
            WHERE revoker_fingerprint IN (SELECT value FROM json_each(?))
               OR revoked_fingerprint IN (SELECT value FROM json_each(?))
            SQL
        end
        conn.query_all(<<-SQL, home, home, as: {String, String}).each { |(a, b)| near << a << b }
          SELECT signer_fingerprint, signed_fingerprint FROM cross_signatures
          WHERE signer_fingerprint = ? OR signed_fingerprint = ?
          SQL
        found = Set(String).new
        each_value(arriving, "trust_records", "signer_fingerprint", "subject_fingerprint") do |(signer, subject)|
          found << subject if near.includes?(signer)
        end
        # A certificate that arrives can make a held tick count.
        each_value(arriving, "alias_certificates", "alias_fingerprint") { |values| found << values[0] }
        if concerned.empty?
          # Nothing arrives that could change which held record counts.
        elsif ended.includes?(home) || own_revocation_held?(conn, home)
          found.concat(conn.query_all("SELECT DISTINCT subject_fingerprint FROM trust_records", as: String))
        else
          list = concerned.to_a.to_json
          found.concat(conn.query_all(<<-SQL, list, list, as: String))
            SELECT DISTINCT subject_fingerprint FROM trust_records
            WHERE signer_fingerprint IN (SELECT value FROM json_each(?))
               OR subject_fingerprint IN (SELECT value FROM json_each(?))
            SQL
          # An agent's level also goes by the machine that certified it.
          found.concat(conn.query_all(<<-SQL, list, as: String))
            SELECT DISTINCT alias_fingerprint FROM alias_certificates
            WHERE root_fingerprint IN (SELECT value FROM json_each(?))
              AND alias_fingerprint IN (SELECT subject_fingerprint FROM trust_records)
            SQL
        end
        found.to_a.sort!
      end

      # Whether this file holds a revocation row that names `home`'s key,
      # counting or not.
      private def self.own_revocation_held?(conn : DB::Connection, home : String) : Bool
        !conn.query_one?("SELECT 1 FROM key_revocations WHERE revoked_fingerprint = ? LIMIT 1", home, as: Int64).nil?
      end

      # Each row of `table` in `arriving`, as the text of `columns`. A row
      # with a value that is not text is left out.
      private def self.each_value(arriving : Rows::Tables, table : String, *columns : String, & : Array(String) ->) : Nil
        names, rows = arriving[table]? || return
        at = columns.map { |column| names.index(column) || return }
        rows.each do |row|
          values = at.map { |i| row[i].as?(String) || break }
          yield values.to_a if values
        end
      end
    end
  end
end
