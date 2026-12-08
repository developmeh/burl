require "./senders"

module Burl
  module CLI
    # `burl-backend senders PATH` lists the copies drains have come from,
    # and `burl-backend senders PATH name SENDER NAME` names one (plan 280,
    # SLICE MR-TRUST, note 1067). SENDER is the start of its id, as the
    # pane shows it. A blank NAME clears the name. Trust and policy wait on
    # REVIEW 2367.
    SENDERS_USAGE = "senders takes PATH, or PATH name SENDER NAME"

    private def self.senders(rest : Array(String), stdout : IO, stderr : IO) : Int32
      path, verb = rest[0]?, rest[1]?
      unless path && (rest.size == 1 || (verb == "name" && rest.size == 4))
        stderr.puts SENDERS_USAGE
        return REFUSED
      end
      with_database(path) do |db|
        next senders_list(db, stdout) if rest.size == 1
        begin
          sender = Senders.find(db.db, rest[2])
        rescue ex : Senders::Unknown
          stderr.puts ex.message
          next REFUSED
        end
        db.db.using_connection { |conn| Senders.name!(conn, sender.token, rest[3]) }
        db.save
        named = Senders.alias_of(db.db, sender.token)
        stdout.puts(named ? "named sender #{sender.token[0, 8]} #{named}" : "cleared the name of sender #{sender.token[0, 8]}")
        OK
      end
    end

    # One line per sender: its short id, its name, whether it is trusted,
    # its policy and the primary mark.
    private def self.senders_list(db : Database, stdout : IO) : Int32
      Senders.all(db.db).each do |s|
        trust = s.trusted ? "trusted" : "not trusted"
        stdout.puts "%-8s  %-20s  %-11s  %s%s" % {s.token[0, 8], s.alias_name || "-", trust, s.policy, s.primary ? "  primary" : ""}
      end
      OK
    end
  end
end
