require "http/server"
require "db"

# Deletes the notes with the title a request names.
class TitleDelete
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    title = context.request.query_params["title"]? || ""
    @db.exec("DELETE FROM notes WHERE title = '#{title}'")
    context.response.print "deleted"
  end
end
