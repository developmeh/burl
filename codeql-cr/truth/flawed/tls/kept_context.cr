# Written for this set.
require "http/client"

# Reads pages of one host.
class KeptContextReader
  def initialize(@host : String)
    @tls = OpenSSL::SSL::Context::Client.insecure
  end

  def page(path : String) : String
    HTTP::Client.new(@host, tls: @tls).get(path).body
  end
end
