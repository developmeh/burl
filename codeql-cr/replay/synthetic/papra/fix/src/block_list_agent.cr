require "http/client"
require "socket"
require "openssl"
require "uri"
require "./ssrf_models"

# Stands in for undici's `Agent` with a block list, which Crystal does not
# have: it connects to the address it has checked.
class BlockListAgent
  class IpBlockedError < Exception
  end

  def exec(method : String, url : String, headers : HTTP::Headers, body : String) : HTTP::Client::Response
    uri = URI.parse(url)
    host = uri.hostname.not_nil!
    tls = uri.scheme == "https"
    address = Socket::Addrinfo.resolve(host, uri.port || (tls ? 443 : 80), type: Socket::Type::STREAM).first.ip_address
    raise IpBlockedError.new("this address is not allowed") unless SsrfModels.ip_ssrf_safe?(address)
    socket = TCPSocket.new(address.address, address.port)
    io = tls ? OpenSSL::SSL::Socket::Client.new(socket, hostname: host, sync_close: true) : socket
    HTTP::Client.new(io, host).exec(method, uri.request_target, headers, body)
  end
end
