require "http/server"

# Serves the file a request names, or the other one it names.
class OtherRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+\z/)
    name = context.request.query_params["other"]? || name
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+\z/)
    context.response.print File.read(File.join(@root, name))
  end
end
