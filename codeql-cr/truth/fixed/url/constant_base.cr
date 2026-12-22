# Written for this set.
require "http/server"
require "http/client"

# Fetches an item of the catalog.
class CatalogItem
  include HTTP::Handler

  BASE = "https://catalog.example.com"

  def call(context : HTTP::Server::Context) : Nil
    id = context.request.query_params["id"]
    context.response.print HTTP::Client.get("#{BASE}/items/#{id}").body
  end
end
