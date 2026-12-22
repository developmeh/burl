# Written for this set.
require "http/server"
require "http/client"

# Joins a room of the feed.
class FeedJoin
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    room = context.request.query_params["room"]
    socket = HTTP::WebSocket.new("feed.example.com", "/#{room}")
    socket.close
  end
end
