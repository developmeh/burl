require "http/server"
require "db"

# Lists note titles in the order a request names.
class OrderedTitles
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    order = context.request.query_params["order"]? || ""
    titles = @db.query_all("SELECT title FROM notes ORDER BY #{sort_order(order)}", as: String)
    context.response.print titles.join("\n")
  end

  private def sort_order(order : String) : String
    case order
    when "newest" then "created_at DESC"
    when "oldest" then "created_at ASC"
    else               "#{order} ASC"
    end
  end
end
