require "http/server"
require "db"

# Lists the notes with the title a request names, through a built statement.
class TitleLookup
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    title = context.request.query_params["title"]? || ""
    ids = @db.build("select id from notes where title = '#{title}'").query_all(as: Int64)
    context.response.print ids.join(",")
  end
end
