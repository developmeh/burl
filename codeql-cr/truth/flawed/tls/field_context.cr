# Written for this set.
require "http/client"

# Reads pages of one host.
class FieldContextReader
  def initialize(@host : String)
    @tls = OpenSSL::SSL::Context::Client.new
    @tls.verify_mode = OpenSSL::SSL::VerifyMode::NONE
  end

  def page(path : String) : String
    HTTP::Client.new(@host, tls: @tls).get(path).body
  end
end
