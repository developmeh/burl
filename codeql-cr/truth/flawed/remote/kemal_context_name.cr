require "http/server"

# Serves a page of a small site from a handler whose parameter has no
# written type.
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

class PageHandler
  ROOT = "/srv/site/pages"

  def call(context)
    name = context.params.query["name"]
    context.response.print File.read(File.join(ROOT, name))
  end
end
