require "http/server"
require "uri"

# Serves the file the path of a link in the request names.
class LinkedFile
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    link = URI.parse(context.request.query_params["link"]? || "")
    raise ArgumentError.new("not a file name") unless link.path.matches?(/\A[A-Za-z0-9_-]+\.txt\z/)
    context.response.print File.read(File.join(@root, link.path))
  end
end
