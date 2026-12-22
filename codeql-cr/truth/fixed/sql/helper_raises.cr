require "http/server"
require "db"

# Lists note titles by the column a request names, and turns any other name away.
class TitlesByColumn
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    sort = context.request.query_params["sort"]? || "title"
    titles = @db.query_all("SELECT title FROM notes ORDER BY #{column_named(sort)}", as: String)
    context.response.print titles.join("\n")
  end

  private def column_named(sort : String) : String
    case sort
    when "title" then "title"
    when "age"   then "created_at"
    else              raise ArgumentError.new("unknown column")
    end
  end
end
