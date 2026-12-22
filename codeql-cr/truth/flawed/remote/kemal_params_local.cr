require "http/server"
require "db"

# Finds the notes whose title a JSON body gives, with the params kept in a
# local first.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class ParamsStandIn
  def json : Hash(String, String)
    {} of String => String
  end
end

class HTTP::Server::Context
  def params : ParamsStandIn
    ParamsStandIn.new
  end
end

def post(path : String, &block : HTTP::Server::Context -> _) : Nil
end

# The program that requires this file opens the database.
module Store
  class_property! db : DB::Database
end

post "/find" do |env|
  params = env.params
  Store.db.query_all("SELECT body FROM notes WHERE title = '#{params.json["title"]}'", as: String).join("\n")
end
