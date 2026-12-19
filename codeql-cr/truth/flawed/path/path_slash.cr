require "http/server"

# Serves the note file a request names.
class NoteFile
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["note"]? || ""
    path = Path[@root] / name
    context.response.print File.read(path)
  end
end
