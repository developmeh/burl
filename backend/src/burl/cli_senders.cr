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
          said = db.db.using_connection { |conn| senders_set(conn, verb.not_nil!, sender.token, rest[3]?) }
        rescue ex : Senders::Unknown | Senders::NotAllowed
          stderr.puts ex.message
          next REFUSED
        end
        db.save
        stdout.puts said
        OK
      end
    end

    # The write `verb` makes, and the sentence that says what it did.
    private def self.senders_set(conn : DB::Connection, verb : String, token : String, arg : String?) : String
      who = "sender #{token[0, 8]}"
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

    # One line per sender: its short id, its name, whether it is trusted,
    # its policy and the primary mark, as they apply: a copy reads not
    # trusted and guarded, whatever its row holds (REVIEW 2566).
    private def self.senders_list(db : Database, stdout : IO) : Int32
      Senders.all(db.db).each do |s|
        trusted, policy, primary = Senders.in_force(db.db, s)
        trust = trusted ? "trusted" : "not trusted"
        stdout.puts "%-8s  %-20s  %-11s  %s%s" % {s.token[0, 8], s.alias_name || "-", trust, policy.tr("_", "-"), primary ? "  primary" : ""}
      end
      OK
    end
  end
end
