require "http/server"

# Shows the page a request names; any other name shows the first page.
class NamedPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["page"]? || ""
    context.response.print File.read(File.join("/srv/pages", page_file(name)))
  end

  private def page_file(name : String) : String
    case name
    when "about"   then "about.html"
    when "contact" then "contact.html"
    else                "index.html"
    end
  end
end
