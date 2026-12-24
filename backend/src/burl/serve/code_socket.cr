require "json"
require "../json_whole"
require "socket"
require "../paths"
require "../peer_uid"
require "../code_words"
require "./gate"

module Burl
  module Serve
    # The socket `burl-backend code` asks a running serve about its code
    # (N4 part D, REVIEW 2037; REVIEW 2939). Off a terminal serve prints no
    # codes, so this is how a serve under a unit is paired from.
    #
    # One socket per serve, named by its port, beside the router's:
    # `$XDG_RUNTIME_DIR/burl-serve-<port>.sock`, or the config directory
    # where there is no XDG_RUNTIME_DIR (macOS). It answers two commands,
    # `code`, which only reads, and `show`, which starts the code showing
    # or starts its span over. Each answers one JSON line, the router's
    # control protocol. Only the user running serve gets an answer: the
    # file is 0600 in a 0700 directory, and each connection's user is also
    # asked of the kernel (`PeerUid`), which still holds when the directory
    # is shared or before the file's mode is set. The asking side asks the
    # same of the serve before it sends anything.
    class CodeSocket
      MAX_LINE     = 4096
      READ_TIMEOUT = 5.seconds
      # How long the asking side waits for each socket, so one that answers
      # nothing does not hold up the rest.
      ASK_TIMEOUT = 2.seconds
      LIMIT       = {% if flag?(:darwin) %} 104 {% else %} 108 {% end %}

      # Something already answers at this socket: another serve on the same
      # port, bound to a different address.
      class Taken < Exception; end

      # Nothing answers at the socket.
      class Down < Exception; end

      # The serve answered no, with its own sentence.
      class Refused < Exception; end

      # What a serve says about its code. `code` and `seconds_left` are nil
      # while none shows; `showing_left` is nil too for a gate that shows its
      # code for as long as it runs.
      record Answer, notebook : String, code : String?, seconds_left : Int32?, showing_left : Int32?,
        asked : String? = nil

      getter path : String
      # The only user given a code; settable so a spec can prove the refusal.
      # The serve's sentence about the phone that asked, while it has one.
      @asked : Proc(String?)? = nil
      setter asked

      property expected_uid : UInt32 = PeerUid.own

      def self.dir : String
        ENV["XDG_RUNTIME_DIR"]?.presence || Paths.config_dir
      end

      def self.path(port : Int32, dir : String = self.dir) : String
        File.join(dir, "burl-serve-#{port}.sock")
      end

      # Every serve's socket in `dir`, in port order.
      def self.all(dir : String = self.dir) : Array(String)
        Dir.glob(File.join(dir, "burl-serve-*.sock"))
          .sort_by { |path| File.basename(path)[/\d+/]?.try(&.to_i) || 0 }
      end

      def initialize(@gate : Gate, @notebook : String, port : Int32, dir : String = CodeSocket.dir,
                     @log : IO? = nil)
        @path = CodeSocket.path(port, dir)
        @server = nil.as(UNIXServer?)
      end

      def start : self
        raise Taken.new("the socket path #{@path} is #{@path.bytesize} bytes, over this system's #{LIMIT - 1}") unless @path.bytesize < LIMIT
        Dir.mkdir_p(File.dirname(@path), 0o700)
        clear_stale!
        server = UNIXServer.new(@path)
        File.chmod(@path, 0o600)
        @server = server
        spawn(name: "serve-code-socket") { accept_loop(server) }
        self
      end

      def close : Nil
        if server = @server
          @server = nil
          server.close
          File.delete?(@path)
        end
      end

      # A dead socket is replaced; a live one, or a file that is not a
      # socket, is never touched.
      private def clear_stale! : Nil
        info = File.info?(@path, follow_symlinks: false) || return
        raise Taken.new("#{@path} exists and is not a socket, so serve will not replace it") unless info.type.socket?
        begin
          UNIXSocket.new(@path).close
        rescue Socket::Error
          File.delete(@path)
          return
        end
        raise Taken.new("a serve is already running: it answers at #{@path}")
      end

      private def accept_loop(server : UNIXServer) : Nil
        while client = server.accept?
          spawn handle(client), name: "serve-code-request"
        end
      rescue IO::Error
        # `#close` closed the socket under the accept.
      end

      private def handle(client : UNIXSocket) : Nil
        client.read_timeout = READ_TIMEOUT
        client.write_timeout = READ_TIMEOUT
        reply = if PeerUid.allowed?(client, @expected_uid)
                  answer(client.gets(MAX_LINE + 1))
                else
                  failure(CodeWords::SERVE_OTHER)
                end
        client << reply << '\n'
        client.flush
      rescue IO::Error
        # The asker went away, or was too slow to be answered.
      ensure
        client.close
      end

      private def answer(line : String?) : String
        return failure(CodeWords::ONLY_CODE) unless line && line.bytesize <= MAX_LINE
        case JSON.parse(line).as_h?.try(&.["cmd"]?).try(&.as_s?)
        when "code" then state
        when "show" then show
        else             failure(CodeWords::ONLY_CODE)
        end
      rescue JSON::ParseException
        failure(CodeWords::ONLY_CODE)
      end

      private def show : String
        if @gate.on_demand?
          @gate.show!
          @log.try(&.puts(CodeWords.shown_log(@gate.show_for, "on the socket")))
        end
        state
      end

      private def state : String
        left = @gate.showing_seconds_left
        showing = @gate.showing?
        result = JSON.build do |json|
          json.object do
            json.field "notebook", @notebook
            json.field "showing", showing
            if showing
              json.field "code", @gate.code
              json.field "seconds_left", @gate.seconds_remaining
              left.try { |seconds| json.field "showing_left", seconds }
              @asked.try(&.call).try { |sentence| json.field "asked", sentence }
            end
          end
        end
        %({"ok":true,"result":#{result}})
      end

      private def failure(message : String) : String
        {ok: false, error: message}.to_json
      end

      # The asking half: sends `command` to the serve at `path`. Raises `Down`
      # when nothing answers there and `Refused` with the serve's own
      # sentence when it says no, or when the serve there runs as another
      # user than `expected_uid`, which is sent nothing.
      def self.ask(path : String, command : String = "code", timeout : Time::Span = ASK_TIMEOUT,
                   expected_uid : UInt32 = PeerUid.own) : Answer
        socket = begin
          UNIXSocket.new(path)
        rescue Socket::Error
          raise Down.new("nothing answers at #{path}")
        end
        begin
          raise Refused.new(CodeWords::SERVE_OTHER) unless PeerUid.allowed?(socket, expected_uid)
          socket.read_timeout = timeout
          socket.write_timeout = timeout
          socket << {cmd: command}.to_json << '\n'
          socket.flush
          line = socket.gets(MAX_LINE + 1) || raise Down.new("#{path} closed without answering")
          reply = JSON.parse(line)
          raise Refused.new(reply["error"]?.try(&.as_s?) || "no answer") unless reply["ok"]?.try(&.as_bool?)
          result = reply["result"]
          Answer.new(result["notebook"].as_s, result["code"]?.try(&.as_s), JsonWhole.of(result["seconds_left"]?),
            JsonWhole.of(result["showing_left"]?), result["asked"]?.try(&.as_s))
        rescue ex : IO::Error | JSON::ParseException | KeyError | TypeCastError
          raise Down.new("#{path} did not answer: #{ex.message}")
        ensure
          socket.close
        end
      end
    end
  end
end
