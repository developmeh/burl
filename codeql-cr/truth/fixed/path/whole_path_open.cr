require "http/server"

# Shows the start of the file a request names.
class Preview
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["file"]? || ""
    raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?\z/)
    context.response.print File.read(File.join(@root, name))[0, 200]
  end
end
