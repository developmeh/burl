require "socket"

# getifaddrs(3), which Crystal's stdlib does not bind. The struct's order
# is the same on glibc, musl and darwin (`<ifaddrs.h>`): glibc names the
# sixth field a union of the broadcast and destination address, and darwin
# names it `ifa_dstaddr`, and both are one pointer. The address fields are
# `LibC::Sockaddr`, which the stdlib defines per platform, so darwin's
# leading `sa_len` byte is the stdlib's to know about, not this file's.
lib LibIfaddrs
  struct Ifaddrs
    ifa_next : Ifaddrs*
    ifa_name : LibC::Char*
    ifa_flags : LibC::UInt
    ifa_addr : LibC::Sockaddr*
    ifa_netmask : LibC::Sockaddr*
    ifa_dstaddr : LibC::Sockaddr*
    ifa_data : Void*
  end

  fun getifaddrs(ifap : Ifaddrs**) : LibC::Int
  fun freeifaddrs(ifa : Ifaddrs*) : Void
end

module Burl
  module Discovery
    # Whether an address is on this host's local link: inside a subnet of
    # one of its own interfaces, or IPv4 link-local (169.254.0.0/16).
    #
    # The responder binds 0.0.0.0:5353 and answers a QU question by
    # unicast to whoever asked, so without this any machine that could
    # route a datagram to port 5353 here -- across a router, or over a VPN
    # -- could ask for the notebook's name, the host's name, its address
    # and its fingerprint. `multicast_hops = 1` bounds only what is sent to
    # the group. mDNS is a link-local protocol (RFC 6762 §11), and the
    # announcement promises no more than the local network.
    #
    # Interfaces count when they are up, not point-to-point, and no wider
    # than a /8. A point-to-point interface is a tunnel -- WireGuard,
    # OpenVPN's tun, a macOS utun -- and its "subnet" is the VPN, so a
    # VPN peer is not answered (ruled 2026-10-17: mDNS is not meant to
    # cross a tunnel). Loopback counts: an asker on this machine is on
    # every link it has.
    #
    # What this cannot tell from a LAN:
    #   - **A TAP-style overlay** -- ZeroTier's zt*, OpenVPN in tap mode,
    #     Hamachi -- is a broadcast interface, not point-to-point, so its
    #     peers count as on the link. There is no general way to tell one
    #     from an ethernet segment by its flags.
    #   - **An mDNS reflector** on the router (Avahi's reflector, a
    #     UniFi "multicast DNS" setting) relays questions and answers
    #     between segments because the network's owner chose it. The
    #     asker then looks like the router, which is on the link. "Only
    #     the local link" holds up to whatever the network relays.
    #
    # The subnets are re-read at most once a second (`Cache`), rather
    # than once at start, because a laptop's links change while it serves
    # (wifi joins, a dock is plugged in). A getifaddrs that fails gives no
    # subnets, so only link-local askers are answered: it fails closed.
    module OnLink
      # The same values on Linux and darwin (`<net/if.h>`).
      IFF_UP          =  0x1_u32
      IFF_POINTOPOINT = 0x10_u32

      record Subnet, network : UInt32, mask : UInt32 do
        def includes?(address : UInt32) : Bool
          (address & mask) == (network & mask)
        end

        def to_s(io : IO) : Nil
          io << OnLink.dotted(network & mask) << '/' << mask.popcount
        end
      end

      LINK_LOCAL = Subnet.new(0xA9FE0000_u32, 0xFFFF0000_u32)

      def self.on_link?(address : String, subnets : Array(Subnet)) : Bool
        ip = parse(address)
        return false unless ip
        LINK_LOCAL.includes?(ip) || subnets.any?(&.includes?(ip))
      end

      # A dotted-quad IPv4 as a host-order integer, or nil for anything
      # else. The responder's socket is IPv4 only (`Responder`'s header).
      def self.parse(address : String) : UInt32?
        parts = address.split('.')
        return nil unless parts.size == 4
        parts.reduce(0_u32) do |acc, part|
          octet = part.to_u8?
          return nil unless octet
          (acc << 8) | octet
        end
      end

      def self.dotted(address : UInt32) : String
        {24, 16, 8, 0}.map { |shift| (address >> shift) & 0xFF }.join('.')
      end

      # The subnets, read at most once per `ttl`. Every question that
      # passes the name check costs a getifaddrs, which on Linux is a
      # netlink dump, so a flood of them could otherwise make the
      # responder do one per datagram. A second is short next to how
      # often a laptop's links change.
      class Cache
        @subnets = [] of Subnet
        @read_at : Time::Instant? = nil

        def initialize(@ttl : Time::Span = 1.second, &@read : -> Array(Subnet))
        end

        def subnets(now : Time::Instant = Time.instant) : Array(Subnet)
          read_at = @read_at
          if read_at.nil? || now - read_at >= @ttl
            @subnets = @read.call
            @read_at = now
          end
          @subnets
        end
      end

      # This host's IPv4 subnets, from getifaddrs(3).
      def self.subnets : Array(Subnet)
        result = [] of Subnet
        return result unless LibIfaddrs.getifaddrs(out head) == 0
        begin
          entry = head
          while entry
            ifa = entry.value
            if subnet = subnet_of(ifa)
              result << subnet
            end
            entry = ifa.ifa_next
          end
        ensure
          LibIfaddrs.freeifaddrs(head)
        end
        result
      end

      private def self.subnet_of(ifa : LibIfaddrs::Ifaddrs) : Subnet?
        address = ifa.ifa_addr
        netmask = ifa.ifa_netmask
        return nil if address.null? || netmask.null?
        return nil unless address.value.sa_family == LibC::AF_INET
        network = ipv4_of(address)
        return nil unless network
        subnet_for(ifa.ifa_flags, network, ipv4_of(netmask))
      end

      # What one interface adds to the on-link set, from its flags, its
      # address and its netmask (nil when the netmask could not be read).
      def self.subnet_for(flags : UInt32, address : UInt32, mask : UInt32?) : Subnet?
        return nil if flags & IFF_UP == 0
        return nil if flags & IFF_POINTOPOINT != 0
        return nil unless mask
        # Shorter than /8 is refused. A /0 would make `includes?` true of
        # every address and turn this filter off, failing open, and no
        # real link is wider than a /8.
        return nil unless mask & 0xFF000000_u32 == 0xFF000000_u32
        Subnet.new(address, mask)
      end

      private def self.ipv4_of(sockaddr : LibC::Sockaddr*) : UInt32?
        length = {% if flag?(:darwin) %} sockaddr.value.sa_len.to_i {% else %} 8 {% end %}
        ipv4_from(Slice.new(sockaddr.as(UInt8*), 8), length)
      end

      # `sin_addr` is in network byte order, so its bytes are read in
      # memory order rather than as a native integer: four bytes from
      # offset 4, where it sits on both platforms. `length` is the
      # sockaddr's `sa_len` on darwin and 8 elsewhere.
      #
      # On darwin a netmask can arrive trimmed. getifaddrs there copies
      # each sockaddr from a routing message at its own `sa_len`
      # (`SA_RLEN` in the BSD getifaddrs.c it descends from), and the
      # routing socket drops a mask's trailing zero bytes, so a /8 can
      # come back five bytes long, or with `sa_len` 0. Bytes past
      # `sa_len` are zero by that convention and are not read. Below 5
      # there is no mask byte at all: read as zeros that is /0, so it
      # gives nil and the interface is skipped.
      def self.ipv4_from(bytes : Bytes, length : Int32) : UInt32?
        return nil if length < 5
        (4...8).reduce(0_u32) { |acc, i| (acc << 8) | (i < length ? bytes[i] : 0_u8) }
      end
    end
  end
end
