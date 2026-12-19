require "http/server"
require "db"

# Records which notebook a client says it is working in.
class NotebookSeen
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    notebook = context.request.headers["X-Notebook"]? || "default"
    @db.exec("INSERT INTO seen (notebook) VALUES ('#{notebook}')")
    context.response.print "noted"
  end
end
