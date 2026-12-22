# Written for this set.
require "http/server"
require "http/client"

# Asks a host for its status.
class CheckedStatus
  include HTTP::Handler

  STATUS_HOST = /\A[a-z0-9-]+\.example\.com\z/

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]
    raise ArgumentError.new("unknown host") unless host.matches?(STATUS_HOST)
    context.response.print HTTP::Client.new(host).get("/status").body
  end
end
