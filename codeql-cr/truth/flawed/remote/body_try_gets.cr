require "http/server"
require "db"

# Adds the first line of a request's body to the inbox note.
class InboxAppend
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    line = context.request.body.try { |io| io.gets(4096) } || ""
    @db.exec("INSERT INTO inbox (line) VALUES ('#{line}')")
    context.response.print "added"
  end
end
