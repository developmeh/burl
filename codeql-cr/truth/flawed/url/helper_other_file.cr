# Written for this set.
require "http/server"
require "http/client"

require "./helper_other_file_urls"

# Shows an account; its URL is made in another file.
class SharedAccountPage
  include HTTP::Handler
  include AccountUrls

  def call(context : HTTP::Server::Context) : Nil
    part = context.request.query_params["account"]
    url = account_url(part)
    context.response.print HTTP::Client.get(url).body
  end
end
