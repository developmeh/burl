require "http/server"
require "db"

# Deletes the notes whose title is the whole body of a request.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class ParamsStandIn
  def raw_body : String
    ""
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

post "/count" do |env|
  Store.db.exec("DELETE FROM notes WHERE title = '#{env.params.raw_body}'")
  "done"
end
