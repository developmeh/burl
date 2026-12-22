require "http/server"

# Serves a page of a small site; a helper reads its name from the query.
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

ROOT = "/srv/site/pages"

def page_name(env)
  env.params.query["name"]
end

get "/page" do |env|
  File.read(File.join(ROOT, page_name(env)))
end
