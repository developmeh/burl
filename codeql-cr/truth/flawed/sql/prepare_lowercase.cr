require "http/server"
require "db"

# Keeps each search a request makes, in a history table.
class SearchHistory
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    query = context.request.query_params["q"]? || ""
    @db.prepare("insert into history (query) values ('#{query}')").exec
    call_next(context)
  end
end
