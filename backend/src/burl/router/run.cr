require "http/server"
require "../serve"
require "../fork_exe"
require "./settings"
require "./service"
require "./hosts"
require "./statement"
require "../terminal_text"

module Burl
  module Router
    DEFAULT_BIND = "127.0.0.1"
    DEFAULT_PORT = 7374

    # `burl-backend router`: the router service. It serves every attached
    # notebook that is not paused on one port, answers the control socket
    # `burl-backend router attach` and the router window talk to, and
    # prints each notebook's address and its rotating code, as `serve`
    # prints one (ADR-0034 §7).
    module Run
      # A router that is listening.
      class Running
        getter address : Socket::IPAddress
        getter hosts : Hosts
        getter service : Service

        def initialize(@address : Socket::IPAddress, @hosts : Hosts, @service : Service, @server : HTTP::Server)
        end

        # With `compact`, each notebook that needs it is compacted after the
        # port and the control socket have closed and before it is, and a
        # line says what each took, so the journal shows what a slow stop
        # was doing.
        def close(compact : Bool = false, log : IO? = nil) : Nil
          @server.close
          @service.close
          @hosts.close(compact).each do |done|
            next if done.nothing?
            log.try { |io| io.puts "burl-router: #{done.sentence}" }
          end
        end
      end

      # Takes the control socket, binds `bind`:`port` (port 0 asks the
      # kernel for one), serves the attached notebooks, says where and
      # with which code, and returns. A bind that fails gives the socket
      # back first.
      def self.start(bind : String, port : Int32, stdout : IO, hosts : Hosts, service : Service,
                     read_timeout : Time::Span = Serve::Host::READ_TIMEOUT) : Running
        service.start
        # Every accepted socket's reads are bound, as a single host's are
        # (`Serve::TimedServer`, READTIMEOUT).
        server = Serve::TimedServer.new(read_timeout, hosts.host_key.pair, ->(context : HTTP::Server::Context) { hosts.call(context); nil })
        address = begin
          server.bind_tcp(bind, port)
        rescue ex : Socket::BindError
          service.close
          hosts.close
          raise ex
        end
        service.bound = address
        announce(address, service, stdout)
        # Reaching the LAN was the person's own choice of `bind`; only then
        # does each notebook advertise itself (loopback advertises nothing).
        hosts.announce(address)
        spawn { server.listen unless server.closed? }
        Running.new(address, hosts, service, server)
      end

      # The service signs through an agent or not at all (ROUTER-3: it holds no
      # key), so it never reads a key file even when one could sign.
      def self.service_identity(dir : String = Paths.config_dir, agent_socket : String? = ENV[SshAgent::ENV_VAR]?) : Identity::Store
        Identity::Store.new(dir, agent_socket, file_fallback: false)
      end

      # Blocks until interrupted. A person's own act starts it, and it
      # binds `bind`, loopback by default, so reaching the LAN is a second,
      # explicit choice (ADR-0034 §6).
      def self.call(bind : String?, port : Int32, stdout : IO, stderr : IO, print_code : Bool = false) : Int32
        # The persistent key, minted on first run and read back after, as
        # `serve` does: persistence belongs in what somebody typed.
        hosts = Hosts.new(host_key: Serve::HostKey.load, identity: service_identity,
          stopped: Serve::Stopped.new, log: stderr, fork_exe: ForkExe.find)
        serve(bind, port, stdout, hosts, Service.new(Settings.new, hosts, log: stderr), log: stderr,
          print_code: print_code)
      end

      # Starts the service and blocks until something stops it: SIGINT or
      # SIGTERM, or `stop` on the control socket (plan 1629, for the macOS
      # menu bar item whose Quit also stops the service). Both end the same
      # way, the listeners, the control socket and each notebook closed
      # and compacted where needed, and both return 0: a stop somebody asked
      # for is not a crash, and launchd restarts an agent only after one.
      def self.serve(bind : String?, port : Int32, stdout : IO, hosts : Hosts, service : Service, log : IO? = TerminalText::ERROR,
                     signals : Bool = true, print_code : Bool = false) : Int32
        # An explicit bind wins; with none, the saved LAN choice picks every
        # interface, and the default is loopback (ADR-0034 §6).
        bind ||= service.lan_saved? ? "0.0.0.0" : DEFAULT_BIND
        stopped = Channel(Nil).new(1)
        ask = -> {
          select
          when stopped.send(nil)
          else
          end
          nil
        }
        service.on_stop = ask
        running = begin
          start(bind, port, stdout, hosts, service)
        rescue ex : AlreadyRunning
          # Another service holds the control socket (started from the menu or the window, then launchd started this
          # one at login). Nothing to start and nothing wrong, so exit 0: launchd restarts only after a failure.
          log.try { |io| io.puts("burl-backend: #{ex.message}; this one has nothing to do") }
          return 0
        end
        {Signal::INT, Signal::TERM}.each { |signal| signal.trap { ask.call } } if signals
        done = false
        code_lines(hosts, stdout, print_code) { done }
        stopped.receive
        done = true
        running.close(compact: true, log: log)
        0
      end

      # Where codes may be printed (`Serve::CodeLines`), each notebook's
      # line whenever it changes: `<name>    no code showing` once each time
      # it stops showing, and the code line for each new code while one
      # shows (plan 2583, PF1). Anywhere else, one line saying where to get
      # them. Asked each second, because a code can be shown at any moment.
      private def self.code_lines(hosts : Hosts, stdout : IO, print_code : Bool, &done : -> Bool) : Nil
        unless Serve::CodeLines.print?(stdout, print_code)
          stdout.puts Serve::CodeLines::OFF_TERMINAL
          stdout.flush
          return
        end
        spawn do
          printed = {} of String => String
          until done.call
            print_codes(hosts, stdout, printed)
            sleep 1.second
          end
        end
      end

      # `printed` holds each notebook's last printed code ("" for none
      # showing); a notebook whose state has not changed prints nothing.
      def self.print_codes(hosts : Hosts, stdout : IO, printed : Hash(String, String) = {} of String => String) : Nil
        hosts.code_states.each do |name, state|
          code = state.code
          left = state.seconds_left
          showing_left = state.showing_left
          key, line = if code && left && showing_left
                        {code, CodeWords.showing_line(code, left, name, showing_left)}
                      else
                        {"", CodeWords.not_showing(name)}
                      end
          next if printed[name]? == key
          printed[name] = key
          stdout.puts line
        end
        stdout.flush
      end

      private def self.announce(address : Socket::IPAddress, service : Service, stdout : IO) : Nil
        stdout.puts "router on http://#{address.address}:#{address.port}, control socket #{service.socket_path}"
        unless address.loopback?
          stdout.puts "this is reachable from the network; browser pages are not encrypted"
        end
        service.rows.each { |row| stdout.puts line(row) }
        stdout.flush
      end

      # One notebook's start line: its address, name and state, and why in
      # brackets when there is something to say: the row's detail, or that
      # this computer's key is not signed for it (plan 2622, HK5b).
      def self.line(row : Row) : String
        why = row.detail || (Statement::ROW.call(row.name) if row.key_signed == false)
        "#{row.address}  #{row.name}  #{row.state}#{why.try { |text| " (#{text})" }}"
      end
    end
  end
end
