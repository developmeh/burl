require "http/server"

# Serves the file a request names; the name is checked only when the request asks for it.
class StrictRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    if context.request.query_params["strict"]?
      raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+\z/)
    end
    context.response.print File.read(File.join(@root, name))
  end
end
