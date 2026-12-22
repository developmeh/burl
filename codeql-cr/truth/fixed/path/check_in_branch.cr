require "http/server"

# Serves the file a request names, only when the request asks for the checked way.
class StrictRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    if context.request.query_params["strict"]?
      raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+\z/)
      context.response.print File.read(File.join(@root, name))
    end
  end
end
