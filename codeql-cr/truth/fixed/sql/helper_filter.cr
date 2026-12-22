require "http/server"
require "db"

# Lists the note titles that hold the text a request gives.
class FoundTitles
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    text = context.request.query_params["text"]? || ""
    titles = @db.query_all("SELECT title FROM notes WHERE #{title_filter(text)}", args: text.empty? ? [] of String : ["%#{text}%"], as: String)
    context.response.print titles.join("\n")
  end

  private def title_filter(text : String) : String
    text.empty? ? "1 = 1" : "title LIKE ?"
  end
end
