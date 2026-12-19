require "http/server"
require "db"

# Renames a tag to the name a request gives.
class TagRename
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    id = context.request.query_params["id"]?.try(&.to_i64?) || 0_i64
    @db.exec("UPDATE tags SET name = '" + name + "' WHERE id = " + id.to_s)
    context.response.print "renamed"
  end
end
