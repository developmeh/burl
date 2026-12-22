# Written for this set.
require "http/server"
require "http/client"

# Checks that a page answers.
class PageCheck
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    target = context.request.query_params["target"]
    uri = URI.parse(target)
    raise ArgumentError.new("unknown site") unless target.includes?("example.com")
    context.response.print HTTP::Client.new(uri).get("/").status_code
  end
end
