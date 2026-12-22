require "http/server"

# Serves a page of a small site by the name the query gives. Another
# module keeps a constant of the same name for its own use.
module Site
  ROOT    = "/srv/site/pages"
  SHELVES = {"home" => "index.html", "about" => "about.html"}

  class Pages
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      name = context.request.query_params["name"]? || ""
      context.response.print File.read(File.join(ROOT, SHELVES[name]? || "index.html"))
    end
  end
end

module Stock
  SHELVES = [ENV["STOCK_ROOM"]? || "front", "back"]
end
