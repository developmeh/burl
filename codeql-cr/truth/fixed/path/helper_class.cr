require "http/server"

# Reads files kept in one folder.
class Shelf
  def initialize(@root : String)
  end

  def read(name : String) : String
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?\z/)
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
