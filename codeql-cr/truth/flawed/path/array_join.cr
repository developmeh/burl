require "http/server"

# Writes an export under the name a request gives.
class ExportWrite
  include HTTP::Handler

  def initialize(@root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["name"]? || ""
    target = [@root, "exports", name].join("/")
    File.write(target, "exported")
    context.response.print "written"
  end
end
