require "http/server"
require "db"

# Lists note titles grouped by the column a request names, if it is allowed.
class GroupedTitles
  include HTTP::Handler

  GROUP_COLUMNS = %w(tag folder)

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    column = context.request.query_params["group"]? || "tag"
    allowed = (context.request.query_params["allowed"]? || "tag").split(",")
    raise ArgumentError.new("unknown group column") unless column.in?(GROUP_COLUMNS)
    titles = @db.query_all("SELECT title FROM notes GROUP BY #{column}", as: String)
    context.response.print titles.join("\n")
  end
end
