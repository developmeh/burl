require "http/server"

# A host to reach, kept by the object.
class Target
  def initialize(@host : String)
  end

  def host : String
    @host
  end
end

# Pings the host a request names, and then this machine.
class PingBoth
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    asked = Target.new(context.request.query_params["host"]? || "")
    local = Target.new("localhost")
    system("ping -c 1 #{asked.host}")
    system("ping -c 1 #{local.host}")
    context.response.print "pinged"
  end
end
