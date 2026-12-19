require "http/server"

# Serves the attachment a request names.
class AttachmentRead
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    raise ArgumentError.new("no name") if name.empty?
    context.response.print File.read(File.join(@root, name))
  end
end
