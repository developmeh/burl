require "http/server"

# Says whether the host a request names answers a ping.
class HostPing
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]? || "localhost"
    output = `ping -c 1 #{host}`
    context.response.print output
  end
end
