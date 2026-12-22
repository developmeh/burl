require "http/server"

# Serves a file under the home folder, named as ~/file.
class HomeRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    path = context.request.query_params["path"]? || ""
    return unless path.starts_with?("~/")
    context.response.print File.read(File.join(@root, path[2..]))
  end
end
