require "http/server"
require "db"

# Lists the titles of the notes with the tag a request names.
class TaggedTitles
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    tag = context.request.query_params["tag"]? || ""
    @db.query_each("select title from notes where tag = '#{tag}'") do |rs|
      context.response.puts rs.read(String)
    end
  end
end
