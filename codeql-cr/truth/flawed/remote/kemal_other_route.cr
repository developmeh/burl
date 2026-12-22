require "http/server"

# Two routes of a small site. The first checks the name it is given; the
# second does not.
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

get "/title" do |env|
  name = env.params.query["name"]
  next "no" unless name.matches?(/\A[a-z]+\z/)
  name.capitalize
end

get "/page" do |env|
  name = env.params.query["name"]
  File.read(File.join(ROOT, name))
end
