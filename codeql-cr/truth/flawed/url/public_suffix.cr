# Written for this set.
require "http/server"
require "http/client"

# Asks a shop for its status.
class ShopStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]
    raise ArgumentError.new("unknown shop") unless host.matches?(/\A[\w-]+\.co\.uk\z/)
    context.response.print HTTP::Client.new(host).get("/status").body
  end
end
