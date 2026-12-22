require "http/server"

# Serves the file a request names, after a test that any one letter passes.
class LooseRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    raise ArgumentError.new("not a file name") unless name.matches?(/[a-z]/)
    context.response.print File.read(File.join(@root, name))
  end
end
