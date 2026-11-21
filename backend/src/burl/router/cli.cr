require "json"
require "./settings"
require "./socket_path"
require "./control"
require "./service"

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
               burl-backend router list
        TEXT

      def self.run(argv : Array(String), stdout : IO, stderr : IO) : Int32
        args = argv[1..]? || [] of String
        case argv.first?
        when "attach" then attach(args, stdout, stderr)
        when "detach" then change("detach", "detached", args, stdout, stderr) { |settings, name| settings.detach(name) }
        when "pause"  then change("pause", "paused", args, stdout, stderr) { |settings, name| settings.pause!(name, true) }
        when "resume" then change("resume", "resumed", args, stdout, stderr) { |settings, name| settings.pause!(name, false) }
        when "list"   then list(args, stdout, stderr)
        else               usage(stderr)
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
          Row.new(notebook.name, notebook.path, notebook.address_path, state)
        end
      end

      private def self.table(rows : Array(Row), stdout : IO) : Nil
        return stdout.puts("no notebook is attached") if rows.empty?
        name_width = rows.max_of(&.name.size)
        state_width = rows.max_of(&.state.size)
        address_width = rows.max_of(&.address.size)
        rows.each do |row|
          stdout.puts "#{row.name.ljust(name_width)}  #{row.state.ljust(state_width)}  " \
                      "#{row.address.ljust(address_width)}  #{row.path}"
          row.detail.try { |why| stdout.puts "#{" " * name_width}  #{why}" }
        end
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
