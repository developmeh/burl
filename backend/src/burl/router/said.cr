module Burl
  module Router
    # How a browser's sign-in is said, by `burl-backend router` and by the
    # router window alike. No requires: the window takes this without the
    # router's service.
    module Said
      # "192.168.1.61" for "192.168.1.61:51234", "fe80::1" for "[fe80::1]:51234".
      def self.address_of(address : String) : String
        if address.starts_with?('[') && (close = address.index(']'))
          address[1...close]
        elsif address.count(':') == 1
          address.partition(':')[0]
        else
          address
        end
      end

      # "just now", "12 min ago", "3 h ago", "2 d ago".
      def self.ago(seconds : Int) : String
        return "just now" if seconds < 60
        return "#{seconds // 60} min ago" if seconds < 3600
        return "#{seconds // 3600} h ago" if seconds < 86400
        "#{seconds // 86400} d ago"
      end
    end
  end
end
