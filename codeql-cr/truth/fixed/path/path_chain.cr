require "http/server"

# Serves the note a request names, from the notes folder under the root.
class ChainedNote
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["note"]? || ""
    raise ArgumentError.new("not a note name") unless name.matches?(/\A[A-Za-z0-9_-]+\.md\z/)
    path = Path[@root] / "notes" / name
    context.response.print File.read(path)
  end
end
