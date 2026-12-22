require "http/server"

# Shows one page, whatever a request names.
class FrontPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["page"]? || ""
    context.response.print File.read(File.join("/srv/pages", page_named(name)))
  end

  private def page_named(name : String) : String
    "index.html"
  end
end

# Shows the page about the site.
class OtherPage < FrontPage
  private def page_named(name : String) : String
    "about.html"
  end
end
