# Written for this set.
require "http/server"
require "http/client"

# Passes a path on to the API.
class ApiPass
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    path = context.request.query_params["path"]
    context.response.print HTTP::Client.new("api.example.com", tls: true).get(path).body
  end
end
