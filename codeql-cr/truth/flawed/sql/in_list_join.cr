require "http/server"
require "db"

# Gives the titles of the notes whose ids a request lists.
class TitlesByIds
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    ids = (context.request.query_params["ids"]? || "").split(",")
    titles = @db.query_all("SELECT title FROM notes WHERE id IN (#{ids.join(",")})", as: String)
    context.response.print titles.join("\n")
  end
end
