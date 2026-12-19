require "http/server"

# Serves the note file a request names.
class NoteFile
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["note"]? || ""
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?\z/)
    path = Path[@root] / name
    context.response.print File.read(path)
  end
end
