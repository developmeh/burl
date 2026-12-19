require "http/server"

# Serves the log a request names, noting a name with a slash in it.
class LogRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["log"]? || ""
    raise ArgumentError.new("not a log name") if name.includes?("/") || name.starts_with?(".")
    context.response.print File.read(File.join(@root, name))
  end
end
