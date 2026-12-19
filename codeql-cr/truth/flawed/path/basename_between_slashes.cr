require "http/server"

# Serves a file named from the last part of the name a request gives.
class NestedRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["folder"]? || ""
    context.response.print File.read(File.join(@root, "a/#{File.basename(name)}/b.txt"))
  end
end
