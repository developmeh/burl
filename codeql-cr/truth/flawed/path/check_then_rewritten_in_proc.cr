require "http/server"

# Serves the file a request names, or the other one it names when asked to.
class OtherReadOnCall
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+\z/)
    swap = -> { name = context.request.query_params["other"]? || name }
    swap.call
    context.response.print File.read(File.join(@root, name)) # after the proc
  end
end
