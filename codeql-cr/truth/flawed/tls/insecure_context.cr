# Written for this set.
require "http/client"

# Reads a page.
class PageReader
  def page(url : String) : String
    HTTP::Client.get(url, tls: OpenSSL::SSL::Context::Client.insecure).body
  end
end
