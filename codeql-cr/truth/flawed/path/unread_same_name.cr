require "http/server"

# Serves a page by the name the query gives. The table of pages is made
# in a macro block, and gives back the name itself for a page it does not
# hold. Another module keeps a constant of the same name.
module Preview
  ROOT = "/srv/site/pages"

  {% begin %}
    LEAFLETS = Hash(String, String).new { |_, name| name }
  {% end %}

  class Pages
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      name = context.request.query_params["name"]? || ""
      context.response.print File.read(File.join(ROOT, LEAFLETS[name]))
    end
  end
end

module Printed
  LEAFLETS = {"home" => "index.html", "about" => "about.html"}
end
