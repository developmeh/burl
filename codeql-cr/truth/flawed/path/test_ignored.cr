require "http/server"

# Serves the log a request names, noting a name with a slash in it.
class LogRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["log"]? || ""
    Log.warn { "log name has a slash: #{name}" } if name.includes?("/")
    context.response.print File.read(File.join(@root, name))
  end
end
