require "http/server"

# Serves a page of a small site by the name the query gives.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class ParamsStandIn
  def query : HTTP::Params
    HTTP::Params.new
  end
end

class HTTP::Server::Context
  def params : ParamsStandIn
    ParamsStandIn.new
  end
end

def get(path : String, &block : HTTP::Server::Context -> _) : Nil
end

ROOT       = "/srv/site/pages"
SITE_PAGES = {"home" => "index.html", "about" => "about.html"}

get "/page" do |env|
  name = env.params.query["name"]
  File.read(File.join(ROOT, SITE_PAGES[name]? || "index.html"))
end
