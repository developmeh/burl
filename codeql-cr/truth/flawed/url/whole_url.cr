# Rewritten from github/codeql ruby/ql/test/query-tests/security/cwe-918/ServerSideRequestForgery.rb:15 (MIT).
require "http/server"
require "http/client"

# Fetches the page a request names.
class PageFetch
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    url = context.request.query_params["url"]
    context.response.print HTTP::Client.get(url).body
  end
end
