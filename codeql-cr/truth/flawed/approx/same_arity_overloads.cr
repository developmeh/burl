require "http/server"
require "db"

# A session, by the token a client sends.
class Session
  def initialize(@token : String)
  end
end

# Runs a query for a session, or with plain arguments.
class Rows
  def initialize(@db : DB::Database)
  end

  def rows(session : Session, sql : String, id : Int64) : Array(String)
    @db.query_all(sql, id, as: String)
  end

  def rows(sql : String, *args) : Array(String)
    @db.query_all(sql, *args, as: String)
  end
end

# Gives one note's title for the session a request names.
class SessionTitle
  include HTTP::Handler

  def initialize(@rows : Rows)
  end

  def call(context : HTTP::Server::Context) : Nil
    session = Session.new(context.request.headers["X-Session"]? || "")
    titles = @rows.rows(session, "SELECT title FROM notes WHERE id = ?", 7_i64)
    context.response.print titles.first?
  end
end
