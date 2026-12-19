require "http/server"

# Reads files kept in one folder, by a name it can check first.
class Drawer
  def initialize(@root : String)
  end

  def check!(name : String) : Nil
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?\z/)
  end

  def read(name : String) : String
    check!(name)
    File.read(File.join(@root, name))
  end
end

# Serves the drawer file a request names.
class DrawerRead
  include HTTP::Handler

  def initialize(@drawer : Drawer)
  end

  def call(context : HTTP::Server::Context) : Nil
    context.response.print @drawer.read(context.request.query_params["name"]? || "")
  end
end
