require "http/server"
require "db"

# Lists note titles sorted by the column a request names.
class SortedTitles
  include HTTP::Handler

  SORT_COLUMNS = %w(title created_at)

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    column = context.request.query_params["sort"]? || "title"
    raise ArgumentError.new("unknown sort column") unless SORT_COLUMNS.includes?(column)
    titles = @db.query_all("SELECT title FROM notes ORDER BY #{column}", as: String)
    context.response.print titles.join("\n")
  end
end
