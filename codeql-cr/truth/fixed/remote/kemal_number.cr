require "http/server"
require "db"

# Deletes the note a route names, by its number.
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

delete "/notes/:id" do |env|
  Store.db.exec("DELETE FROM notes WHERE id = #{env.params.url["id"].to_i}")
  "deleted"
end
