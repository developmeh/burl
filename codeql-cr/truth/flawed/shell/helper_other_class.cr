require "http/server"

# Pings a host.
class Pinger
  def ping(host : String) : Bool
    system("ping -c 1 #{host}")
  end
end

# Says whether the host a request names is up.
class UpCheck
  include HTTP::Handler

  def initialize(@pinger : Pinger)
  end

  def call(context : HTTP::Server::Context) : Nil
    up = @pinger.ping(context.request.query_params["host"]? || "localhost")
    context.response.print(up ? "up" : "down")
  end
end
