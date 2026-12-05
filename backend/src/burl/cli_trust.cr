require "base64"
require "./identity"
require "./identity_trust"
require "./identity_words"
require "./ssh_agent"

module Burl
  module CLI
    # `burl-backend trust PATH (list | add KEYFILE|- [--verified] [--name=NAME] | remove NAME)`
    # (plan 411, REVIEW 2187, frame cli-c1-trust). The words and refusals are
    # the frame's. Every write is a trust record signed with this machine's
    # key for PATH (`Identity::Trust.record!`), so it needs identity on for
    # the file.
    #
    # `add` shows the key's five words and waits for `yes` typed at the
    # terminal itself, never read from stdin, so a script or an agent with no
    # terminal cannot add anyone (the frame's note under cli-c1). The key
    # line itself may come from stdin, `-`.
    TRUST_USAGE = "trust takes PATH list, PATH add KEYFILE|- [--verified] [--name=NAME], or PATH remove NAME"

    # Reads one answer from the terminal after printing `prompt` to it, or
    # nil when there is no terminal. Specs replace it; nothing else does.
    class_property trust_tty : Proc(String, String?) = ->(prompt : String) { read_tty(prompt) }

    private def self.trust(rest : Array(String), stdout : IO, stderr : IO) : Int32
      verified = rest.includes?("--verified")
      positional, opts = options(rest.reject("--verified"), ["name"])
      path, verb, target = positional[0]?, positional[1]?, positional[2]?
      raise BadArgument.new(TRUST_USAGE) unless path && verb
      label = File.basename(path)
      with_database(path) do |db|
        root = trust_root(db, label)
        case verb
        when "list"
          raise BadArgument.new(TRUST_USAGE) if target
          Identity::Trust.people(db.db, root.fingerprint).each do |p|
            stdout.puts "%-12s %-19s %-10s added on %s" % {p.name, short_key(p.fingerprint), p.level, p.signer_name}
          end
        when "add"
          raise BadArgument.new(TRUST_USAGE) unless target
          trust_add(db, root, label, target, verified ? "verified" : "trusted", opts["name"]?, stdout)
        when "remove"
          raise BadArgument.new(TRUST_USAGE) unless target
          trust_remove(db, root, label, target, stdout)
        else
          raise BadArgument.new(TRUST_USAGE)
        end
      end
      OK
    end

    # This machine's root for the file, or the frame's refusal.
    private def self.trust_root(db : Database, label : String) : Identity::Root
      file = db.db.using_connection { |conn| Attribution.file_of(conn) }
      Attribution.identity.try(&.for_file(file)) ||
        raise Identity::Trust::Refused.new("identity is off for #{label}. Turn it on in Settings > Identity first.")
    end

    private def self.trust_add(db : Database, root : Identity::Root, label : String, source : String,
                               level : String, name : String?, stdout : IO) : Nil
      line = source == "-" ? STDIN.gets_to_end : File.read(source)
      key, comment = parse_key_line(line)
      fingerprint = Identity.fingerprint(key)
      name = name.presence || comment.presence || short_key(fingerprint)
      Identity::Trust.check!(db.db, root, fingerprint, level, key)
      stdout.puts "%-12s %s" % {name, short_key(fingerprint)}
      stdout.puts "its words:   #{Identity::Words.for(fingerprint)}"
      stdout.flush
      answer = trust_tty.call("Ask them to read their words to you. Type yes if they match: ") ||
               raise Identity::Trust::Refused.new("add needs a terminal to compare the words.")
      raise Identity::Trust::Refused.new("nothing was added.") unless answer.strip == "yes"
      sign_trust(db, root, fingerprint, level, key, name)
      stdout.puts "#{level} #{name} in #{label} (signed with #{root.name}'s key)"
    end

    private def self.trust_remove(db : Database, root : Identity::Root, label : String, target : String, stdout : IO) : Nil
      person = Identity::Trust.people(db.db, root.fingerprint).find { |p| p.name == target || p.fingerprint == target } ||
               raise Identity::Trust::Refused.new("no one named #{target} is trusted in #{label}.")
      sign_trust(db, root, person.fingerprint, "none", nil, nil)
      stdout.puts "stopped trusting #{person.name} in #{label} (signed with #{root.name}'s key)"
    end

    # The sign and the write. A key the agent does not hold reads as the
    # frame's locked sentence (REVIEW 1097), as Link's and Accept's do; any
    # other refused sign keeps its own words. Both are `Trust::Refused`, so
    # `.run` prints them as they are, not as `WriteRefused`'s busy-file line.
    private def self.sign_trust(db : Database, root : Identity::Root, subject : String, level : String,
                                key : Bytes?, name : String?) : Nil
      store = Attribution.identity.not_nil!
      Identity::Trust.record!(db.db, store.signer(root), subject, level, key, name)
    rescue Identity::KeyNotInAgent
      raise Identity::Trust::Refused.new("#{root.name}'s key is locked in ssh-agent. Run ssh-add, then retry.")
    rescue ex : Identity::SignRefused
      raise Identity::Trust::Refused.new(ex.message.to_s)
    end

    # `ssh-ed25519 AAAA... comment`, as Copy key puts it on the clipboard and
    # as a `.pub` file holds it: the raw key and the comment.
    private def self.parse_key_line(line : String) : {Bytes, String}
      fields = line.strip.split
      unless fields[0]? == SshAgent::ED25519 && (encoded = fields[1]?)
        raise Identity::Trust::Refused.new("that is not an ssh-ed25519 public key.")
      end
      identity = SshAgent::Identity.new(Base64.decode(encoded), fields[2..].join(" "))
      {identity.public_key, identity.comment}
    rescue Base64::Error | SshAgent::Error | IndexError
      raise Identity::Trust::Refused.new("that is not an ssh-ed25519 public key.")
    end

    # `SHA256:Rk2v...p0Q`, as the frames draw a key.
    private def self.short_key(fingerprint : String) : String
      fingerprint.size <= 18 ? fingerprint : "#{fingerprint[0, 11]}...#{fingerprint[-3..]}"
    end

    private def self.read_tty(prompt : String) : String?
      File.open("/dev/tty", "r+") do |tty|
        tty.print prompt
        tty.flush
        tty.gets
      end
    rescue File::Error | IO::Error
      nil
    end
  end
end
