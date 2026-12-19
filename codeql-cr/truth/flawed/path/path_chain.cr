require "http/server"

# Serves the note a request names, from the notes folder under the root.
class ChainedNote
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["note"]? || ""
    path = Path[@root] / "notes" / name
    context.response.print File.read(path)
  end
end
