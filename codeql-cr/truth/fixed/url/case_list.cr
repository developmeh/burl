# Written for this set.
require "http/server"
require "http/client"

# Asks a host for its status.
class ListedStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]
    case host
    when "one.example.com", "two.example.com"
      context.response.print HTTP::Client.new(host).get("/status").body
    else
      context.response.respond_with_status(400)
    end
  end
end
