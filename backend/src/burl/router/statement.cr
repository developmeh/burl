require "base64"
require "json"
require "../identity"
require "../identity_host_statement"
require "./settings"
require "./control"
require "./wire"

module Burl
  module Router
    # Home's root's statement for this computer's host key, signed for a
    # router (plan 2622, HK5b). `burl-backend router sign-key` and `router
    # accept` both call it, and the router window's Allow reaches it
    # through `Accept`.
    #
    # **The service holds no key**, as with `Accept`: the statement is
    # signed here, with the caller's own agent, over the root the service
    # reads for the notebook's file, the key pair it serves with and a
    # made-at later than the one it stores; the service checks it again
    # before it keeps it, and serves it from every notebook under that root.
    # So one signature covers every notebook whose file reads that root.
    module Statement
      # What a person reads (Paul's words, plan 2622). Each is one constant,
      # so a change of words is one line here and the examples that quote it.
      SIGNED       = ->(names : String) { "Signed this computer's key for #{names}." }
      ALREADY      = ->(names : String) { "This computer's key is already signed for #{names}. Nothing to do." }
      DID_NOT_SIGN = "Your key did not sign. Nothing changed."
      LOCKED       = ->(name : String) { "#{name}'s key is locked in ssh-agent. Run ssh-add, then retry." }
      SKIPPED      = ->(name : String) { "Skipped #{name}: it belongs to another key. Its owner can run burl-backend router sign-key #{name}." }
      NOT_YOURS    = ->(name : String, root : String, mine : String) { "#{name} belongs to key #{root}, and yours is #{mine}. Run this as the user the router runs as." }
      NOT_RUNNING  = "The router is not running. Start it, then run this again."
      NO_KEY       = ->(name : String) { "You have no key for #{name}. Run this as the user the router runs as." }
      NO_ROOT      = ->(name : String) { "The router has no owner key for #{name}. Set up identity for it as the user the router runs as, then try again." }
      OLD_ROUTER   = "The router is running an older burl-backend. Restart the router, then try again."
      NONE_SERVED  = "No notebook is being served, so there is nothing to sign."
      UNREADABLE   = ->(command : String) { "The router's answer to #{command} could not be read." }
      NOT_SIGNED   = ->(name : String) { "This computer's key is not signed for #{name} yet. Run burl-backend router sign-key #{name} to sign it." }
      # What `router list` and the start lines say of a serving notebook whose key is not signed.
      ROW = ->(name : String) { "key not signed: run burl-backend router sign-key #{name}" }

      # What signing did for one root: the notebooks that serve its
      # statement, and whether it was signed now or already was.
      record Done, names : Array(String), signed : Bool do
        def line : String
          signed ? SIGNED.call(Statement.names(names)) : ALREADY.call(Statement.names(names))
        end
      end

      # "a", "a and b", "a, b and c".
      def self.names(names : Array(String)) : String
        return names.join if names.size < 2
        "#{names[0...-1].join(", ")} and #{names.last}"
      end

      # Signs for the root notebook `name`'s file reads, unless it already
      # serves a statement by it. Raises `Refused` with a sentence for each
      # way it cannot, and nothing is kept. The file is the one the service
      # serves by that name, as its list says, never the caller's own
      # router settings.
      def self.run(name : String, identity : Identity::Store, control : Control::Client = Control::Client.new,
                   now : Time = Time.utc) : Done
        ask = ask(name, control)
        root = ask.root || raise Refused.new(NO_ROOT.call(name))
        path = rows(control).find { |row| row[0] == name }.try(&.[1]) ||
               raise Refused.new("no notebook is attached as #{name.inspect}")
        mine = identity.for_file(path) || raise Refused.new(NO_KEY.call(name))
        raise Refused.new(NOT_YOURS.call(name, root, mine.fingerprint)) unless mine.fingerprint == root
        return Done.new([name], false) if ask.held
        sign(name, mine, ask, identity, control, now)
      end

      # Every notebook the service is serving: one signature for each root
      # the caller holds that is not yet signed. Each line is handed to the
      # block as soon as it is known, the signed and already-signed ones
      # first, then one for each notebook skipped; so a root that cannot be
      # signed raises after the lines of the roots signed before it.
      def self.all(identity : Identity::Store, control : Control::Client = Control::Client.new,
                   now : Time = Time.utc, & : String ->) : Nil
        serving = rows(control).select { |row| row[2] == "serving" }
        return yield NONE_SERVED if serving.empty?
        roots = {} of String => Array({String, StatementAsk, Identity::Root})
        skipped = [] of String
        serving.each do |name, path, _|
          ask = ask(name, control)
          unless root = ask.root
            skipped << NO_ROOT.call(name)
            next
          end
          mine = identity.for_file(path)
          if mine.nil? || mine.fingerprint != root
            skipped << SKIPPED.call(name)
            next
          end
          (roots[root] ||= [] of {String, StatementAsk, Identity::Root}) << {name, ask, mine}
        end
        roots.each_value do |under|
          if under.all?(&.[1].held)
            yield Done.new(under.map(&.[0]).sort!, false).line
          else
            name, ask, mine = under.first
            yield sign(name, mine, ask, identity, control, now).line
          end
        end
        skipped.each { |line| yield line }
      end

      # The line `router accept` prints after the accepted one, for
      # notebook `name` whose half `mine` just signed: nil when it already
      # serves a statement. Never raises: the pairing is done, so a
      # statement that cannot be signed is a sentence saying how to sign it,
      # the same for every reason (Paul, 2622); `sign-key` says the reason.
      #
      # What reaches here, read off what it calls: `Refused` (the service's
      # own sentence, another user's socket, a socket path too long, an
      # answer over `Control::MAX_LINE` or not JSON, and, through `.call`,
      # no service, a dropped connection and an older service), and
      # `Control::Slow`. An answer this cannot read is a `Refused` too
      # (`.read`), and the signer raises only `Identity::SignRefused`,
      # which `.sign` turns into one.
      def self.after_accept(name : String, mine : Identity::Root, identity : Identity::Store, control : Control::Client,
                            now : Time = Time.utc) : String?
        ask = ask(name, control)
        root = ask.root || return NOT_SIGNED.call(name)
        return NOT_SIGNED.call(name) unless mine.fingerprint == root
        return nil if ask.held
        sign(name, mine, ask, identity, control, now).line
      rescue Refused | Control::Slow
        NOT_SIGNED.call(name)
      end

      private def self.sign(name : String, mine : Identity::Root, ask : StatementAsk, identity : Identity::Store,
                            control : Control::Client, now : Time) : Done
        # Later than the stored one, even when this computer's clock is behind
        # it. Wrapping, so no stored made-at can raise here: the service's own
        # floor answers one that is not later.
        made_at = {now.to_unix, (ask.after || 0_i64) &+ 1}.max
        # The terminal prints the sentence. The agent's own error goes with it
        # as the cause, so the router window can say which of no agent, a
        # silent agent or a declined confirm it was (plan 2745, HK6e).
        signature = begin
          identity.signer(mine).sign(Identity::HostStatementText.statement(mine.fingerprint, ask.host, made_at))
        rescue ex : Identity::KeyNotInAgent
          raise Refused.new(LOCKED.call(mine.name), cause: ex)
        rescue ex : Identity::SignRefused
          raise Refused.new(DID_NOT_SIGN, cause: ex)
        end
        answer = call(control, "keep-statement",
          {"name" => name, "made_at" => made_at.to_s, "signature" => Base64.strict_encode(signature)})
        Done.new(read("keep-statement") { answer["notebooks"].as_a.map(&.as_s) }, true)
      end

      private def self.ask(name : String, control : Control::Client) : StatementAsk
        answer = call(control, "statement-ask", {"name" => name})
        read("statement-ask") { StatementAsk.from_json(answer.to_json) }
      end

      # Each notebook the service lists, in its order: name, path and state.
      private def self.rows(control : Control::Client) : Array({String, String, String})
        answer = call(control, "list", {} of String => String)
        read("list") { answer.as_a.map { |row| {row["name"].as_s, row["path"].as_s, row["state"].as_s} } }
      end

      # What the block reads off the service's answer to `command`; an
      # answer of another shape is `Refused` with UNREADABLE.
      private def self.read(command : String, &)
        yield
      rescue JSON::ParseException | KeyError | TypeCastError
        raise Refused.new(UNREADABLE.call(command))
      end

      # The service's answer, with no service and a service from before
      # HK5 each turned into its sentence.
      private def self.call(control : Control::Client, command : String, args : Hash(String, String)) : JSON::Any
        control.call(command, args)
      rescue Control::Down
        raise Refused.new(NOT_RUNNING)
      rescue ex : Refused
        raise Refused.new(OLD_ROUTER) if ex.message.to_s.starts_with?("#{command.inspect} is not a router command")
        raise ex
      end
    end
  end
end
