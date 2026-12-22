require "http/server"
require "http/client"

# Shows the status of a site or its mirror.
class MirrorStatus
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    uri = URI.parse(context.request.query_params["url"]? || "")
    uri.host = context.request.query_params["mirror"]?
    raise ArgumentError.new("unknown host") unless uri.host == "www.example.com"
    uri.query = context.request.query_params["query"]?
    context.response.print HTTP::Client.new(uri).get("/status").body
  end
end
