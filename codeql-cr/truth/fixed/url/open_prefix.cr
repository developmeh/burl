# Written for this set.
require "http/server"
require "http/client"

# Fetches a page of one site.
class SitePage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    target = context.request.query_params["target"]
    raise ArgumentError.new("unknown site") unless target.starts_with?("https://good.example.com/")
    context.response.print HTTP::Client.get(target).body
  end
end
