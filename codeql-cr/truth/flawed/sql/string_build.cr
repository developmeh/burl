require "http/server"
require "db"

# Finds the notes whose body holds every word of a search.
class WordSearch
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    words = (context.request.query_params["q"]? || "").split
    sql = String.build do |io|
      io << "SELECT id FROM notes WHERE 1 = 1"
      words.each { |word| io << " AND body LIKE '%" << word << "%'" }
    end
    ids = @db.query_all(sql, as: Int64)
    context.response.print ids.join(",")
  end
end
