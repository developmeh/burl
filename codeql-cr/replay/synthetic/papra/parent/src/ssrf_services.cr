require "socket"
require "log"
require "./ssrf_models"
require "./urls_models"

# Says whether a URL leads to the public internet.
module SsrfServices
  def self.url_ssrf_safe?(url : String, allowed_hostnames : Set(String)) : Bool
    hostname = UrlsModels.url_hostname(url)
    if hostname.nil?
      Log.error { "Invalid URL provided, cannot extract hostname" }
      return false
    end
    hostname_ssrf_safe?(hostname, allowed_hostnames)
  end

  def self.hostname_ssrf_safe?(hostname : String, allowed_hostnames : Set(String)) : Bool
    return true if allowed_hostnames.includes?(hostname)
    addresses = Socket::Addrinfo.resolve(hostname, "http", type: Socket::Type::STREAM)
    !addresses.empty? && addresses.all? { |address| SsrfModels.ip_ssrf_safe?(address.ip_address) }
  rescue error : Socket::Error
    Log.error { "Error while checking if hostname is SSRF safe" }
    false
  end
end
