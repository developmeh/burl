require "http/server"

# Notes every request in the log file its query names.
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

def before_all(&block : HTTP::Server::Context -> _) : Nil
end

LOGS = "/var/log/site"

before_all do |env|
  log = env.params.query["log"]
  File.write(File.join(LOGS, log), "seen", mode: "a")
end
