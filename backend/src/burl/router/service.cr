require "json"
require "socket"
require "./settings"
require "./socket_path"
require "./control"

module Burl
  module Router
    # What the service asks of whatever answers a notebook's requests. The
    # service keeps the list and the control socket; a `Hosting` serves.
    # The default does not, so the list and the socket can be run and
    # checked before any notebook is served over HTTP.
    abstract class Hosting
      abstract def serve(notebook : Notebook) : Nil
      abstract def unserve(name : String) : Nil

      # "serving" while it answers requests, nil when it is not being
      # served at all.
      abstract def state(name : String) : String?
    end

    class NullHosting < Hosting
      def serve(notebook : Notebook) : Nil
      end

      def unserve(name : String) : Nil
      end

      def state(name : String) : String?
        nil
      end
    end

    # One line of `list`: a notebook and what the router is doing with it.
    struct Row
      include JSON::Serializable

      getter name : String
      getter path : String
      getter address : String
      getter state : String
      getter detail : String?

      def initialize(@name : String, @path : String, @address : String, @state : String, @detail : String? = nil)
      end
    end

    # The router service's control side (plan 1629, ROUTER-2): it owns the
    # list of attached notebooks while it runs, answers the commands that
    # `Control::Client` sends, and tells its `Hosting` what to serve.
    #
    # One service per socket. Starting a second is refused, and a socket
    # file a dead service left behind is replaced; a file that is not a
    # socket is never touched.
    class Service
      READ_TIMEOUT = 5.seconds

      getter socket_path : String

      def initialize(@settings : Settings, @hosting : Hosting = NullHosting.new,
                     @socket_path : String = SocketPath.default, @log : IO? = STDERR)
        @failed = {} of String => String
        @server = nil.as(UNIXServer?)
      end

      # Takes the socket, serves every notebook that is not paused and
      # whose file is there, and answers commands from a fibre until
      # `#close`. A notebook that fails to serve is reported as failed in
      # `list` and does not stop the others.
      def start : Nil
        path = SocketPath.check!(@socket_path)
        Dir.mkdir_p(File.dirname(path), 0o700)
        clear_stale!(path)
        server = UNIXServer.new(path)
        File.chmod(path, 0o600)
        @server = server
        @settings.notebooks.each { |notebook| serve!(notebook) }
        spawn(name: "router-control") { accept_loop(server) }
      end

      def close : Nil
        if server = @server
          @server = nil
          server.close
        end
        File.delete?(@socket_path)
      end

      # `list`, without the socket: what the service would answer.
      def rows : Array(Row)
        @settings.notebooks.map { |notebook| row(notebook) }
      end

      private def clear_stale!(path : String) : Nil
        info = File.info?(path, follow_symlinks: false)
        return unless info
        unless info.type.socket?
          raise Refused.new("#{path} exists and is not a socket, so the router will not replace it")
        end
        begin
          UNIXSocket.new(path).close
        rescue Socket::Error
          File.delete(path)
          return
        end
        raise Refused.new("a router service is already running: it answers at #{path}")
      end

      private def accept_loop(server : UNIXServer) : Nil
        while client = server.accept?
          spawn(name: "router-control-request") { handle(client) }
        end
      rescue IO::Error
        # `#close` closed the socket under the accept.
      end

      private def handle(client : UNIXSocket) : Nil
        client.read_timeout = READ_TIMEOUT
        client.write_timeout = READ_TIMEOUT
        line = client.gets(Control::MAX_LINE + 1)
        client << (line ? answer(line) : failure("an empty request")) << '\n'
        client.flush
      rescue IO::Error
        # The asker went away, or was too slow to be answered.
      ensure
        client.close
      end

      private def answer(line : String) : String
        return failure("a request over #{Control::MAX_LINE} bytes is refused") if line.bytesize > Control::MAX_LINE
        request = JSON.parse(line).as_h? || return failure("a request is one JSON object on a line")
        command = request["cmd"]?.try(&.as_s?) || return failure(%(a request names its command in "cmd"))
        %({"ok":true,"result":#{dispatch(command, request)}})
      rescue ex : JSON::ParseException
        failure("a request is one JSON object on a line")
      rescue ex : Refused | Settings::Unreadable
        failure(ex.message.to_s)
      end

      private def failure(message : String) : String
        {ok: false, error: message}.to_json
      end

      private def dispatch(command : String, request : Hash(String, JSON::Any)) : String
        case command
        when "list"   then rows.to_json
        when "attach" then attach(argument(request, "path"), request["name"]?.try(&.as_s?)).to_json
        when "detach" then detach(argument(request, "name")).to_json
        when "pause"  then pause(argument(request, "name")).to_json
        when "resume" then resume(argument(request, "name")).to_json
        else               raise Refused.new("#{command.inspect} is not a router command; they are list, attach, detach, pause and resume")
        end
      end

      private def argument(request : Hash(String, JSON::Any), key : String) : String
        request[key]?.try(&.as_s?) || raise Refused.new(%(this command needs "#{key}"))
      end

      private def attach(path : String, name : String?) : Row
        notebook = @settings.attach(path, name)
        serve!(notebook)
        row(notebook)
      end

      private def detach(name : String) : Row
        notebook = @settings.detach(name)
        @hosting.unserve(name)
        @failed.delete(name)
        row(notebook)
      end

      private def pause(name : String) : Row
        notebook = @settings.pause!(name, true)
        @hosting.unserve(name)
        @failed.delete(name)
        row(notebook)
      end

      private def resume(name : String) : Row
        notebook = @settings.pause!(name, false)
        serve!(notebook)
        row(notebook)
      end

      private def serve!(notebook : Notebook) : Nil
        @failed.delete(notebook.name)
        return if notebook.paused || !File.file?(notebook.path)
        @hosting.serve(notebook)
      rescue ex
        @failed[notebook.name] = ex.message.to_s
        @log.try { |io| io.puts "burl-router: #{notebook.name} was not served: #{ex.message}" }
      end

      private def row(notebook : Notebook) : Row
        address = notebook.address_path
        return Row.new(notebook.name, notebook.path, address, "missing", "the file is not there") unless File.file?(notebook.path)
        return Row.new(notebook.name, notebook.path, address, "paused") if notebook.paused
        if why = @failed[notebook.name]?
          return Row.new(notebook.name, notebook.path, address, "failed", why)
        end
        Row.new(notebook.name, notebook.path, address, @hosting.state(notebook.name) || "attached")
      end
    end
  end
end
