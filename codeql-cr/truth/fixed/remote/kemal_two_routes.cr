require "http/server"
require "db"

# Two routes of a small site. The first binds the id it is given; the
# second serves a fixed page and takes nothing from the request.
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
  Store.db.query_one("SELECT body FROM notes WHERE id = ?", id, as: String)
end

get "/" do |env|
  id = "index"
  File.read(File.join(ROOT, id))
end
