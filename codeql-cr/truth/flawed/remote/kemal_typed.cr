require "http/server"
require "db"

# Deletes the note a route names, in a method that is handed the context.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class ParamsStandIn
  def url : Hash(String, String)
    {} of String => String
  end
end

class HTTP::Server::Context
  def params : ParamsStandIn
    ParamsStandIn.new
  end
end

def delete(path : String, &block : HTTP::Server::Context -> _) : Nil
end

# The program that requires this file opens the database.
module Store
  class_property! db : DB::Database
end

def remove(ctx : HTTP::Server::Context) : Nil
  Store.db.exec("DELETE FROM notes WHERE id = #{ctx.params.url["id"]}")
end

delete "/notes/:id" do |env|
  remove(env)
  "deleted"
end
