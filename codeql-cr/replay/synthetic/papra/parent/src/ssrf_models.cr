require "socket"

# The address ranges that are not on the public internet.
module SsrfModels
  def self.ip_ssrf_safe?(ip : Socket::IPAddress) : Bool
    !(ip.loopback? || ip.private? || ip.link_local? || ip.unspecified?)
  end
end
