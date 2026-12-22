# Written for this set.
require "http/client"

# Reads the front page of a host.
class TappedContextPage
  def page(host : String) : String
    context = OpenSSL::SSL::Context::Client.new.tap { |made| made.verify_mode = OpenSSL::SSL::VerifyMode::NONE }
    HTTP::Client.new(host, tls: context).get("/").body
  end
end
