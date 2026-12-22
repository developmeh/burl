require "http/server"
require "db"

# One route of a small site. It binds the id it is given, then serves a
# fixed page: the name is given fixed text before the file is read.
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

def get(path : String, &block : HTTP::Server::Context -> _) : Nil
end

ROOT = "/srv/site/pages"

# The program that requires this file opens the database.
module Store
  class_property! db : DB::Database
end

get "/notes/:id" do |env|
  id = env.params.url["id"]
  Store.db.query_one("SELECT title FROM notes WHERE id = ?", id, as: String)
  id = "index"
  File.read(File.join(ROOT, id))
end
