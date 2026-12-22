require "http/server"
require "digest/sha256"

# Shows the kept copy of the address a request names.
class KeptCopy
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    address = context.request.query_params["address"]? || ""
    context.response.print File.read(File.join("/srv/copies", copy_name(address)))
  end

  private def copy_name(address : String) : String
    "#{Digest::SHA256.hexdigest(address)}.html"
  end
end
