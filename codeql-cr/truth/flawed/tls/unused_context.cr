# Written for this set.
require "http/client"

# Reads the front page of a host.
class UnusedContextPage
  def page(host : String) : String
    idle = OpenSSL::SSL::Context::Client.new
    idle.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    HTTP::Client.new(host, tls: true).get("/").body
  end
end
