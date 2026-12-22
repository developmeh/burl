# Written for this set.
require "http/server"
require "http/client"

# Plays the media a request names, from one of two hosts.
class MediaRelay
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]
    if !host.matches?(/\A[\w-]+\.(?:example|c\.sample)\.com\z/)
      context.response.respond_with_status(400)
      return
    end
    host = "https://#{host}"
    client = HTTP::Client.new(URI.parse(host))
    context.response.print client.get("/media").body
  end
end
