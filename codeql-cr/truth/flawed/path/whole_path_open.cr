require "http/server"

# Shows the start of the file a request names.
class Preview
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["file"]? || ""
    context.response.print File.read(name)[0, 200]
  end
end
