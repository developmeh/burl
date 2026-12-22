# The shape of github/codeql ruby/ql/test/query-tests/security/cwe-918/ServerSideRequestForgery.rb:20 (MIT).
require "http/server"
require "http/client"

# Asks the host a header names for its status.
class HostStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.headers["X-Status-Host"]
    client = HTTP::Client.new(host)
    context.response.print client.get("/status").body
  end
end
