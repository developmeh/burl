require "./senders"

module Burl
  module CLI
    # `burl-backend senders PATH` lists the copies drains have come from;
    # `senders PATH VERB SENDER ...` names, trusts or sets the policy of one
    # (plan 280, SLICE MR-TRUST, note 1067; REVIEW 2367). SENDER is the
    # start of its id, as the pane shows it. Only a person trusts a sender,
    # one at a time, and linking a machine grants a sender nothing (2367 Q1).
    SENDERS_USAGE = "senders takes PATH, or PATH name SENDER NAME, PATH (trust|untrust|primary) SENDER, " \
                    "or PATH policy SENDER (guarded|sender-wins|home-wins|primary)"

    # The line for a person where a verb's write is committed and the save
    # after it was refused.
    SAVE_LEFT = "The change is saved. If you copy this file before the next save, copy the -wal file beside it too."

    # The save after a verb's committed write (`Database#save_committed`).
    private def self.save_written(db : Database, stderr : IO) : Nil
      db.save_committed { stderr.puts SAVE_LEFT }
    end

    # The words a verb takes after SENDER.
    SENDERS_VERBS = {"name" => 1, "trust" => 0, "untrust" => 0, "primary" => 0, "policy" => 1}

    private def self.senders(rest : Array(String), stdout : IO, stderr : IO) : Int32
      path, verb = rest[0]?, rest[1]?
      unless path && (rest.size == 1 || ((extra = SENDERS_VERBS[verb]?) && rest.size == 3 + extra))
        stderr.puts SENDERS_USAGE
        return REFUSED
      end
      with_database(path) do |db|
        next senders_list(db, stdout) if rest.size == 1
        begin
          sender = Senders.find(db.db, rest[2])
          said = WriteTransaction.open(db.db) { |conn| senders_set(conn, verb.not_nil!, sender.token, rest[3]?) }
        rescue ex : Senders::Unknown | Senders::NotAllowed
          stderr.puts ex.message
          next REFUSED
        end
        save_written(db, stderr)
        stdout.puts said
        OK
      end
    end

    # The write `verb` makes, and the sentence that says what it did.
    private def self.senders_set(conn : DB::Connection, verb : String, token : String, arg : String?) : String
      who = "sender #{senders_id(token)}"
      case verb
      when "name"
        Senders.name!(conn, token, arg.not_nil!)
        (name = Senders.alias_of(conn, token)) ? "#{who} is named #{name}" : "#{who} has no name now"
      when "trust"
        Senders.trust!(conn, token)
        "#{who} is trusted"
      when "untrust"
        Senders.untrust!(conn, token)
        "#{who} is not trusted; its policy is guarded"
      when "primary"
        Senders.mark_primary!(conn, token)
        "#{who} is the primary machine"
      else
        policy = arg.not_nil!.tr("-", "_")
        raise Senders::Unknown.new("no policy #{arg}; it is guarded, sender-wins, home-wins or primary") unless Senders::POLICIES.includes?(policy)
        Senders.set_policy!(conn, token, policy)
        "#{who}'s policy is #{arg}"
      end
    end

    # A sender's id as it is printed and typed back: a copy id's first
    # eight characters; for a key, "SHA256:" and eight of its fingerprint,
    # since the first eight of every key are the same seven and one more.
    private def self.senders_id(token : String) : String
      token.starts_with?(Senders::KEY_PREFIX) ? token[0, SENDERS_KEY_ID] : token[0, 8]
    end

    SENDERS_KEY_ID = 15

    # One line per sender: its short id, its name, whether it is trusted,
    # its policy and the primary mark, as they apply: a copy reads not
    # trusted and guarded, whatever its row holds (REVIEW 2566). A key's
    # own name carries the mark until a person names the sender, and its
    # five words are on the line under it (REVIEW 2708). The columns are
    # as wide as a key needs only when the list holds one.
    private def self.senders_list(db : Database, stdout : IO) : Int32
      senders = Senders.all(db.db)
      keys = senders.any?(&.token.starts_with?(Senders::KEY_PREFIX))
      id_w, name_w = keys ? {SENDERS_KEY_ID, 28} : {8, 20}
      senders.each do |s|
        trusted, policy, primary = Senders.in_force(db.db, s)
        trust = trusted ? "trusted" : "not trusted"
        stdout.puts "%-#{id_w}s  %-#{name_w}s  %-11s  %s%s" % {senders_id(s.token), Senders.label(db.db, s.token) || "-", trust,
                                                               policy.tr("_", "-"), primary ? "  primary" : ""}
        Senders.words(s.token).try { |words| stdout.puts "#{" " * (id_w + 2)}#{words}" }
      end
      OK
    end
  end
end
