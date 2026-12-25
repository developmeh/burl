require "json"
require "base64"
require "socket"
require "./settings"
require "./socket_path"
require "./control"
require "./wire"
require "../peer_uid"
require "../code_words"
require "../upgrade"
require "../terminal_text"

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

      # Why `notebook` would not be opened now, read off its header without
      # opening it, or nil when it would be.
      def refusal(notebook : Notebook) : String?
        nil
      end

      # Whether another process holds the notebook's write lock now, asked
      # without waiting for it.
      def locked?(notebook : Notebook) : Bool
        false
      end

      # Compacts NAME's notebook (every served one when nil), when it needs
      # it or when `force`, and says what happened to each. The default
      # serves nothing, so it compacts nothing.
      def compact(name : String?, force : Bool) : Array(Compacted)
        [] of Compacted
      end

      # The pair requests waiting in the notebooks it serves (plan 1629,
      # ROUTER-3). The default serves nothing, so nothing waits.
      def pairs : Array(Pending)
        [] of Pending
      end

      # Accepts request `id` with home's half, signed by the caller, and
      # refuses it; each says which notebook it was in.
      def accept_pair(id : String, half : Bytes) : String
        raise Refused.new("no pair request #{id} is waiting: this serves no notebook")
      end

      def refuse_pair(id : String) : String
        raise Refused.new("no pair request #{id} is waiting: this serves no notebook")
      end

      # Home's root's statement for this computer's host key (plan 2622,
      # HK5): what a caller needs to sign one for notebook `name`, and
      # keeping one it signed, made at `made_at`; the notebooks that then
      # serve it. The default serves nothing, so it keeps nothing.
      def statement_ask(name : String) : StatementAsk
        raise Refused.new("#{name} is not being served, so this computer's key cannot be signed for it")
      end

      def keep_statement(name : String, made_at : Int64, signature : Bytes) : Array(String)
        raise Refused.new("#{name} is not being served, so this computer's key cannot be signed for it")
      end

      # Whether serving notebook `name` serves home's root's statement for
      # this computer's key (plan 2622, HK5b); nil when there is no root to
      # sign one. The default says nothing.
      def key_signed(name : String) : Bool?
        nil
      end

      # Ends `key`'s key in notebook `name`, signed by home; the rows written.
      def revoke_key(name : String, key : String, signature : Bytes) : Int32
        raise Refused.new("#{name} is not being served, so its keys cannot be ended")
      end

      # The keys linked in notebook `name`, and its code with the seconds left.
      def links(name : String) : Array(LinkRow)
        raise Refused.new("#{name} is not being served, so its links cannot be listed")
      end

      def code(name : String) : {String, Int32}
        raise Refused.new("#{name} is not being served, so it has no code")
      end

      # Whether notebook `name`'s code shows, and starting or ending it (plan 2583, PF1).
      def code_state(name : String) : CodeState
        raise Refused.new("#{name} is not being served, so it has no code")
      end

      def show_code(name : String) : CodeState
        raise Refused.new("#{name} is not being served, so it has no code")
      end

      def hide_code(name : String) : CodeState
        raise Refused.new("#{name} is not being served, so it has no code")
      end

      # A browser's sign-ins (plan 2583, PF4). The default serves nothing,
      # so nothing waits and nothing is signed in.
      def sign_in_requests : Array(SignInRequest)
        [] of SignInRequest
      end

      def allow_sign_in(id : String) : String
        raise Refused.new("no sign-in #{id} is waiting: this serves no notebook")
      end

      def reject_sign_in(id : String) : String
        raise Refused.new("no sign-in #{id} is waiting: this serves no notebook")
      end

      def sign_ins(name : String) : Array(SignInRow)
        raise Refused.new("#{name} is not being served, so no browser is signed in to it")
      end

      def sign_out(name : String, id : String) : Bool
        raise Refused.new("#{name} is not being served, so no browser is signed in to it")
      end

      # Sets or clears `key`'s Stop in notebook `name`; whether it is now stopped.
      def stop_key(name : String, key : String, stop : Bool) : Bool
        raise Refused.new("#{name} is not being served, so its Stop list cannot be changed")
      end

      # Plan 1702: what notebook `name` receives and holds, the forks it holds for a phone, and forgetting one.
      def receiving(name : String) : Receiving
        raise Refused.new("#{name} is not being served, so it has nothing to receive")
      end

      def held_forks(name : String, sized : Bool = true) : Array(HeldFork)
        raise Refused.new("#{name} is not being served, so it holds no forks")
      end

      def forget_fork(name : String, copy_id : String) : Bool
        raise Refused.new("#{name} is not being served, so it holds no forks")
      end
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

    # One notebook's answer to `compact`: `state` is "compacted", "nothing to
    # compact", or why it was not (held by another process, say). The
    # sizes are the file's before and after, and `seconds` the time the
    # whole process stood still for it (burl-backend(1), router).
    struct Compacted
      include JSON::Serializable

      getter name : String
      getter state : String
      getter bytes_before : Int64
      getter bytes_after : Int64
      getter seconds : Float64

      # The two states that are not a refusal. `Serve::Compaction` spells the
      # same two, and a spec holds them equal; this file does not require
      # `serve`, so that a program that only talks to the service need not.
      COMPACTED = "compacted"
      NOTHING   = "nothing to compact"

      def nothing? : Bool
        state == NOTHING
      end

      # One line for a terminal or a journal.
      def sentence : String
        case state
        when COMPACTED then "#{name}: compacted, #{bytes_before} -> #{bytes_after} bytes, #{seconds.round(1)} s"
        when NOTHING   then "#{name}: nothing worth compacting"
        else                "#{name}: not compacted (#{state})"
        end
      end

      def initialize(@name : String, @state : String, @bytes_before : Int64, @bytes_after : Int64, @seconds : Float64)
      end
    end

    # What `status` answers (plan 1629): this service as it is running now.
    # `bind` and `port` are what it bound, `lan_saved` the saved choice, so a
    # window can say a change takes effect at the restart when they differ.
    struct Status
      include JSON::Serializable

      getter host : String
      getter bind : String
      getter port : Int32
      getter all_interfaces : Bool
      getter up_seconds : Int32
      getter notebooks : Int32
      getter serving : Int32
      getter lan_saved : Bool

      def initialize(@host : String, @bind : String, @port : Int32, @all_interfaces : Bool, @up_seconds : Int32,
                     @notebooks : Int32, @serving : Int32, @lan_saved : Bool)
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
      # Whether a phone may send changes back into the notebook (plan 1702).
      getter receive : Bool = false
      # The notebook format stamped in the file, read off its header; nil
      # when there is no file or it is not a notebook (plan 1723 UPGRADE:
      # `router list` shows it beside the router's own).
      getter format : Int32? = nil
      # Plan 2622, HK5b: for a serving notebook, whether this computer's key
      # is signed for it; nil when it is not serving, when its file reads no
      # root, and from a service that does not say. The terminal prints it;
      # the router window does not read it until its frames are drawn (HK6).
      getter key_signed : Bool? = nil

      def initialize(@name : String, @path : String, @address : String, @state : String, @detail : String? = nil,
                     @receive : Bool = false, @key_signed : Bool? = nil)
        @format = File.file?(@path) ? Migrate.stamped_version(@path) : nil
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

      # How often a notebook left for its format is looked at again.
      LOOK_EVERY = 3.seconds

      getter socket_path : String

      # Called once after a `stop` has been answered and its connection closed.
      property on_stop : Proc(Nil)? = nil

      # Where the service listens, set by whatever bound it (`Run.start`); nil
      # until then.
      property bound : Socket::IPAddress? = nil

      # The only user the socket answers (N4 part D). The file's mode keeps
      # others out only while its directory stays private and only once the
      # mode is set; the kernel's word on who connected holds in both cases.
      # Settable so a spec can prove the refusal.
      property expected_uid : UInt32 = PeerUid.own

      def initialize(@settings : Settings, @hosting : Hosting = NullHosting.new,
                     @socket_path : String = SocketPath.default, @log : IO? = TerminalText::ERROR)
        @failed = {} of String => String
        @behind = Set(String).new
        @busy = Set(String).new
        @stop_requested = false
        @started = nil.as(Time::Instant?)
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
        @started = Time.instant
        @settings.notebooks.each { |notebook| serve!(notebook) }
        spawn(name: "router-look") { look_on(server) }
        spawn(name: "router-control") { accept_loop(server) }
      end

      # The saved LAN choice (`Settings#lan?`), for whoever binds the service.
      def lan_saved? : Bool
        @settings.lan?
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
        look_again
        @settings.notebooks.map { |notebook| row(notebook) }
      end

      # A refused notebook may be upgraded, or a locked one let go, at any
      # time, and nothing tells this service.
      private def look_on(server : UNIXServer) : Nil
        while @server == server
          sleep LOOK_EVERY
          look_again
        end
      end

      # Serves each notebook left for its format or a lock that would now open,
      # and gives the others today's reason. One header read for each, and for a
      # locked one a try at its lock that does not wait: an open would hold this
      # thread for the whole busy timeout.
      private def look_again : Nil
        return if @behind.empty?
        @settings.notebooks.each do |notebook|
          next unless @behind.includes?(notebook.name) && File.file?(notebook.path)
          if why = @hosting.refusal(notebook)
            @failed[notebook.name] = why
          else
            next if @busy.includes?(notebook.name) && @hosting.locked?(notebook)
            serve!(notebook)
          end
        end
      end

      private def clear_stale!(path : String) : Nil
        info = File.info?(path, follow_symlinks: false)
        return unless info
        unless info.type.socket?
          raise Refused.new("#{path} exists and is not a socket, so the router will not replace it")
        end
        begin
          answering = UNIXSocket.new(path)
        rescue Socket::Error
          File.delete(path)
          return
        end
        ours = PeerUid.allowed?(answering, @expected_uid)
        answering.close
        # A live socket another user holds is not this user's service.
        raise Refused.new(CodeWords::ROUTER_OTHER) unless ours
        raise AlreadyRunning.new("a router service is already running: it answers at #{path}")
      end

      private def accept_loop(server : UNIXServer) : Nil
        while client = server.accept?
          # A call, not a block: a block reads `client` when its fiber starts,
          # by when this loop has taken the next connection (or nil on close).
          spawn handle(client), name: "router-control-request"
        end
      rescue IO::Error
        # `#close` closed the socket under the accept.
      end

      private def handle(client : UNIXSocket) : Nil
        client.read_timeout = READ_TIMEOUT
        client.write_timeout = READ_TIMEOUT
        reply = if PeerUid.allowed?(client, @expected_uid)
                  line = client.gets(Control::MAX_LINE + 1)
                  line ? answer(line) : failure("an empty request")
                else
                  failure(CodeWords::ROUTER_OTHER)
                end
        client << reply << '\n'
        client.flush
      rescue IO::Error
        # The asker went away, or was too slow to be answered.
      ensure
        client.close
        if @stop_requested
          @stop_requested = false
          @on_stop.try(&.call)
        end
      end

      private def answer(line : String) : String
        return failure("a request over #{Control::MAX_LINE} bytes is not allowed") if line.bytesize > Control::MAX_LINE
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
        when "list"        then rows.to_json
        when "attach"      then attach(argument(request, "path"), request["name"]?.try(&.as_s?)).to_json
        when "detach"      then detach(argument(request, "name")).to_json
        when "pause"       then pause(argument(request, "name")).to_json
        when "resume"      then resume(argument(request, "name")).to_json
        when "compact"     then compact(request["name"]?.try(&.as_s?), request["force"]?.try(&.as_s?) == "true").to_json
        when "pairs"       then @hosting.pairs.to_json
        when "accept"      then accept(argument(request, "id"), argument(request, "half")).to_json
        when "refuse"      then {notebook: @hosting.refuse_pair(argument(request, "id"))}.to_json
        when "revoke-key"  then revoke_key(argument(request, "name"), argument(request, "key"), argument(request, "signature")).to_json
        when "stop"        then stop.to_json
        when "status"      then status.to_json
        when "links"       then links(argument(request, "name")).to_json
        when "code"        then code(argument(request, "name")).to_json
        when "stop-key"    then stop_key(argument(request, "name"), argument(request, "key"), true).to_json
        when "start-key"   then stop_key(argument(request, "name"), argument(request, "key"), false).to_json
        when "set-lan"     then set_lan(request["on"]?).to_json
        when "set-receive" then set_receive(argument(request, "name"), request["on"]?).to_json
        when "receiving"   then receiving(argument(request, "name")).to_json
        when "forks"       then forks(argument(request, "name"), request["sizes"]?.try(&.as_s?) != "no").to_json
        when "forget-fork" then forget_fork(argument(request, "name"), argument(request, "copy")).to_json
        when "upgrade"     then upgrade(argument(request, "name"), request["backup"]?.try(&.as_s?) != "false").to_json
        else                    dispatch_codes_and_sign_ins(command, request)
        end
      end

      # The commands for a code that shows on demand and for a browser's
      # sign-ins (plan 2583, PF1 and PF4), apart from `#dispatch` so neither
      # case grows past what one reader takes in.
      private def dispatch_codes_and_sign_ins(command : String, request : Hash(String, JSON::Any)) : String
        case command
        when "code-state"       then code_state(argument(request, "name"), :read).to_json
        when "show-code"        then code_state(argument(request, "name"), :show).to_json
        when "hide-code"        then code_state(argument(request, "name"), :hide).to_json
        when "sign-in-requests" then @hosting.sign_in_requests.to_json
        when "allow-sign-in"    then {notebook: @hosting.allow_sign_in(argument(request, "id"))}.to_json
        when "reject-sign-in"   then {notebook: @hosting.reject_sign_in(argument(request, "id"))}.to_json
        when "sign-ins"         then signed_in(argument(request, "name")).to_json
        when "sign-out"         then sign_out(argument(request, "name"), argument(request, "id")).to_json
        when "code-uses"        then code_uses(argument(request, "name")).to_json
        when "clear-code-uses"  then clear_code_uses(argument(request, "name"), argument(request, "seen")).to_json
        when "end-code-access"  then end_code_access(argument(request, "name"), argument(request, "seen")).to_json
        when "statement-ask"    then statement_ask(argument(request, "name")).to_json
        when "keep-statement"   then keep_statement(argument(request, "name"), argument(request, "made_at"), argument(request, "signature")).to_json
        else                         raise Refused.new("#{command.inspect} is not a router command; they are list, attach, detach, pause, resume, compact, pairs, accept, refuse, revoke-key, stop, status, set-lan, links, code, code-state, show-code, hide-code, sign-in-requests, allow-sign-in, reject-sign-in, sign-ins, sign-out, code-uses, clear-code-uses, end-code-access, stop-key, start-key, statement-ask, keep-statement and upgrade")
        end
      end

      private def argument(request : Hash(String, JSON::Any), key : String) : String
        request[key]?.try(&.as_s?) || raise Refused.new(%(this command needs "#{key}"))
      end

      # Ends one key in one notebook (plan 411, SLICE F4b): the signature is home's, made
      # by the caller's agent, because this service holds no key.
      private def revoke_key(name : String, key : String, signature : String) : {notebook: String, key: String, revoked: Int32}
        @settings.notebooks.find { |notebook| notebook.name == name } ||
          raise Refused.new("no notebook is attached as #{name.inspect}")
        bytes = begin
          Base64.decode(signature)
        rescue Base64::Error
          raise Refused.new("the signature is not base64")
        end
        {notebook: name, key: key, revoked: @hosting.revoke_key(name, key, bytes)}
      end

      # `statement-ask` and `keep-statement` (plan 2622, HK5): home's root's
      # statement for this computer's host key, signed by the caller's agent,
      # because this service holds no key and signs nothing.
      private def statement_ask(name : String) : StatementAsk
        attached!(name)
        @hosting.statement_ask(name)
      end

      private def keep_statement(name : String, made_at : String, signature : String) : {notebooks: Array(String)}
        attached!(name)
        at = made_at.to_i64? || raise Refused.new("made_at is whole seconds since the epoch")
        bytes = begin
          Base64.decode(signature)
        rescue Base64::Error
          raise Refused.new("the signature is not base64")
        end
        {notebooks: @hosting.keep_statement(name, at, bytes)}
      end

      # `links`: the keys linked in one notebook, for the window's page.
      private def links(name : String) : Array(LinkRow)
        attached!(name)
        @hosting.links(name)
      end

      # `code`: one notebook's code and the seconds it has left.
      private def code(name : String) : {code: String, seconds_left: Int32}
        attached!(name)
        code, left = @hosting.code(name)
        {code: code, seconds_left: left}
      end

      # `code-state` reads whether one notebook's code shows and never starts
      # it, because the window asks every 2 seconds; `show-code` starts it,
      # or starts it over, and `hide-code` ends it (plan 2583, PF1).
      private def code_state(name : String, act : Symbol) : CodeState
        attached!(name)
        case act
        when :show then @hosting.show_code(name)
        when :hide then @hosting.hide_code(name)
        else            @hosting.code_state(name)
        end
      end

      # `sign-ins`: the browsers signed in to one notebook (plan 2583, PF4).
      private def signed_in(name : String) : Array(SignInRow)
        attached!(name)
        @hosting.sign_ins(name)
      end

      # `sign-out`: ends one browser's sign-in to one notebook at once (plan 2583, PF4).
      private def sign_out(name : String, id : String) : {notebook: String, id: String}
        attached!(name)
        raise Refused.new("no browser with sign-in #{id} is signed in to #{name}") unless @hosting.sign_out(name, id)
        {notebook: name, id: id}
      end

      # `receiving`, `forks` and `forget-fork`: the window's Receiving section and its Held forks page.
      private def receiving(name : String) : Receiving
        attached!(name)
        @hosting.receiving(name)
      end

      private def forks(name : String, sized : Bool) : Array(HeldFork)
        attached!(name)
        @hosting.held_forks(name, sized)
      end

      private def forget_fork(name : String, copy_id : String) : {forgot: Bool}
        attached!(name)
        {forgot: @hosting.forget_fork(name, copy_id)}
      end

      # `stop-key` and `start-key`: one key's Stop in one notebook.
      private def stop_key(name : String, key : String, stop : Bool) : {notebook: String, key: String, stopped: Bool}
        attached!(name)
        {notebook: name, key: key, stopped: @hosting.stop_key(name, key, stop)}
      end

      private def attached!(name : String) : Nil
        @settings.notebooks.find { |notebook| notebook.name == name } ||
          raise Refused.new("no notebook is attached as #{name.inspect}")
      end

      # `status`: this service as it runs now.
      private def status : Status
        address = @bound
        bind = address.try(&.address) || "not listening"
        wide = address.try { |a| a.address == "0.0.0.0" || a.address == "::" } || false
        up = @started.try { |at| (Time.instant - at).total_seconds.to_i } || 0
        Status.new(System.hostname, bind, address.try(&.port) || 0, wide, up,
          @settings.notebooks.size, rows.count { |row| row.state == "serving" }, @settings.lan?)
      end

      # `set-lan`: saves the choice and rebinds nothing; it is read when the
      # service next starts with no --bind. `on` is a JSON boolean, or the
      # text "true" or "false", which is what `Control::Client` sends.
      private def set_lan(value : JSON::Any?) : {lan_saved: Bool}
        {lan_saved: @settings.lan!(flag(value))}
      end

      # A command's `on`: a JSON boolean, or the text "true" or "false".
      private def flag(value : JSON::Any?) : Bool
        raise Refused.new(%(this command needs "on")) unless value
        on = value.as_bool?
        if on.nil? && (text = value.as_s?)
          on = {"true" => true, "false" => false}[text]?
        end
        raise Refused.new(%("on" must be true or false)) if on.nil?
        on
      end

      # `set-receive`: saves whether a phone may send changes back into one
      # notebook, and serves it again so the notebook answers with the new
      # choice. A paused notebook stays unserved; it takes the choice when it
      # resumes.
      private def set_receive(name : String, value : JSON::Any?) : Row
        on = flag(value)
        notebook = @settings.receive!(name, on)
        @hosting.unserve(name)
        serve!(notebook)
        row(notebook)
      end

      # `stop`: answers, then asks whoever runs this service to shut it down
      # (`#on_stop`), as a SIGTERM would. Nothing is detached.
      private def stop : {stopping: Bool}
        raise Refused.new("this service was not started in a way that can be stopped from the socket") unless @on_stop
        @stop_requested = true
        {stopping: true}
      end

      private def accept(id : String, half : String) : {notebook: String}
        bytes = begin
          Base64.decode(half)
        rescue Base64::Error
          raise Refused.new("a half is base64 text")
        end
        {notebook: @hosting.accept_pair(id, bytes)}
      end

      # Runs in this process's one thread, so while it runs the router
      # answers nothing: not this notebook's requests and not any other's.
      # A request that arrives meanwhile is answered after it.
      private def compact(name : String?, force : Bool) : Array(Compacted)
        if name
          @settings.notebooks.find { |notebook| notebook.name == name } ||
            raise Refused.new("no notebook is attached as #{name.inspect}")
        end
        @hosting.compact(name, force)
      end

      # `upgrade` (plan 1723 UPGRADE): brings one attached notebook older
      # than this build up to its format (`Upgrade.run`), then serves it.
      # The service never opened it, since an older notebook is refused
      # before it is opened (`Hosts#serve`), so it holds nothing that would
      # make the file look open elsewhere. Runs in this process's one
      # thread, as `compact` does.
      private def upgrade(name : String, backup : Bool) : Upgrade::Outcome
        notebook = @settings.notebooks.find { |each| each.name == name } ||
                   raise Refused.new("no notebook is attached as #{name.inspect}")
        outcome = Upgrade.run(notebook.path, backup: backup)
        # A window may have upgraded it first.
        unserved = outcome.verdict.current? && @hosting.state(name).nil?
        serve!(notebook) if outcome.upgraded? || unserved
        outcome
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
        @behind.delete(name)
        row(notebook)
      end

      private def pause(name : String) : Row
        notebook = @settings.pause!(name, true)
        @hosting.unserve(name)
        @failed.delete(name)
        @behind.delete(name)
        row(notebook)
      end

      private def resume(name : String) : Row
        notebook = @settings.pause!(name, false)
        serve!(notebook)
        row(notebook)
      end

      private def serve!(notebook : Notebook) : Nil
        @failed.delete(notebook.name)
        @behind.delete(notebook.name)
        @busy.delete(notebook.name)
        return if notebook.paused || !File.file?(notebook.path)
        @hosting.serve(notebook)
      rescue ex : Database::OpenBusy
        @behind << notebook.name
        @busy << notebook.name
        not_served(notebook, ex)
      rescue ex : OtherFormat
        @behind << notebook.name
        not_served(notebook, ex)
      rescue ex
        not_served(notebook, ex)
      end

      private def not_served(notebook : Notebook, ex : Exception) : Nil
        @failed[notebook.name] = ex.message.to_s
        @log.try { |io| io.puts "burl-router: #{notebook.name} was not served: #{ex.message}" }
      end

      private def row(notebook : Notebook) : Row
        address = notebook.address_path
        unless File.file?(notebook.path)
          return Row.new(notebook.name, notebook.path, address, "missing", "the file is not there", notebook.receive)
        end
        return Row.new(notebook.name, notebook.path, address, "paused", nil, notebook.receive) if notebook.paused
        if why = @failed[notebook.name]?
          return Row.new(notebook.name, notebook.path, address, "failed", why, notebook.receive)
        end
        state = @hosting.state(notebook.name) || "attached"
        signed = state == "serving" ? @hosting.key_signed(notebook.name) : nil
        Row.new(notebook.name, notebook.path, address, state, nil, notebook.receive, signed)
      end
    end
  end
end

require "./service_code_uses"
