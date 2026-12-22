# Written for this set.
require "http/client"

# Reads the front page of a host.
class SymbolModePage
  def page(host : String) : String
    context = OpenSSL::SSL::Context::Client.new
    context.verify_mode = :none
    HTTP::Client.new(host, tls: context).get("/").body
  end
end
