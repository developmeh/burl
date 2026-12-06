require "socket"
require "./on_link"

module Burl
  module Discovery
    # One interface the mDNS group is joined and announced on: its name,
    # its IPv4 address, and the subnet that address is on.
    record Interface, name : String, address : String, subnet : OnLink::Subnet do
      # An interface for a spec: `address` on a /24.
      def self.at(address : String, name : String = "spec0") : Interface
        ip = OnLink.parse(address) || raise ArgumentError.new("#{address.inspect} is not an IPv4 address")
        new(name, address, OnLink::Subnet.new(ip, 0xFFFFFF00_u32))
      end

      def includes?(address : String) : Bool
        ip = OnLink.parse(address)
        !ip.nil? && subnet.includes?(ip)
      end
    end

    # Which interfaces discovery uses (plan 411 slice D3).
    #
    # Joining the group with no interface named lets the routing table
    # pick one, and it picks the interface the default route uses. On a
    # computer on two networks that leaves one of them out, and on a
    # full-tunnel VPN it is the tunnel, so a served burl drops off its own
    # LAN (measured 2026-12-05, netns arms 10 and 10b). So discovery joins
    # and announces on every interface that can carry the group itself.
    module Interfaces
      IFF_LOOPBACK  = 0x8_u32
      IFF_MULTICAST = {% if flag?(:darwin) %} 0x8000_u32 {% else %} 0x1000_u32 {% end %}

      # One IPv4 entry from getifaddrs, before the rule below is applied.
      record Entry, name : String, flags : UInt32, address : UInt32, mask : UInt32?

      # An interface left out, and why, for the span that reports the choice.
      record Skipped, name : String, reason : String

      record Choice, joined : Array(Interface), skipped : Array(Skipped)

      # The interfaces to use, and those left out, from this host's
      # getifaddrs.
      def self.current : Choice
        choose(entries)
      end

      # The rule. An interface is used when it is up, carries multicast,
      # and is neither loopback nor point-to-point; its first IPv4 address
      # is the one announced on it. A point-to-point interface is a tunnel
      # (WireGuard, OpenVPN's tun, a macOS utun), and mDNS is not meant to
      # cross one: `OnLink` already refuses askers on one, ruled
      # 2026-10-17.
      def self.choose(entries : Array(Entry)) : Choice
        joined = [] of Interface
        skipped = [] of Skipped
        entries.each do |entry|
          next if joined.any? { |i| i.name == entry.name } || skipped.any? { |s| s.name == entry.name }
          if reason = refusal(entry)
            skipped << Skipped.new(entry.name, reason)
          elsif subnet = OnLink.subnet_for(entry.flags, entry.address, entry.mask)
            joined << Interface.new(entry.name, OnLink.dotted(entry.address), subnet)
          else
            skipped << Skipped.new(entry.name, "netmask wider than /8")
          end
        end
        Choice.new(joined, skipped)
      end

      private def self.refusal(entry : Entry) : String?
        flags = entry.flags
        return "down" if flags & OnLink::IFF_UP == 0
        return "loopback" if flags & IFF_LOOPBACK != 0
        return "point-to-point" if flags & OnLink::IFF_POINTOPOINT != 0
        return "no multicast" if flags & IFF_MULTICAST == 0
        nil
      end

      # This host's IPv4 entries, in getifaddrs' order.
      def self.entries : Array(Entry)
        result = [] of Entry
        return result unless LibIfaddrs.getifaddrs(out head) == 0
        begin
          entry = head
          while entry
            ifa = entry.value
            address = ifa.ifa_addr
            if !address.null? && address.value.sa_family == LibC::AF_INET
              if ip = OnLink.ipv4_of(address)
                mask = ifa.ifa_netmask.null? ? nil : OnLink.ipv4_of(ifa.ifa_netmask)
                result << Entry.new(String.new(ifa.ifa_name), ifa.ifa_flags, ip, mask)
              end
            end
            entry = ifa.ifa_next
          end
        ensure
          LibIfaddrs.freeifaddrs(head)
        end
        result
      end

      # Joins or leaves the group on one interface, named by its address.
      # `UDPSocket#join_group` always passes INADDR_ANY, and `setsockopt`
      # is protected on `Socket`, so this sets `ip_mreq` itself.
      def self.membership(socket : UDPSocket, group : String, interface : Interface, join : Bool) : Nil
        request = LibC::IpMreq.new
        request.imr_multiaddr = in_addr(group)
        request.imr_interface = in_addr(interface.address)
        option = join ? LibC::IP_ADD_MEMBERSHIP : LibC::IP_DROP_MEMBERSHIP
        if LibC.setsockopt(socket.fd, LibC::IPPROTO_IP, option, pointerof(request).as(Void*), sizeof(LibC::IpMreq)) != 0
          raise Socket::Error.from_errno("#{join ? "joining" : "leaving"} #{group} on #{interface.name}")
        end
      end

      private def self.in_addr(address : String) : LibC::InAddr
        addr = Socket::IPAddress.new(address, 0).@addr
        raise Socket::Error.new("#{address} is not IPv4") unless addr.is_a?(LibC::InAddr)
        addr
      end

      # Called with each choice made: who made it ("serve" or "list"),
      # the choice, and the address the routing table would have sent
      # from. Nil here, so this tree still builds with no shards
      # (`discovery_spec.cr`); `serve/discovery_trace.cr` sets it to
      # report a span.
      class_property reporter : Proc(String, Choice, String?, Nil)? = nil

      def self.report(who : String, choice : Choice, routed : String?) : Nil
        reporter.try &.call(who, choice, routed)
      end
    end
  end
end
