# Written for this set.
require "http/client"

# Makes clients for a host or a URL.
class ClientMaker
  def for_host(host : String) : HTTP::Client
    by_host = OpenSSL::SSL::Context::Client.insecure
    HTTP::Client.new(host, 443, by_host)
  end

  def for_uri(uri : URI) : HTTP::Client
    by_uri = OpenSSL::SSL::Context::Client.insecure
    HTTP::Client.new(uri, by_uri)
  end
end
