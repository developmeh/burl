require "http/server"

# Serves a file under the home folder, named as ~/file.
class HomeRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    path = context.request.query_params["path"]? || ""
    return unless path.starts_with?("~/")
    rest = path[2..]
    return unless rest.matches?(/\A[A-Za-z0-9_-]+\z/)
    context.response.print File.read(File.join(@root, rest))
  end
end
