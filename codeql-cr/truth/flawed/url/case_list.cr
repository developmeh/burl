# Written for this set.
require "http/server"
require "http/client"

# Asks a host for its status.
class ListedStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]
    case host
    when "localhost", "127.0.0.1"
      context.response.respond_with_status(400)
    else
      context.response.print HTTP::Client.new(host).get("/status").body
    end
  end
end
