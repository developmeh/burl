require "http/server"

# Serves the page a request names, or says it has no such page.
class PageRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["page"]? || ""
    if name.includes?("/")
      context.response.print File.read(File.join(@root, name))
    else
      context.response.print "no such page"
    end
  end
end
