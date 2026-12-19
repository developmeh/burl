require "http/server"
require "db"

# Keeps the raw query of each request, for a usage count.
class QueryLog
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    raw = context.request.query || ""
    @db.exec("INSERT INTO queries (text) VALUES ('#{raw}')")
    call_next(context)
  end
end
