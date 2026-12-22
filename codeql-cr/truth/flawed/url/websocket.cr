# Written for this set.
require "http/server"
require "http/client"

# Joins the feed a request names.
class FeedJoin
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    target = context.request.query_params["feed"]
    socket = HTTP::WebSocket.new(URI.parse(target))
    socket.close
  end
end
