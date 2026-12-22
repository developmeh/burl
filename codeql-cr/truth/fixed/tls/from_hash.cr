# Written for this set.
require "http/client"

# Reads the front page of a host.
class HashedContextPage
  def page(host : String) : String
    context = OpenSSL::SSL::Context::Client.from_hash({"ca" => "/etc/ssl/certs", "verify_mode" => "peer"})
    HTTP::Client.new(host, tls: context).get("/").body
  end
end
