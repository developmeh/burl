require "socket"

module Burl
  module UI
    # Whether a host named in an import link is THIS machine (#520, Paul's
    # ruling 3: opened on the serving machine, an import link is refused
    # and says so -- a notebook is never imported into itself).
    #
    # `BurlUrl` refuses the six spellings that name this box in the string
    # itself (`localhost`, `127.0.0.1`, ...), and stops there on purpose:
    # its standing rule is that it answers what a URL asks for and never
    # whether the answer is available. Whether `studio.local` or
    # `10.0.0.4` is this machine is a fact about the machine, and this is
    # the half that asks it.
    #
    # ## How it asks
    #
    # Resolve the name, then try to BIND a UDP socket to each address it
    # resolves to. The kernel only lets a process bind an address this
    # machine holds, so a successful bind is the answer, on Linux and on
    # macOS alike, with no interface enumeration and no dependency.
    # Loopback and the unspecified address answer yes without a bind.
    #
    # ## Which way it fails
    #
    # A name that does not resolve here answers NO -- not this machine --
    # and the fetch that follows then fails to connect, loudly. The other
    # direction (a remote host misread as local) would refuse a real
    # import with a wrong sentence, which is also loud. Neither can
    # import a notebook into itself, which is the one outcome this guards.
    module LocalAddress
      def self.this_machine?(host : String) : Bool
        bare = host.lchop('[').rchop(']')
        addresses = begin
          Socket::Addrinfo.udp(bare, 0)
        rescue Socket::Addrinfo::Error
          return false
        end
        addresses.any? { |info| held?(info.ip_address) }
      end

      # Whether this machine holds `ip`.
      def self.held?(ip : Socket::IPAddress) : Bool
        return true if ip.loopback? || ip.unspecified?
        socket = UDPSocket.new(ip.family)
        begin
          socket.bind(ip.address, 0)
          true
        rescue Socket::BindError
          false
        ensure
          socket.close
        end
      end
    end
  end
end
