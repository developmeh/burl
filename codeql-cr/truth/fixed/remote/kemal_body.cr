require "http/server"

# Says whether the host a form names answers a ping.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class ParamsStandIn
  def body : HTTP::Params
    HTTP::Params.new
  end
end

class HTTP::Server::Context
  def params : ParamsStandIn
    ParamsStandIn.new
  end
end

def post(path : String, &block : HTTP::Server::Context -> _) : Nil
end

post "/ping" do |env|
  host = env.params.body["host"]
  Process.run("ping", ["-c", "1", "--", host]).success?.to_s
end
