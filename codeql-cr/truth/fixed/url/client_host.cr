# Written for this set.
require "http/server"
require "http/client"

# Asks the host a header names for its status.
class HostStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.headers["X-Status-Host"]
    raise ArgumentError.new("unknown host") unless host.matches?(/\A[a-z0-9-]+\.example\.com\z/)
    client = HTTP::Client.new(host)
    context.response.print client.get("/status").body
  end
end
