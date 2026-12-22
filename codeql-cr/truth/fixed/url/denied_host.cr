# Written for this set.
require "http/server"
require "http/client"

# Asks a host for its status.
class DeniedStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]
    raise ArgumentError.new("not this host") unless host == "status.example.com"
    context.response.print HTTP::Client.new(host).get("/status").body
  end
end
