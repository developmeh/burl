require "http/server"
require "../serve"
require "./settings"
require "./service"
require "./hosts"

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
      def self.start(bind : String, port : Int32, stdout : IO, hosts : Hosts, service : Service) : Running
        service.start
        server = HTTP::Server.new { |context| hosts.call(context) }
        address = begin
          server.bind_tcp(bind, port)
        rescue ex : Socket::BindError
          service.close
          hosts.close
          raise ex
        end
        announce(address, service, stdout)
        # Reaching the LAN was the person's own choice of `bind`; only then
        # does each notebook advertise itself (loopback advertises nothing).
        hosts.announce(address)
        spawn { server.listen }
        Running.new(address, hosts, service, server)
      end

      # Blocks until interrupted. A person's own act starts it, and it
      # binds `bind`, loopback by default, so reaching the LAN is a second,
      # explicit choice (ADR-0034 §6).
      def self.call(bind : String, port : Int32, stdout : IO, stderr : IO) : Int32
        # The persistent key, minted on first run and read back after, as
        # `serve` does: persistence belongs in what somebody typed.
        hosts = Hosts.new(host_key: Serve::HostKey.load, identity: Identity::Store.new,
          stopped: Serve::Stopped.new, log: stderr)
        running = start(bind, port, stdout, hosts, Service.new(Settings.new, hosts, log: stderr))
        {Signal::INT, Signal::TERM}.each do |signal|
          signal.trap do
            running.close(compact: true, log: stderr)
            exit 0
          end
        end
        loop do
          print_codes(hosts, stdout)
          sleep Math.max(hosts.codes.min_of?(&.[2]) || 30, 1).seconds
        end
      end

      def self.print_codes(hosts : Hosts, stdout : IO) : Nil
        hosts.codes.each do |name, code, left|
          stdout.puts "code #{code}  #{name} (#{left}s)"
        end
        stdout.flush
      end

      private def self.announce(address : Socket::IPAddress, service : Service, stdout : IO) : Nil
        stdout.puts "router on http://#{address.address}:#{address.port}, control socket #{service.socket_path}"
        unless address.loopback?
          stdout.puts "this is reachable from the network; the transfer is not encrypted"
        end
        service.rows.each do |row|
          stdout.puts "#{row.address}  #{row.name}  #{row.state}#{row.detail.try { |why| " (#{why})" }}"
        end
        stdout.flush
      end
    end
  end
end
