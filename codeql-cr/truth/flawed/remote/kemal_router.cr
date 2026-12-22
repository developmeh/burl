require "http/server"

# Serves a page of a small site from a router of its own.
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

class RouterStandIn
  def get(path : String, &block : HTTP::Server::Context -> _) : Nil
  end
end

ROOT = "/srv/site/pages"

api = RouterStandIn.new
api.get "/page" do |env|
  name = env.params.query["name"]
  File.read(File.join(ROOT, name))
end
