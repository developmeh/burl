require "http/server"

# Reads files kept in one folder.
class Shelf
  def initialize(@root : String)
  end

  def read(name : String) : String
    File.read(File.join(@root, name))
  end
end

# Serves the shelf file a request names.
class ShelfRead
  include HTTP::Handler

  def initialize(@shelf : Shelf)
  end

  def call(context : HTTP::Server::Context) : Nil
    context.response.print @shelf.read(context.request.query_params["name"]? || "")
  end
end
