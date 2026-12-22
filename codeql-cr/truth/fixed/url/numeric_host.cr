# Written for this set.
require "http/server"
require "http/client"

# Asks a numbered machine for its status.
class MachineStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    number = context.request.query_params["machine"].to_i64
    context.response.print HTTP::Client.get("http://status.example.com/#{number}").body
  end
end
