require "http/server"
require "db"

# Keeps titles to delete, and deletes them all later in one pass.
class PendingDeletes
  @titles = [] of String

  def initialize(@db : DB::Database)
  end

  def add(title : String) : Nil
    @titles << title
  end

  def flush : Nil
    @titles.each do |title|
      @db.exec("DELETE FROM notes WHERE title = '#{title}'")
    end
    @titles.clear
  end
end

# Queues the note a request names for deletion.
class DeleteLater
  include HTTP::Handler

  def initialize(@pending : PendingDeletes)
  end

  def call(context : HTTP::Server::Context) : Nil
    @pending.add(context.request.query_params["title"]? || "")
    context.response.print "queued"
  end
end
