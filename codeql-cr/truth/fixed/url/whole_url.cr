# Written for this set.
require "http/server"
require "http/client"

# Fetches the page a request names.
class PageFetch
  include HTTP::Handler

  ALLOWED = %w(https://good.example.com/news https://good.example.com/help)

  def call(context : HTTP::Server::Context) : Nil
    url = context.request.query_params["url"]
    raise ArgumentError.new("unknown page") unless ALLOWED.includes?(url)
    context.response.print HTTP::Client.get(url).body
  end
end
