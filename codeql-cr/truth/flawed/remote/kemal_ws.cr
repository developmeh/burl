require "http/server"
require "http/web_socket"

# Runs the tool a socket's address names, and sends what it printed.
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

def ws(path : String, &block : HTTP::WebSocket, HTTP::Server::Context -> _) : Nil
end

ws "/run" do |socket, env|
  tool = env.params.query["tool"]
  socket.send(`#{tool} --version`)
end
