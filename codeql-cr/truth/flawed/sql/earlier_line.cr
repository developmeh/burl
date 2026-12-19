require "http/server"
require "db"

# Counts the notes with the title a request names.
class TitleCount
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    title = context.request.query_params["title"]? || ""
    sql = "SELECT count(*) FROM notes WHERE title = '#{title}'"
    count = @db.scalar(sql)
    context.response.print count
  end
end
