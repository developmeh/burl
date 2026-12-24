require "json"
require "./settings"
require "./socket_path"
require "./control"
require "./service"
require "./pairing_cli"
require "./menu"

module Burl
  module Router
    # `burl-backend router attach|detach|pause|resume|list`: the router's
    # list of notebooks from a terminal, the same commands the router
    # window sends. Each goes to the running service over its control
    # socket. With no service running the change is saved in the router's
    # settings file and the service serves it when it starts, because a
    # list that could only be edited while the service ran could not be
    # set up before the first start.
    module CLI
      OK      = 0
      REFUSED = 1

      USAGE = <<-TEXT
        usage: burl-backend router [--bind=ADDRESS] [--port=N]
               burl-backend router attach PATH[=NAME]
               burl-backend router detach NAME
               burl-backend router pause NAME
               burl-backend router resume NAME
               burl-backend router receive NAME on | off
               burl-backend router compact [--force] [NAME]
               burl-backend router upgrade NAME | all [--yes] [--no-backup]
               burl-backend router pairs
               burl-backend router accept ID
               burl-backend router refuse ID
               burl-backend router links NAME
               burl-backend router sign-out NAME ID
               burl-backend router stop
               burl-backend router stop NAME KEY
               burl-backend router revoke-key NAME KEY
               burl-backend router sign-key [NAME]
               burl-backend router lan on | off | status
               burl-backend router start NAME KEY
               burl-backend router menu
               burl-backend router list
        TEXT

      # `identity` is what `accept`, `revoke-key` and `sign-key` sign through: the caller's own agent.
      def self.run(argv : Array(String), stdout : IO, stderr : IO,
                   identity : Identity::Store = Identity::Store.new) : Int32
        args = argv[1..]? || [] of String
        show_usage = -> { usage(stderr) }
        case argv.first?
        when "attach"     then attach(args, stdout, stderr)
        when "detach"     then change("detach", "detached", args, stdout, stderr) { |settings, name| settings.detach(name) }
        when "pause"      then change("pause", "paused", args, stdout, stderr) { |settings, name| settings.pause!(name, true) }
        when "resume"     then change("resume", "resumed", args, stdout, stderr) { |settings, name| settings.pause!(name, false) }
        when "receive"    then receive(args, stdout, stderr)
        when "list"       then list(args, stdout, stderr)
        when "menu"       then menu(args, stdout, stderr)
        when "compact"    then compact(args, stdout, stderr)
        when "upgrade"    then upgrade(args, stdout, stderr)
        when "pairs"      then PairingCLI.pairs(args, stdout, stderr, show_usage)
        when "accept"     then PairingCLI.accept(args, identity, stdout, stderr, show_usage)
        when "refuse"     then PairingCLI.refuse(args, stdout, stderr, show_usage)
        when "links"      then SignInCLI.links(args, stdout, stderr, show_usage)
        when "sign-out"   then SignInCLI.sign_out(args, stdout, stderr, show_usage)
        when "stop"       then PairingCLI.stop(false, args, stdout, stderr, show_usage)
        when "revoke-key" then PairingCLI.revoke_key(args, identity, stdout, stderr, show_usage)
        when "sign-key"   then PairingCLI.sign_key(args, identity, stdout, stderr, show_usage)
        when "lan"        then lan(args, stdout, stderr)
        when "start"      then PairingCLI.stop(true, args, stdout, stderr, show_usage)
        else                   usage(stderr)
        end
      rescue ex : Refused | Settings::Unreadable | Control::Slow
        stderr.puts "burl-backend: #{ex.message}"
        REFUSED
      end

      private def self.usage(stderr : IO) : Int32
        stderr.puts USAGE
        REFUSED
      end

      # `PATH=NAME`, or `PATH`. The text after the last `=` is a name only
      # when it could be one, so a path with an `=` in it still works.
      def self.split(argument : String) : {String, String?}
        if cut = argument.rindex('=')
          name = argument[cut + 1..]
          return {argument[0, cut], name} if name.matches?(Settings::NAME)
        end
        {argument, nil}
      end

      private def self.attach(args : Array(String), stdout : IO, stderr : IO) : Int32
        return usage(stderr) unless args.size == 1
        file, name = split(args[0])
        path = File.expand_path(file)
        request = {"path" => path} of String => String
        name.try { |value| request["name"] = value }
        if reply = via_service("attach", request)
          row = Row.from_json(reply.to_json)
          stdout.puts "attached #{row.name} at #{row.address} (#{row.state})"
        else
          notebook = Settings.new.attach(path, name)
          stdout.puts "attached #{notebook.name} at #{notebook.address_path}; #{NOT_RUNNING}"
        end
        OK
      end

      NOT_RUNNING = "the router service is not running, so nothing serves it until it starts"

      private def self.change(command : String, done : String, args : Array(String), stdout : IO, stderr : IO,
                              & : Settings, String -> Notebook) : Int32
        return usage(stderr) unless args.size == 1
        name = args[0]
        if reply = via_service(command, {"name" => name})
          stdout.puts "#{done} #{Row.from_json(reply.to_json).name}"
        else
          stdout.puts "#{done} #{(yield Settings.new, name).name}; #{NOT_RUNNING}"
        end
        OK
      end

      # `receive NAME on|off` (plan 1702): whether a phone may send changes back
      # into one notebook. Saved like attach, pause and resume; a running
      # service serves the notebook again with the new choice.
      private def self.receive(args : Array(String), stdout : IO, stderr : IO) : Int32
        return usage(stderr) unless args.size == 2 && {"on", "off"}.includes?(args[1])
        name = args[0]
        wanted = args[1] == "on"
        verdict = ->(shown : String) { "#{shown} #{wanted ? "receives" : "does not receive"} changes from phones" }
        if reply = via_service("set-receive", {"name" => name, "on" => wanted.to_s})
          stdout.puts verdict.call(Row.from_json(reply.to_json).name)
        else
          stdout.puts "#{verdict.call(Settings.new.receive!(name, wanted).name)}; #{NOT_RUNNING}"
        end
        OK
      end

      # A compaction is seconds on a big notebook, so this waits far longer
      # than the other verbs do for an answer.
      COMPACT_TIMEOUT = 30.minutes

      # Asks the running router to compact one notebook, or every one it
      # serves, when each needs it (`--force`: whether or not). There is no
      # saved-list fallback: a router that is not running has nothing open,
      # and compacts what needs it when it stops.
      # `lan on|off|status` (plan 1629, D10): whether the service reaches the LAN
      # when it starts with no --bind. The choice is saved, never applied to a
      # running service, so a restart is what makes it take effect.
      private def self.lan(args : Array(String), stdout : IO, stderr : IO) : Int32
        return usage(stderr) unless args.size == 1
        case args[0]
        when "on", "off"
          wanted = args[0] == "on"
          if reply = via_service("set-lan", {"on" => wanted.to_s})
            stdout.puts "reaching the LAN: #{reply["lan_saved"].as_bool ? "on" : "off"} (saved)"
            lan_effect(stdout)
          else
            Settings.new.lan!(wanted)
            stdout.puts "reaching the LAN: #{wanted ? "on" : "off"} (saved); #{NOT_RUNNING}"
          end
        when "status"
          if reply = via_service("status", {} of String => String)
            stdout.puts "saved: #{reply["lan_saved"].as_bool ? "on" : "off"}"
            stdout.puts "running service: #{reply["bind"].as_s}:#{reply["port"].as_i64}#{reply["all_interfaces"].as_bool ? " (every interface)" : " (this machine only)"}"
            lan_effect(stdout, reply)
          else
            stdout.puts "saved: #{Settings.new.lan? ? "on" : "off"}"
            stdout.puts "running service: none (#{NOT_RUNNING})"
          end
        else
          return usage(stderr)
        end
        OK
      end

      # When the running service is bound differently from the saved choice,
      # says that the saved one waits for the restart.
      private def self.lan_effect(stdout : IO, reply : JSON::Any? = nil) : Nil
        reply ||= via_service("status", {} of String => String)
        return unless reply
        return if reply["lan_saved"].as_bool == reply["all_interfaces"].as_bool
        stdout.puts "the running service is bound to #{reply["bind"].as_s}:#{reply["port"].as_i64}; " \
                    "the saved choice takes effect when the router service restarts"
      end

      private def self.compact(args : Array(String), stdout : IO, stderr : IO) : Int32
        force = args.includes?("--force")
        names = args.reject { |argument| argument == "--force" }
        return usage(stderr) if names.size > 1 || names.any?(&.starts_with?("--"))
        request = {} of String => String
        names.first?.try { |name| request["name"] = name }
        request["force"] = "true" if force
        reply = begin
          Control::Client.new(timeout: COMPACT_TIMEOUT).call("compact", request)
        rescue Control::Down
          stderr.puts "burl-backend: #{NOT_RUNNING_COMPACT}"
          return REFUSED
        end
        done = Array(Compacted).from_json(reply.to_json)
        stdout.puts "no notebook is being served" if done.empty?
        done.each { |each| stdout.puts each.sentence }
        OK
      end

      NOT_RUNNING_COMPACT = "the router service is not running; it compacts what needs it when it stops"

      # What the macOS menu bar item shows, as one JSON line (`Menu`). It succeeds when no service answers:
      # "not running" is the answer the item needs then, not an error.
      private def self.menu(args : Array(String), stdout : IO, stderr : IO) : Int32
        return usage(stderr) unless args.empty?
        list = via_service("list", {} of String => String)
        pairs = list ? via_service("pairs", {} of String => String) : nil
        stdout.puts Menu.for(list, pairs).to_json
        OK
      end

      private def self.list(args : Array(String), stdout : IO, stderr : IO) : Int32
        return usage(stderr) unless args.empty?
        if reply = via_service("list", {} of String => String)
          table(Array(Row).from_json(reply.to_json), stdout)
        else
          table(saved_rows, stdout)
          stdout.puts "(#{NOT_RUNNING}; this is the saved list)"
        end
        OK
      end

      # What the saved list says when no service can be asked.
      private def self.saved_rows : Array(Row)
        Settings.new.notebooks.map do |notebook|
          state = if !File.file?(notebook.path)
                    "missing"
                  elsif notebook.paused
                    "paused"
                  else
                    "not serving"
                  end
          Row.new(notebook.name, notebook.path, notebook.address_path, state, nil, notebook.receive)
        end
      end

      private def self.table(rows : Array(Row), stdout : IO) : Nil
        return stdout.puts("no notebook is attached") if rows.empty?
        # Plan 1723 UPGRADE: each notebook's format beside the router's own,
        # so an older one can be seen, and upgraded, from a terminal.
        stdout.puts "router: burl-backend v#{Migrate::CURRENT_VERSION}"
        name_width = rows.max_of(&.name.size)
        state_width = rows.max_of(&.state.size)
        address_width = rows.max_of(&.address.size)
        rows.each do |row|
          format = row.format.try { |version| "v#{version}" } || "-"
          stdout.puts "#{row.name.ljust(name_width)}  #{row.state.ljust(state_width)}  #{format.ljust(3)}  " \
                      "#{row.address.ljust(address_width)}  #{row.path}"
          why = row.detail || upgrade_hint(row)
          why.try { |text| stdout.puts "#{" " * name_width}  #{text}" }
          # Plan 2622, HK5b: only a service that says the key is not signed; nil says nothing.
          stdout.puts "#{" " * name_width}  #{Statement::ROW.call(row.name)}" if row.key_signed == false
        end
      end

      # What to run for a notebook older than this router, when nothing
      # else is said about it.
      private def self.upgrade_hint(row : Row) : String?
        version = row.format || return nil
        return nil unless version < Migrate::CURRENT_VERSION
        "format v#{version} is older than this router (v#{Migrate::CURRENT_VERSION}); " \
        "run `burl-backend router upgrade #{row.name}`"
      end

      # The service's answer, or nil when none is running.
      private def self.via_service(command : String, args : Hash(String, String)) : JSON::Any?
        Control::Client.new.call(command, args)
      rescue Control::Down
        nil
      end
    end
  end
end
